<#
.SYNOPSIS
Records the actual final outcome of the admitted native pipeline.
.PARAMETER Descriptor
Retained exact admission descriptor.
.PARAMETER Outcome
Proposed outcome after the native jobs settle. Success requires verified retained regression and production evidence.
.PARAMETER Root
Exact source checkout, used to propagate the outcome to a prose-only main head.
.PARAMETER EvidenceDirectory
Retained regression and production receipts and ZIPs. Defaults to .build/ci/qualified under Root.
.PARAMETER RunAttempt
Independently known GitHub run attempt. Required for version 1 package smoke evidence.
.OUTPUTS
Persistent CI-state revision and main-qualification status.
.NOTES
Requires PowerShell 7.4 and GH_TOKEN with contents/status write. Refuses another run's state.
If success evidence fails verification, records a failed outcome and reports the verification error.
.EXAMPLE
./Tools/Complete-Batch.ps1 -Descriptor .build/ci/batch.json -Outcome failed
#>
[CmdletBinding()]
param([Parameter(Mandatory)][string]$Descriptor,
    [Parameter(Mandatory)][ValidateSet('succeeded','failed','cancelled')][string]$Outcome,
    [string]$Root = '.', [string]$EvidenceDirectory = '', [int]$RunAttempt)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'Modules/Ci.GitHub.psm1') -ErrorAction Stop
$batch = Get-Content -LiteralPath $Descriptor -Raw | ConvertFrom-Json -AsHashtable
if ($env:GITHUB_REPOSITORY -cne $batch.repository -or $env:GITHUB_RUN_ID -cne $batch.runId) { throw 'Completion identity does not match the current GitHub run.' }
if ($Outcome -eq 'succeeded') {
    try {
        Import-Module (Join-Path $PSScriptRoot 'Modules/Ci.Policy.psm1') -ErrorAction Stop
        Import-Module (Join-Path $PSScriptRoot 'Modules/Ci.Artifacts.psm1') -ErrorAction Stop
        if (-not $EvidenceDirectory) { $EvidenceDirectory = Join-Path $Root '.build/ci/qualified' }
        $expectedCommit = Resolve-CiCommit -Root $Root -Ref HEAD
        $null = Test-CiQualification -Directory $EvidenceDirectory -Descriptor $batch -Phase Complete -RunAttempt $RunAttempt -ExpectedCommit $expectedCommit
    } catch {
        Complete-CiBatch -Descriptor $batch -Outcome failed -Root $Root
        throw
    }
}
Complete-CiBatch -Descriptor $batch -Outcome $Outcome -Root $Root
