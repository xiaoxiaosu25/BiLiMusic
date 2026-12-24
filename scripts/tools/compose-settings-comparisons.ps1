param([Parameter(Mandatory=$true)][string]$SettingsReport,[string]$YoutubeReport)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
$biliRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../..'))
$biliDeclaration = Get-Content -LiteralPath (Join-Path $biliRoot 'workspace.paths.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$biliArtifacts = [IO.Path]::GetFullPath((Join-Path $biliRoot $biliDeclaration.paths.artifacts))
$biliStudio = [IO.Path]::GetFullPath((Join-Path $biliRoot $biliDeclaration.paths.studio))
$biliOutput = Join-Path $biliArtifacts 'windows-batch5/comparison'
$biliReport = Get-Content -LiteralPath $SettingsReport -Raw -Encoding UTF8 | ConvertFrom-Json
if ($biliReport.success -ne $true -or $biliReport.phase -ne 'settings-ui' -or $biliReport.fixture -ne 'windows-settings-v1') { throw 'Requires successful isolated Windows settings verification' }
New-Item -ItemType Directory -Path $biliOutput -Force | Out-Null
$biliFont = [Drawing.Font]::new('Segoe UI', 14)
$biliBrush = [Drawing.SolidBrush]::new([Drawing.Color]::FromArgb(242,236,225))
$biliManifest = @()
try {
  foreach ($biliTheme in @('dark', 'light')) {
    $biliReferencePath = Join-Path $biliStudio "local/artifacts/slowtune/design-tokens/after/desktop-$biliTheme-settings.png"
    $biliCapturePath = @($biliReport.screenshots | Where-Object { [IO.Path]::GetFileName($_) -eq "settings-$biliTheme.png" })
    if ($biliCapturePath.Count -ne 1) { throw 'Expected one settings capture per theme' }
    $biliReference = [Drawing.Image]::FromFile($biliReferencePath)
    $biliCapture = [Drawing.Image]::FromFile($biliCapturePath[0])
    try {
      if ($biliReference.Width -ne $biliCapture.Width -or $biliReference.Height -ne $biliCapture.Height) { throw 'Comparison requires equal native pixel dimensions' }
      $biliCanvas = [Drawing.Bitmap]::new($biliReference.Width*2+16,$biliReference.Height+52)
      $biliGraphics = [Drawing.Graphics]::FromImage($biliCanvas)
      try {
        $biliGraphics.Clear([Drawing.Color]::FromArgb(27,25,22))
        $biliGraphics.DrawString('slowtune | existing browser desktop layout', $biliFont, $biliBrush, 12, 12)
        $biliGraphics.DrawString('BiLiMusic | Windows Release | supplementary layout comparison', $biliFont, $biliBrush, $biliReference.Width+28, 12)
        $biliGraphics.DrawImageUnscaled($biliReference,0,52)
        $biliGraphics.DrawImageUnscaled($biliCapture,$biliReference.Width+16,52)
        $biliPair = "settings-$biliTheme-side-by-side.png"
        $biliCanvas.Save((Join-Path $biliOutput $biliPair),[Drawing.Imaging.ImageFormat]::Png)
        $biliManifest += [pscustomobject]@{ name=$biliPair; reference=$biliReferencePath; capture=$biliCapturePath[0]; size=@($biliCapture.Width,$biliCapture.Height); theme="paper-$biliTheme"; resized=$false; sameState=$false; scope='Supplementary layout comparison'; limitations='Reference exposes browser-only access group and lacks Windows lyrics/local-data groups. Sidebar data, paused/playing state and selected theme-mode policy differ. No same-state native Windows settings PNG was found.' }
      } finally { $biliGraphics.Dispose(); $biliCanvas.Dispose() }
    } finally { $biliReference.Dispose(); $biliCapture.Dispose() }
  }
  $biliSheets = @()
  $biliCaptures = @($biliReport.screenshots)
  $biliLiveEvidence = $null
  if ($YoutubeReport) {
    $biliLive = Get-Content -LiteralPath $YoutubeReport -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($biliLive.phase -ne 'youtube-check' -or $biliLive.platform -ne 'windows' -or $biliLive.mode -ne 'Release') { throw 'Expected a Windows Release YouTube evidence report' }
    $biliCaptures += @($biliLive.screenshots)
    $biliLiveEvidence = @{ report=[IO.Path]::GetFullPath($YoutubeReport); success=$biliLive.success; realNetwork=$biliLive.realNetwork; physicalAudio='not verified' }
  }
  $biliNativeOutput = Join-Path $biliOutput 'native'
  New-Item -ItemType Directory -Path $biliNativeOutput -Force | Out-Null
  $biliNativeCopies = @()
  foreach ($biliPath in $biliCaptures) {
    $biliName = [IO.Path]::GetFileName($biliPath)
    if ($biliNativeCopies -contains $biliName) { throw 'Native screenshot names must be unique' }
    [IO.File]::Copy($biliPath, (Join-Path $biliNativeOutput $biliName), $true)
    $biliNativeCopies += $biliName
  }
  for ($biliStart=0; $biliStart -lt $biliCaptures.Count; $biliStart+=9) {
    $biliCanvas = [Drawing.Bitmap]::new(1440,1020)
    $biliGraphics = [Drawing.Graphics]::FromImage($biliCanvas)
    try {
      $biliGraphics.Clear([Drawing.Color]::FromArgb(27,25,22))
      $biliGraphics.InterpolationMode = [Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
      for ($biliIndex=$biliStart; $biliIndex -lt [Math]::Min($biliStart+9,$biliCaptures.Count); $biliIndex++) {
        $biliCapture = [Drawing.Image]::FromFile($biliCaptures[$biliIndex])
        try {
          $biliSlot=$biliIndex-$biliStart
          $biliX=($biliSlot%3)*480; $biliY=[Math]::Floor($biliSlot/3)*340
          $biliScale=[Math]::Min(470.0/$biliCapture.Width,300.0/$biliCapture.Height)
          $biliGraphics.DrawImage($biliCapture,[Drawing.Rectangle]::new($biliX,$biliY+30,[int]($biliCapture.Width*$biliScale),[int]($biliCapture.Height*$biliScale)))
          $biliGraphics.DrawString([IO.Path]::GetFileName($biliCaptures[$biliIndex]),$biliFont,$biliBrush,$biliX+4,$biliY+4)
        } finally { $biliCapture.Dispose() }
      }
      $biliName="contact-$([int]($biliStart/9)+1).png"
      $biliCanvas.Save((Join-Path $biliOutput $biliName),[Drawing.Imaging.ImageFormat]::Png)
      $biliSheets += $biliName
    } finally { $biliGraphics.Dispose(); $biliCanvas.Dispose() }
  }
  [pscustomobject]@{ generatedAt=[DateTime]::UtcNow.ToString('o'); report=[IO.Path]::GetFullPath($SettingsReport); youtubeEvidence=$biliLiveEvidence; method='Equal native pixels side by side; contacts scaled for QA only; no hashes'; pairs=$biliManifest; contactSheets=$biliSheets; nativeCaptures=$biliCaptures; nativeCopies=$biliNativeCopies; nativeReferenceGaps=@('settings','Windows startup','sources','association/conflict','maintenance preview','backup','light/narrow Windows flows') } | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $biliOutput 'comparison-manifest.json') -Encoding UTF8
  [pscustomobject]@{ output=$biliOutput; supplementaryPairs=$biliManifest.Count; contacts=$biliSheets.Count; nativeScreenshots=$biliCaptures.Count } | ConvertTo-Json
} finally { $biliFont.Dispose(); $biliBrush.Dispose() }
