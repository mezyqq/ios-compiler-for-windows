# setup.ps1 — ставит всё, что нужно ipab на Windows:
#   clang + lld (пакеты MSYS2 UCRT64), ipasign (подпись), ipab-gui.exe, ipasl (Apple ID), iOS SDK.
# gcc нужен, только если готовых ipasign.exe / ipab-gui.exe рядом нет (в релизе они уже лежат).
# Повторный запуск безопасен: уже сделанное пропускается.
#
#   setup.cmd [-SdkVersion 26.5] [-Msys2 C:\msys64] [-Shortcut] [-NoSdk]
param(
	[string]$SdkVersion = $(if ($env:SDKVER) { $env:SDKVER } else { '26.5' }),
	[string]$Msys2 = $env:MSYS2_ROOT,
	[switch]$Shortcut,
	[switch]$NoSdk
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$H = $PSScriptRoot
$TC = Join-Path $H 'toolchains'
$SdkName = "iPhoneOS$SdkVersion.sdk"
$SDK = Join-Path $H "sdks\$SdkName"

function Say($m) { Write-Host "==> $m" -ForegroundColor Cyan }
function Fail($m) { Write-Host "ошибка: $m" -ForegroundColor Red; exit 1 }

New-Item -ItemType Directory -Force (Join-Path $TC 'bin'), (Join-Path $H 'sdks') | Out-Null

# ---------------------------------------------------------------- MSYS2: clang + lld
if (-not $Msys2) {
	foreach ($c in 'C:\msys64', 'D:\msys64', "$env:LOCALAPPDATA\msys64", 'C:\tools\msys64') {
		if (Test-Path "$c\usr\bin\bash.exe") { $Msys2 = $c; break }
	}
}
if (-not $Msys2 -or -not (Test-Path "$Msys2\usr\bin\bash.exe")) {
	Fail "не найден MSYS2. Поставь его (https://www.msys2.org) или укажи путь: setup.cmd -Msys2 D:\msys64"
}
$Bin = "$Msys2\ucrt64\bin"
$env:PATH = "$Bin;$env:PATH"

if (-not (Test-Path "$Bin\clang.exe") -or -not (Test-Path "$Bin\ld64.lld.exe")) {
	Say 'clang + lld (pacman, MSYS2 UCRT64)'
	& "$Msys2\usr\bin\bash.exe" -lc 'pacman -S --needed --noconfirm mingw-w64-ucrt-x86_64-clang mingw-w64-ucrt-x86_64-lld'
	if ($LASTEXITCODE) { Fail 'pacman не смог поставить clang/lld' }
}
function Need-Gcc {
	if (Test-Path "$Bin\gcc.exe") { return }
	Say 'gcc (pacman, MSYS2 UCRT64)'
	& "$Msys2\usr\bin\bash.exe" -lc 'pacman -S --needed --noconfirm mingw-w64-ucrt-x86_64-gcc'
	if ($LASTEXITCODE -or -not (Test-Path "$Bin\gcc.exe")) { Fail 'pacman не смог поставить gcc' }
}
foreach ($t in 'clang.exe', 'clang++.exe', 'ld64.lld.exe') {
	if (-not (Test-Path "$Bin\$t")) { Fail "нет $Bin\$t" }
}
if (-not ((& "$Bin\clang.exe" -print-targets) -match 'aarch64')) { Fail 'этот clang не умеет AArch64' }
[IO.File]::WriteAllText((Join-Path $TC 'llvm-bin.txt'), $Bin)
Write-Host "   $((& "$Bin\clang.exe" --version)[0])"

# ---------------------------------------------------------------- ipasign (подпись вместо ldid)
$Sign = Join-Path $TC 'bin\ipasign.exe'
$SignSrc = Join-Path $H 'tools\ipasign.c'
$SignPre = Join-Path $H 'ipasign.exe'   # готовый, из релиза
if (-not (Test-Path $Sign) -and (Test-Path $SignPre)) { Copy-Item -LiteralPath $SignPre -Destination $Sign }
if (-not (Test-Path $Sign) -or (-not (Test-Path $SignPre) -and (Test-Path $SignSrc) -and (Get-Item $SignSrc).LastWriteTimeUtc -gt (Get-Item $Sign).LastWriteTimeUtc)) {
	Need-Gcc
	Say 'ipasign (gcc)'
	& "$Bin\gcc.exe" -O2 -static -o $Sign $SignSrc
	if ($LASTEXITCODE) { Fail 'gcc не собрал tools\ipasign.c' }
}

# ---------------------------------------------------------------- ipab-gui.exe (запускалка окна с иконкой)
$Gui = Join-Path $H 'ipab-gui.exe'
if (-not (Test-Path $Gui) -and (Test-Path (Join-Path $H 'tools\launcher.c'))) {
	Need-Gcc
	Say 'ipab-gui.exe (gcc)'
	$res = Join-Path $env:TEMP 'ipab-launcher.res'
	Push-Location (Join-Path $H 'tools')
	& "$Bin\windres.exe" launcher.rc -O coff -o $res
	$rc = $LASTEXITCODE
	Pop-Location
	if (-not $rc) { & "$Bin\gcc.exe" -O2 -municode -mwindows -s -o $Gui (Join-Path $H 'tools\launcher.c') $res }
	if ($rc -or $LASTEXITCODE) { Write-Host '   не вышло, окно можно открывать через ipab-gui.cmd' -ForegroundColor DarkYellow }
	Remove-Item -LiteralPath $res -ErrorAction SilentlyContinue
}

# ---------------------------------------------------------------- ipasl (подпись своим Apple ID, установка на телефон)
$Sl = Join-Path $TC 'bin\ipasl.exe'
$SlSrc = Join-Path $H 'sideload\Cargo.toml'
$SlNote = ''
foreach ($c in (Join-Path $H 'ipasl.exe'), (Join-Path $H 'sideload\target\release\ipasl.exe')) {
	if ((Test-Path $c) -and (-not (Test-Path $Sl) -or (Get-Item $c).LastWriteTimeUtc -gt (Get-Item $Sl).LastWriteTimeUtc)) { Copy-Item -LiteralPath $c -Destination $Sl -Force }
}
if (-not (Test-Path $Sl) -and (Test-Path $SlSrc)) {
	$cargo = Get-Command cargo.exe -ErrorAction SilentlyContinue
	if (-not $cargo -and (Test-Path "$env:USERPROFILE\.cargo\bin\cargo.exe")) { $cargo = Get-Command "$env:USERPROFILE\.cargo\bin\cargo.exe" }
	if ($cargo) {
		Say 'ipasl (cargo build --release, первый раз минут 5)'
		& $cargo.Source build --release --manifest-path $SlSrc
		if (-not $LASTEXITCODE) { Copy-Item -LiteralPath (Join-Path $H 'sideload\target\release\ipasl.exe') -Destination $Sl -Force }
		else { $SlNote = 'ipasl не собрался: возьми ipasl.exe из релиза на GitHub и положи рядом с ipab.ps1' }
	} else { $SlNote = 'ipasl не найден: возьми ipasl.exe из релиза на GitHub или поставь Rust (rustup.rs) и запусти setup ещё раз' }
}

# ---------------------------------------------------------------- iOS SDK
function Repair-GitSymlinks([string]$Repo, [string]$Prefix) {
	# git на Windows без прав на симлинки кладёт вместо них текстовые файлы с путём цели.
	# Заменяем их копиями цели (файла или папки); цепочки ссылок разбираем за несколько проходов.
	$raw = & git -C $Repo -c core.quotepath=off ls-files -s -z -- $Prefix
	if ($LASTEXITCODE) { Fail 'git ls-files' }
	$links = @{}
	foreach ($e in ($raw -join "`n") -split "`0") {
		if ($e -notmatch '^120000 [0-9a-f]+ \d+\t(.+)$') { continue }
		$p = [IO.Path]::GetFullPath((Join-Path $Repo ($Matches[1] -replace '/', '\')))
		if (Test-Path -LiteralPath $p -PathType Leaf) {
			$links[$p] = ([IO.File]::ReadAllText($p)).Trim() -replace '/', '\'
		}
	}
	if (-not $links.Count) { return }
	Write-Host "   симлинков: $($links.Count)"
	$pending = [Collections.Generic.List[string]]($links.Keys | Sort-Object)
	while ($pending.Count) {
		$done = 0
		foreach ($l in @($pending)) {
			$t = [IO.Path]::GetFullPath((Join-Path (Split-Path $l) $links[$l]))
			# ждём, пока цель (или папка на пути к ней) — ещё не разобранная ссылка, или внутри цели есть ссылки
			$wait = $false
			foreach ($q in $pending) {
				if ($q -ne $l -and ($q -eq $t -or $t.StartsWith("$q\") -or $q.StartsWith("$t\"))) { $wait = $true; break }
			}
			if ($wait) { continue }
			[IO.File]::Delete($l)
			if (Test-Path -LiteralPath $t -PathType Container) { Copy-Item -LiteralPath $t -Destination $l -Recurse }
			elseif (Test-Path -LiteralPath $t -PathType Leaf) { [IO.File]::Copy($t, $l) }
			else { Write-Host "   (битая ссылка удалена: $($l.Substring($Repo.Length + 1)) -> $($links[$l]))" -ForegroundColor DarkYellow }
			[void]$pending.Remove($l); $done++
		}
		if (-not $done) {
			foreach ($l in $pending) { [IO.File]::Delete($l); Write-Host "   (циклическая ссылка удалена: $l)" -ForegroundColor DarkYellow }
			break
		}
	}
}

if (-not (Test-Path $SDK) -and -not $NoSdk) {
	Say "iOS SDK $SdkVersion (xybp888/iOS-SDKs, только эта папка; это надолго)"
	if (-not (Get-Command git -ErrorAction SilentlyContinue)) { Fail 'нужен git (https://git-scm.com)' }
	$T = Join-Path $H 'sdks\.dl'
	if (Test-Path $T) { Remove-Item -LiteralPath $T -Recurse -Force }
	& git -c core.longpaths=true clone -q --depth 1 --filter=blob:none --sparse `
		--config core.autocrlf=false --config core.symlinks=false --config core.longpaths=true `
		https://github.com/xybp888/iOS-SDKs.git $T
	if ($LASTEXITCODE) { Fail 'git clone' }
	& git -C $T sparse-checkout set $SdkName
	if ($LASTEXITCODE -or -not (Test-Path "$T\$SdkName")) { Fail "в репозитории нет $SdkName (смотри https://github.com/xybp888/iOS-SDKs)" }
	Say 'симлинки SDK'
	Repair-GitSymlinks $T $SdkName
	Move-Item -LiteralPath "$T\$SdkName" -Destination $SDK
	Remove-Item -LiteralPath $T -Recurse -Force
}

if (Test-Path $SDK) {
Say 'правки SDK'
# .tbd, сгенерированные дампером (flat_namespace): перекрывают настоящие стабы внутри UIKit.tbd и др.,
# и lld не находит символы. Список для SDK 26.5; в других версиях SDK может отличаться.
$dump = @(
	'Frameworks/DriverKit.framework/DriverKit.tbd'
	'Frameworks/FileProvider.framework/OverrideBundles/FileProviderOverride.bundle/FileProviderOverride.tbd'
	'Frameworks/FileProvider.framework/OverrideBundles/iCloudDriveFileProviderOverride.bundle/iCloudDriveFileProviderOverride.tbd'
	'Frameworks/OpenGLES.framework/GLEngine.bundle/GLEngine.tbd'
	'Frameworks/WatchKit.framework/WatchKit.tbd'
	'SubFrameworks/UIUtilities.framework/UIUtilities.tbd'
)
foreach ($f in 'ARKitCore', 'ARKitFoundation', 'ARKitUI', 'AudioToolboxCore', 'AVFCapture', 'AVFCore', 'CollectionViewCore',
	'DocumentCamera', 'DocumentManager', 'GameCenterFoundation', 'GameCenterUICore', 'GameCenterUI', 'ktrace', 'LegacyGameKit',
	'LiveExecutionResultsRuntime', 'PassKitCore', 'PassKitUI', 'PrintKitUI', 'ShareSheet', 'SignpostMetrics', 'UIFoundation', 'UIKitCore') {
	$dump += "PrivateFrameworks/$f.framework/$f.tbd"
}
$n = 0
foreach ($f in $dump) {
	$p = Join-Path $SDK ("System\Library\$f" -replace '/', '\')
	if (Test-Path -LiteralPath $p) { Move-Item -LiteralPath $p -Destination "$p.dump" -Force; $n++ }
}
Write-Host "   дамповых .tbd убрано: $n"
}

# ipab в PATH пользователя, чтобы работало из любой папки
$userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
$parts = @($userPath -split ';' | Where-Object { $_ })
if (-not ($parts | Where-Object { $_.TrimEnd([char]92) -ieq $H.TrimEnd([char]92) })) {
	[Environment]::SetEnvironmentVariable('Path', (($parts + $PSScriptRoot) -join ';'), 'User')
	$pathNote = "   $PSScriptRoot добавлен в PATH. Открой новое окно терминала, чтобы ipab заработал отовсюду`n"
} else { $pathNote = '' }

# ярлык на рабочем столе
if ($Shortcut) {
	$lnk = Join-Path ([Environment]::GetFolderPath('Desktop')) 'ipab.lnk'
	$ws = New-Object -ComObject WScript.Shell
	$sc = $ws.CreateShortcut($lnk)
	if (Test-Path $Gui) { $sc.TargetPath = $Gui; $sc.IconLocation = "$Gui,0" }
	else { $sc.TargetPath = Join-Path $H 'ipab-gui.cmd'; $sc.IconLocation = (Join-Path $H 'assets\ipab.ico') }
	$sc.WorkingDirectory = $H
	$sc.Description = 'ipab: сборка iOS-приложений на Windows'
	$sc.Save()
	Write-Host "   ярлык: $lnk"
}

Say 'готово'
Write-Host @"
   SDK:       $SDK
   clang:     $Bin
   подпись:   $Sign
   Apple ID:  $(if (Test-Path $Sl) { $Sl } else { 'нет (ipasl)' })

   Попробуй:
     ipab new F:\MyApp objc
     ipab build F:\MyApp
     ipab-gui
     ipab sl account add you@icloud.com
"@
if ($SlNote) { Write-Host "   $SlNote" -ForegroundColor DarkYellow }
if ($pathNote) { Write-Host $pathNote -ForegroundColor Yellow }
