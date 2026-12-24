param([string]$EvidenceDirectory)
# Compatibility entry point for the former script path.
. (Join-Path $PSScriptRoot 'probes/windows-device-probe.ps1') @PSBoundParameters
