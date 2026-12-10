<#
.SYNOPSIS
Previews a release, waits for its version PR to merge, or obtains its exact native qualification.
.PARAMETER Stage
Plan reports options or waits for the selected version PR. Qualify obtains the admitted run.
.PARAMETER Root
Trusted main checkout of the application. Product scripts are not executed.
.PARAMETER EngineRef
Exact shared engine revision in the trusted main caller.
.PARAMETER SourceBranch
Version PR target, main or a protected maintenance/<line> branch.
.PARAMETER VersionBase
Requested major.minor. An empty value selects the proposed version in Preview.
.PARAMETER VersionPr
Same-repository version PR number for a real release.
.PARAMETER Commit
Frozen source from Plan, required for Qualify.
.PARAMETER Preview
Print version information without a PR, native job or publication.
.OUTPUTS
GitHub job outputs for the frozen source commit and its successful qualification run.
.NOTES
Runs from project-release.yml on trusted main. Plan attempts a normal version-only merge after
the required compiler-free checks. Qualify dispatches the existing native workflow.
#>
[CmdletBinding()]
param([Parameter(Mandatory)][ValidateSet('Plan', 'Qualify')][string]$Stage, [string]$Root = '.',
    [Parameter(Mandatory)][ValidatePattern('^[a-f0-9]{40}$')][string]$EngineRef,
    [string]$SourceBranch = 'main', [string]$VersionBase, [string]$VersionPr, [string]$Commit, [switch]$Preview)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'Modules/Ci.Policy.psm1')
Import-Module (Join-Path $PSScriptRoot 'Modules/Ci.GitHub.psm1')
Import-Module (Join-Path $PSScriptRoot 'Modules/Ci.Release.psm1')
Import-Module (Join-Path $PSScriptRoot 'Modules/Ci.CandidateReadiness.psm1')

$project = Read-CiProject $Root
$repo = $project.repository
if ($env:GITHUB_REF -cne 'refs/heads/main' -or $env:GITHUB_EVENT_NAME -cne 'workflow_dispatch' -or
    $env:GITHUB_REPOSITORY -cne $repo -or $env:GITHUB_WORKFLOW_REF -cne "$repo/.github/workflows/project-release.yml@refs/heads/main" -or
    $project.kind -cne 'application' -or $project.engine.ref -cne $EngineRef) {
    throw 'Dispatch the release controller from the pinned application caller on main.'
}
Assert-CiReleaseBranchName $SourceBranch

if ($Stage -ceq 'Plan') {
    if ($Preview) {
        $head = Get-CiReleaseBranchHead $repo $SourceBranch
        $options = Get-CiReleaseVersionPlan -Repository $repo -Commit $head -VersionBase $VersionBase
        $available = (Get-CiReleaseBranches $repo) -join ', '
        $lines = @("### $repo release preview", '', "| Branch | Current | Next minor | Next major | Selected |",
            '| --- | --- | --- | --- | --- |',
            "| $SourceBranch | $($options.current) | $($options.suggestedMinor) | $($options.suggestedMajor) | $($options.versionBase) |",
            '', "Available branches: $available. The qualified source commit determines the build number.")
        Add-Content -LiteralPath $env:GITHUB_STEP_SUMMARY -Value $lines
        $lines | Write-Host
        return
    }

    $pr = Get-CiVersionPullRequest -Repository $repo -Branch $SourceBranch -Number $VersionPr -VersionBase $VersionBase
    $expected = Confirm-CiVersionPullRequest $repo $pr $VersionBase
    $prHead = $pr.head.sha
    $prUrl = "https://github.com/$repo/pull/$VersionPr"
    Add-Content -LiteralPath $env:GITHUB_STEP_SUMMARY -Value "Version $VersionBase on $SourceBranch awaits the normal checks and merge of [$prUrl]($prUrl)."
    $branchHead = Get-CiReleaseBranchHead $repo $SourceBranch
    Assert-CiReleaseQualificationCaller $repo $branchHead $EngineRef
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $attemptedMerge = $false
    while (-not $pr.merged) {
        if ($clock.Elapsed.TotalMinutes -ge 90) {
            throw "Version PR #$VersionPr is still open. Dispatch Project release again with the same PR after merge."
        }
        if (-not $pr.draft -and -not $attemptedMerge) {
            $catalog = Invoke-CiApi "repos/$repo/commits/$prHead/check-runs?filter=latest&per_page=100"
            $ready = $false
            try {
                $null = Test-CiCandidateReadinessCatalog -Candidate @{headCommit = $prHead} -Catalog $catalog
                $ready = $true
            } catch {
                # The PR shows the live check states while this action waits.
            }
            if ($ready) {
                $attemptedMerge = $true
                try {
                    $merge = Invoke-CiApi "repos/$repo/pulls/$VersionPr/merge" -Method PUT -Body @{ sha = $prHead }
                    if (-not $merge.merged) { Write-Host "GitHub requires you to complete the version PR merge at $prUrl." }
                } catch {
                    if ($_.Exception.Message -cnotmatch 'HTTP (403|405|409|422)\.') { throw }
                    Write-Host "Normal merge refused. Review the requirements on $prUrl."
                }
            }
        }
        Start-Sleep -Seconds 30
        $pr = Get-CiVersionPullRequest -Repository $repo -Branch $SourceBranch -Number $VersionPr -VersionBase $VersionBase
        if ($pr.head.sha -cne $prHead) { throw 'The version PR head changed. Review it before requesting a fresh release.' }
    }

    $mergeCommit = Get-CiVersionMergeCommit -Repository $repo -Number $VersionPr
    $merged = Get-CiReleaseInputDescriptor -Root $Root -Commit $mergeCommit
    $head = Get-CiReleaseBranchHead $repo $SourceBranch
    $current = Get-CiReleaseInputDescriptor -Root $Root -Commit $head
    if ((Invoke-CiGit $Root @('merge-base', '--is-ancestor', $merged.commit, $head) -AllowFailure).exitCode -ne 0 -or
        $current.engine.ref -cne $EngineRef -or ($current.nativeDigest -cne $merged.nativeDigest -and
        -not (Test-CiReleasePinOnlyUpdate -Root $Root -Previous $merged -Current $current))) {
        throw 'The merged version PR is absent, belongs to another pin, or was superseded by newer branch inputs.'
    }
    foreach ($path in $expected.files.Keys) {
        if ((Invoke-CiGit $Root @('show', "$($merged.commit):$path")).stdout -cne $expected.files[$path]) {
            throw "Merged version PR changed the proposed contents of $path."
        }
    }
    Assert-CiReleaseQualificationCaller $repo $head $EngineRef
    Add-Content -LiteralPath $env:GITHUB_OUTPUT -Value "commit=$head"
    Write-Host "Merged version base $VersionBase at $head on $SourceBranch."
    return
}

if ($Preview) { throw 'Preview cannot enter the qualification stage.' }
$candidate = Get-CiReleaseInputDescriptor -Root $Root -Commit $Commit
if ($candidate.repository -cne $repo -or $candidate.engine.ref -cne $EngineRef) { throw 'Frozen release input identity differs.' }
if ((Get-CiReleaseBranchHead $repo $SourceBranch) -cne $Commit) {
    throw 'The selected branch moved since the release plan. Start a fresh request with the same PR.'
}
Assert-CiReleaseQualificationCaller $repo $Commit $EngineRef

$dispatchRun = ''
$clock = [Diagnostics.Stopwatch]::StartNew()
while ($clock.Elapsed.TotalMinutes -lt 330) {
    $record = (Read-CiState $repo -SourceBranch $SourceBranch).state
    if ($record -and $record.nativeDigest -ceq $candidate.nativeDigest) {
        $run = Invoke-CiApi "repos/$repo/actions/runs/$($record.runId)"
        if ($run.status -ceq 'completed') {
            if ($record.outcome -cne 'succeeded' -or $run.conclusion -cne 'success') {
                throw "Release qualification failed. Review https://github.com/$repo/actions/runs/$($record.runId)"
            }
            if ($run.path -cne '.github/workflows/qualify.yml' -or $run.head_branch -cne $SourceBranch -or
                $run.head_sha -cne $record.commit -or [int]$run.run_attempt -ne 1) {
                throw 'The recorded qualification is not the original run on the selected source branch.'
            }
            Add-Content -LiteralPath $env:GITHUB_OUTPUT -Value "run=$($record.runId)"
            Add-Content -LiteralPath $env:GITHUB_STEP_SUMMARY -Value "Qualified $($record.version) on $SourceBranch. [Native evidence](https://github.com/$repo/actions/runs/$($record.runId))"
            return
        }
    } elseif ($dispatchRun) {
        $run = Invoke-CiApi "repos/$repo/actions/runs/$dispatchRun"
        if ($run.status -ceq 'completed') {
            throw "Release qualification ended without matching admission. Review https://github.com/$repo/actions/runs/$dispatchRun"
        }
    } else {
        $dispatch = Invoke-CiApi "repos/$repo/actions/workflows/qualify.yml/dispatches" -Method POST -Body @{
            ref = $SourceBranch; inputs = @{ commit = $Commit; mode = 'manual'; retry = 'false'; profile = 'Release' }
        }
        $dispatchRun = [string]$dispatch.workflow_run_id
        if ($dispatchRun -cnotmatch '^[1-9][0-9]*$') { throw 'GitHub did not return the dispatched qualification run.' }
        Write-Host "Waiting for native qualification. https://github.com/$repo/actions/runs/$dispatchRun"
    }
    $head = Get-CiReleaseBranchHead $repo $SourceBranch
    if ($head -cne $Commit -and (Get-CiReleaseInputDescriptor -Root $Root -Commit $head).nativeDigest -cne $candidate.nativeDigest) {
        throw 'New native inputs superseded this release request.'
    }
    Start-Sleep -Seconds 30
}
throw 'Native qualification is still pending. Dispatch Project release again with the same version PR once it completes.'
