Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'Ci.Policy.psm1') -Scope Local

function Write-CiPackageSmokeResult {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][ValidateSet('x64','ARM64')][string]$Platform,
        [Parameter(Mandatory)][ValidateSet('passed','failed','skipped')][string]$Status,
        [string]$RunnableArchive = '', [string]$RunnableSha256 = '',
        [string]$SymbolsArchive = '', [string]$SymbolsSha256 = '')

    $project = Read-CiProject $Root
    if ($project['productionSmokeVersion'] -ne 1 -or $project.repository -cne $env:GITHUB_REPOSITORY -or
        $env:GITHUB_RUN_ID -cnotmatch '^[1-9][0-9]{0,19}$' -or $env:GITHUB_RUN_ATTEMPT -cnotmatch '^[1-9][0-9]{0,4}$') {
        throw 'Package smoke records require the reviewed hosted project and producer identity.'
    }
    $logRoot = Assert-CiContainedPath $Root (Join-Path $Root '.build/logs/package-smoke')
    $path = Assert-CiContainedPath $logRoot $Path
    $packages = Assert-CiContainedPath $Root (Join-Path $Root '.build/packages')
    $archives = @(
        foreach ($inputArchive in @(@{role='runnable'; path=$RunnableArchive; sha256=$RunnableSha256},
                @{role='symbols'; path=$SymbolsArchive; sha256=$SymbolsSha256})) {
            if (-not $inputArchive.path) { continue }
            $archive = Assert-CiContainedPath $packages $inputArchive.path
            $relative = [IO.Path]::GetRelativePath($Root, $archive).Replace('\','/')
            if ($Status -ceq 'passed' -and (-not (Test-Path -LiteralPath $archive -PathType Leaf) -or
                    (Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash.ToLowerInvariant() -cne $inputArchive.sha256)) {
                $Status = 'failed'
            }
            [ordered]@{ role=$inputArchive.role; path=$relative; sha256=$inputArchive.sha256 }
        }
    )
    $record = [ordered]@{ schemaVersion=1; repository=$project.repository; commit=(Resolve-CiCommit $Root HEAD);
        platform=$Platform; runId=$env:GITHUB_RUN_ID; runAttempt=[int]$env:GITHUB_RUN_ATTEMPT; status=$Status; archives=$archives }
    [void][IO.Directory]::CreateDirectory((Split-Path -Parent $path))
    $stream = [IO.File]::Open($path, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
    try {
        $bytes = [Text.Encoding]::UTF8.GetBytes(($record | ConvertTo-Json -Depth 8))
        $stream.Write($bytes, 0, $bytes.Length)
    } finally { $stream.Dispose() }
}

function Assert-CiPackageSmokeResult {
    [CmdletBinding()]
    param([Parameter(Mandatory)][System.Collections.IDictionary]$Result,
        [Parameter(Mandatory)][System.Collections.IDictionary]$Descriptor,
        [Parameter(Mandatory)][ValidateSet('x64','ARM64')][string]$Platform,
        [Parameter(Mandatory)][ValidateRange(1,100000)][int]$RunAttempt)

    if ($Descriptor['productionSmokeVersion'] -ne 1 -or -not (Test-CiPackageSmokeProject $Descriptor.repository)) {
        throw 'Unsupported package smoke evidence contract.'
    }
    if ($Result['schemaVersion'] -ne 1 -or $Result['repository'] -cne $Descriptor.repository -or
        $Result['commit'] -cne $Descriptor.commit -or $Result['platform'] -cne $Platform -or
        $Result['runId'] -cne $Descriptor.runId -or
        ($Result['runAttempt'] -isnot [int] -and $Result['runAttempt'] -isnot [long]) -or $Result['runAttempt'] -ne $RunAttempt) {
        throw 'Package smoke does not match the admitted source, architecture and run attempt.'
    }
    if ($Result['status'] -cne 'passed') { throw 'Clean-extraction smoke must execute and pass before retaining a production ZIP.' }
    $roles = if ($Descriptor.repository -ceq 'RedSalamanders/RedXe') { @('runnable','symbols') } else { @('runnable') }
    if ($Result['archives'] -isnot [array] -or $Result.archives.Count -ne $roles.Count) { throw 'Package smoke archive set is incomplete.' }
    $names = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($role in $roles) {
        $matches = @($Result.archives | Where-Object { $_ -is [Collections.IDictionary] -and $_['role'] -ceq $role })
        if ($matches.Count -ne 1) { throw "Expected one $role archive from the package producer." }
        $archive = $matches[0]
        if ($archive['path'] -isnot [string] -or $archive.path -cnotmatch '^\.build/packages/(?:[A-Za-z0-9_-]+/)*[A-Za-z0-9][A-Za-z0-9._-]*\.zip$' -or
            $archive['sha256'] -isnot [string] -or $archive.sha256 -cnotmatch '^[a-f0-9]{64}$' -or -not $names.Add([IO.Path]::GetFileName($archive.path))) {
            throw 'Invalid or duplicate archive identity in package smoke result.'
        }
        if ($Descriptor.repository -ceq 'RedSalamanders/RedXe') {
            $suffix = if ($role -ceq 'runnable') { '-Portable.zip' } else { '-Symbols.zip' }
            if (-not $archive.path.EndsWith($suffix, [StringComparison]::Ordinal)) { throw 'RedXe smoke and symbol archives have different roles.' }
        }
    }
}

Export-ModuleMember -Function Write-CiPackageSmokeResult, Assert-CiPackageSmokeResult
