param([Parameter(Mandatory=$true)][string]$BrowseReport)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
$projectRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../..'))
$declaration = Get-Content -LiteralPath (Join-Path $projectRoot 'workspace.paths.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$artifacts = [System.IO.Path]::GetFullPath((Join-Path $projectRoot $declaration.paths.artifacts))
$studio = [System.IO.Path]::GetFullPath((Join-Path $projectRoot $declaration.paths.studio))
$referenceRoot = Join-Path $studio 'local/artifacts/slowtune'
$comparison = Join-Path $artifacts 'windows-batch3/comparison'
New-Item -ItemType Directory -Path $comparison -Force | Out-Null
$report = Get-Content -LiteralPath $BrowseReport -Raw -Encoding UTF8 | ConvertFrom-Json
if ($report.phase -ne 'browse-ui' -or $report.fixture -ne 'windows-browse-v1') { throw 'Requires a completed isolated browse report' }
$pairs = @(
  @('charts-dark', 'background-continuity-20261109/final-charts.png', '18-reference-charts-dark-1440x900.png'),
  @('search-empty-dark', 'background-continuity-20261109/final-search.png', '19-reference-search-empty-dark-1440x900.png'),
  @('charts-light', 'design-tokens/tests/charts-1440.png', '20-reference-charts-light-1440x742.png'),
  @('users-light', 'biu-first-batch-20261030/user-search-1440.png', '21-reference-users-light-1440x900.png'),
  @('collection-dark', 'design-tokens/tests/collection-dark.png', '22-reference-collection-dark-1440x1000.png'),
  @('collection-light', 'design-tokens/tests/collection-light.png', '22-reference-collection-light-1440x1000.png'),
  @('follow-updates-light', 'design-tokens/tests/list-follows-1440.png', '23-reference-follow-updates-light-1440x1000.png')
)
$font = [System.Drawing.Font]::new('Segoe UI', 18)
$brush = [System.Drawing.SolidBrush]::new([System.Drawing.Color]::FromArgb(242,236,225))
$manifest = @()
try {
  foreach ($pair in $pairs) {
    $referencePath = Join-Path $referenceRoot $pair[1]
    $capturePath = @($report.screenshots | Where-Object { [System.IO.Path]::GetFileName($_) -eq $pair[2] })[0]
    if (-not $capturePath -or -not (Test-Path -LiteralPath $capturePath)) { throw "Missing capture: $($pair[2])" }
    $reference = [System.Drawing.Image]::FromFile($referencePath)
    $capture = [System.Drawing.Image]::FromFile($capturePath)
    try {
      if ($reference.Width -ne $capture.Width -or $reference.Height -ne $capture.Height) {
        throw "Comparison dimensions differ for $($pair[0]): reference $($reference.Width)x$($reference.Height), capture $($capture.Width)x$($capture.Height)"
      }
      $referenceName = 'slowtune-' + $pair[0] + '.png'
      $reference.Save((Join-Path $comparison $referenceName), [System.Drawing.Imaging.ImageFormat]::Png)
      Copy-Item -LiteralPath $capturePath -Destination (Join-Path $comparison $pair[2]) -Force
      $canvas = [System.Drawing.Bitmap]::new($reference.Width + $capture.Width + 16, $reference.Height + 52)
      $graphics = [System.Drawing.Graphics]::FromImage($canvas)
      try {
        $graphics.Clear([System.Drawing.Color]::FromArgb(27,25,22))
        $graphics.DrawString('slowtune | existing read-only reference', $font, $brush, 12, 10)
        $graphics.DrawString('BiLiMusic | Windows Release', $font, $brush, $reference.Width + 28, 10)
        $graphics.DrawImageUnscaled($reference, 0, 52)
        $graphics.DrawImageUnscaled($capture, $reference.Width + 16, 52)
        $output = $pair[0] + '-side-by-side.png'
        $canvas.Save((Join-Path $comparison $output), [System.Drawing.Imaging.ImageFormat]::Png)
        $manifest += [pscustomobject]@{
          name = $pair[0]; source = $referencePath; reference = $referenceName; capture = $pair[2]
          size = @($reference.Width, $reference.Height); output = $output
        }
      } finally { $graphics.Dispose(); $canvas.Dispose() }
    } finally { $reference.Dispose(); $capture.Dispose() }
  }
  $manifest | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $comparison 'comparison-manifest.json') -Encoding UTF8
} finally { $font.Dispose(); $brush.Dispose() }
