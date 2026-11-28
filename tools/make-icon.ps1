# make-icon.ps1 — рисует иконку ipab (оранжевый квадрат с «ipa») и пишет .ico с размерами 16…256.
#   powershell -ExecutionPolicy Bypass -File tools\make-icon.ps1 [-Out assets\ipab.ico]
param([string]$Out = (Join-Path (Split-Path $PSScriptRoot) 'assets\ipab.ico'))

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationCore, WindowsBase

function Get-Png([int]$S) {
	$conv = New-Object Windows.Media.BrushConverter
	$dv = New-Object Windows.Media.DrawingVisual
	$dc = $dv.RenderOpen()
	$r = [double]$S * 14 / 64
	$dc.DrawRoundedRectangle($conv.ConvertFromString('#FF7A1A'), $null, (New-Object Windows.Rect(0, 0, $S, $S)), $r, $r)
	$face = New-Object Windows.Media.Typeface((New-Object Windows.Media.FontFamily('Segoe UI')), [Windows.FontStyles]::Normal, [Windows.FontWeights]::Bold, [Windows.FontStretches]::Normal)
	$ft = New-Object Windows.Media.FormattedText('ipa', [Globalization.CultureInfo]::InvariantCulture, [Windows.FlowDirection]::LeftToRight,
		$face, ([double]$S * 27 / 64), $conv.ConvertFromString('#140A02'))
	$dc.DrawText($ft, (New-Object Windows.Point((($S - $ft.Width) / 2), (($S * 62 / 64 - $ft.Height) / 2))))
	$dc.Close()
	$bmp = New-Object Windows.Media.Imaging.RenderTargetBitmap($S, $S, 96, 96, [Windows.Media.PixelFormats]::Pbgra32)
	$bmp.Render($dv)
	$enc = New-Object Windows.Media.Imaging.PngBitmapEncoder
	$enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bmp))
	$ms = New-Object IO.MemoryStream
	$enc.Save($ms)
	, $ms.ToArray()
}

$sizes = 16, 24, 32, 48, 64, 128, 256
$pngs = foreach ($s in $sizes) { , (Get-Png $s) }

New-Item -ItemType Directory -Force (Split-Path $Out) | Out-Null
$fs = [IO.File]::Create($Out)
$w = New-Object IO.BinaryWriter($fs)
$w.Write([uint16]0); $w.Write([uint16]1); $w.Write([uint16]$sizes.Count)
$offset = 6 + 16 * $sizes.Count
for ($i = 0; $i -lt $sizes.Count; $i++) {
	$s = $sizes[$i]; $len = $pngs[$i].Length
	$w.Write([byte]($s % 256)); $w.Write([byte]($s % 256))   # 256 пишется как 0
	$w.Write([byte]0); $w.Write([byte]0)
	$w.Write([uint16]1); $w.Write([uint16]32)
	$w.Write([uint32]$len); $w.Write([uint32]$offset)
	$offset += $len
}
foreach ($p in $pngs) { $w.Write($p) }
$w.Close()
Write-Host "иконка: $Out"
