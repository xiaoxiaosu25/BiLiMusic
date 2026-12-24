param([Parameter(Mandatory=$true)][int]$BiliProcessId, [switch]$MediaToggle)
# Compatibility entry point for the former script path.
. (Join-Path $PSScriptRoot 'verify/windows-lyrics-input.ps1') @PSBoundParameters
