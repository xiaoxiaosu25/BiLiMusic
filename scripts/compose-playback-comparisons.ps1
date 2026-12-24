param([Parameter(Mandatory=$true)][string]$PlaybackReport)
# Compatibility entry point for the former script path.
. (Join-Path $PSScriptRoot 'tools/compose-playback-comparisons.ps1') @PSBoundParameters
