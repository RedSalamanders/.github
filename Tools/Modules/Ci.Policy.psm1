Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-CiProcessCreationIdentity {
    [CmdletBinding()]
    param([Parameter(Mandatory)][ValidateRange(1,2147483647)][int] $ProcessId)
    if ($IsWindows) {
        return 'windows:' + (Get-Process -Id $ProcessId -ErrorAction Stop).StartTime.ToUniversalTime().Ticks
    }
    if ($IsLinux) {
        # The managed StartTime conversion can differ across processes. Use the exact kernel clock token.
        $stat = [IO.File]::ReadAllText("/proc/$ProcessId/stat")
        $nameEnd = $stat.LastIndexOf(')')
        if ($nameEnd -lt 0 -or $nameEnd + 2 -ge $stat.Length) { throw 'Cannot read process creation identity.' }
        $fields = $stat.Substring($nameEnd + 2).Split(' ', [StringSplitOptions]::RemoveEmptyEntries)
        if ($fields.Length -lt 20 -or $fields[19] -cnotmatch '^[0-9]+$') { throw 'Invalid kernel process creation token.' }
        $bootId = [IO.File]::ReadAllText('/proc/sys/kernel/random/boot_id').Trim()
        return 'linux:' + $bootId + ':' + $fields[19]
    }
    throw 'Process creation identity is unsupported on this operating system.'
}

function Set-CiNativeProcessEnvironment {
    [CmdletBinding()]
    param([Parameter(Mandatory)][Diagnostics.ProcessStartInfo]$ProcessStartInfo)
    if($ProcessStartInfo.UseShellExecute -or [string]::IsNullOrWhiteSpace($ProcessStartInfo.FileName)){
        throw 'Native process isolation requires a direct owned process launch.'
    }
    if(-not $IsWindows){return}
    # MSVC otherwise shares a user-wide PDB RPC server. Another operation's
    # owned cleanup can retire that server while this one still uses it.
    # Mutate only this child; descendants inherit the private namespace.
    # https://github.com/microsoft/BuildXL/blob/main/Public/Sdk/Experimental/Msvc/Native/Tools/Link/Link.dsc
    foreach($name in @($ProcessStartInfo.Environment.Keys)){
        if($name -ieq '_MSPDBSRV_ENDPOINT_'){[void]$ProcessStartInfo.Environment.Remove($name)}
    }
    $endpoint='red-ci-'+[guid]::NewGuid().ToString('N')
    $ProcessStartInfo.Environment['_MSPDBSRV_ENDPOINT_']=$endpoint
    return $endpoint
}

function Invoke-CiNativeCommand {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$FilePath,[AllowEmptyCollection()][string[]]$Arguments=@(),
        [Parameter(Mandatory)][string]$WorkingDirectory)
    if($env:CI_NATIVE_BUILDS_DISABLED -ceq 'true'){throw 'Native tool invocation is forbidden in compiler-free execution.'}
    $json=ConvertTo-Json -InputObject @($Arguments) -Compress
    if($json.Length -gt 12000){throw 'Native argument payload exceeds the supported direct command-line size.'}
    $hostPath=(Get-Process -Id $PID).Path
    # The bridge receives JSON data as one argument, never interpolated shell or
    # PowerShell source. Its environment belongs only to the new child, including
    # when independent runspaces call this helper concurrently.
    & $hostPath -NoProfile -NonInteractive -InputFormat Text -OutputFormat Text -File (Join-Path $PSScriptRoot '../Invoke-NativeTool.ps1') `
        -FilePath $FilePath -WorkingDirectory $WorkingDirectory -ArgumentsJson $json
    $global:LASTEXITCODE=$LASTEXITCODE
}

function Protect-CiDiagnostic {
    param([AllowEmptyString()][string]$Text)
    foreach($secret in @($env:GH_TOKEN,$env:WINGET_TOKEN)){if($secret){$Text=$Text.Replace($secret,'<credential>')}}
    return $Text
}

function Invoke-CiProcess {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$FilePath, [string[]]$Arguments = @(),
        [Parameter(Mandatory)][string]$WorkingDirectory, [int]$TimeoutSeconds = 120, [switch]$AllowFailure, [switch]$Stream)
    $start = [Diagnostics.ProcessStartInfo]::new()
    $start.FileName = $FilePath
    $start.WorkingDirectory = [IO.Path]::GetFullPath($WorkingDirectory)
    $start.UseShellExecute = $false
    $start.CreateNoWindow = $true
    # Hosted Windows PowerShell can have no inheritable console handles. Always
    # capture both pipes, then forward requested diagnostics through this host.
    $start.RedirectStandardOutput = $true
    $start.RedirectStandardError = $true
    $start.StandardOutputEncoding = [Text.UTF8Encoding]::new($false)
    $start.StandardErrorEncoding = [Text.UTF8Encoding]::new($false)
    foreach ($argument in $Arguments) { [void]$start.ArgumentList.Add($argument) }
    $null=Set-CiNativeProcessEnvironment -ProcessStartInfo $start
    $child = [Diagnostics.Process]::new()
    $child.StartInfo = $start
    try {
        if (-not $child.Start()) { throw "Could not start $FilePath." }
        $stdout = $child.StandardOutput.ReadToEndAsync()
        $stderr = $child.StandardError.ReadToEndAsync()
        if (-not $child.WaitForExit($TimeoutSeconds * 1000)) {
            # This exact handle was created by this invocation; it owns the entire child tree.
            $child.Kill($true)
            $child.WaitForExit()
            throw "Owned $FilePath invocation timed out after $TimeoutSeconds seconds."
        }
        $result = [pscustomobject]@{ exitCode = $child.ExitCode;
            stdout = $stdout.GetAwaiter().GetResult(); stderr = $stderr.GetAwaiter().GetResult() }
        if ($Stream) {
            foreach ($value in @($result.stdout, $result.stderr)) {
                $display = Protect-CiDiagnostic $value
                if ($display) { Write-Host $display -NoNewline }
            }
        }
        if ($result.exitCode -ne 0 -and -not $AllowFailure) {
            $diagnostic=Protect-CiDiagnostic (($result.stderr+$result.stdout).Trim())
            if($diagnostic.Length -gt 8000){$diagnostic=$diagnostic.Substring($diagnostic.Length-8000)}
            throw "$FilePath failed ($($result.exitCode)): $diagnostic"
        }
        return $result
    } finally { $child.Dispose() }
}

function Invoke-CiGit {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][string[]]$Arguments, [switch]$AllowFailure)
    Invoke-CiProcess -FilePath 'git' -Arguments $Arguments -WorkingDirectory $Root -AllowFailure:$AllowFailure
}

function Get-CiSha256 {
    [CmdletBinding()]
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Text)
    [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($Text))).ToLowerInvariant()
}

function Resolve-CiCommit {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][string]$Ref)
    $value = (Invoke-CiGit $Root @('rev-parse', '--verify', '--end-of-options', ($Ref + '^{commit}'))).stdout.Trim()
    if ($value -notmatch '^[a-f0-9]{40,64}$') { throw 'Invalid immutable Git commit identity.' }
    return $value
}

function Read-CiProject {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Root, [string]$Path = '.ci/project.json', [string]$Ref = '')
    $manifestPath = [IO.Path]::GetFullPath((Join-Path $Root $Path))
    $prefix = [IO.Path]::GetFullPath($Root).TrimEnd([IO.Path]::DirectorySeparatorChar, [IO.Path]::AltDirectorySeparatorChar) + [IO.Path]::DirectorySeparatorChar
    if (-not $manifestPath.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) { throw 'Project manifest must be inside its repository.' }
    $text = if ($Ref) { (Invoke-CiGit $Root @('show', ((Resolve-CiCommit $Root $Ref) + ':' + $Path))).stdout }
        else { [IO.File]::ReadAllText($manifestPath, [Text.UTF8Encoding]::new($false, $true)) }
    $schema = Join-Path $PSScriptRoot '../../Schemas/project.schema.json'
    if (-not (Test-Json -Json $text -SchemaFile $schema -ErrorAction Stop)) { throw 'Invalid project manifest.' }
    $project = $text | ConvertFrom-Json -AsHashtable
    if ($project.kind -ceq 'documentation') { throw 'Native project commands require an application or SDK manifest.' }
    if (($project.kind -eq 'sdk') -ne ($null -eq $project.winget)) { throw 'SDKs have no winget application; applications require a declared winget identity.' }
    if ($project.Contains('productionSmokeVersion') -and -not (Test-CiPackageSmokeProject $project.repository)) {
        throw 'Package smoke version 1 has no reviewed producer for this project.'
    }
    $patterns = @($project.include) + @($project.exclude) + @($project.formatRoots)
    if ($project.Contains('formatExclude')) { $patterns += @($project.formatExclude) }
    foreach ($pattern in $patterns) {
        if ($pattern.Contains('\') -or $pattern.StartsWith('/') -or $pattern -match '(^|/)\.\.(/|$)' -or $pattern.Contains([char]0)) {
            throw "Invalid repository-relative input pattern: $pattern"
        }
    }
    return $project
}

function Test-CiPackageSmokeProject {
    param([Parameter(Mandatory)][string]$Repository)
    return $Repository -cin @('RedSalamanders/RedPrism','RedSalamanders/RedXe','RedSalamanders/RedMonitor')
}

function Test-CiGlob {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string]$Pattern)
    $expression = [regex]::Escape($Pattern).Replace('\*\*/', '(?:.*/)?').Replace('\*\*', '.*').Replace('\*', '[^/]*').Replace('\?', '[^/]')
    [regex]::IsMatch($Path, '^' + $expression + '$', [Text.RegularExpressions.RegexOptions]::CultureInvariant -bor [Text.RegularExpressions.RegexOptions]::IgnoreCase)
}

function Get-CiProjectWorkflowTemplates {
    [CmdletBinding()]
    param([Parameter(Mandatory)][System.Collections.IDictionary]$Project)
    # Only reviewed committed templates may become workflows, including when an ignored
    # untracked file is present beside them in an otherwise clean checkout.
    $engine=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../..'))
    $paths=(Invoke-CiGit $engine @('ls-tree','-r','--name-only','-z','HEAD','--','Templates')).stdout.Split([char]0,[StringSplitOptions]::RemoveEmptyEntries)
    foreach($path in $paths){
        if($path -cnotmatch '^Templates/[^/]+\.yml$' -or ($Project.kind -ceq 'sdk' -and $path -cin @('Templates/publish.yml','Templates/project-release.yml')) -or
            ($Project.kind -cne 'sdk' -and $path -ceq 'Templates/sdk-inputs.yml')){continue}
        Get-Item -LiteralPath (Assert-CiContainedPath $engine (Join-Path $engine $path)) -ErrorAction Stop
    }
}

function Get-CiProjectShimMarker {
    [CmdletBinding()]
    param()
    # The one line every engine shim carries (Templates/Project); it marks a project file as an adopted shim.
    return '# Engine shim (Specs/ProjectCommands.md in the engine); the same lines in every shim.'
}

function Get-CiProjectShimTemplates {
    [CmdletBinding()]
    param()
    # Committed Templates/Project files with their project-relative path, as for the workflow templates above.
    $engine=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../..'))
    $paths=(Invoke-CiGit $engine @('ls-tree','-r','--name-only','-z','HEAD','--','Templates/Project')).stdout.Split([char]0,[StringSplitOptions]::RemoveEmptyEntries)
    foreach($path in $paths){
        $file=Get-Item -LiteralPath (Assert-CiContainedPath $engine (Join-Path $engine $path)) -ErrorAction Stop
        $relative = $path.Substring('Templates/Project/'.Length)
        [pscustomobject]@{Path=$relative;FullName=$file.FullName}
        if ($relative -cin @('Build/ScopedTesting.psm1', 'Build/TestRunEvidence.psm1')) {
            # DxUi keeps these modules in Tools. Both layouts use the same template bytes.
            [pscustomobject]@{Path=('Tools/' + $file.Name);FullName=$file.FullName}
        }
    }
}

function Get-CiManagedProjectFileTemplates {
    [CmdletBinding()]
    param([Parameter(Mandatory)][System.Collections.IDictionary]$Project)

    if ($Project.kind -cnotin @('application','sdk')) { return }
    $engine = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../..'))
    $directory = 'Templates/ManagedProjectFiles'
    $committed = (Invoke-CiGit $engine @('ls-tree','-r','--name-only','-z','HEAD','--',$directory)).stdout.Split([char]0,[StringSplitOptions]::RemoveEmptyEntries)
    $blocks = @{
        '.gitattributes' = 'gitattributes.block'
        '.gitignore' = 'gitignore.block'
        'AGENTS.md' = 'agent-guidance.block'
    }
    $paths = @('.clang-format', '.editorconfig', '.gitattributes', '.gitignore', 'AGENTS.md')
    if ($Project.repository -cne 'RedSalamanders/RedSalamander') {
        $paths += '.github/dependabot.yml'
    }
    foreach ($name in $paths) {
        $block = $blocks.ContainsKey($name)
        $fileName = if ($block) { $blocks[$name] } else { [IO.Path]::GetFileName($name) }
        $source = "$directory/$fileName"
        if ($source -cnotin $committed) { throw "Missing committed managed project template: $source" }
        $path = Assert-CiContainedPath $engine (Join-Path $engine $source)
        [pscustomobject]@{ Path = $name; FullName = $path; Block = $block }
    }
}

function Get-CiManagedProjectFileUpdate {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Root,
        [Parameter(Mandatory)][pscustomobject]$Template
    )

    $path = Assert-CiContainedPath $Root (Join-Path $Root $Template.Path)
    if ([IO.Directory]::Exists($path)) { throw "Managed project file is a directory: $($Template.Path)" }
    $lf = [string][char]10
    $crlf = [string][char]13 + $lf
    $expected = [IO.File]::ReadAllText($Template.FullName).Replace($crlf,$lf)
    $encoding = [Text.UTF8Encoding]::new($false,$true)
    $guidance = $Template.Path -ceq 'AGENTS.md'
    if (-not [IO.File]::Exists($path)) {
        return [pscustomobject]@{ Path = $path; Text = $expected; Encoding = $encoding; Changed = (-not $guidance) }
    }

    $reader = [IO.StreamReader]::new($path,$encoding,$true)
    try {
        $original = $reader.ReadToEnd()
        $encoding = $reader.CurrentEncoding
    } finally {
        $reader.Dispose()
    }

    if (-not $Template.Block) {
        return [pscustomobject]@{ Path = $path; Text = $expected; Encoding = $encoding; Changed = $original.Replace($crlf,$lf) -cne $expected }
    }

    if ($guidance) {
        $begin = [regex]::Matches($original, '(?m)^<!-- BEGIN SHARED NATIVE BUILD POLICY -->(?=\r?$)')
        $end = [regex]::Matches($original, '(?m)^<!-- END SHARED NATIVE BUILD POLICY -->(?=\r?$)')
        if ($begin.Count -eq 0 -and $end.Count -eq 0) {
            return [pscustomobject]@{ Path = $path; Text = $original; Encoding = $encoding; Changed = $false }
        }
    } else {
        $begin = [regex]::Matches($original, '(?m)^# Common block:[^\r\n]*')
        $end = [regex]::Matches($original, '(?m)^# End of the common block\.(?=\r?$)')
    }
    if ($begin.Count -ne 1 -or $end.Count -ne 1 -or $begin[0].Index -ge $end[0].Index) {
        throw "Managed project file $($Template.Path) requires one ordered common block."
    }

    $offset = $begin[0].Index
    $limit = $end[0].Index + $end[0].Length
    $previous = $original.Substring($offset,$limit-$offset)
    $canonical = $expected.TrimEnd([char]10)
    $replacement = if ($previous.Contains($crlf)) { $canonical.Replace($lf,$crlf) } else { $canonical }
    return [pscustomobject]@{
        Path = $path
        Text = $original.Substring(0,$offset) + $replacement + $original.Substring($limit)
        Encoding = $encoding
        Changed = $previous.Replace($crlf,$lf) -cne $canonical
    }
}

function Assert-CiContainedPath {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][string]$Path)
    $rootPath = [IO.Path]::GetFullPath($Root).TrimEnd([IO.Path]::DirectorySeparatorChar, [IO.Path]::AltDirectorySeparatorChar)
    $target = [IO.Path]::GetFullPath($Path)
    $comparison = if ([OperatingSystem]::IsWindows()) { [StringComparison]::OrdinalIgnoreCase } else { [StringComparison]::Ordinal }
    if (-not $target.StartsWith(($rootPath + [IO.Path]::DirectorySeparatorChar), $comparison)) { throw 'Output must be a contained repository/sandbox child.' }
    $cursor = $target
    while ($cursor -and $cursor.StartsWith($rootPath, $comparison)) {
        # Fresh native attributes retain the per-call barrier without creating
        # provider objects for every ancestor of every SDK/header/artifact path.
        # Only absence permits continuing; access and other IO failures propagate.
        try{$attributes=[IO.File]::GetAttributes($cursor)}
        catch [IO.FileNotFoundException]{$attributes=$null}
        catch [IO.DirectoryNotFoundException]{$attributes=$null}
        if($null -ne $attributes -and ($attributes -band [IO.FileAttributes]::ReparsePoint)){throw "Reparse path refused: $cursor"}
        if ($cursor.Equals($rootPath, $comparison)) { break }
        $cursor = [IO.Path]::GetDirectoryName($cursor)
    }
    return $target
}

function Get-CiHarnessExclusions {
    # Instruction, skill and settings paths of the agent harnesses projects use (Claude Code, Codex, GitHub
    # Copilot, Antigravity). They are prose: Update-ProjectPin.ps1 adds every one a manifest lacks.
    [CmdletBinding()]
    param()
    return @('AGENTS.md', 'CLAUDE.md', '.agents/**', '.claude/**', '.codex/**', '.github/agents/**', '.github/copilot-instructions.md')
}

function Get-CiPathDisposition {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][System.Collections.IDictionary]$Project)
    $pathValue = $Path.Replace('\', '/')
    if ([string]::IsNullOrWhiteSpace($pathValue) -or $pathValue.StartsWith('/') -or $pathValue -match '(^|/)\.\.(/|$)') { throw 'Invalid changed repository path.' }
    foreach ($pattern in $Project.include) {
        if (Test-CiGlob $pathValue $pattern) { return [pscustomobject]@{ path = $pathValue; native = $true; reason = "explicit-input:$pattern" } }
    }
    foreach ($pattern in $Project.exclude) {
        if (Test-CiGlob $pathValue $pattern) { return [pscustomobject]@{ path = $pathValue; native = $false; reason = "excluded:$pattern" } }
    }
    [pscustomobject]@{ path = $pathValue; native = $true; reason = 'unknown-conservative' }
}

function Get-CiChangedPaths {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][string]$Base, [string]$Head = 'HEAD', [switch]$WorkingTree)
    $arguments = @('diff', '--no-ext-diff', '--no-textconv', '--name-status', '-z', '--find-renames', (Resolve-CiCommit $Root $Base))
    if (-not $WorkingTree) { $arguments += (Resolve-CiCommit $Root $Head) }
    $arguments += '--'
    $raw = (Invoke-CiGit $Root $arguments).stdout
    $fields = $raw.Split([char]0)
    $paths = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    for ($index = 0; $index -lt $fields.Length - 1;) {
        $status = $fields[$index++]
        if ($status -notmatch '^[ACDMRTUXB][0-9]*$') { throw "Unreadable Git diff status: $status" }
        if ($index -ge $fields.Length - 1) { throw 'Truncated Git diff path.' }
        [void]$paths.Add($fields[$index++])
        if ($status -match '^[RC]') {
            if ($index -ge $fields.Length - 1) { throw 'Truncated Git rename/copy path.' }
            [void]$paths.Add($fields[$index++])
        }
    }
    $orderedPaths = [string[]]@($paths)
    [Array]::Sort($orderedPaths, [StringComparer]::Ordinal)
    return ,$orderedPaths
}

function Get-CiChangeDecision {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][string]$Base, [string]$Head = 'HEAD')
    $project = Read-CiProject $Root -Ref $Head
    $rows = @(foreach ($path in (Get-CiChangedPaths $Root $Base $Head)) { Get-CiPathDisposition $path $project })
    [ordered]@{ schemaVersion = 1; repository = $project.repository; base = $Base; head = $Head;
        meaningful = @($rows | Where-Object native).Count -gt 0; paths = $rows }
}

function New-CiInputDescriptor {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Root, [string]$Ref = 'HEAD')
    $commit = Resolve-CiCommit $Root $Ref
    $project = Read-CiProject $Root -Ref $commit
    $versionResourcePath = ''
    $versionBase = $project['versionBase']
    if (-not $versionBase) {
        Import-Module (Join-Path $PSScriptRoot 'Ci.VersionResource.psm1') -Scope Local
        $resource = Get-CiVersionResource $project.repository
        $versionResourcePath = $resource.path
        $versionText = (Invoke-CiGit $Root @('show', "${commit}:$versionResourcePath")).stdout
        $versionBase = (Read-CiVersionResource $resource $versionText).versionBase
    }
    $raw = (Invoke-CiGit $Root @('ls-tree', '-r', '-z', '--full-tree', $commit)).stdout
    $inputs = [Collections.Generic.List[object]]::new()
    foreach ($entry in $raw.Split([char]0)) {
        if (-not $entry) { continue }
        if ($entry -notmatch '^(?<mode>[0-9]{6}) (?<type>blob|commit) (?<object>[a-f0-9]{40,64})\t(?<path>[\s\S]+)$') { throw 'Unreadable Git tree entry.' }
        $mode = $Matches.mode; $objectId = $Matches.object; $path = $Matches.path
        if ($path -ceq $versionResourcePath -or (Get-CiPathDisposition $path $project).native) {
            $inputs.Add([ordered]@{ path = $path; mode = $mode; object = $objectId })
        }
    }
    $buildNumberText = (Invoke-CiGit $Root @('rev-list', '--count', $commit)).stdout.Trim()
    if ($buildNumberText -notmatch '^\d+$' -or [long]$buildNumberText -gt 65535) { throw 'Build number is outside the native version range.' }
    $identity = [ordered]@{ policyVersion = $project.policyVersion; repository = $project.repository; engine = $project.engine; inputs = $inputs.ToArray() }
    $descriptor = [ordered]@{ schemaVersion = 1; repository = $project.repository; commit = $commit; engine = $project.engine;
        policyVersion = $project.policyVersion; nativeDigest = (Get-CiSha256 ($identity | ConvertTo-Json -Depth 12 -Compress));
        buildNumber = [int]$buildNumberText; version = "$versionBase.$buildNumberText"; inputCount = $inputs.Count }
    if ($project.Contains('productionSmokeVersion')) { $descriptor.productionSmokeVersion = $project.productionSmokeVersion }
    return $descriptor
}

function Get-CiQuietDecision {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$ObservedHead, [Parameter(Mandatory)][DateTimeOffset]$ObservedAt,
        [Parameter(Mandatory)][string]$CurrentHead, [Parameter(Mandatory)][DateTimeOffset]$Now)
    if ($Now -lt $ObservedAt) { throw 'Coordinator clock moved backwards.' }
    $anchor = if ($ObservedHead -ceq $CurrentHead) { $ObservedAt } else { $Now }
    [ordered]@{ head = $CurrentHead; observedAt = $anchor.ToString('o');
        quiet = ($Now - $anchor).TotalSeconds -ge 300;
        remainingSeconds = [int][Math]::Max(0, [Math]::Ceiling(300 - ($Now - $anchor).TotalSeconds)) }
}

function Get-CiAdmissionDecision {
    [CmdletBinding()]
    param([Parameter(Mandatory)][System.Collections.IDictionary]$Candidate,
        [AllowNull()][System.Collections.IDictionary]$State, [Parameter(Mandatory)][string]$CurrentHead,
        [bool]$Quiet, [switch]$Retry)
    if ($Candidate.commit -cne $CurrentHead) { return [ordered]@{ action = 'superseded'; reason = 'main-moved-before-admission' } }
    if ($State -and $State.nativeDigest -ceq $Candidate.nativeDigest -and -not $Retry) {
        if ($State.outcome -notin @('running', 'succeeded', 'failed', 'cancelled')) { throw 'Invalid recorded native outcome.' }
        return [ordered]@{ action = 'retain'; reason = 'inputs-already-admitted'; outcome = $State.outcome; runId = $State.runId }
    }
    if (-not $Quiet) { return [ordered]@{ action = 'wait'; reason = 'five-minute-quiet-window-required' } }
    [ordered]@{ action = 'admit'; reason = $(if ($Retry) { 'explicit-retry' } else { 'new-meaningful-inputs' }) }
}

function Test-CiRegressionReceipt {
    [CmdletBinding()]
    param([Parameter(Mandatory)][System.Collections.IDictionary]$Receipt,
        [Parameter(Mandatory)][System.Collections.IDictionary]$Descriptor, [Parameter(Mandatory)][string]$Platform)
    foreach ($field in @('schemaVersion','repository','commit','nativeDigest','runId','platform','role','passed','countUnit','registered','expectedSkipped','discovered','executed','failed','unexpectedSkipped','assertionProbePassed','artifacts')) {
        if (-not $Receipt.Contains($field)) { throw "Missing regression receipt field: $field" }
    }
    if ($Receipt.schemaVersion -ne 1 -or $Receipt.repository -cne $Descriptor.repository -or $Receipt.commit -cne $Descriptor.commit -or
        $Receipt.nativeDigest -cne $Descriptor.nativeDigest -or $Receipt.runId -cne $Descriptor.runId -or
        $Receipt.platform -cne $Platform -or $Receipt.role -cne 'ReleaseTest') { throw 'Regression receipt identity mismatch.' }
    if ($Receipt.passed -isnot [bool] -or -not $Receipt.passed -or $Receipt.assertionProbePassed -isnot [bool] -or -not $Receipt.assertionProbePassed) { throw 'Regression or active-assertion probe did not pass.' }
    foreach ($field in @('registered','expectedSkipped','discovered','executed','failed','unexpectedSkipped')) {
        if ($Receipt[$field] -isnot [int] -and $Receipt[$field] -isnot [long]) { throw "Invalid regression count: $field" }
    }
    if($Receipt.countUnit -cnotin @('case','required-case','suite','scenario') -or $Receipt.expectedSkipped -lt 0 -or
        $Receipt.registered -ne ($Receipt.discovered+$Receipt.expectedSkipped)){throw 'Regression discovery/skip accounting is invalid.'}
    if ($Receipt.discovered -le 0 -or $Receipt.executed -ne $Receipt.discovered -or $Receipt.failed -ne 0 -or $Receipt.unexpectedSkipped -ne 0 -or @($Receipt.artifacts).Count -eq 0) { throw 'Incomplete regression execution.' }
    foreach ($artifact in $Receipt.artifacts) {
        if (-not $artifact.path -or $artifact.sha256 -notmatch '^[a-f0-9]{64}$') { throw 'Invalid regression artifact identity.' }
    }
    return $true
}


function Test-CiWorkflowCacheModes {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Text)
    # A deliberately narrow addition to the older pinned YAML linter: only
    # literal read/none in block mappings are admitted. No write authority.
    $lines=$Text -split [string][char]10
    $scalarIndent=-1
    $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    for($index=0;$index -lt $lines.Count;$index++){
        $line=$lines[$index].TrimEnd()
        if(-not $line.Trim() -or $line.TrimStart().StartsWith('#')){continue}
        $indent=$line.Length-$line.TrimStart().Length
        if($scalarIndent -ge 0){if($indent -gt $scalarIndent){continue};$scalarIndent=-1}
        if($line -match ':\s*[|>][-+]?\s*(?:#.*)?$'){$scalarIndent=$indent;continue}
        if($line -notmatch '(?:^|[\s,{])[''"]?cache-mode[''"]?\s*:'){continue}
        if($line -cnotmatch '^(?<space> *)cache-mode:\s*(?<value>read|none)\s*(?:#.*)?$'){throw 'Workflow cache-mode supports only literal read or none block keys.'}
        $owner='workflow'
        if($indent -ne 0){
            if($indent -ne 4){throw 'Workflow cache-mode belongs only to the workflow or a job.'}
            $job='';$jobs=$false
            for($before=$index-1;$before -ge 0;$before--){
                $parent=$lines[$before].TrimEnd()
                if(-not $parent.Trim() -or $parent.TrimStart().StartsWith('#')){continue}
                $width=$parent.Length-$parent.TrimStart().Length
                if($width -eq 2 -and -not $job){
                    if($parent -notmatch '^  (?<name>[A-Za-z_][A-Za-z0-9_-]*):\s*(?:#.*)?$'){throw 'Cache mode requires a block job mapping.'}
                    $job=$Matches.name
                }
                if($width -eq 0){$jobs=$parent.Trim() -ceq 'jobs:';break}
            }
            if(-not $jobs -or -not $job){throw 'Workflow cache-mode is outside a job mapping.'}
            $owner='job/'+$job
        }
        if(-not $seen.Add($owner)){throw 'Duplicate workflow cache-mode key.'}
    }
    return $true
}

function Test-CiWorkflowQueues {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Text)
    $lines=$Text -split [string][char]10
    for($index=0;$index -lt $lines.Count;$index++){
        if($lines[$index] -notmatch '^(?<space> *)[''"]?queue[''"]?:\s*(?<value>[^#]+?)\s*(?:#.*)?$'){continue}
        $indent=$Matches.space.Length
        $value=$Matches.value.Trim().Trim('''"')
        if($indent -lt 2 -or $value -cnotin @('max','single')){throw 'Invalid workflow concurrency queue value.'}
        $parent=$indent-2;$start=-1
        for($before=$index-1;$before -ge 0;$before--){
            $line=$lines[$before].TrimEnd()
            if(-not $line.Trim() -or $line.TrimStart().StartsWith('#')){continue}
            $width=$line.Length-$line.TrimStart().Length
            if($width -le $parent){
                if($width -eq $parent -and $line.Trim() -ceq 'concurrency:'){$start=$before}
                break
            }
        }
        if($start -lt 0){throw 'queue belongs only to a concurrency mapping.'}
        for($after=$start+1;$after -lt $lines.Count;$after++){
            $line=$lines[$after].TrimEnd()
            if(-not $line.Trim() -or $line.TrimStart().StartsWith('#')){continue}
            $width=$line.Length-$line.TrimStart().Length
            if($width -le $parent){break}
            if($value -ceq 'max' -and $width -eq $indent -and $line.Trim() -match '^cancel-in-progress:\s*(.+)$' -and $Matches[1].Trim() -cne 'false'){
                throw 'queue:max cannot be combined with cancellation or an unevaluated cancellation expression.'
            }
        }
    }
    return $true
}

Export-ModuleMember -Function Get-CiProcessCreationIdentity, Invoke-CiNativeCommand, Set-CiNativeProcessEnvironment, Protect-CiDiagnostic, Invoke-CiProcess, Invoke-CiGit, Get-CiSha256, Resolve-CiCommit, Read-CiProject, Test-CiPackageSmokeProject, Get-CiProjectWorkflowTemplates, Get-CiProjectShimMarker, Get-CiProjectShimTemplates, Get-CiManagedProjectFileTemplates, Get-CiManagedProjectFileUpdate, Test-CiGlob, Assert-CiContainedPath, Get-CiHarnessExclusions, Get-CiPathDisposition, Get-CiChangedPaths, Get-CiChangeDecision, New-CiInputDescriptor, Get-CiQuietDecision, Get-CiAdmissionDecision, Test-CiRegressionReceipt, Test-CiWorkflowQueues, Test-CiWorkflowCacheModes
