<#
.SYNOPSIS
Prepares immutable qualified ZIP promotion, explicitly publishes its release, or prepares winget validation.
.PARAMETER Root
Trusted main project checkout. No project script is executed.
.PARAMETER RunId
Original successful qualify.yml run for the selected branch.
.PARAMETER SourceBranch
Source of the qualified ZIPs. Defaults to main.
.PARAMETER EngineRef
Exact reviewed engine pin.
.PARAMETER Operation
Prepare is read-only remotely. Release publishes ZIPs. Winget retries an existing release.
Release + WinGet publishes the ZIPs before the native installer and submission jobs.
.OUTPUTS
Qualified ZIPs, publication.json and optional winget manifests beneath .build/publication.
.NOTES
Trusted main manual dispatch only. Never compiles, rebuilds, restamps or overwrites conflicting releases.
.EXAMPLE
./Tools/Invoke-Publication.ps1 -Root . -RunId 123 -EngineRef 0123456789012345678901234567890123456789 -Operation Prepare
#>
[CmdletBinding()]
param([string]$Root='.',[Parameter(Mandatory)][string]$RunId,[Parameter(Mandatory)][string]$EngineRef,
    [ValidateSet('Prepare','Release','Winget','Release + WinGet')][string]$Operation='Prepare',[string]$SourceBranch='main')
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
Import-Module (Join-Path $PSScriptRoot 'Modules/Ci.Publication.psm1')
Import-Module (Join-Path $PSScriptRoot 'Modules/Ci.GitHub.psm1')
if($env:GITHUB_EVENT_NAME -cne 'workflow_dispatch' -or $env:GITHUB_REF -cne 'refs/heads/main'){throw 'Publication requires an explicit trusted-main action.'}
$directory=Join-Path ([IO.Path]::GetFullPath($Root)) ('.build/publication/'+$env:GITHUB_RUN_ID)
$plan=Get-CiPublicationPlan -Root $Root -RunId $RunId -EngineRef $EngineRef -Directory $directory -SourceBranch $SourceBranch
Test-CiProjectPublicationPreflight -Root ([IO.Path]::GetFullPath($Root)) -Plan $plan
if($Operation -in @('Winget','Release + WinGet')){
    $metadata=Invoke-CiApi "repos/$($plan.project.repository)"
    if($metadata.private -or -not $plan.project.winget){throw 'winget requires a public application repository.'}
    if($Operation -eq 'Winget'){ $null=Publish-CiGitHubRelease $plan -RequireExisting -Anonymous }
}
if($plan.project.winget -and $plan.project.winget.Contains('license') -and $plan.project.winget.license){
    $manifestDirectory=Join-Path $directory 'winget'
    if($Operation -eq 'Winget'){
        $null=New-CiPublishedWingetManifest $plan $manifestDirectory
    }else{
        $null=New-CiWingetManifest $plan $manifestDirectory
    }
}elseif($Operation -in @('Winget','Release + WinGet')){throw 'Explicit product licensing is still required before winget.'}
$plan|ConvertTo-Json -Depth 25|Set-Content -LiteralPath (Join-Path $directory 'publication.json') -Encoding utf8
if($env:GITHUB_OUTPUT){Add-Content -LiteralPath $env:GITHUB_OUTPUT -Value @(('directory='+$directory),('version='+$plan.batch.version))}
Write-Host "Prepared exact ZIP promotion for $($plan.project.repository) $($plan.batch.version), operation $Operation."

