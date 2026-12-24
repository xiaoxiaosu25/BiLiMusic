param([Parameter(Mandatory=$true)][string]$SettingsReport, [string]$YoutubeReport)
# Compatibility entry point for the former script path.
. (Join-Path $PSScriptRoot 'tools/compose-settings-comparisons.ps1') @PSBoundParameters
