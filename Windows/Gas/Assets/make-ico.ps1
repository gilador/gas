$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing

$source = Join-Path $PSScriptRoot '..\..\..\Mac\App\Assets.xcassets\AppIcon.appiconset'
$target = Join-Path $PSScriptRoot 'gas.ico'
$frames = @(
    @{ Size = 16;  File = 'icon_16x16.png' },
    @{ Size = 20;  File = 'icon_16x16@2x.png' },
    @{ Size = 24;  File = 'icon_16x16@2x.png' },
    @{ Size = 32;  File = 'icon_32x32.png' },
    @{ Size = 40;  File = 'icon_32x32@2x.png' },
    @{ Size = 48;  File = 'icon_32x32@2x.png' },
    @{ Size = 64;  File = 'icon_32x32@2x.png' },
    @{ Size = 256; File = 'icon_256x256.png' }
)

function Get-FramePng([int]$size, [string]$file) {
    $image = [System.Drawing.Image]::FromFile((Resolve-Path (Join-Path $source $file)))
    try {
        $bitmap = New-Object System.Drawing.Bitmap $size, $size, ([System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
        $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
        $graphics.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
        $graphics.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
        $graphics.CompositingQuality = [System.Drawing.Drawing2D.CompositingQuality]::HighQuality
        $graphics.Clear([System.Drawing.Color]::Transparent)
        $graphics.DrawImage($image, 0, 0, $size, $size)
        $graphics.Dispose()
        $stream = New-Object System.IO.MemoryStream
        $bitmap.Save($stream, [System.Drawing.Imaging.ImageFormat]::Png)
        $bitmap.Dispose()
        return , $stream.ToArray()
    } finally {
        $image.Dispose()
    }
}

$payloads = foreach ($frame in $frames) { , (Get-FramePng $frame.Size $frame.File) }

$out = New-Object System.IO.MemoryStream
$writer = New-Object System.IO.BinaryWriter $out
$writer.Write([UInt16]0)
$writer.Write([UInt16]1)
$writer.Write([UInt16]$frames.Count)
$offset = 6 + 16 * $frames.Count
for ($i = 0; $i -lt $frames.Count; $i++) {
    $size = $frames[$i].Size
    $dimension = if ($size -ge 256) { 0 } else { $size }
    $writer.Write([byte]$dimension)
    $writer.Write([byte]$dimension)
    $writer.Write([byte]0)
    $writer.Write([byte]0)
    $writer.Write([UInt16]1)
    $writer.Write([UInt16]32)
    $writer.Write([UInt32]$payloads[$i].Length)
    $writer.Write([UInt32]$offset)
    $offset += $payloads[$i].Length
}
foreach ($payload in $payloads) { $writer.Write([byte[]]$payload) }
$writer.Flush()
[System.IO.File]::WriteAllBytes($target, $out.ToArray())
Write-Host "Wrote $target ($($out.Length) bytes, $($frames.Count) sizes)"
