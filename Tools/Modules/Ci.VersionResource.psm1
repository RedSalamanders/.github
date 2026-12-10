Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-CiVersionResource {
    param([Parameter(Mandatory)][string]$Repository)
    switch -CaseSensitive ($Repository) {
        'RedSalamanders/RedSalamander' { @{ path = 'Common/Version.h'; prefix = 'VERSINFO' } }
        'RedSalamanders/RedPrism' { @{ path = 'Common/Version.h'; prefix = 'REDPRISM_VERSION' } }
        'RedSalamanders/RedTilde' { @{ path = 'Common/Version.h'; prefix = 'REDTILDE_VERSION' } }
        'RedSalamanders/RedXe' { @{ path = 'Common/Version.h'; prefix = 'REDXE_VERSION' } }
        'RedSalamanders/RedMonitor' { @{ path = 'support/Version.h'; prefix = 'VERSINFO' } }
        default { throw 'No reviewed application version resource exists for this repository.' }
    }
}

function ConvertTo-CiReleaseVersionBase {
    param([string]$Value)
    if ($Value -cnotmatch '^(0|[1-9][0-9]{0,4})[.](0|[1-9][0-9]{0,4})$') {
        throw 'Enter a major.minor version such as 1.1 or 2.0.'
    }
    $parts = $Value.Split('.')
    if ([int]$parts[0] -gt 65535 -or [int]$parts[1] -gt 65535) {
        throw 'Each version field must fit in a Windows version resource.'
    }
    return [version]::new([int]$parts[0], [int]$parts[1])
}

function Read-CiVersionResource {
    param([Parameter(Mandatory)][hashtable]$Resource, [Parameter(Mandatory)][string]$Text, [version]$NewVersion)
    $values = foreach ($field in @('Major', 'Minor')) {
        $pattern = '(?m)^(#define[ \t]+' + $Resource.prefix + '_' + $field.ToUpperInvariant() + '[ \t]+)([0-9]+)([ \t]*\r?)$'
        $definitions = [regex]::Matches($Text, $pattern)
        if ($definitions.Count -ne 1) { throw "Expected one $field version definition in $($Resource.path)." }
        $definitions[0].Groups[2].Value
        if ($NewVersion) { $Text = [regex]::Replace($Text, $pattern, '${1}' + [string]$NewVersion.$field + '${3}') }
    }
    return @{ versionBase = ConvertTo-CiReleaseVersionBase ($values -join '.'); text = $Text }
}

Export-ModuleMember -Function Get-CiVersionResource, ConvertTo-CiReleaseVersionBase, Read-CiVersionResource
