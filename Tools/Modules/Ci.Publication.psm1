Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
Import-Module (Join-Path $PSScriptRoot 'Ci.Policy.psm1')
Import-Module (Join-Path $PSScriptRoot 'Ci.GitHub.psm1')
Import-Module (Join-Path $PSScriptRoot 'Ci.Artifacts.psm1')

function Assert-CiApplicationPublication {
    param([Parameter(Mandatory)][System.Collections.IDictionary]$Project)
    if($Project.kind -cne 'application' -or $Project.repository -ceq 'RedSalamanders/DxUi'){
        throw 'SDK ZIPs remain internal qualification artifacts; publication is disabled.'
    }
}

function Get-CiPublicationPlan {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Root,[Parameter(Mandatory)][string]$RunId,[Parameter(Mandatory)][string]$EngineRef,
        [Parameter(Mandatory)][string]$Directory,[string]$SourceBranch='main')
    Assert-CiReleaseBranchName $SourceBranch
    if($RunId -cnotmatch '^[1-9][0-9]*$' -or $EngineRef -cnotmatch '^[a-f0-9]{40}$'){throw 'Invalid qualification run or engine identity.'}
    $project=Read-CiProject $Root
    Assert-CiApplicationPublication $project
    if($project.engine.ref -cne $EngineRef){throw 'Publication engine and trusted main pin differ.'}
    $run=Invoke-CiApi "repos/$($project.repository)/actions/runs/$RunId"
    if($run.status -cne 'completed' -or $run.conclusion -cne 'success' -or $run.path -cne '.github/workflows/qualify.yml' -or
        $run.event -cne 'workflow_dispatch' -or $run.head_branch -cne $SourceBranch -or [int]$run.run_attempt -ne 1){
        throw "Select an original successful Release qualification run for $SourceBranch."
    }
    $Directory=Assert-CiContainedPath $Root $Directory
    if(Test-Path -LiteralPath $Directory){throw 'Publication requires a fresh artifact directory; never combine different downloads.'}
    [void][IO.Directory]::CreateDirectory($Directory)
    $null=Invoke-CiProcess gh @('run','download',$RunId,'--repo',$project.repository,'--dir',$Directory,
        '--pattern','admission','--pattern','regression-*','--pattern','production-*') $Root -TimeoutSeconds 600
    $descriptors=@(Get-ChildItem -LiteralPath $Directory -Recurse -Filter 'batch.json' -File)
    if($descriptors.Count -ne 1){throw 'Qualification admission artifact is missing, expired or ambiguous.'}
    $batch=Get-Content -LiteralPath $descriptors[0].FullName -Raw|ConvertFrom-Json -AsHashtable
    if($batch.repository -cne $project.repository -or $batch.runId -cne $RunId -or $batch.commit -cne $run.head_sha -or
        $batch.engine.ref -cne $EngineRef -or ($batch['sourceBranch'] ?? 'main') -cne $SourceBranch){
        throw 'Qualification run, source branch or engine provenance differs.'
    }
    $bound = Get-CiReleaseInputDescriptor -Root $Root -Commit $batch.commit
    if ($bound.nativeDigest -cne $batch.nativeDigest -or $bound.version -cne $batch.version -or
        $bound['productionSmokeVersion'] -ne $batch['productionSmokeVersion']) { throw 'Qualification inputs differ from the committed source.' }
    $project = Read-CiProject -Root $Root -Ref $batch.commit
    $null=Test-CiQualification -Directory $Directory -Descriptor $batch -Phase Complete -RunAttempt ([int]$run.run_attempt)
    $assets=[Collections.Generic.List[object]]::new()
    foreach($platform in @('x64','ARM64')){
        $file=@(Get-ChildItem -LiteralPath $Directory -Recurse -Filter "production-$platform.json" -File)[0]
        $receipt=Get-Content -LiteralPath $file.FullName -Raw|ConvertFrom-Json -AsHashtable
        foreach($archive in $receipt.archives){$assets.Add([ordered]@{platform=$platform;file=$archive.file;
            path=(Join-Path $file.DirectoryName $archive.file);relativePath=[IO.Path]::GetRelativePath($Directory,(Join-Path $file.DirectoryName $archive.file)).Replace('\','/');
            sha256=$archive.sha256;size=$archive.size})}
    }
    $names=@($assets|ForEach-Object file)
    if(@($names|Sort-Object -Unique).Count -ne $names.Count){throw 'Release asset names collide between architectures.'}
    $plan=[ordered]@{schemaVersion=1;project=$project;batch=$batch;assets=$assets.ToArray();tag=('v'+$batch.version);directory=$Directory}
    Assert-CiPublicationCurrent -Root $Root -Plan $plan
    return $plan
}

function Assert-CiReleaseAsset {
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Asset,[Parameter(Mandatory)]$Expected,[Parameter(Mandatory)][string]$Repository,
        [Parameter(Mandatory)][string]$Tag,[Parameter(Mandatory)][string]$Directory,[switch]$Anonymous)
    if($Asset.name -cne $Expected.file -or [long]$Asset.size -ne [long]$Expected.size){throw 'Published ZIP metadata differs from qualified bytes.'}
    $checkRoot=Join-Path $Directory ('asset-check-'+[guid]::NewGuid().ToString('N'))
    [void][IO.Directory]::CreateDirectory($checkRoot)
    $target=Join-Path $checkRoot $Expected.file
    if($Anonymous){
        $url="https://github.com/$Repository/releases/download/$Tag/$($Expected.file)"
        if($Asset.browser_download_url -cne $url){throw 'Unexpected public ZIP URL.'}
        Invoke-WebRequest -Uri $url -OutFile $target -TimeoutSec 300
    }else{
        $null=Invoke-CiProcess gh @('release','download',$Tag,'--repo',$Repository,'--pattern',$Expected.file,'--dir',$checkRoot) $Directory -TimeoutSeconds 300
    }
    if((Get-FileHash -LiteralPath $target).Hash.ToLowerInvariant() -cne $Expected.sha256){throw 'Published ZIP bytes differ from qualification.'}
}

function Resolve-CiReleaseTagState {
    param([Parameter(Mandatory)][string]$Repository, [Parameter(Mandatory)][string]$Tag,
        [Parameter(Mandatory)][ValidatePattern('^[a-f0-9]{40}$')][string]$ExpectedCommit)
    $ref = Invoke-CiApi "repos/$Repository/git/ref/tags/$([uri]::EscapeDataString($Tag))" -AllowNotFound
    if ($null -eq $ref) {
        return [pscustomobject]@{ Kind = 'Missing' }
    }
    if ($ref.ref -cne "refs/tags/$Tag") { throw 'GitHub returned a different release tag ref.' }

    $target = $ref.object
    $visited = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    while ($target.type -ceq 'tag') {
        $tagObjectId = [string]$target.sha
        if ($tagObjectId -cnotmatch '^[a-f0-9]{40}$' -or -not $visited.Add($tagObjectId)) {
            throw 'Invalid annotated release tag chain.'
        }
        $tagObject = Invoke-CiApi "repos/$Repository/git/tags/$tagObjectId"
        if ($tagObject.sha -cne $tagObjectId) { throw 'GitHub returned a different annotated tag object.' }
        $target = $tagObject.object
    }
    if ($target.type -ceq 'commit' -and $target.sha -ceq $ExpectedCommit) {
        return [pscustomobject]@{ Kind = 'MatchesTargetCommit' }
    }
    return [pscustomobject]@{ Kind = 'ConflictWrongCommit' }
}

function Find-CiReleaseByTag {
    param([Parameter(Mandatory)][string]$Repository, [Parameter(Mandatory)][string]$Tag, [switch]$PublicOnly)
    $release = Invoke-CiApi "repos/$Repository/releases/tags/$([uri]::EscapeDataString($Tag))" -AllowNotFound
    if ($null -ne $release -or $PublicOnly) { return $release }

    # The by-tag endpoint serves published releases. The publisher can also see drafts in the release list.
    $pageNumber = 1
    do {
        $response = Invoke-CiApi "repos/$Repository/releases?per_page=100&page=$pageNumber"
        $page = @($response)
        foreach ($candidate in $page) {
            if ($null -ne $candidate -and $candidate.tag_name -ceq $Tag) {
                if ($null -ne $release) { throw 'Multiple GitHub releases have this version tag.' }
                $release = $candidate
            }
        }
        $pageNumber++
    } while ($page.Count -eq 100)
    return $release
}

function Resolve-CiGitHubReleaseState {
    param([Parameter(Mandatory)][string]$Repository, [Parameter(Mandatory)][string]$Tag,
        [Parameter(Mandatory)][string]$Commit, [Parameter(Mandatory)][string]$Marker, [switch]$PublicOnly)
    $release = Find-CiReleaseByTag $Repository $Tag -PublicOnly:$PublicOnly
    $tagState = Resolve-CiReleaseTagState $Repository $Tag $Commit
    if ($tagState.Kind -ceq 'ConflictWrongCommit') {
        return [pscustomobject]@{ Kind = 'TagConflict'; Release = $release; Reason = 'Existing version tag targets different source.' }
    }
    if ($null -eq $release) {
        return [pscustomobject]@{ Kind = 'Missing'; Release = $null }
    }
    if (-not ([string]$release.body).Contains($Marker)) {
        throw 'Existing release has different or absent source/engine provenance; no overwrite is allowed.'
    }
    if ($release.draft) {
        return [pscustomobject]@{ Kind = 'DraftResumable'; Release = $release }
    }
    if ($tagState.Kind -cne 'MatchesTargetCommit') {
        return [pscustomobject]@{ Kind = 'TagConflict'; Release = $release; Reason = 'Published release is missing its qualified version tag.' }
    }
    return [pscustomobject]@{ Kind = 'PublishedVerified'; Release = $release }
}

function Publish-CiGitHubRelease {
    [CmdletBinding()]
    param([Parameter(Mandatory)][System.Collections.IDictionary]$Plan,[switch]$RequireExisting,[switch]$Anonymous,[string]$EligibilityRoot='')
    Assert-CiApplicationPublication $Plan.project
    if($EligibilityRoot){Assert-CiPublicationCurrent -Root $EligibilityRoot -Plan $Plan}
    $repo = $Plan.project.repository
    $tag = $Plan.tag
    $commit = $Plan.batch.commit
    $marker = "Source: $commit`nEngine: $($Plan.batch.engine.ref)`nNative inputs: $($Plan.batch.nativeDigest)"
    $state = Resolve-CiGitHubReleaseState $repo $tag $commit $marker -PublicOnly:$RequireExisting
    $release = $state.Release
    switch -CaseSensitive ($state.Kind) {
        'TagConflict' { throw $state.Reason }
        'Missing' {
            if ($RequireExisting) { throw 'Publish the qualified GitHub ZIP release before requesting winget.' }
            $body = $marker + "`n`nQualified run: https://github.com/$repo/actions/runs/$($Plan.batch.runId)`n`n" +
                (($Plan.assets | ForEach-Object { "$($_.file): SHA256 $($_.sha256)" }) -join "`n")
            $release = Invoke-CiApi "repos/$repo/releases" -Method POST -Body @{
                tag_name = $tag; target_commitish = $commit; name = $tag; body = $body; draft = $true; prerelease = $false
            }
            if ($release.draft -cne $true) { throw 'GitHub did not create an unpublished release draft.' }
        }
        'DraftResumable' {
            if ($RequireExisting) { throw 'winget requires a public, published ZIP release.' }
        }
        'PublishedVerified' {}
        default { throw "Unexpected GitHub release state '$($state.Kind)'." }
    }
    if ($release.tag_name -cne $tag -or $release.draft -isnot [bool] -or $release.id -notmatch '^[1-9][0-9]*$') {
        throw 'GitHub release identity does not match the requested version.'
    }
    if ($release.draft -and $release.target_commitish -cne $commit) {
        throw 'Existing draft targets different source.'
    }
    $expectedNames=@($Plan.assets.file)
    if(@($release.assets|Where-Object {$_.name -cnotin $expectedNames}).Count){throw 'Existing release contains unqualified assets.'}
    foreach($expected in $Plan.assets){
        $existing=@($release.assets|Where-Object name -ceq $expected.file)
        if($existing.Count -gt 1){throw 'Duplicate published ZIP asset.'}
        if($existing.Count -eq 1){
            if($release.draft){
                if($existing[0].digest -cne ('sha256:'+$expected.sha256)){throw 'Existing draft ZIP has absent/different server digest; retain it for review.'}
            }else{Assert-CiReleaseAsset $existing[0] $expected $repo $tag $Plan.directory -Anonymous:$Anonymous}
            continue
        }
        if(-not $release.draft){throw 'Existing public release is incomplete; no replacement or hidden rebuild is allowed.'}
        $upload="https://uploads.github.com/repos/$repo/releases/$($release.id)/assets?name=$([uri]::EscapeDataString($expected.file))"
        $asset=Invoke-RestMethod -Uri $upload -Method POST -Headers @{Authorization=('Bearer '+$env:GH_TOKEN);Accept='application/vnd.github+json';'X-GitHub-Api-Version'='2026-03-10'} -InFile $expected.path -ContentType 'application/zip' -TimeoutSec 600
        if($asset.name -cne $expected.file -or $asset.digest -cne ('sha256:'+$expected.sha256)){throw 'Uploaded ZIP digest differs; retained draft must be reviewed.'}
    }
    if($release.draft){
        if($EligibilityRoot){Assert-CiPublicationCurrent -Root $EligibilityRoot -Plan $Plan}
        $tagState = Resolve-CiReleaseTagState $repo $tag $commit
        if ($tagState.Kind -ceq 'Missing') {
            $null = Invoke-CiApi "repos/$repo/git/refs" -Method POST -Body @{ ref = "refs/tags/$tag"; sha = $commit }
            $tagState = Resolve-CiReleaseTagState $repo $tag $commit
        }
        if ($tagState.Kind -cne 'MatchesTargetCommit') {
            throw 'Release draft retained because its tag could not be verified against the qualified commit.'
        }
        $releaseSettings = @{ draft = $false; tag_name = $tag; target_commitish = $commit }
        if ($Plan.batch['sourceBranch']) { $releaseSettings.make_latest = 'false' }
        $release=Invoke-CiApi "repos/$repo/releases/$($release.id)" -Method PATCH -Body $releaseSettings
        if ($release.tag_name -cne $tag -or $release.draft -cne $false) {
            throw 'GitHub did not publish the requested version tag.'
        }
    }
    if ((Resolve-CiReleaseTagState $repo $tag $commit).Kind -cne 'MatchesTargetCommit') {
        throw 'Version tag does not target qualified source.'
    }
    foreach($expected in $Plan.assets){
        $asset=@($release.assets|Where-Object name -ceq $expected.file)
        if($asset.Count -ne 1){throw 'Release did not retain exactly one of each qualified ZIP.'}
        Assert-CiReleaseAsset $asset[0] $expected $repo $tag $Plan.directory -Anonymous:$Anonymous
    }
    return $release
}

function New-CiWingetManifest {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][System.Collections.IDictionary]$Plan,
        [Parameter(Mandatory)][string]$Directory,
        [string]$ReleaseDate = ''
    )
    $project=$Plan.project
    if($project.kind -cne 'application' -or -not $project.winget){throw 'DxUi SDK publication does not support winget.'}
    if(-not $project.winget.Contains('license') -or -not $project.winget.license){throw 'The product license must be configured before winget publication.'}
    if (-not $ReleaseDate) {
        $ReleaseDate = [datetime]::UtcNow.ToString('yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture)
    }
    $parsedDate = [datetime]::MinValue
    if (-not [datetime]::TryParseExact($ReleaseDate, 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$parsedDate)) {
        throw 'WinGet release date must be a valid calendar date in yyyy-MM-dd format.'
    }
    [void][IO.Directory]::CreateDirectory($Directory)
    $id=$project.winget.identifier;$version=$Plan.batch.version;$name=$project.repository.Split('/')[1]
    $common="PackageIdentifier: $id`nPackageVersion: $version`n"
    $installer=$common+"Platform:`n- Windows.Desktop`n"
    if($project.winget.Contains('minimumOSVersion')){
        if($project.winget.minimumOSVersion -cnotmatch '^\d+\.\d+\.\d+\.\d+$'){throw 'Invalid minimum OS version.'}
        $installer+="MinimumOSVersion: $($project.winget.minimumOSVersion)`n"
    }
    $installer+="InstallerType: zip`nNestedInstallerType: portable`nUpgradeBehavior: install`n"
    $commands=@(@{executable=$project.winget.executable;alias=$project.winget.alias})
    if($project.winget.Contains('additionalCommands')){$commands+=@($project.winget.additionalCommands)}
    $aliases=@($commands|ForEach-Object alias)
    if(@($aliases|Sort-Object -Unique).Count -ne $aliases.Count){throw 'Portable command aliases must be unique.'}
    foreach($command in $commands){
        if($command.executable -cnotmatch '^[A-Za-z0-9._-]+[.]exe$' -or $command.alias -cnotmatch '^[A-Za-z0-9][A-Za-z0-9._-]*$'){
            throw 'Unsafe portable command configuration.'
        }
    }
    $installer+="Commands:`n"
    foreach($alias in $aliases){$installer+="- '$alias'`n"}
    $installer += "ReleaseDate: $ReleaseDate`n"
    $installers = @(foreach ($platform in @('x64','ARM64')) {
        $assets=@($Plan.assets|Where-Object { $_.platform -ceq $platform -and $_.file -notmatch '(?i)symbols' })
        if($assets.Count -ne 1){throw 'winget requires one portable application ZIP per architecture.'}
        $archive=[IO.Compression.ZipFile]::OpenRead($assets[0].path)
        try{
            $nestedCommands=foreach($command in $commands){
                $entries=@($archive.Entries|Where-Object {$_.Name -ceq $command.executable})
                if($entries.Count -ne 1){throw 'The ZIP has no unique configured portable executable.'}
                $nested=$entries[0].FullName.Replace('\','/')
                if($nested -match '(^/|(^|/)\.\.(/|$)|:|[\x00-\x1f])'){throw 'Unsafe nested executable path.'}
                @{path=("'"+$nested.Replace("'","''")+"'");alias=("'"+$command.alias+"'")}
            }
        }finally{$archive.Dispose()}
        $metadata = @(
            'NestedInstallerFiles:'
            foreach ($command in $nestedCommands) {
                "- RelativeFilePath: $($command.path)"
                "  PortableCommandAlias: $($command.alias)"
            }
            'InstallationMetadata:'
            '  Files:'
            foreach ($command in $nestedCommands) {
                "  - RelativeFilePath: $($command.path)"
                '    FileType: launch'
                "    DisplayName: $($command.alias)"
            }
        )
        [pscustomobject]@{
            architecture = $platform.ToLowerInvariant()
            url = "https://github.com/$($project.repository)/releases/download/$($Plan.tag)/$($assets[0].file)"
            sha256 = $assets[0].sha256.ToUpperInvariant()
            metadata = $metadata -join "`n"
        }
    })
    # WinGet's consistency check looks for shared installer properties at the manifest root.
    $sharedMetadata = $installers[0].metadata -ceq $installers[1].metadata
    if ($sharedMetadata) { $installer += $installers[0].metadata + "`n" }
    $installer += "Installers:`n"
    foreach ($entry in $installers) {
        $installer += "- Architecture: $($entry.architecture)`n  InstallerUrl: $($entry.url)`n  InstallerSha256: $($entry.sha256)`n"
        if (-not $sharedMetadata) {
            $installer += ($entry.metadata -creplace '(?m)^', '  ') + "`n"
        }
    }
    $installer+="ManifestType: installer`nManifestVersion: 1.12.0`n"
    $metadata = $project.winget['localeMetadata']
    $shortDescription = "$name Windows application"
    if ($metadata -and $metadata.Contains('ShortDescription')) {
        $shortDescription = ConvertTo-Json -InputObject $metadata.ShortDescription -Compress
    }
    $locale=$common+"PackageLocale: en-US`nPublisher: RedSalamanders`nPackageName: $name`nLicense: $($project.winget.license)`nShortDescription: $shortDescription`nPackageUrl: https://github.com/$($project.repository)`n"
    if ($metadata) {
        # JSON-quoted scalars and flow collections are valid YAML and preserve content such as colons and line breaks.
        foreach ($field in 'PublisherUrl','PublisherSupportUrl','Author','LicenseUrl','Copyright','Description','Moniker','Tags','InstallationNotes','Documentations') {
            if ($metadata.Contains($field)) {
                $value = ConvertTo-Json -InputObject $metadata[$field] -Compress -Depth 4
                $locale += "${field}: $value`n"
            }
        }
    }
    if ($project.winget['releaseNotes']) {
        $notes = "https://github.com/$($project.repository)/releases/tag/$($Plan.tag)"
        $locale += "ReleaseNotes: See $notes`nReleaseNotesUrl: $notes`n"
    }
    $locale += "ManifestType: defaultLocale`nManifestVersion: 1.12.0`n"
    $versionFile=$common+"DefaultLocale: en-US`nManifestType: version`nManifestVersion: 1.12.0`n"
    # winget validate exits nonzero with a warning when a manifest lacks its schema header.
    foreach($pair in @(@("$id.yaml",'version',$versionFile),@("$id.installer.yaml",'installer',$installer),@("$id.locale.en-US.yaml",'defaultLocale',$locale))){
        $header='# yaml-language-server: $schema=https://aka.ms/winget-manifest.'+$pair[1]+".1.12.0.schema.json`n"
        [IO.File]::WriteAllText((Join-Path $Directory $pair[0]),$header+$pair[2],[Text.UTF8Encoding]::new($false))
    }
    return $Directory
}

function New-CiPublishedWingetManifest {
    param([Parameter(Mandatory)][System.Collections.IDictionary]$Plan, [Parameter(Mandatory)][string]$Directory)
    Assert-CiApplicationPublication $Plan.project
    $release = Invoke-CiApi "repos/$($Plan.project.repository)/releases/tags/$($Plan.tag)"
    if ($release.tag_name -cne $Plan.tag -or $release.draft -or -not $release.published_at) {
        throw 'WinGet requires the publication date of the exact public GitHub release.'
    }
    $date = ([DateTimeOffset]$release.published_at).UtcDateTime.ToString('yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture)
    return New-CiWingetManifest -Plan $Plan -Directory $Directory -ReleaseDate $date
}

function Read-CiPublicationPlan {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Directory)
    $plan=Get-Content -LiteralPath (Join-Path $Directory 'publication.json') -Raw|ConvertFrom-Json -AsHashtable
    Assert-CiApplicationPublication $plan.project
    $plan.directory=[IO.Path]::GetFullPath($Directory)
    $null=Test-CiQualification -Directory $Directory -Descriptor $plan.batch -Phase Complete -RunAttempt 1
    foreach($asset in $plan.assets){
        $asset.path=Assert-CiContainedPath $Directory (Join-Path $Directory $asset.relativePath)
        if((Get-FileHash -LiteralPath $asset.path).Hash.ToLowerInvariant() -cne $asset.sha256){throw 'Downloaded publication plan has altered ZIP bytes.'}
    }
    return $plan
}

function Assert-CiPublicationCurrent {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Root,[Parameter(Mandatory)][System.Collections.IDictionary]$Plan)
    Assert-CiApplicationPublication $Plan.project
    $repo = $Plan.project.repository
    $sourceBranch = $Plan.batch['sourceBranch'] ?? 'main'
    $head = Get-CiReleaseBranchHead $repo $sourceBranch
    $current = Get-CiReleaseInputDescriptor -Root $Root -Commit $head
    if ($sourceBranch -cne 'main') {
        $controller = Get-CiReleaseInputDescriptor -Root $Root -Commit (Get-CiMainHead $repo)
        if ($controller.engine.ref -cne $Plan.batch.engine.ref) { throw 'The trusted main publication pin changed.' }
    }
    $state=(Read-CiState $repo -SourceBranch $sourceBranch).state
    if($current.nativeDigest -cne $Plan.batch.nativeDigest -or $current['productionSmokeVersion'] -ne $Plan.batch['productionSmokeVersion'] -or
        -not $state -or $state.runId -cne $Plan.batch.runId -or
        $state.nativeDigest -cne $Plan.batch.nativeDigest -or $state.commit -cne $Plan.batch.commit -or
        $state.outcome -cne 'succeeded'){throw 'Publication qualification was superseded or no longer passed.'}
}

function Test-CiProjectPublicationPreflight {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Root,[Parameter(Mandatory)][System.Collections.IDictionary]$Plan)
    if($Plan.project.repository -cne 'RedSalamanders/RedSalamander'){return}
    # The existing observer is compiler-free. Keep it in the read-only preparation job,
    # bound to the exact qualified source and lock rather than a later prose-only head.
    $null=Invoke-CiGit $Root @('checkout','--detach',$Plan.batch.commit)
    $output=Join-Path $Root '.build/TerminalEngineStatus/publication/status.json'
    $hostPath=(Get-Process -Id $PID).Path
    $env:CI_NATIVE_BUILDS_DISABLED='true'
    $null=Invoke-CiProcess $hostPath @('-NoProfile','-NonInteractive','-File',
        (Join-Path $Root 'Tools/Get-GhosttyTerminalRuntimeStatus.ps1'),'-Mode','Online',
        '-OutputPath',$output,'-ExpectedSourceCommit',$Plan.batch.commit) $Root -TimeoutSeconds 300
    $report=Get-Content -LiteralPath $output -Raw|ConvertFrom-Json -AsHashtable
    $lockHash=(Get-FileHash -LiteralPath (Join-Path $Root 'External/TerminalEngine/GhosttyRuntimeLock.v1.json')).Hash.ToLowerInvariant()
    if($report.sourceBinding.repositoryCommit -cne $Plan.batch.commit -or $report.canonicalLock.sha256 -cne $lockHash -or
        $report.result -cin @('security-review','required-manual','unreachable')){throw 'Source-and-lock-bound Ghostty publication preflight failed closed.'}
    $retained=Join-Path $Plan.directory 'preflight'
    [void][IO.Directory]::CreateDirectory($retained)
    Copy-Item -LiteralPath $output -Destination (Join-Path $retained 'ghostty-status.json')
    Write-Host "Source-bound Ghostty publication preflight: $($report.result)."
}

Export-ModuleMember -Function Get-CiPublicationPlan, Assert-CiReleaseAsset, Publish-CiGitHubRelease, New-CiWingetManifest,
    New-CiPublishedWingetManifest, Read-CiPublicationPlan, Assert-CiPublicationCurrent, Test-CiProjectPublicationPreflight

