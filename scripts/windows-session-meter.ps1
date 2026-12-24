param([Parameter(Mandatory=$true)][int]$BiliProcessId)
# Compatibility entry point for the former script path.
. (Join-Path $PSScriptRoot 'probes/windows-session-meter.ps1') @PSBoundParameters
