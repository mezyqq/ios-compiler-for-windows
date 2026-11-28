# Builds the Windows release files into releases\:
#   ipab-<ver>-windows-x64.zip      portable: unzip, run setup.cmd
#   ipab-<ver>-setup.exe            installer (Inno Setup), if ISCC is found
#   ipasl-<ver>-windows-x86_64.zip  only the sideloading tool
#
#   powershell -File tools\package.ps1 [-Ipasl x.exe] [-Ipasign x.exe] [-Gui x.exe] [-Out dir]
param(
	[string]$Ipasl,
	[string]$Ipasign,
	[string]$Gui,
	[string]$Out,
	[string]$Iscc
)
$ErrorActionPreference = 'Stop'
$H = Split-Path -Parent $PSScriptRoot
if (-not $Out) { $Out = Join-Path $H 'releases' }
function First([string[]]$c) { foreach ($x in $c) { if ($x -and (Test-Path $x)) { return (Resolve-Path $x).Path } } }
$Ipasl = First @($Ipasl, "$H\toolchains\bin\ipasl.exe", "$H\sideload\target\release\ipasl.exe", "$H\sideload\target\x86_64-pc-windows-msvc\release\ipasl.exe")
$Ipasign = First @($Ipasign, "$H\toolchains\bin\ipasign.exe", "$H\ipasign.exe")
$Gui = First @($Gui, "$H\ipab-gui.exe")
foreach ($p in @{ ipasl = $Ipasl; ipasign = $Ipasign; 'ipab-gui' = $Gui }.GetEnumerator()) {
	if (-not $p.Value) { throw "no $($p.Key).exe; pass -$($p.Key -replace '-','')" }
}
$Ver = ((Get-Content "$H\sideload\Cargo.toml") -match '^version = ' | Select-Object -First 1) -replace '.*"(.*)".*', '$1'
Write-Host "ipab $Ver"

New-Item -ItemType Directory -Force $Out | Out-Null
$Out = (Resolve-Path $Out).Path
$Work = Join-Path $Out 'work'
if (Test-Path $Work) { Remove-Item -Recurse -Force $Work }
$S = Join-Path $Work "ipab-$Ver"
New-Item -ItemType Directory -Force $S | Out-Null

# full ipab
foreach ($f in 'ipab.ps1', 'ipab.cmd', 'ipab-gui.ps1', 'ipab-gui-sideload.ps1', 'ipab-gui.cmd', 'setup.ps1', 'setup.cmd', 'LICENSE', 'README.md') {
	Copy-Item -LiteralPath (Join-Path $H $f) -Destination $S
}
foreach ($d in 'docs', 'assets', 'runtime') { Copy-Item -Recurse -LiteralPath (Join-Path $H $d) -Destination $S }
New-Item -ItemType Directory -Force "$S\tools" | Out-Null
foreach ($f in 'ipasign.c', 'launcher.c', 'launcher.rc', 'make-icon.ps1') { Copy-Item -LiteralPath (Join-Path $H "tools\$f") -Destination "$S\tools" }
Copy-Item -LiteralPath $Gui -Destination "$S\ipab-gui.exe"
Copy-Item -LiteralPath $Ipasign -Destination "$S\ipasign.exe"
Copy-Item -LiteralPath $Ipasl -Destination "$S\ipasl.exe"
# ipasign.exe must look newer than its source, or doctor asks to rebuild it
(Get-Item "$S\ipasign.exe").LastWriteTimeUtc = (Get-Date).ToUniversalTime()

Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
function Zip([string]$Dir, [string]$Zip) {
	if (Test-Path $Zip) { Remove-Item -Force $Zip }
	# entries are added by hand: .NET Framework would write "\" into the names, which unzip on Linux/macOS mangles
	$base = Split-Path -Parent $Dir
	$z = [IO.Compression.ZipFile]::Open($Zip, [IO.Compression.ZipArchiveMode]::Create)
	try {
		foreach ($f in Get-ChildItem -LiteralPath $Dir -Recurse -File) {
			$name = $f.FullName.Substring($base.Length + 1).Replace('\', '/')
			[void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($z, $f.FullName, $name, [IO.Compression.CompressionLevel]::Optimal)
		}
	} finally { $z.Dispose() }
	Write-Host "packed $Zip"
}
Zip $S (Join-Path $Out "ipab-$Ver-windows-x64.zip")

# ipasl alone
$L = Join-Path $Work "ipasl-$Ver-windows-x86_64"
New-Item -ItemType Directory -Force "$L\completions" | Out-Null
Copy-Item -LiteralPath $Ipasl -Destination $L
Copy-Item -LiteralPath "$H\sideload\README.md", "$H\docs\FEATURES.md", "$H\LICENSE" -Destination $L
& $Ipasl completions powershell | Out-File -Encoding utf8 "$L\completions\ipasl.ps1"
Zip $L (Join-Path $Out "ipasl-$Ver-windows-x86_64.zip")

# installer
$Iscc = First @($Iscc, "$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe", "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe", "$env:ProgramFiles\Inno Setup 6\ISCC.exe")
if (-not $Iscc) { $c = Get-Command iscc.exe -ErrorAction SilentlyContinue; if ($c) { $Iscc = $c.Source } }
if ($Iscc) {
	& $Iscc /Q "/DAppVer=$Ver" "/DSrcDir=$S" "/DOutDir=$Out" (Join-Path $H 'tools\installer.iss')
	if ($LASTEXITCODE) { throw "ISCC failed ($LASTEXITCODE)" }
	Write-Host "packed $Out\ipab-$Ver-setup.exe"
} else { Write-Warning 'no Inno Setup (ISCC.exe): installer skipped' }

Remove-Item -Recurse -Force $Work
