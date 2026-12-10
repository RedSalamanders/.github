<#
.SYNOPSIS
Updates a project's shared-engine pin and regenerates its common thin callers together.
.DESCRIPTION
Keep project-owned adapter, manifest and .clang-tidy migrations in the same receiving change when the new pin
requires them. The generator updates managed dependabot.yml for projects that adopted the shared template.
.PARAMETER Root
One RedSalamanders project checkout.
.PARAMETER EngineRef
Exact clean engine commit currently checked out beside this command.
.OUTPUTS
Updated .ci/project.json, canonical CI callers, .clang-format and .editorconfig,
common blocks in .gitattributes and .gitignore, and the adopted native build policy block in AGENTS.md.
Moves application version identity to its committed version resource after verifying that the old value matches.
Removes an SDK's unchanged legacy publication caller.
Replaces the original **/*.md exclusion with owned prose patterns and adds each agent harness path the exclusions
lack (Get-CiHarnessExclusions); explicit runtime includes still take precedence.
Rewrites each adopted engine shim (a project file that carries the shim marker) to its Templates/Project text at the
new pin; never adds a shim or replaces a file without the marker (Specs/ProjectCommands.md).
No commit, push or native build.
.NOTES
Requires PowerShell 7.4 and Git. Explicit maintenance command; review the diff and run compiler-free
adapter checks before submitting the pin update. Dependabot ignores this multi-file engine dependency.
.EXAMPLE
./Tools/Update-ProjectPin.ps1 -Root ../RedMonitor -EngineRef 0123456789012345678901234567890123456789
#>
[CmdletBinding()]
param([Parameter(Mandatory)][string]$Root,[Parameter(Mandatory)][ValidatePattern('^[a-f0-9]{40}$')][string]$EngineRef)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$engine=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
Import-Module (Join-Path $PSScriptRoot 'Modules/Ci.Policy.psm1')
Import-Module (Join-Path $PSScriptRoot 'Modules/Ci.VersionResource.psm1')
$project=Read-CiProject $Root
if((Resolve-CiCommit $engine HEAD) -cne $EngineRef -or (Invoke-CiGit $engine @('status','--porcelain','--untracked-files=all')).stdout.Trim()){
    throw 'Use the exact clean reviewed engine commit; a mutable development checkout cannot publish a pin.'
}
$old=$project.engine.ref
$project.engine.ref=$EngineRef
if ($project.kind -ceq 'application' -and $project.Contains('versionBase')) {
    $resource = Get-CiVersionResource $project.repository
    $committedVersion = Invoke-CiGit $Root @('show', "HEAD:$($resource.path)") -AllowFailure
    if ($committedVersion.exitCode -eq 0) {
        $version = Read-CiVersionResource $resource $committedVersion.stdout
        if ([string]$version.versionBase -cne $project.versionBase) { throw 'The committed version header and the old manifest version differ.' }
        $project.Remove('versionBase')
    }
}
$exclusions=[Collections.Generic.List[string]]::new()
foreach($pattern in $project.exclude){
    $replacement=if($pattern -ceq '**/*.md'){@('README.md','AGENTS.md','CLAUDE.md','CHANGELOG.md','Specs/**/*.md','Tests/README.md','.github/skills/**/*.md')}else{@($pattern)}
    foreach($value in $replacement){if($value -cnotin $exclusions){$exclusions.Add($value)}}
}
# Agent harness instructions, skills and settings are prose in every project: the pin adds each path a manifest
# lacks, so adding or editing one never changes native inputs. Explicit runtime includes still take precedence.
foreach($value in (Get-CiHarnessExclusions)){if($value -cnotin $exclusions){$exclusions.Add($value)}}
$project.exclude=$exclusions.ToArray()
$rootPath=[IO.Path]::GetFullPath($Root)
$legacyPublication=Assert-CiContainedPath $rootPath (Join-Path $rootPath '.github/workflows/publish.yml')
if($project.kind -ceq 'sdk' -and (Test-Path -LiteralPath $legacyPublication)){
    # Only the old generated caller is an owned migration input. Preserve custom work for review.
    $lf=[string][char]10;$crlf=[string][char]13+$lf
    $expected=[IO.File]::ReadAllText((Join-Path $engine 'Templates/publish.yml')).Replace('@ENGINE@',$old).Replace('@OPERATIONS@','Prepare, Release').Replace($crlf,$lf).TrimEnd()
    if([IO.File]::ReadAllText($legacyPublication).Replace($crlf,$lf).TrimEnd() -cne $expected){
        throw 'SDK publication caller has custom changes; review it before removing the workflow.'
    }
}
$managedUpdates = @(foreach ($template in Get-CiManagedProjectFileTemplates $project) {
    $update = Get-CiManagedProjectFileUpdate -Root $rootPath -Template $template
    if ($update.Changed) { $update }
})
foreach($template in Get-CiProjectWorkflowTemplates -Project $project){
    $content=[IO.File]::ReadAllText($template.FullName).Replace('@ENGINE@',$EngineRef).Replace('@OPERATIONS@','Prepare, Release, Winget')
    $path=Assert-CiContainedPath $rootPath (Join-Path $rootPath ('.github/workflows/'+$template.Name))
    [IO.File]::WriteAllText($path,$content,[Text.UTF8Encoding]::new($false))
}
if($project.kind -ceq 'sdk' -and (Test-Path -LiteralPath $legacyPublication)){
    Remove-Item -LiteralPath $legacyPublication
}
# Engine shims the project has adopted take their template's text at the new pin (Specs/ProjectCommands.md). A file
# without the shim marker, such as a command the project still implements itself, is never replaced or added.
foreach($template in @(Get-CiProjectShimTemplates)){
    $path=Assert-CiContainedPath $rootPath (Join-Path $rootPath $template.Path)
    if((Test-Path -LiteralPath $path -PathType Leaf) -and [IO.File]::ReadAllText($path).Contains((Get-CiProjectShimMarker))){
        [IO.File]::WriteAllText($path,[IO.File]::ReadAllText($template.FullName),[Text.UTF8Encoding]::new($false))
    }
}
foreach ($update in $managedUpdates) {
    [IO.File]::WriteAllText($update.Path,$update.Text,$update.Encoding)
}
# Historical sealed and metadata-only definitions retain their reviewed bytes.
foreach($name in @('asan.yml','nightly-ci.yml')){
    $path=Join-Path $rootPath ('.github/workflows/'+$name)
    if(Test-Path -LiteralPath $path){
        $content=[IO.File]::ReadAllText($path)
        if($content.Contains('RedSalamanders/.github/.github/workflows/qualification.yml@')){
            [IO.File]::WriteAllText($path,$content.Replace($old,$EngineRef),[Text.UTF8Encoding]::new($false))
        }
    }
}
$manifest=Assert-CiContainedPath $rootPath (Join-Path $rootPath '.ci/project.json')
[IO.File]::WriteAllText($manifest,($project|ConvertTo-Json -Depth 15),[Text.UTF8Encoding]::new($false))
Write-Host "Updated $($project.repository) from $old to $EngineRef. Review, validate and submit this change."

