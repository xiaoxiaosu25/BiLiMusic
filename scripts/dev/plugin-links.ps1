# Directory junctions provide plugin links on Windows without changing system settings.
$ErrorActionPreference = 'Stop'
$biliProjectRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../..'))
$biliMetadataPath = Join-Path $biliProjectRoot '.flutter-plugins-dependencies'
if (-not (Test-Path -LiteralPath $biliMetadataPath)) { throw 'Run Flutter pub get before preparing plugin links.' }
$biliMetadata = [IO.File]::ReadAllText($biliMetadataPath) | ConvertFrom-Json
foreach ($biliPlatformName in @('windows', 'linux')) {
  $biliLinkParent = [IO.Path]::GetFullPath((Join-Path $biliProjectRoot "$biliPlatformName/flutter/ephemeral/.plugin_symlinks"))
  if (-not $biliLinkParent.StartsWith($biliProjectRoot + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) { throw 'Plugin link directory is outside this project.' }
  New-Item -ItemType Directory -Path $biliLinkParent -Force | Out-Null
  foreach ($biliPlugin in $biliMetadata.plugins.$biliPlatformName) {
    if ($biliPlugin.name -notmatch '^[a-z][a-z0-9_]*$') { throw 'Unexpected plugin name.' }
    $biliTarget = [IO.Path]::GetFullPath($biliPlugin.path).TrimEnd('\', '/')
    if (-not (Test-Path -LiteralPath $biliTarget -PathType Container)) { throw "Plugin source is missing: $($biliPlugin.name)" }
    $biliLink = Join-Path $biliLinkParent $biliPlugin.name
    if (Test-Path -LiteralPath $biliLink) {
      $biliExisting = Get-Item -LiteralPath $biliLink
      if (-not $biliExisting.LinkType -or [IO.Path]::GetFullPath($biliExisting.Target).TrimEnd('\', '/') -ne $biliTarget) { throw "Plugin link needs manual inspection: $biliLink" }
    } else {
      New-Item -ItemType Junction -Path $biliLink -Target $biliTarget | Out-Null
    }
  }
}
