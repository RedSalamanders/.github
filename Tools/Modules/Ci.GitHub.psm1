Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'Ci.Policy.psm1') -ErrorAction Stop
$script:useGitHubCli = $false

function Enable-CiGitHubCliAuthentication {
    if ($env:GITHUB_ACTIONS -ceq 'true') { throw 'Hosted GitHub operations require their explicitly scoped token.' }
    $script:useGitHubCli = $true
}

function Invoke-CiApi {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Route, [ValidateSet('GET','POST','PUT','PATCH','DELETE')][string]$Method = 'GET',
        [AllowNull()][object]$Body, [switch]$AllowNotFound)
    if ($Route -notmatch '^repos/RedSalamanders/(\.github|RedSalamander|DxUi|RedXe|RedPrism|RedTilde|RedMonitor)(?:/[A-Za-z0-9_./?=&%+-]+)?$') { throw 'API route is outside the reviewed organization/repositories.' }
    if ($script:useGitHubCli) {
        $arguments = @('api', '--hostname', 'github.com', '--method', $Method, '-H', 'X-GitHub-Api-Version: 2026-03-10', $Route)
        $PSNativeCommandUseErrorActionPreference = $false
        $reply = if ($PSBoundParameters.ContainsKey('Body')) {
            $Body | ConvertTo-Json -Depth 30 -Compress | & gh @arguments --input - 2>&1
        } else { & gh @arguments 2>&1 }
        if ($LASTEXITCODE -ne 0) {
            $status = [regex]::Match(($reply -join "`n"), '\(HTTP ([0-9]{3})\)').Groups[1].Value
            if ($AllowNotFound -and $status -ceq '404') { return $null }
            if ($status) { throw "GitHub $Method $Route refused with HTTP $status." }
            throw 'GitHub CLI authentication or connectivity failed. Check gh auth status.'
        }
        if ($reply) { return ($reply -join "`n") | ConvertFrom-Json }
        return
    }
    if (-not $env:GH_TOKEN) { throw 'GH_TOKEN is required for this GitHub operation.' }
    $arguments = @{ Uri = ('https://api.github.com/' + $Route); Method = $Method; TimeoutSec = 60;
        Headers = @{ Authorization = ('Bearer ' + $env:GH_TOKEN); Accept = 'application/vnd.github+json'; 'X-GitHub-Api-Version' = '2026-03-10' } }
    if ($PSBoundParameters.ContainsKey('Body')) {
        $arguments.ContentType = 'application/json'
        $arguments.Body = $Body | ConvertTo-Json -Depth 30 -Compress
    }
    for ($attempt = 0; $attempt -lt 3; $attempt++) {
        try { return Invoke-RestMethod @arguments }
        catch [Microsoft.PowerShell.Commands.HttpResponseException] {
            $status = [int]$_.Exception.Response.StatusCode
            if ($AllowNotFound -and $status -eq 404) { return $null }
            if ($status -in @(429,502,503,504) -and $attempt -lt 2) { Start-Sleep -Seconds ($attempt + 1); continue }
            throw "GitHub $Method $Route refused with HTTP $status. Original state is retained."
        }
    }
}

function Get-CiMainHead {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Repository)
    $ref = Invoke-CiApi "repos/$Repository/git/ref/heads/main"
    if ($ref.object.sha -notmatch '^[a-f0-9]{40}$') { throw 'Invalid current main identity.' }
    return [string]$ref.object.sha
}

function Assert-CiReleaseBranchName {
    param([Parameter(Mandatory)][string]$Branch)
    if ($Branch -cne 'main' -and $Branch -cnotmatch '^maintenance/[a-zA-Z0-9][a-zA-Z0-9._-]{0,62}$') {
        throw 'Choose main or a named maintenance/<line> branch.'
    }
}

function Get-CiReleaseBranchHead {
    param([Parameter(Mandatory)][string]$Repository, [Parameter(Mandatory)][string]$Branch)
    Assert-CiReleaseBranchName $Branch
    if ($Branch -ceq 'main') { return Get-CiMainHead $Repository }

    $metadata = Invoke-CiApi "repos/$Repository/branches/$([uri]::EscapeDataString($Branch))"
    if ($metadata.name -cne $Branch -or -not $metadata.protected -or $metadata.commit.sha -cnotmatch '^[a-f0-9]{40}$') {
        throw "Maintenance branch $Branch must be protected and resolve to an exact commit."
    }
    return [string]$metadata.commit.sha
}

function Get-CiReleaseInputDescriptor {
    param([Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][ValidatePattern('^[a-f0-9]{40}$')][string]$Commit)
    if ((Invoke-CiGit $Root @('cat-file','-e',($Commit + '^{commit}')) -AllowFailure).exitCode -ne 0) {
        $null = Invoke-CiGit $Root @('-c','credential.helper=','-c','credential.helper=!gh auth git-credential','fetch','--no-tags','origin',$Commit)
    }
    return New-CiInputDescriptor -Root $Root -Ref $Commit
}

function Get-CiStateRef {
    param([string]$Branch)
    Assert-CiReleaseBranchName $Branch
    if ($Branch -ceq 'main') { return 'ci-state' }
    return "ci-state-$Branch"
}

function Read-CiState {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Repository, [string]$SourceBranch = 'main')
    $stateRef = Get-CiStateRef $SourceBranch
    $ref = Invoke-CiApi "repos/$Repository/git/ref/heads/$stateRef" -AllowNotFound
    if ($null -eq $ref) { return @{ head = ''; state = $null } }
    $head = [string]$ref.object.sha
    if ($head -notmatch '^[a-f0-9]{40}$') { throw 'Invalid CI-state ref identity.' }
    $file = Invoke-CiApi "repos/$Repository/contents/state.json?ref=$head"
    if ($file.encoding -cne 'base64') { throw 'CI state is not an ordinary JSON blob.' }
    $json = [Text.UTF8Encoding]::new($false, $true).GetString([Convert]::FromBase64String($file.content))
    $state = $json | ConvertFrom-Json -AsHashtable
    if ($state.schemaVersion -ne 1 -or $state.repository -cne $Repository -or
        ($state['sourceBranch'] ?? 'main') -cne $SourceBranch -or
        $state.nativeDigest -notmatch '^[a-f0-9]{64}$' -or $state.commit -notmatch '^[a-f0-9]{40}$' -or
        $state.runId -notmatch '^\d+$' -or $state.outcome -notin @('running','succeeded','failed','cancelled')) { throw 'Invalid persistent CI state; qualification cannot be inferred.' }
    return @{ head = $head; state = $state }
}

function Write-CiState {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Repository, [Parameter(Mandatory)][System.Collections.IDictionary]$State,
        [AllowEmptyString()][Parameter(Mandatory)][string]$ExpectedHead)
    $sourceBranch = $State['sourceBranch'] ?? 'main'
    $stateRef = Get-CiStateRef $sourceBranch
    $current = Read-CiState $Repository -SourceBranch $sourceBranch
    if ($current.head -cne $ExpectedHead) { throw 'CI-state lease changed before publication; refuse a concurrent overwrite.' }
    $blob = Invoke-CiApi "repos/$Repository/git/blobs" -Method POST -Body @{ content = ($State | ConvertTo-Json -Depth 20 -Compress); encoding = 'utf-8' }
    $tree = Invoke-CiApi "repos/$Repository/git/trees" -Method POST -Body @{ tree = @(@{ path = 'state.json'; mode = '100644'; type = 'blob'; sha = $blob.sha }) }
    $parent = if ($ExpectedHead) { $ExpectedHead } else { $State.commit }
    $commit = Invoke-CiApi "repos/$Repository/git/commits" -Method POST -Body @{
        message = "CI admission $($State.runId): $($State.outcome)"; tree = $tree.sha; parents = @($parent) }
    if ($ExpectedHead) {
        # Both contenders have the captured parent. Only one sibling can fast-forward the ref.
        $null = Invoke-CiApi "repos/$Repository/git/refs/heads/$stateRef" -Method PATCH -Body @{ sha = $commit.sha; force = $false }
    } else {
        # A concurrent initial creation receives 422; it must not consume the candidate.
        $null = Invoke-CiApi "repos/$Repository/git/refs" -Method POST -Body @{ ref = "refs/heads/$stateRef"; sha = $commit.sha }
    }
    return [string]$commit.sha
}

function Resolve-CiStateOutcome {
    [CmdletBinding()]
    param([Parameter(Mandatory)][System.Collections.IDictionary]$State)
    $result = [ordered]@{}
    foreach ($key in $State.Keys) { $result[$key] = $State[$key] }
    if ($State.outcome -eq 'running') {
        $run = Invoke-CiApi "repos/$($State.repository)/actions/runs/$($State.runId)"
        if ($run.status -eq 'completed') {
            # Workflow success alone cannot replace the missing qualification receipt.
            $result.outcome = if ($run.conclusion -eq 'cancelled') { 'cancelled' } else { 'failed' }
            $result.recoveryReason = 'The admitted workflow ended without a recorded successful qualification.'
        }
    }
    return $result
}

function Resolve-CiPersistedState {
    param([Parameter(Mandatory)][string]$Repository, [string]$SourceBranch = 'main')
    $record = Read-CiState $Repository -SourceBranch $SourceBranch
    if (-not $record.state) {
        return @{ Kind = 'Idle'; head = $record.head; state = $null }
    }
    if ($record.state.outcome -ne 'running') {
        return @{ Kind = 'Terminal'; head = $record.head; state = $record.state }
    }
    $state = Resolve-CiStateOutcome $record.state
    if ($state.outcome -eq 'running') {
        return @{ Kind = 'LiveRunActive'; head = $record.head; state = $state }
    }
    $recoveredHead = Write-CiState $Repository $state $record.head
    Write-Host "Recovered ended native run $($state.runId) as $($state.outcome) on $SourceBranch."
    return @{ Kind = 'DeadRunRecovered'; head = $recoveredHead; state = $state }
}

function Set-CiQualificationStatus {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Repository, [Parameter(Mandatory)][string]$Commit,
        [ValidateSet('pending','success','failure','error')][string]$Status,
        [Parameter(Mandatory)][string]$Description, [Parameter(Mandatory)][string]$RunId, [string]$SourceBranch = 'main')
    Assert-CiReleaseBranchName $SourceBranch
    $context = if ($SourceBranch -ceq 'main') { 'main-qualification' } else { "$SourceBranch-qualification" }
    if ($Commit -notmatch '^[a-f0-9]{40}$' -or $RunId -notmatch '^\d+$') { throw 'Invalid qualification status identity.' }
    $null = Invoke-CiApi "repos/$Repository/statuses/$Commit" -Method POST -Body @{
        state = $Status; context = $context; description = $Description.Substring(0, [Math]::Min(140, $Description.Length));
        target_url = "https://github.com/$Repository/actions/runs/$RunId" }
}

function Wait-CiMainQuiet {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Repository, [Parameter(Mandatory)][string]$Commit)
    $observedAt = [DateTimeOffset]::UtcNow
    while ($true) {
        $head = Get-CiMainHead $Repository
        if ($head -cne $Commit) { return $false }
        $decision = Get-CiQuietDecision $Commit $observedAt $head ([DateTimeOffset]::UtcNow)
        if ($decision.quiet) { return $true }
        Write-Host "Waiting for five quiet minutes: $($decision.remainingSeconds) seconds remain."
        Start-Sleep -Seconds ([Math]::Min(15, $decision.remainingSeconds))
    }
}

function Invoke-CiCoordinator {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][string]$RunId)
    $candidate = New-CiInputDescriptor $Root
    if ($env:GITHUB_REPOSITORY -cne $candidate.repository -or $env:GITHUB_REF -cne 'refs/heads/main') { throw 'Main coordination is restricted to this repository default branch.' }
    $record = Resolve-CiPersistedState $candidate.repository
    $state = $record.state
    if ($record.Kind -ne 'Idle' -and $state.nativeDigest -ceq $candidate.nativeDigest) {
        $status = switch ($state.outcome) { 'succeeded' { 'success' }; 'running' { 'pending' }; default { 'failure' } }
        Set-CiQualificationStatus $candidate.repository $candidate.commit $status "Native inputs unchanged; original outcome: $($state.outcome)." ([string]$state.runId)
        Write-Host "Retained native qualification from run $($state.runId): $($state.outcome). No native work dispatched."
        return
    }
    Set-CiQualificationStatus $candidate.repository $candidate.commit pending 'Meaningful inputs pending the five-minute quiet window.' $RunId
    if (-not (Wait-CiMainQuiet $candidate.repository $candidate.commit)) {
        Write-Host 'Coordinator superseded; pending meaningful inputs remain unconsumed.'
        return
    }
    $null = Invoke-CiApi "repos/$($candidate.repository)/actions/workflows/qualify.yml/dispatches" -Method POST -Body @{
        ref = 'main'; inputs = @{ commit = $candidate.commit; mode = 'automatic'; retry = 'false'; profile = 'Release'; coordinator_run = $RunId } }
    Write-Host "Submitted native admission for $($candidate.commit); admission will recheck current main."
}

function Invoke-CiAdmission {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][string]$Commit,
        [Parameter(Mandatory)][string]$EngineRef, [Parameter(Mandatory)][string]$RunId,
        [ValidateSet('automatic','manual')][string]$Mode = 'automatic', [switch]$Retry,
        [string]$CoordinatorRun = '')
    $candidate = New-CiInputDescriptor $Root
    if ($candidate.commit -cne $Commit -or $candidate.engine.ref -cne $EngineRef -or $env:GITHUB_REPOSITORY -cne $candidate.repository) { throw 'Admission source, repository or engine identity mismatch.' }
    $run = Invoke-CiApi "repos/$($candidate.repository)/actions/runs/$RunId"
    $sourceBranch = [string]$run.head_branch
    Assert-CiReleaseBranchName $sourceBranch
    if ($run.path -cne '.github/workflows/qualify.yml' -or $run.event -cne 'workflow_dispatch' -or
        $env:GITHUB_REF -cne "refs/heads/$sourceBranch" -or $run.head_sha -cne $Commit) {
        throw 'Admission requires the exact source of the qualification workflow.'
    }
    if ($sourceBranch -cne 'main') {
        $project = Read-CiProject $Root
        if ($Mode -cne 'manual' -or $project.kind -cne 'application') {
            throw 'Maintenance Release qualification requires explicit application dispatch.'
        }
        $candidate.sourceBranch = $sourceBranch
    }
    $head = Get-CiReleaseBranchHead $candidate.repository $sourceBranch
    $record = Resolve-CiPersistedState $candidate.repository -SourceBranch $sourceBranch
    $state = $record.state
    $decision = Get-CiAdmissionDecision $candidate $state $head $true -Retry:$Retry
    if ($decision.action -ne 'admit') {
        if ($decision.action -eq 'retain') {
            $status = switch ($decision.outcome) { 'succeeded' { 'success' }; 'running' { 'pending' }; default { 'failure' } }
            Set-CiQualificationStatus $candidate.repository $candidate.commit $status "Inputs already admitted; retained $($decision.outcome)." ([string]$state.runId) -SourceBranch $sourceBranch
        }
        Write-Host "No native admission: $($decision.action), $($decision.reason)."
        return @{ admitted = $false; decision = $decision }
    }
    if ($Mode -eq 'automatic') {
        # The coordinator already waited five minutes. Verify its server timestamp rather
        # than imposing a second five-minute delay or trusting an input timestamp.
        if ($CoordinatorRun -notmatch '^\d+$') { throw 'Automatic admission requires its exact push coordinator run.' }
        $coordinator = Invoke-CiApi "repos/$($candidate.repository)/actions/runs/$CoordinatorRun"
        if ($coordinator.event -cne 'push' -or $coordinator.head_branch -cne 'main' -or $coordinator.head_sha -cne $Commit -or
            $coordinator.path -cne '.github/workflows/ci.yml' -or
            ([DateTimeOffset]::UtcNow - [DateTimeOffset]$coordinator.created_at).TotalSeconds -lt 300) {
            throw 'The server-side coordinator identity or five-minute window is invalid.'
        }
        if ((Get-CiMainHead $candidate.repository) -cne $Commit) { throw 'Main moved at the admission boundary.' }
    }
    $candidate.runId = $RunId
    $candidate.outcome = 'running'
    $candidate.admittedAt = [DateTimeOffset]::UtcNow.ToString('o')
    $candidate.mode = $Mode
    $stateHead = Write-CiState $candidate.repository $candidate $record.head
    Set-CiQualificationStatus $candidate.repository $candidate.commit pending 'Admitted: both native test branches must pass before production.' $RunId -SourceBranch $sourceBranch
    return @{ admitted = $true; descriptor = $candidate; stateHead = $stateHead }
}

function Complete-CiBatch {
    [CmdletBinding()]
    param([Parameter(Mandatory)][System.Collections.IDictionary]$Descriptor,
        [Parameter(Mandatory)][string]$Root,
        [ValidateSet('succeeded','failed','cancelled')][string]$Outcome)
    $sourceBranch = $Descriptor['sourceBranch'] ?? 'main'
    $record = Read-CiState $Descriptor.repository -SourceBranch $sourceBranch
    if (-not $record.state -or $record.state.runId -cne $Descriptor.runId -or
        $record.state.commit -cne $Descriptor.commit -or $record.state.nativeDigest -cne $Descriptor.nativeDigest) {
        throw 'Batch completion cannot overwrite another admitted run or source.'
    }
    $state = $record.state
    $state.outcome = $Outcome
    $state.finishedAt = [DateTimeOffset]::UtcNow.ToString('o')
    $null = Write-CiState $Descriptor.repository $state $record.head
    $status = if ($Outcome -eq 'succeeded') { 'success' } else { 'failure' }
    Set-CiQualificationStatus $Descriptor.repository $Descriptor.commit $status "Native qualification $Outcome; run $($Descriptor.runId)." ([string]$Descriptor.runId) -SourceBranch $sourceBranch
    # Complete a prose-only head's pending status only after matching its native inputs.
    $head = Get-CiReleaseBranchHead $Descriptor.repository $sourceBranch
    if ($head -cne $Descriptor.commit) {
        $null = Invoke-CiGit $Root @('-c','credential.helper=','-c','credential.helper=!gh auth git-credential','fetch','--no-tags','origin',$head)
        $current = New-CiInputDescriptor $Root -Ref $head
        if ($current.nativeDigest -ceq $Descriptor.nativeDigest) {
            Set-CiQualificationStatus $Descriptor.repository $head $status "Unchanged native inputs; qualification $Outcome." ([string]$Descriptor.runId) -SourceBranch $sourceBranch
        }
    }
}

Export-ModuleMember -Function Enable-CiGitHubCliAuthentication, Invoke-CiApi, Get-CiMainHead, Assert-CiReleaseBranchName, Get-CiReleaseBranchHead, Get-CiReleaseInputDescriptor, Read-CiState, Write-CiState, Resolve-CiStateOutcome, Set-CiQualificationStatus, Wait-CiMainQuiet, Invoke-CiCoordinator, Invoke-CiAdmission, Complete-CiBatch
