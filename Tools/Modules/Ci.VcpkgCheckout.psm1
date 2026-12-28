Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'Ci.Policy.psm1') -ErrorAction Stop

function Invoke-CiVcpkgGit([string] $Directory, [string[]] $Arguments, [switch] $AllowFailure) {
    $gitArguments = @('--no-optional-locks', '-c', 'core.longpaths=true', '-C', $Directory) + $Arguments
    # Git accepts deep directories through -C. Windows process startup needs a short working directory.
    $workingDirectory = [IO.Path]::GetPathRoot($Directory)
    return Invoke-CiProcess -FilePath 'git' -Arguments $gitArguments -WorkingDirectory $workingDirectory -TimeoutSeconds 3600 -AllowFailure:$AllowFailure
}

function Set-CiVcpkgCheckoutCommit([string] $Path, [string] $Repository, [string] $Commit, [bool] $Materialize) {
    $origin = (Invoke-CiVcpkgGit $Path @('remote', 'get-url', 'origin')).stdout.Trim()
    if ($origin.TrimEnd('/') -cne $Repository.TrimEnd('/')) {
        throw "Managed vcpkg origin differs from the declared repository: $Path"
    }
    if (-not $Materialize -and (Invoke-CiVcpkgGit $Path @('status', '--porcelain')).stdout.Trim()) {
        throw "Managed vcpkg checkout contains local changes: $Path"
    }

    $filter = Invoke-CiVcpkgGit $Path @('config', '--get', 'remote.origin.partialclonefilter') -AllowFailure
    $promisor = Invoke-CiVcpkgGit $Path @('config', '--get', 'remote.origin.promisor') -AllowFailure
    foreach ($result in @($filter, $promisor)) {
        if ($result.exitCode -notin @(0, 1)) { throw "Could not read managed vcpkg clone settings: $Path" }
    }
    if ((Invoke-CiVcpkgGit $Path @('rev-parse', '--is-shallow-repository')).stdout.Trim() -ceq 'true') {
        $null = Invoke-CiVcpkgGit $Path @('fetch', '--unshallow', 'origin')
    }
    if ($filter.exitCode -eq 0 -or $promisor.stdout.Trim() -ieq 'true') {
        $null = Invoke-CiVcpkgGit $Path @('fetch', '--refetch', '--no-filter', 'origin')
        if ($filter.exitCode -eq 0) { $null = Invoke-CiVcpkgGit $Path @('config', '--unset-all', 'remote.origin.partialclonefilter') }
        if ($promisor.exitCode -eq 0) { $null = Invoke-CiVcpkgGit $Path @('config', '--unset-all', 'remote.origin.promisor') }
    }

    $available = Invoke-CiVcpkgGit $Path @('cat-file', '-e', ($Commit + '^{commit}')) -AllowFailure
    if ($available.exitCode -ne 0) { $null = Invoke-CiVcpkgGit $Path @('fetch', 'origin', $Commit) }
    $head = (Invoke-CiVcpkgGit $Path @('rev-parse', 'HEAD')).stdout.Trim()
    if ($Materialize) {
        # This operation owns the new --no-checkout clone, including its empty worktree.
        $null = Invoke-CiVcpkgGit $Path @('checkout', '--force', '--detach', $Commit)
    } elseif ($head -cne $Commit) {
        $null = Invoke-CiVcpkgGit $Path @('checkout', '--no-overwrite-ignore', '--detach', $Commit)
    }
    if ((Invoke-CiVcpkgGit $Path @('rev-parse', 'HEAD')).stdout.Trim() -cne $Commit -or
        (Invoke-CiVcpkgGit $Path @('status', '--porcelain')).stdout.Trim()) {
        throw "Pinned vcpkg source verification failed: $Path"
    }
    $null = Invoke-CiVcpkgGit $Path @('config', 'core.longpaths', 'true')
}

function Remove-CiVcpkgCheckoutStage([IO.DirectoryInfo] $Directory) {
    $windows = [OperatingSystem]::IsWindows()
    foreach ($entry in $Directory.EnumerateFileSystemInfos()) {
        if ($entry.Attributes -band [IO.FileAttributes]::ReparsePoint) {
            # Unlink directory junctions without asking Windows to unmount them.
            if ($windows -and $entry -is [IO.DirectoryInfo]) { $entry.Delete() }
            else { [IO.File]::Delete($entry.FullName) }
        } elseif ($entry -is [IO.DirectoryInfo]) {
            Remove-CiVcpkgCheckoutStage $entry
        } else {
            # Git objects may be read-only. This is an ordinary file in the owned clone.
            if ($windows -and $entry.IsReadOnly) { $entry.IsReadOnly = $false }
            $entry.Delete()
        }
    }
    $Directory.Delete()
}

function Initialize-CiVcpkgCheckout {
    <#
    .SYNOPSIS
    Restores an ordinary, clean vcpkg checkout at an exact immutable commit.
    .PARAMETER ProjectRoot
    Checkout owning the managed .build tree.
    .PARAMETER Path
    Managed Git checkout below the project's .build directory.
    .PARAMETER Repository
    Origin declared by the project's version-controlled vcpkg pin.
    .PARAMETER Commit
    Full nonzero vcpkg revision for the tool checkout or catalogue.
    .DESCRIPTION
    Reuses clean existing clones, completes recoverable older clones and fetches only
    missing sources. Fresh clones use a short staging path beneath the project build root and are published
    only after Git verifies the requested worktree. Failed attempts discard their owned
    stage. Leaves bootstrap and install leases to the product caller.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string] $ProjectRoot,
        [Parameter(Mandatory)][string] $Path,
        [Parameter(Mandatory)][ValidatePattern('\S')][string] $Repository,
        [Parameter(Mandatory)][ValidatePattern('^(?!0{40}\z)[a-fA-F0-9]{40}\z')][string] $Commit
    )

    $root = $PSCmdlet.GetUnresolvedProviderPathFromPSPath($ProjectRoot)
    $buildRoot = Join-Path $root '.build'
    $path = Assert-CiContainedPath -Root $buildRoot -Path ($PSCmdlet.GetUnresolvedProviderPathFromPSPath($Path))
    $path = Assert-CiContainedPath -Root $root -Path ($path.TrimEnd([IO.Path]::DirectorySeparatorChar, [IO.Path]::AltDirectorySeparatorChar))
    $commit = $Commit.ToLowerInvariant()

    if (-not (Test-Path -LiteralPath $path)) {
        $parent = [IO.Path]::GetDirectoryName($path)
        # Git for Windows index-pack can reject a deep Git directory even with core.longpaths.
        $stageName = '~v' + [guid]::NewGuid().ToString('N').Substring(0, 8)
        $stage = Assert-CiContainedPath -Root $root -Path (Join-Path $buildRoot $stageName)
        [void][IO.Directory]::CreateDirectory($parent)
        if (Test-Path -LiteralPath $stage) { throw "Managed vcpkg staging path is occupied: $stage" }
        $null = New-Item -ItemType Directory -Path $stage
        try {
            $null = Invoke-CiVcpkgGit $root @('clone', '--no-hardlinks', '--no-checkout', '--', $Repository, $stage)
            Set-CiVcpkgCheckoutCommit $stage $Repository $commit $true

            $stage = Assert-CiContainedPath -Root $buildRoot -Path $stage
            $stage = Assert-CiContainedPath -Root $root -Path $stage
            $path = Assert-CiContainedPath -Root $buildRoot -Path $path
            $path = Assert-CiContainedPath -Root $root -Path $path
            [IO.Directory]::Move($stage, $path)
            $stage = $null
        } finally {
            if ($stage) {
                try {
                    $owned = Assert-CiContainedPath -Root $buildRoot -Path $stage
                    $owned = Assert-CiContainedPath -Root $root -Path $owned
                    if ([IO.Directory]::Exists($owned)) { Remove-CiVcpkgCheckoutStage ([IO.DirectoryInfo]::new($owned)) }
                } catch {
                    Write-Warning -WarningAction Continue "Could not remove failed vcpkg checkout stage '$stage': $($_.Exception.Message)"
                }
            }
        }
        return
    }

    $gitDirectory = Assert-CiContainedPath -Root $root -Path (Join-Path $path '.git')
    if (-not [IO.Directory]::Exists($gitDirectory)) { throw "Managed vcpkg path is not an owned clone: $path" }
    $comparison = if ([OperatingSystem]::IsWindows()) { [StringComparison]::OrdinalIgnoreCase } else { [StringComparison]::Ordinal }
    $top = [IO.Path]::GetFullPath((Invoke-CiVcpkgGit $path @('rev-parse', '--show-toplevel')).stdout.Trim())
    if (-not $top.Equals($path, $comparison)) { throw "Managed vcpkg path names another checkout: $path" }
    Set-CiVcpkgCheckoutCommit $path $Repository $commit $false
}

function Initialize-CiVcpkgExecutable {
    <#
    .SYNOPSIS
    Reuses or bootstraps the Windows vcpkg executable for a verified tool checkout.
    .PARAMETER ProjectRoot
    Checkout owning both the managed tool and its marker.
    .PARAMETER ToolRoot
    Exact prepared vcpkg tool checkout below the project's .build.
    .PARAMETER StampPath
    Existing product's plain-text commit marker below .build.
    .PARAMETER Commit
    Full nonzero immutable commit for the tool checkout.
    .OUTPUTS
    The managed vcpkg.exe path. Bootstrap diagnostics go to the host.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string] $ProjectRoot,
        [Parameter(Mandatory)][string] $ToolRoot,
        [Parameter(Mandatory)][string] $StampPath,
        [Parameter(Mandatory)][ValidatePattern('^(?!0{40}\z)[a-fA-F0-9]{40}\z')][string] $Commit
    )

    $root = $PSCmdlet.GetUnresolvedProviderPathFromPSPath($ProjectRoot)
    $buildRoot = Join-Path $root '.build'
    $toolRoot = Assert-CiContainedPath -Root $buildRoot -Path ($PSCmdlet.GetUnresolvedProviderPathFromPSPath($ToolRoot))
    $toolRoot = Assert-CiContainedPath -Root $root -Path $toolRoot
    $stamp = Assert-CiContainedPath -Root $buildRoot -Path ($PSCmdlet.GetUnresolvedProviderPathFromPSPath($StampPath))
    $stamp = Assert-CiContainedPath -Root $root -Path $stamp
    $executable = Assert-CiContainedPath -Root $root -Path (Join-Path $toolRoot 'vcpkg.exe')
    $bootstrap = Assert-CiContainedPath -Root $root -Path (Join-Path $toolRoot 'bootstrap-vcpkg.bat')
    if ($stamp -ieq $executable -or $stamp -ieq $bootstrap) { throw 'vcpkg bootstrap marker must have a separate path.' }
    $commit = $Commit.ToLowerInvariant()

    $head = (Invoke-CiVcpkgGit $toolRoot @('rev-parse', 'HEAD')).stdout.Trim()
    if ($head -cne $commit) { throw "vcpkg bootstrap checkout does not match $commit." }
    if ([IO.File]::Exists($executable) -and [IO.File]::Exists($stamp) -and [IO.File]::ReadAllText($stamp).Trim() -ceq $commit) {
        return $executable
    }
    if (-not [IO.File]::Exists($bootstrap)) { throw "vcpkg bootstrap script is missing: $bootstrap" }
    if ($env:CI_NATIVE_BUILDS_DISABLED -eq 'true') { throw 'vcpkg bootstrap is unavailable in compiler-free checks.' }

    # A failed bootstrap may leave an executable behind. Only a successful attempt may restore the marker.
    if ([IO.File]::Exists($stamp)) { [IO.File]::Delete($stamp) }
    Write-Host 'Bootstrapping vcpkg...' -ForegroundColor Cyan
    $PSNativeCommandUseErrorActionPreference = $false
    & $bootstrap -disableMetrics | Out-Host
    if ($LASTEXITCODE -ne 0) { throw "vcpkg bootstrap failed with exit code $LASTEXITCODE." }
    if (-not [IO.File]::Exists($executable)) { throw 'vcpkg bootstrap did not create vcpkg.exe.' }

    $directory = [IO.Path]::GetDirectoryName($stamp)
    [void][IO.Directory]::CreateDirectory($directory)
    $temporary = Assert-CiContainedPath -Root $root -Path (Join-Path $directory ('~s' + [guid]::NewGuid().ToString('N').Substring(0, 8)))
    $bytes = [Text.Encoding]::ASCII.GetBytes($commit + [Environment]::NewLine)
    $stream = [IO.File]::Open($temporary, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
    try {
        try { $stream.Write($bytes, 0, $bytes.Length) } finally { $stream.Dispose() }
        $stamp = Assert-CiContainedPath -Root $root -Path $stamp
        [IO.File]::Move($temporary, $stamp, $true)
    } finally {
        if ([IO.File]::Exists($temporary)) { [IO.File]::Delete((Assert-CiContainedPath -Root $root -Path $temporary)) }
    }
    return $executable
}

Export-ModuleMember -Function Initialize-CiVcpkgCheckout, Initialize-CiVcpkgExecutable
