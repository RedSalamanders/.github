Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'Ci.Policy.psm1')
Import-Module (Join-Path $PSScriptRoot 'Ci.GitHub.psm1')
Import-Module (Join-Path $PSScriptRoot 'Ci.VersionResource.psm1')

function Get-CiReleaseFile {
    param([string]$Repository, [string]$Commit, [string]$Path)
    if ($Commit -cnotmatch '^[a-f0-9]{40}$') { throw 'Reading release files requires an exact source commit.' }
    $blob = Invoke-CiApi "repos/$Repository/contents/$($Path)?ref=$Commit"
    if ($blob.path -cne $Path -or $blob.type -cne 'file' -or $blob.encoding -cne 'base64') {
        throw "Expected an ordinary Git file at $Path."
    }
    return [Text.UTF8Encoding]::new($false, $true).GetString([Convert]::FromBase64String($blob.content))
}

function Get-CiReleaseVersionPlan {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Repository, [Parameter(Mandatory)][string]$Commit, [string]$VersionBase)
    $resource = Get-CiVersionResource $Repository
    $manifest = Get-CiReleaseFile $Repository $Commit '.ci/project.json' | ConvertFrom-Json -AsHashtable
    if ($manifest.repository -cne $Repository -or $manifest.kind -cne 'application') {
        throw 'The source does not identify this application.'
    }
    $header = Get-CiReleaseFile $Repository $Commit $resource.path
    $current = (Read-CiVersionResource $resource $header).versionBase
    if ($manifest.Contains('versionBase') -and $manifest.versionBase -cne [string]$current) {
        throw 'The version resource and the legacy CI manifest version disagree.'
    }
    $minor = if ($current.Minor -lt 65535) { "$($current.Major).$($current.Minor + 1)" }
    $major = if ($current.Major -lt 65535) { "$($current.Major + 1).0" }
    $next = ConvertTo-CiReleaseVersionBase ($VersionBase ? $VersionBase : ($minor ?? $major))
    if ($next -le $current) { throw "Release version $next must be higher than the branch's $current." }

    $files = [ordered]@{}
    $files[$resource.path] = (Read-CiVersionResource $resource $header -NewVersion $next).text
    if ($Repository -ceq 'RedSalamanders/RedTilde') {
        # RedTilde's Static gate also requires these two product metadata versions to follow the release line.
        foreach ($metadata in @(@{ path = 'capabilities.json'; key = 'version' }, @{ path = 'vcpkg.json'; key = 'version-string' })) {
            $content = Get-CiReleaseFile $Repository $Commit $metadata.path
            $pattern = '(?m)^([ \t]*"' + $metadata.key + '"[ \t]*:[ \t]*")' + [regex]::Escape([string]$current) + '[.]([0-9]+)("[ \t]*,?[ \t]*\r?)$'
            if ([regex]::Matches($content, $pattern).Count -ne 1) { throw "Expected one matching product version in $($metadata.path)." }
            $files[$metadata.path] = [regex]::Replace($content, $pattern, '${1}' + $next + '.${2}${3}')
        }
    }
    return [ordered]@{
        repository = $Repository
        commit = $Commit
        current = $current.ToString(2)
        suggestedMinor = $minor
        suggestedMajor = $major
        versionBase = $next.ToString(2)
        engineRef = [string]$manifest.engine.ref
        legacyManifest = $manifest.Contains('versionBase')
        files = $files
    }
}

function Get-CiReleaseBranches {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Repository)
    'main'
    for ($page = 1; ; $page++) {
        # Invoke-RestMethod can return a whole JSON array as a single pipeline object.
        $branches = @(Invoke-CiApi "repos/$Repository/branches?protected=true&per_page=100&page=$page" | ForEach-Object { $_ })
        foreach ($branch in $branches) {
            if ($branch.name -cmatch '^maintenance/[a-zA-Z0-9][a-zA-Z0-9._-]{0,62}$') { $branch.name }
        }
        if ($branches.Count -lt 100) { break }
    }
}

function Assert-CiReleaseQualificationCaller {
    param([string]$Repository, [string]$Commit, [string]$EngineRef)
    $template = Join-Path $PSScriptRoot '../../Templates/qualify.yml'
    $expected = [IO.File]::ReadAllText($template).Replace('@ENGINE@', $EngineRef)
    $actual = Get-CiReleaseFile $Repository $Commit '.github/workflows/qualify.yml'
    if ($actual.Replace("`r`n", "`n").TrimEnd() -cne $expected.Replace("`r`n", "`n").TrimEnd()) {
        throw 'The release branch needs the same reviewed qualification caller and engine pin as main.'
    }
}

function Get-CiVersionPullRequest {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Repository, [Parameter(Mandatory)][string]$Branch,
        [Parameter(Mandatory)][string]$Number, [Parameter(Mandatory)][string]$VersionBase)
    Assert-CiReleaseBranchName $Branch
    if ($Number -cnotmatch '^[1-9][0-9]{0,9}$') { throw 'Provide the version pull request number.' }
    $pr = Invoke-CiApi "repos/$Repository/pulls/$Number"
    if ($pr.base.repo.full_name -cne $Repository -or $pr.base.ref -cne $Branch -or
        $null -eq $pr.head.repo -or $pr.head.repo.full_name -cne $Repository -or
        $pr.head.ref -cne "ej/release/$Branch/$VersionBase" -or $pr.head.sha -cnotmatch '^[a-f0-9]{40}$') {
        throw "PR #$Number does not match the selected release branch and version."
    }
    if ($pr.state -ceq 'closed' -and -not $pr.merged) { throw "Version PR #$Number was closed before merge." }
    return $pr
}

function Get-CiVersionMergeCommit {
    param([Parameter(Mandatory)][string]$Repository,
        [Parameter(Mandatory)][ValidatePattern('^[1-9][0-9]{0,9}$')][string]$Number)

    # The current GitHub REST API reports the merge commit on the PR's merged event.
    for ($page = 1; ; $page++) {
        $events = @(Invoke-CiApi "repos/$Repository/issues/$Number/events?per_page=100&page=$page" | ForEach-Object { $_ })
        $merged = @($events | Where-Object event -CEQ 'merged')
        if ($merged.Count -eq 1 -and $merged[0].PSObject.Properties['commit_id'] -and
            $merged[0].commit_id -cmatch '^[a-f0-9]{40}$') {
            return [string]$merged[0].commit_id
        }
        if ($merged.Count -or $events.Count -lt 100) {
            throw "GitHub has not reported a valid merge commit for version PR #$Number. Retry with the same PR."
        }
    }
}

function Test-CiReleasePinOnlyUpdate {
    param([Parameter(Mandatory)][string]$Root,
        [Parameter(Mandatory)][System.Collections.IDictionary]$Previous,
        [Parameter(Mandatory)][System.Collections.IDictionary]$Current)

    $previousPin = $Previous.engine.ref
    $currentPin = $Current.engine.ref
    if ($previousPin -ceq $currentPin) { return $false }

    $previousProject = Read-CiProject $Root -Ref $Previous.commit
    $currentProject = Read-CiProject $Root -Ref $Current.commit
    $previousProject.engine.ref = $currentPin
    if (($previousProject | ConvertTo-Json -Depth 20 -Compress) -cne
        ($currentProject | ConvertTo-Json -Depth 20 -Compress)) { return $false }

    $callers = @(Get-CiProjectWorkflowTemplates $currentProject | ForEach-Object { ".github/workflows/$($_.Name)" })
    $callers += '.github/workflows/asan.yml', '.github/workflows/nightly-ci.yml'
    $versionPath = (Get-CiVersionResource $currentProject.repository).path
    $decision = Get-CiChangeDecision $Root -Base $Previous.commit -Head $Current.commit
    foreach ($change in $decision.paths) {
        $isManifest = $change.path -ceq '.ci/project.json'
        if (-not $isManifest -and -not $change.native -and $change.path -cne $versionPath) { continue }
        if (-not $isManifest -and $change.path -cnotin $callers) { return $false }
        foreach ($commit in @($Previous.commit, $Current.commit)) {
            $entry = (Invoke-CiGit $Root @('ls-tree', $commit, '--', $change.path)).stdout
            if (-not $entry.StartsWith('100644 blob ', [StringComparison]::Ordinal)) { return $false }
        }
        if ($isManifest) { continue }
        $before = Invoke-CiGit $Root @('show', "$($Previous.commit):$($change.path)") -AllowFailure
        $after = Invoke-CiGit $Root @('show', "$($Current.commit):$($change.path)") -AllowFailure
        if ($before.exitCode -ne 0 -or $after.exitCode -ne 0 -or
            $before.stdout.Replace($previousPin, $currentPin) -cne $after.stdout) { return $false }
    }
    return $true
}

function Confirm-CiVersionPullRequest {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Repository, [Parameter(Mandatory)]$PullRequest,
        [Parameter(Mandatory)][string]$VersionBase)
    $head = $PullRequest.head.sha
    $commit = Invoke-CiApi "repos/$Repository/git/commits/$head"
    if ($commit.sha -cne $head -or @($commit.parents).Count -ne 1) {
        throw 'The version PR must contain one version commit.'
    }
    $plan = Get-CiReleaseVersionPlan -Repository $Repository -Commit $commit.parents[0].sha -VersionBase $VersionBase
    $number = $PullRequest.number
    $files = @(Invoke-CiApi "repos/$Repository/pulls/$number/files?per_page=4" | ForEach-Object { $_ })
    if ($plan.legacyManifest -or $PullRequest.changed_files -ne $plan.files.Count -or $files.Count -ne $plan.files.Count) {
        throw 'The version PR has extra or missing files, or the branch still uses a legacy version manifest.'
    }
    foreach ($path in $plan.files.Keys) {
        $listed = @($files | Where-Object { $_.filename -ceq $path -and $_.status -ceq 'modified' })
        $length = [Text.Encoding]::UTF8.GetByteCount($plan.files[$path])
        $blob = [Text.Encoding]::UTF8.GetBytes("blob $length" + [char]0 + $plan.files[$path])
        $sha = [Convert]::ToHexString([Security.Cryptography.SHA1]::HashData($blob)).ToLowerInvariant()
        if ($listed.Count -ne 1 -or $listed[0].sha -cne $sha) {
            throw "Unexpected version PR content at $path."
        }
    }
    return $plan
}

function New-CiVersionPullRequest {
    [CmdletBinding()]
    param([Parameter(Mandatory)][System.Collections.IDictionary]$Plan, [Parameter(Mandatory)][string]$Branch)
    $repo = $Plan.repository
    $head = $Plan.commit
    $versionBase = $Plan.versionBase
    if ($Plan.legacyManifest) { throw "Migrate $Branch to the release engine and committed version resource first." }
    if ((Get-CiReleaseBranchHead $repo $Branch) -cne $head) {
        throw "The selected branch moved. Reopen the release picker to use the current $Branch version."
    }
    $headBranch = "ej/release/$Branch/$versionBase"
    $baseQuery = [uri]::EscapeDataString($Branch)
    $headQuery = [uri]::EscapeDataString("RedSalamanders:$headBranch")
    $open = @(Invoke-CiApi "repos/$repo/pulls?state=open&base=$baseQuery&head=$headQuery" | ForEach-Object { $_ })
    if ($open.Count -gt 1) { throw 'More than one version PR matches this request.' }
    if ($open.Count -eq 1) {
        $pr = Get-CiVersionPullRequest -Repository $repo -Branch $Branch -Number $open[0].number -VersionBase $versionBase
        $null = Confirm-CiVersionPullRequest $repo $pr $versionBase
        return $pr
    }

    $parent = Invoke-CiApi "repos/$repo/git/commits/$head"
    if ($parent.sha -cne $head) { throw 'The source commit could not be verified.' }
    $rows = foreach ($path in $Plan.files.Keys) {
        @{ path = $path; mode = '100644'; type = 'blob'; content = $Plan.files[$path] }
    }
    $tree = Invoke-CiApi "repos/$repo/git/trees" -Method POST -Body @{ base_tree = $parent.tree.sha; tree = @($rows) }
    $existing = Invoke-CiApi "repos/$repo/git/ref/heads/$headBranch" -AllowNotFound
    $title = "Set $Branch release version to $versionBase"
    if ($existing) {
        $tip = Invoke-CiApi "repos/$repo/git/commits/$($existing.object.sha)"
        if ($tip.tree.sha -cne $tree.sha -or @($tip.parents).Count -ne 1 -or $tip.parents[0].sha -cne $head) {
            throw "Version branch $headBranch already has different source. Review that branch before trying again."
        }
    } else {
        $commit = Invoke-CiApi "repos/$repo/git/commits" -Method POST -Body @{
            message = $title; tree = $tree.sha; parents = @($head)
        }
        $null = Invoke-CiApi "repos/$repo/git/refs" -Method POST -Body @{ ref = "refs/heads/$headBranch"; sha = $commit.sha }
    }
    return Invoke-CiApi "repos/$repo/pulls" -Method POST -Body @{
        title = $title; head = $headBranch; base = $Branch
        body = 'Updates the product release version. The release action starts qualification after this version merges.'
    }
}

Export-ModuleMember -Function Get-CiReleaseBranches, Get-CiReleaseVersionPlan, Assert-CiReleaseQualificationCaller,
    Get-CiVersionPullRequest, Get-CiVersionMergeCommit, Test-CiReleasePinOnlyUpdate, Confirm-CiVersionPullRequest,
    New-CiVersionPullRequest
