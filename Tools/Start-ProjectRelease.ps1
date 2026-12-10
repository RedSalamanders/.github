<#
.SYNOPSIS
Selects an application release branch, version and publication destination.
.PARAMETER Root
Product checkout used for repository identity. Defaults to the current directory.
.PARAMETER Preview
Prints the live branch version and suggestions as JSON. Makes no remote writes.
.PARAMETER Branch
Selects a branch in Preview or the initial branch in the picker.
.PARAMETER VersionBase
Overrides the suggested major.minor in Preview. In the picker use the Version field.
.OUTPUTS
Version PR and action run URLs, or a read-only JSON preview.
.NOTES
The picker requires Windows, PowerShell 7.4 and an authenticated GitHub CLI.
It creates or reuses the version PR using your GitHub identity and starts the trusted main action.
The action merges through normal branch rules after the required checks pass.
.EXAMPLE
pwsh -NoProfile -STA -File ./.ci-engine/Tools/Start-ProjectRelease.ps1
#>
[CmdletBinding()]
param([string]$Root = '.', [switch]$Preview, [string]$Branch = 'main', [string]$VersionBase)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'Modules/Ci.Policy.psm1')
Import-Module (Join-Path $PSScriptRoot 'Modules/Ci.GitHub.psm1')
Import-Module (Join-Path $PSScriptRoot 'Modules/Ci.Release.psm1')

$project = Read-CiProject $Root
if ($project.kind -cne 'application') { throw 'Select an application checkout.' }
$repo = $project.repository
Enable-CiGitHubCliAuthentication
$branches = @(Get-CiReleaseBranches $repo)
if ($Branch -cnotin $branches) { throw 'Select main or an available protected maintenance branch.' }
if ($Preview) {
    $head = Get-CiReleaseBranchHead $repo $Branch
    $plan = Get-CiReleaseVersionPlan -Repository $repo -Commit $head -VersionBase $VersionBase
    $plan.Remove('files')
    $plan.branch = $Branch
    $plan.availableBranches = $branches
    $plan | ConvertTo-Json -Depth 5
    return
}

if (-not $IsWindows) { throw 'The release picker requires Windows. Preview is available from PowerShell on other hosts.' }
$controller = Resolve-CiCommit (Join-Path $PSScriptRoot '..') HEAD
$main = Get-CiReleaseBranchHead $repo 'main'
$mainPlan = Get-CiReleaseVersionPlan $repo $main
$workflow = Invoke-CiApi "repos/$repo/actions/workflows/project-release.yml" -AllowNotFound
if (-not $workflow -or $workflow.state -cne 'active' -or $mainPlan.engineRef -cne $controller) {
    throw 'Update the local release picker to the shared release engine deployed on main.'
}

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
$form = [Windows.Forms.Form]::new()
try {
    $form.Text = "Release $($repo.Split('/')[1])"
    $form.ClientSize = [Drawing.Size]::new(495, 202)
    $form.AutoScaleMode = 'Dpi'
    $form.FormBorderStyle = 'FixedDialog'
    $form.StartPosition = 'CenterScreen'
    $form.MaximizeBox = $false
    $form.MinimizeBox = $false

    $branchLabel = [Windows.Forms.Label]::new()
    $branchLabel.Text = 'Branch'
    $branchLabel.SetBounds(18, 19, 90, 24)
    $branchBox = [Windows.Forms.ComboBox]::new()
    $branchBox.DropDownStyle = 'DropDownList'
    $branchBox.SetBounds(111, 16, 363, 27)
    $branchBox.Items.AddRange($branches)
    $branchBox.AccessibleName = 'Branch'

    $versionLabel = [Windows.Forms.Label]::new()
    $versionLabel.Text = 'Version'
    $versionLabel.SetBounds(18, 58, 90, 24)
    $versionBox = [Windows.Forms.TextBox]::new()
    $versionBox.AccessibleName = 'Major and minor version'
    $versionBox.SetBounds(111, 55, 253, 27)
    $majorButton = [Windows.Forms.Button]::new()
    $majorButton.Text = 'Next major'
    $majorButton.SetBounds(372, 52, 102, 30)
    $status = [Windows.Forms.Label]::new()
    $status.SetBounds(111, 93, 363, 53)

    $release = [Windows.Forms.Button]::new()
    $release.Text = 'Release'
    $release.SetBounds(205, 155, 103, 32)
    $winget = [Windows.Forms.Button]::new()
    $winget.Text = 'Release + WinGet'
    $winget.SetBounds(316, 155, 158, 32)
    $cancel = [Windows.Forms.Button]::new()
    $cancel.Text = 'Cancel'
    $cancel.DialogResult = 'Cancel'
    $cancel.SetBounds(18, 155, 78, 32)
    $form.CancelButton = $cancel
    $form.Controls.AddRange(@($branchLabel, $branchBox, $versionLabel, $versionBox, $majorButton, $status, $release, $winget, $cancel))

    $selection = @{ plan = $null; request = $null }
    $branchBox.add_SelectedIndexChanged({
        try {
            $head = Get-CiReleaseBranchHead $repo ([string]$branchBox.SelectedItem)
            $plan = Get-CiReleaseVersionPlan $repo $head
            if ($plan.engineRef -cne $controller -or $plan.legacyManifest) {
                throw 'This branch needs the current engine pin and version resource migration.'
            }
            Assert-CiReleaseQualificationCaller $repo $head $controller
            $selection.plan = $plan
            $versionBox.Text = $plan.versionBase
            $status.Text = "Current $($plan.current). Qualification assigns the build number."
            $majorButton.Enabled = [bool]$plan.suggestedMajor
            $release.Enabled = $winget.Enabled = $true
        } catch {
            $selection.plan = $null
            $versionBox.Clear()
            $majorButton.Enabled = $release.Enabled = $winget.Enabled = $false
            $status.Text = $_.Exception.Message
        }
    })
    $majorButton.add_Click({ $versionBox.Text = $selection.plan.suggestedMajor })
    $requestRelease = {
        param($sender, $eventArgs)
        try {
            $selection.request = Get-CiReleaseVersionPlan -Repository $repo -Commit $selection.plan.commit -VersionBase $versionBox.Text
            $form.DialogResult = if ($sender -eq $winget) { 'Yes' } else { 'OK' }
        } catch { $status.Text = $_.Exception.Message }
    }
    $release.add_Click($requestRelease)
    $winget.add_Click($requestRelease)
    $branchBox.SelectedItem = $Branch
    $result = $form.ShowDialog()
    if ($result -notin @('OK', 'Yes')) { return }
    $Branch = [string]$branchBox.SelectedItem
    $plan = $selection.request
    $operation = if ($result -eq 'Yes') { 'Release + WinGet' } else { 'Release' }
} finally { $form.Dispose() }

$pr = New-CiVersionPullRequest -Plan $plan -Branch $Branch
Write-Host "Version pull request $($pr.html_url)"
$dispatch = Invoke-CiApi "repos/$repo/actions/workflows/project-release.yml/dispatches" -Method POST -Body @{
    ref = 'main'; inputs = @{ source_branch = $Branch; version = $plan.versionBase; version_pr = [string]$pr.number; operation = $operation }
}
if ([string]$dispatch.workflow_run_id -cnotmatch '^[1-9][0-9]*$') { throw 'GitHub did not return the release action run.' }
Write-Host "Project release action $($dispatch.html_url)"
