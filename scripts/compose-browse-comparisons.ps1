param([Parameter(Mandatory=$true)][string]$BrowseReport)
# Compatibility entry point for the former script path.
. (Join-Path $PSScriptRoot 'tools/compose-browse-comparisons.ps1') @PSBoundParameters
