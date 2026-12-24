param([Parameter(Mandatory=$true)][string]$PlaybackReport)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
$biliRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../..'))
$biliDeclaration = Get-Content -LiteralPath (Join-Path $biliRoot 'workspace.paths.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$biliArtifacts = [IO.Path]::GetFullPath((Join-Path $biliRoot $biliDeclaration.paths.artifacts))
$biliStudio = [IO.Path]::GetFullPath((Join-Path $biliRoot $biliDeclaration.paths.studio))
$biliReferenceRoot = Join-Path $biliStudio 'local/artifacts/slowtune'
$biliComparison = Join-Path $biliArtifacts 'windows-batch4/comparison'
$biliReport = Get-Content -LiteralPath $PlaybackReport -Raw -Encoding UTF8 | ConvertFrom-Json
if ($biliReport.success -ne $true -or $biliReport.phase -ne 'playback-ui' -or $biliReport.fixture -ne 'windows-playback-v1') { throw 'Requires a successful isolated Windows playback report' }
New-Item -ItemType Directory -Path $biliComparison -Force | Out-Null
$biliPairs = @(
  @('queue-dark', 'queue-groups-2026-11-13/ui/queue-dark-1440.png', '01-queue-groups-expanded-dark.png', 'paper-dark', '7 entries; current part 2; paused at 0; grouped shuffle', 'Sidebar library fixture and favorite state differ; source fixture duration is known only in native capture'),
  @('queue-light', 'queue-groups-2026-11-13/ui/queue-light-1440.png', '01b-queue-groups-expanded-light.png', 'paper-light', '7 entries; current part 2; paused at 0; grouped shuffle', 'Sidebar library fixture and favorite state differ; source fixture duration is known only in native capture'),
  @('lyrics-picker-dark', 'lyrics-experience-20261030/lyric-picker-desktop.png', '04-lyrics-full-preview-dark-1440x900.png', 'paper-dark', 'Sea listening; 24 candidates; LRCLIB 20 full preview; keywords expanded; playing', 'Reference playback position is obscured by its dialog; provider metadata badges and active-row shading differ'),
  @('normal-windows-dark', 'background-continuity-20261109/final-windows-playing.png', '18-normal-windows-dark-1360x860.png', 'paper-dark', 'Sea listening; 2 entries; paused at 7 s; volume 30 percent; record cover', 'Actual slowtune Windows host screenshot; older slowtune record branding and font rasterization differ'),
  @('normal-dark', 'background-continuity-20261109/final-playing-dark.png', '19-normal-reference-dark-1440x900.png', 'paper-dark', 'Sea listening; 2 entries; paused at 0; volume 30 percent; record cover', 'Reference is existing desktop-layout browser evidence; bottom lyric footer is hidden with a native Windows lyric host, per useWorkspacePlayback.ts'),
  @('normal-light', 'background-continuity-20261109/final-playing-light.png', '20-normal-reference-light-1440x900.png', 'paper-light', 'Sea listening; 2 entries; paused at 0; volume 30 percent; record cover', 'Reference is existing desktop-layout browser evidence; native Windows host omits its browser-only bottom lyric footer'),
  @('normal-compact-dark', 'background-continuity-20261109/final-playing-compact.png', '21-normal-reference-dark-1024x600.png', 'paper-dark', 'Sea listening; 2 entries; paused at 0; volume 30 percent; short window', 'Reference is existing desktop-layout browser evidence; native Windows host omits its browser-only bottom lyric footer'),
  @('quality-dark', 's2-audio-quality/audio-selection-veVU7q/desktop.png', '03-quality-selected-current-and-default.png', 'paper-dark', 'Audio quality dialog; default data saver; paused', 'Layout comparison only: source, AAC bitrate, current selection policy and playback position differ; native specifications come from its actual fixture')
)
$biliFont = [Drawing.Font]::new('Segoe UI', 18)
$biliBrush = [Drawing.SolidBrush]::new([Drawing.Color]::FromArgb(242,236,225))
$biliManifest = @()
try {
  foreach ($biliPair in $biliPairs) {
    $biliSourcePath = Join-Path $biliReferenceRoot $biliPair[1]
    $biliCapturePaths = @($biliReport.screenshots | Where-Object { [IO.Path]::GetFileName($_) -eq $biliPair[2] })
    if ($biliCapturePaths.Count -ne 1 -or -not (Test-Path -LiteralPath $biliCapturePaths[0])) { throw "Expected one capture: $($biliPair[2])" }
    $biliCapturePath = $biliCapturePaths[0]
    $biliReference = [Drawing.Image]::FromFile($biliSourcePath)
    $biliCapture = [Drawing.Image]::FromFile($biliCapturePath)
    try {
      if ($biliReference.Width -ne $biliCapture.Width -or $biliReference.Height -ne $biliCapture.Height) { throw "Comparison dimensions differ: $($biliPair[0])" }
      $biliReferenceName = 'slowtune-' + $biliPair[0] + '.png'
      Copy-Item -LiteralPath $biliSourcePath -Destination (Join-Path $biliComparison $biliReferenceName) -Force
      Copy-Item -LiteralPath $biliCapturePath -Destination (Join-Path $biliComparison $biliPair[2]) -Force
      $biliCanvas = [Drawing.Bitmap]::new($biliReference.Width + $biliCapture.Width + 16, $biliReference.Height + 52)
      $biliGraphics = [Drawing.Graphics]::FromImage($biliCanvas)
      try {
        $biliGraphics.Clear([Drawing.Color]::FromArgb(27,25,22))
        $biliGraphics.DrawString('slowtune | existing read-only reference', $biliFont, $biliBrush, 12, 10)
        $biliGraphics.DrawString('BiLiMusic | Windows Release', $biliFont, $biliBrush, $biliReference.Width + 28, 10)
        $biliGraphics.DrawImageUnscaled($biliReference, 0, 52)
        $biliGraphics.DrawImageUnscaled($biliCapture, $biliReference.Width + 16, 52)
        $biliOutput = $biliPair[0] + '-side-by-side.png'
        $biliCanvas.Save((Join-Path $biliComparison $biliOutput), [Drawing.Imaging.ImageFormat]::Png)
        $biliManifest += [pscustomobject]@{
          name = $biliPair[0]; source = $biliSourcePath; nativeSource = $biliCapturePath
          reference = $biliReferenceName; capture = $biliPair[2]; output = $biliOutput
          size = @($biliReference.Width, $biliReference.Height); theme = $biliPair[3]
          state = $biliPair[4]; limitations = $biliPair[5]; resized = $false
        }
      } finally { $biliGraphics.Dispose(); $biliCanvas.Dispose() }
    } finally { $biliReference.Dispose(); $biliCapture.Dispose() }
  }
  [pscustomobject]@{ playbackReport = [IO.Path]::GetFullPath($PlaybackReport); generatedAt = [DateTime]::UtcNow.ToString('o'); method = 'Original pixels placed side by side; no image resizing, cropping, or hash verification'; pairs = $biliManifest } | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $biliComparison 'comparison-manifest.json') -Encoding UTF8
  [pscustomobject]@{ comparison = $biliComparison; pairs = $biliManifest.Count } | ConvertTo-Json
} finally { $biliFont.Dispose(); $biliBrush.Dispose() }
