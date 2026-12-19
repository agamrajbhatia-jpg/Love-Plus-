# Turns phone screenshots into App Store sizes.
#   iPhone 6.9": 1290 x 2796 (scaled to fill, centre-cropped, no stretching)
#   iPad 13":    2064 x 2752 (the phone shot centred on a dark plum background with a soft glow)
# Usage: .\make_store_shots.ps1 -In <folder of PNG/JPG> -Out <folder>
param([string]$In, [string]$Out)
Add-Type -AssemblyName System.Drawing
New-Item -ItemType Directory -Force "$Out\iphone_6.9", "$Out\ipad_13" | Out-Null

function Save-Png($bmp, $path) { $bmp.Save($path, [Drawing.Imaging.ImageFormat]::Png) }

$files = Get-ChildItem $In -File | Where-Object { $_.Extension -match '^\.(png|jpe?g)$' } | Sort-Object Name
$n = 0
foreach ($f in $files) {
  $n++
  $src = [Drawing.Image]::FromFile($f.FullName)
  $name = '{0:D2}' -f $n

  # iPhone: cover-fit to 1290x2796.
  $W = 1290; $H = 2796
  $s = [Math]::Max($W / $src.Width, $H / $src.Height)
  $dw = [int]($src.Width * $s); $dh = [int]($src.Height * $s)
  $b = New-Object Drawing.Bitmap $W, $H
  $g = [Drawing.Graphics]::FromImage($b)
  $g.InterpolationMode = 'HighQualityBicubic'; $g.SmoothingMode = 'AntiAlias'; $g.PixelOffsetMode = 'HighQuality'
  $g.DrawImage($src, [int](($W - $dw) / 2), [int](($H - $dh) / 2), $dw, $dh)
  Save-Png $b "$Out\iphone_6.9\$name.png"; $g.Dispose(); $b.Dispose()

  # iPad: phone shot with rounded corners, centred on plum with a pink/blue glow.
  $W = 2064; $H = 2752
  $b = New-Object Drawing.Bitmap $W, $H
  $g = [Drawing.Graphics]::FromImage($b)
  $g.InterpolationMode = 'HighQualityBicubic'; $g.SmoothingMode = 'AntiAlias'; $g.PixelOffsetMode = 'HighQuality'
  $bg = New-Object Drawing.Drawing2D.LinearGradientBrush ([Drawing.Point]::new(0, 0)), ([Drawing.Point]::new(0, $H)), ([Drawing.Color]::FromArgb(255, 42, 11, 44)), ([Drawing.Color]::FromArgb(255, 11, 4, 16))
  $g.FillRectangle($bg, 0, 0, $W, $H)
  foreach ($glow in @(@(0.30, 0.30, 255, 79, 139), @(0.72, 0.70, 91, 124, 255))) {
    $cx = $W * $glow[0]; $cy = $H * $glow[1]; $r = $W * 0.55
    $p = New-Object Drawing.Drawing2D.GraphicsPath; $p.AddEllipse($cx - $r, $cy - $r, 2 * $r, 2 * $r)
    $pb = New-Object Drawing.Drawing2D.PathGradientBrush $p
    $pb.CenterColor = [Drawing.Color]::FromArgb(70, $glow[2], $glow[3], $glow[4])
    $pb.SurroundColors = @([Drawing.Color]::FromArgb(0, $glow[2], $glow[3], $glow[4]))
    $g.FillPath($pb, $p)
  }
  $ph = [int]($H * 0.86); $pw = [int]($src.Width * $ph / $src.Height)
  $x = [int](($W - $pw) / 2); $y = [int](($H - $ph) / 2)
  $rad = [int]($pw * 0.07)
  $clip = New-Object Drawing.Drawing2D.GraphicsPath
  $clip.AddArc($x, $y, 2 * $rad, 2 * $rad, 180, 90); $clip.AddArc($x + $pw - 2 * $rad, $y, 2 * $rad, 2 * $rad, 270, 90)
  $clip.AddArc($x + $pw - 2 * $rad, $y + $ph - 2 * $rad, 2 * $rad, 2 * $rad, 0, 90); $clip.AddArc($x, $y + $ph - 2 * $rad, 2 * $rad, 2 * $rad, 90, 90); $clip.CloseFigure()
  $g.SetClip($clip); $g.DrawImage($src, $x, $y, $pw, $ph); $g.ResetClip()
  $pen = New-Object Drawing.Pen ([Drawing.Color]::FromArgb(70, 255, 255, 255)), 3
  $g.DrawPath($pen, $clip)
  Save-Png $b "$Out\ipad_13\$name.png"; $g.Dispose(); $b.Dispose()
  $src.Dispose()
}
"Made $n iPhone and $n iPad screenshots in $Out"
