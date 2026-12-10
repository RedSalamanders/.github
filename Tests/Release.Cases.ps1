Invoke-Case 'Release version follows the selected branch and only stages reviewed version fields' {
    $module = Import-Module (Join-Path $engineRoot 'Tools/Modules/Ci.Release.psm1') -PassThru
    $before = & $module { (Get-Command Get-CiReleaseFile).ScriptBlock }
    try {
        & $module {
            function script:Get-CiReleaseFile {
                param($Repository, $Commit, $Path)
                $current = if ($Commit -ceq ('a' * 40)) { @('1', '3') } else { @('0', '8') }
                switch ($Path) {
                    '.ci/project.json' {
                        @{ kind = 'application'; repository = $Repository; engine = @{ ref = ('1' * 40) } } | ConvertTo-Json
                    }
                    'Common/Version.h' {
                        $prefix = if ($Repository -ceq 'RedSalamanders/RedTilde') { 'REDTILDE_VERSION' } else { 'REDXE_VERSION' }
                        "#define ${prefix}_MAJOR $($current[0])`r`n#define ${prefix}_MINOR $($current[1])`r`n// unchanged`r`n"
                    }
                    'capabilities.json' { "{`n  `"version`": `"1.3.2`"`n}`n" }
                    'vcpkg.json' { "{`n  `"version-string`": `"1.3.0`"`n}`n" }
                    default { throw "Unexpected version file $Path." }
                }
            }
        }
        $main = Get-CiReleaseVersionPlan RedSalamanders/RedXe ('a' * 40)
        $maint = Get-CiReleaseVersionPlan RedSalamanders/RedXe ('b' * 40)
        $major = Get-CiReleaseVersionPlan RedSalamanders/RedXe ('a' * 40) -VersionBase 2.0
        Assert-Equal '1.4' $main.versionBase
        Assert-Equal '0.9' $maint.versionBase
        Assert-Equal '2.0' $major.versionBase
        Assert-Equal '2.0' $main.suggestedMajor
        Assert-Equal 1 $main.files.Count
        Assert-Equal "#define REDXE_VERSION_MAJOR 1`r`n#define REDXE_VERSION_MINOR 4`r`n// unchanged`r`n" $main.files['Common/Version.h']
        $tilde = Get-CiReleaseVersionPlan RedSalamanders/RedTilde ('a' * 40)
        Assert-Equal 3 $tilde.files.Count
        Assert-Equal '1.4.2' ($tilde.files['capabilities.json'] | ConvertFrom-Json).version
        Assert-Equal '1.4.0' ($tilde.files['vcpkg.json'] | ConvertFrom-Json).'version-string'
        foreach ($invalid in @('1.3', '0.9', '02.0', '2.65536', '1.4.1')) {
            Assert-Refused { Get-CiReleaseVersionPlan RedSalamanders/RedXe ('a' * 40) -VersionBase $invalid }
        }
        Assert-Refused { Get-CiReleaseVersionPlan RedSalamanders/DxUi ('a' * 40) }
    } finally { & $module { param($Original) Set-Item Function:script:Get-CiReleaseFile -Value $Original } $before }
}

Invoke-Case 'Committed resource drives Release stamping after version manifest migration' {
    $root = New-Fixture 'release-resource-version'
    $project = Read-CiProject $root
    $project.Remove('versionBase')
    Write-FixtureFile $root '.ci/project.json' ($project | ConvertTo-Json -Depth 10)
    Write-FixtureFile $root 'support/Version.h' "#define VERSINFO_MAJOR 0`n#define VERSINFO_MINOR 4`n"
    $base = Save-Fixture $root 'Migrate application version to its resource'
    $first = New-CiInputDescriptor $root -Ref $base
    Assert-Equal '0.4.2' $first.version
    Write-FixtureFile $root 'support/Version.h' "#define VERSINFO_MAJOR 0`n#define VERSINFO_MINOR 5`n"
    $next = Save-Fixture $root 'Bump application version'
    $new = New-CiInputDescriptor $root -Ref $next
    Assert-Equal '0.5.3' $new.version
    Assert-True ($first.nativeDigest -cne $new.nativeDigest) 'Version header changes require fresh qualification.'
}

Invoke-Case 'Maintenance state is isolated from main and an unprotected line cannot qualify' {
    $module = Import-Module (Join-Path $engineRoot 'Tools/Modules/Ci.GitHub.psm1') -PassThru
    $before = & $module { (Get-Command Invoke-CiApi).ScriptBlock }
    try {
        & $module {
            function script:Invoke-CiApi {
                param($Route, [switch]$AllowNotFound)
                switch ($Route) {
                    'repos/RedSalamanders/RedXe/branches/maintenance%2Fstable' {
                        @{ name = 'maintenance/stable'; protected = $true; commit = @{ sha = ('a' * 40) } }
                    }
                    'repos/RedSalamanders/RedXe/branches/maintenance%2Fscratch' {
                        @{ name = 'maintenance/scratch'; protected = $false; commit = @{ sha = ('b' * 40) } }
                    }
                    'repos/RedSalamanders/RedXe/git/ref/heads/ci-state' { @{ object = @{ sha = ('c' * 40) } } }
                    'repos/RedSalamanders/RedXe/git/ref/heads/ci-state-maintenance/stable' { @{ object = @{ sha = ('d' * 40) } } }
                    { $_ -like 'repos/RedSalamanders/RedXe/contents/state.json?ref=*' } {
                        $state = @{ schemaVersion = 1; repository = 'RedSalamanders/RedXe'; nativeDigest = ('e' * 64);
                            commit = ('a' * 40); runId = '45'; outcome = 'failed' }
                        if ($Route.EndsWith('d' * 40)) { $state.sourceBranch = 'maintenance/stable'; $state.outcome = 'succeeded' }
                        @{ encoding = 'base64'; content = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes(($state | ConvertTo-Json))) }
                    }
                    default { throw "Unexpected mocked release route $Route." }
                }
            }
        }
        Assert-Equal ('a' * 40) (Get-CiReleaseBranchHead RedSalamanders/RedXe 'maintenance/stable')
        Assert-Refused { Get-CiReleaseBranchHead RedSalamanders/RedXe 'maintenance/scratch' }
        Assert-Refused { Get-CiReleaseBranchHead RedSalamanders/RedXe 'ej/unreviewed' }
        Assert-Equal 'failed' (Read-CiState RedSalamanders/RedXe).state.outcome
        Assert-Equal 'succeeded' (Read-CiState RedSalamanders/RedXe -SourceBranch 'maintenance/stable').state.outcome
    } finally { & $module { param($Original) Set-Item Function:script:Invoke-CiApi -Value $Original } $before }
}
