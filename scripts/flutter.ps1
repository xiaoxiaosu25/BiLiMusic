param(
  [Parameter(Mandatory=$true)][string]$FlutterExecutable,
  [Parameter(Mandatory=$true)][string]$EncodedFlutterArguments,
  [string]$BuildDirectory
)
# Compatibility entry point for the former script path.
& (Join-Path $PSScriptRoot 'dev/flutter.ps1') @PSBoundParameters
exit $LASTEXITCODE
