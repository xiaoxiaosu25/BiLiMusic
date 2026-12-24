param([Parameter(Mandatory=$true)][ValidateSet('player','lyrics','music-sources')][string]$Package, [string]$EvidenceDirectory)
# Compatibility entry point for the former script path.
& (Join-Path $PSScriptRoot 'tools/verify-public-dart.ps1') @PSBoundParameters
exit $LASTEXITCODE
