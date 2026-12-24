param([Parameter(Mandatory=$true)][ValidateSet('player','lyrics','music-sources')][string]$Package, [string]$EvidenceDirectory)
$ErrorActionPreference = 'Stop'
$biliRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../..'))
$biliPaths = Get-Content (Join-Path $biliRoot 'workspace.paths.json') -Raw | ConvertFrom-Json
$biliStudio = [IO.Path]::GetFullPath((Join-Path $biliRoot $biliPaths.paths.studio))
$biliPlatform = [IO.Path]::GetFullPath((Join-Path $biliRoot $biliPaths.paths.platform))
$biliArtifacts = [IO.Path]::GetFullPath((Join-Path $biliRoot $biliPaths.paths.artifacts))
$biliCache = [IO.Path]::GetFullPath((Join-Path $biliRoot $biliPaths.paths.cache))
$biliDart = Join-Path $biliStudio 'local/tools/flutter-sdk/bin/dart.bat'
$env:PUB_CACHE = Join-Path $biliCache 'pub'
$biliEvidence = if ($EvidenceDirectory) { [IO.Path]::GetFullPath($EvidenceDirectory) } else { Join-Path $biliArtifacts 'windows-final/verification' }
if (-not $biliEvidence.StartsWith($biliArtifacts + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) { throw 'Public evidence must remain in declared artifacts' }
New-Item -ItemType Directory -Path $biliEvidence -Force | Out-Null
$biliLog = Join-Path $biliEvidence "public-$Package.log"
Set-Location (Join-Path $biliPlatform "packages/audio-video/$Package/dart")
& $biliDart format lib test 2>&1 | Tee-Object -FilePath $biliLog
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
& $biliDart analyze 2>&1 | Tee-Object -FilePath $biliLog -Append
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
& $biliDart test --reporter expanded 2>&1 | Tee-Object -FilePath $biliLog -Append
exit $LASTEXITCODE
