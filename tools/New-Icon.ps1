# Generate Allium's transparent standalone icon assets (SVG, 256px PNG, multi-size ICO).
# Palette and geometry: docs/ICON-DESIGN.md.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing

$DarkPlum = '#543675'
$Lilac    = '#8D6AB3'
$CoreHex  = '#311B4A'
$Colors   = @($DarkPlum, $Lilac, $DarkPlum, $Lilac, $DarkPlum, $Lilac)

$RepoRoot  = Split-Path -Parent $PSScriptRoot
$AssetsDir = Join-Path $RepoRoot 'assets'
New-Item -ItemType Directory -Force -Path $AssetsDir | Out-Null

# 1. Supersampled 1024x1024 raster master (4x of the 256-unit vector canvas)
$bitmap = New-Object Drawing.Bitmap 1024, 1024
$g = [Drawing.Graphics]::FromImage($bitmap)
$g.SmoothingMode = [Drawing.Drawing2D.SmoothingMode]::AntiAlias
$g.PixelOffsetMode = [Drawing.Drawing2D.PixelOffsetMode]::HighQuality

try {
    $g.Clear([Drawing.Color]::Transparent)
    for ($i = 0; $i -lt 6; $i++) {
        $g.ResetTransform()
        $g.ScaleTransform(4, 4)
        $g.TranslateTransform(128, 128)
        $g.RotateTransform($i * 60)

        $brush = New-Object Drawing.SolidBrush ([Drawing.ColorTranslator]::FromHtml($Colors[$i]))
        $path  = New-Object Drawing.Drawing2D.GraphicsPath
        try {
            $path.AddBezier([float]0, [float]-35, [float]37, [float]-63, [float]35, [float]-96, [float]0, [float]-115)
            $path.AddBezier([float]0, [float]-115, [float]-35, [float]-96, [float]-37, [float]-63, [float]0, [float]-35)
            $path.CloseFigure()
            $g.FillPath($brush, $path)
        } finally {
            $path.Dispose()
            $brush.Dispose()
        }
    }

    $g.ResetTransform()
    $g.ScaleTransform(4, 4)
    $g.TranslateTransform(128, 128)
    $coreBrush = New-Object Drawing.SolidBrush ([Drawing.ColorTranslator]::FromHtml($CoreHex))
    try {
        $g.FillEllipse($coreBrush, -22, -22, 44, 44)
    } finally {
        $coreBrush.Dispose()
    }
} finally {
    $g.Dispose()
}

# Use the same master for Apple catalogs. iOS icons must have no alpha channel.
foreach ($platform in @('ios', 'macos')) {
    $catalog = Join-Path $RepoRoot "$platform/Runner/Assets.xcassets/AppIcon.appiconset"
    $manifest = Get-Content (Join-Path $catalog 'Contents.json') -Raw | ConvertFrom-Json
    foreach ($entry in $manifest.images) {
        $size = [int]([double]($entry.size.Split('x')[0]) * [int]($entry.scale.TrimEnd('x')))
        $format = if ($platform -eq 'ios') { 'Format24bppRgb' } else { 'Format32bppArgb' }
        $icon = New-Object Drawing.Bitmap $size, $size, ([Drawing.Imaging.PixelFormat]$format)
        $graphics = [Drawing.Graphics]::FromImage($icon)
        try {
            if ($platform -eq 'ios') { $graphics.Clear([Drawing.ColorTranslator]::FromHtml('#F8F7FA')) }
            $graphics.InterpolationMode = [Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
            $graphics.PixelOffsetMode = [Drawing.Drawing2D.PixelOffsetMode]::HighQuality
            $graphics.DrawImage($bitmap, 0, 0, $size, $size)
            $icon.Save((Join-Path $catalog $entry.filename), [Drawing.Imaging.ImageFormat]::Png)
        } finally { $graphics.Dispose(); $icon.Dispose() }
    }
}

# 2. Export 256px PNG + multi-resolution Windows ICO (16..256)
$images = @()
try {
    foreach ($size in @(16, 20, 24, 32, 40, 48, 64, 96, 128, 256)) {
        $scaled = New-Object Drawing.Bitmap $size, $size
        $sg = [Drawing.Graphics]::FromImage($scaled)
        $stream = New-Object IO.MemoryStream
        try {
            $sg.InterpolationMode = [Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
            $sg.PixelOffsetMode   = [Drawing.Drawing2D.PixelOffsetMode]::HighQuality
            $sg.DrawImage($bitmap, 0, 0, $size, $size)
            $scaled.Save($stream, [Drawing.Imaging.ImageFormat]::Png)
            $images += @{ Size = $size; Data = $stream.ToArray() }
            if ($size -eq 256) {
                $scaled.Save((Join-Path $AssetsDir 'allium.png'), [Drawing.Imaging.ImageFormat]::Png)
            }
        } finally {
            $stream.Dispose()
            $sg.Dispose()
            $scaled.Dispose()
        }
    }
} finally {
    $bitmap.Dispose()
}

$icoPath = Join-Path $AssetsDir 'allium.ico'
$file = [IO.File]::Create($icoPath)
$writer = New-Object IO.BinaryWriter $file
try {
    $writer.Write([uint16]0)
    $writer.Write([uint16]1)
    $writer.Write([uint16]$images.Count)
    $offset = 6 + 16 * $images.Count
    foreach ($image in $images) {
        $sizeByte = [byte]($image.Size % 256)
        $writer.Write($sizeByte)
        $writer.Write($sizeByte)
        $writer.Write([uint16]0)
        $writer.Write([uint16]1)
        $writer.Write([uint16]32)
        $writer.Write([uint32]$image.Data.Length)
        $writer.Write([uint32]$offset)
        $offset += $image.Data.Length
    }
    foreach ($image in $images) {
        $writer.Write([byte[]]$image.Data)
    }
} finally {
    $writer.Dispose()
    $file.Dispose()
}

# 3. Export clean, transform-baked SVG master (identical geometry, 1-decimal coords)
function Rotate-Pt([double]$x, [double]$y, [double]$deg) {
    $rad = $deg * [Math]::PI / 180.0
    $c = [Math]::Cos($rad)
    $s = [Math]::Sin($rad)
    $rx = [Math]::Round(128.0 + $x * $c - $y * $s, 1)
    $ry = [Math]::Round(128.0 + $x * $s + $y * $c, 1)
    return "{0:0.0} {1:0.0}" -f $rx, $ry
}

$svgLines = @(
    '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 256 256" width="256" height="256" role="img" aria-labelledby="title">',
    '  <title id="title">Allium logo</title>',
    '  <g id="symbol">'
)

for ($i = 0; $i -lt 6; $i++) {
    $deg = $i * 60
    $p0 = Rotate-Pt 0 -35 $deg
    $c1 = Rotate-Pt 37 -63 $deg
    $c2 = Rotate-Pt 35 -96 $deg
    $p1 = Rotate-Pt 0 -115 $deg
    $c3 = Rotate-Pt -35 -96 $deg
    $c4 = Rotate-Pt -37 -63 $deg
    $d = "M $p0 C $c1 $c2 $p1 C $c3 $c4 $p0 Z"
    $svgLines += "    <path fill=""$($Colors[$i])"" d=""$d""/>"
}

$svgLines += @(
    "    <circle cx=""128"" cy=""128"" r=""22"" fill=""$CoreHex""/>",
    '  </g>',
    '</svg>'
)

[IO.File]::WriteAllText(
    (Join-Path $AssetsDir 'allium.svg'),
    ($svgLines -join "`n") + "`n",
    [System.Text.UTF8Encoding]::new($false)
)
Write-Output "Generated assets/allium.svg, assets/allium.png, and assets/allium.ico"
