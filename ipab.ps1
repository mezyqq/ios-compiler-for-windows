# ipab — собирает .ipa из исходников C / C++ / Objective-C / Objective-C++ / Swift (и SwiftUI) на Windows.
#
#   ipab new <папка> [objc|swift|swiftui|c|cpp|dylib|tool]   новый проект из шаблона
#   ipab build [папка] [флаги]                  собрать (по умолчанию текущая папка)
#        -r, --release   -Os, версия +1, копия в releases\
#        --no-bump       релиз без увеличения версии
#        --clean         пересобрать всё с нуля
#        --tipa          рядом с .ipa положить .tipa (для TrollStore)
#        -v              печатать команды целиком
#   ipab clean [папка]                          удалить build\
#   ipab watch [папка] [флаги build]            пересобирать при каждом сохранении
#   ipab vscode [папка]                         настроить VS Code: clangd, задачи сборки
#   ipab info <.ipa|.app|бинарь>                bundle id, версия, архитектура, подпись, entitlements
#   ipab sign <.ipa> [-e ent.plist] [-b id] [-o out.ipa]   переподписать чужой .ipa (ad-hoc)
#   ipab log [процесс]                          лог с подключённого iPhone (нужен libimobiledevice)
#   ipab install [.ipa|папка]                   поставить .ipa на iPhone (нужен ideviceinstaller)
#        -a, --apple     подписать своим Apple ID и поставить (через ipasl, без джейлбрейка)
#   ipab sideload|sl <команда ipasl>            Apple ID, сертификаты, патчи, SideStore: ipab sl --help
#   ipab doctor                                 проверить, всё ли установлено
#
# Переменные окружения: IPAB_SDK (путь к SDK), IPAB_JOBS (потоки), IPAB_VERSION (версия для --release),
# IPAB_LLVM (папка с clang.exe и ld64.lld.exe), IPAB_SWIFT (папка со swiftc.exe).

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$IPAB_HOME = $PSScriptRoot
$TC = Join-Path $IPAB_HOME 'toolchains'
$CACHE = Join-Path $IPAB_HOME 'cache'
$Utf8 = New-Object Text.UTF8Encoding($false)

$script:log = New-Object Text.StringBuilder
$script:logPath = $null
$script:nerr = 0; $script:nwarn = 0
$script:verbose = $false
$script:undef = New-Object Collections.Generic.List[string]

function Log([string]$m) { [void]$script:log.AppendLine($m) }
function Save-Log { if ($script:logPath) { try { [IO.File]::WriteAllText($script:logPath, $script:log.ToString(), $Utf8) } catch { } } }
function Say($m) { Write-Host '==> ' -ForegroundColor DarkYellow -NoNewline; Write-Host $m; Log "==> $m" }
function Warn($m) { Write-Host "внимание: $m" -ForegroundColor Yellow; Log "внимание: $m"; $script:nwarn++ }
function Fail($m) { Write-Host 'ошибка: ' -ForegroundColor Red -NoNewline; Write-Host $m; Log "ошибка: $m"; Save-Log; exit 1 }

# аргументы из cmd: "C:\папка\" приходит как C:\папка"
function Clean-Arg([string]$a) { if ($null -eq $a) { return '' }; $a.Trim().Trim('"') }

# записывает файл, только если содержимое изменилось (чтобы не трогать время изменения)
function Write-IfChanged([string]$Path, [string]$Text) {
	if ((Test-Path -LiteralPath $Path) -and [IO.File]::ReadAllText($Path) -ceq $Text) { return $false }
	[IO.File]::WriteAllText($Path, $Text, $Utf8)
	return $true
}

function Get-Mtime([string]$Path) {
	if (-not $script:mtimes.ContainsKey($Path)) {
		$i = New-Object IO.FileInfo($Path)
		$script:mtimes[$Path] = if ($i.Exists) { $i.LastWriteTimeUtc.Ticks } else { [long]::MaxValue }
	}
	$script:mtimes[$Path]
}
$script:mtimes = @{}

# запуск внешней программы: stdout+stderr строками, код возврата в $script:rc
# (в PowerShell 5.1 при ErrorActionPreference=Stop любой вывод в stderr роняет скрипт)
function Invoke-Tool([string]$Exe, [string[]]$A) {
	$ErrorActionPreference = 'Continue'
	$r = @(& $Exe @A 2>&1 | ForEach-Object { "$_" })
	$script:rc = $LASTEXITCODE
	, $r
}

function Test-MachO([string]$Path) {
	try { $fs = [IO.File]::OpenRead($Path) } catch { return $false }
	try { $h = New-Object byte[] 8; $n = $fs.Read($h, 0, 8) } finally { $fs.Dispose() }
	if ($n -lt 8) { return $false }
	$m = [BitConverter]::ToString($h, 0, 4)
	if ($m -in 'CF-FA-ED-FE', 'CE-FA-ED-FE') { return $true }
	# CA FE BA BE — и fat Mach-O, и Java .class; у fat число архитектур маленькое
	($m -eq 'CA-FE-BA-BE') -and $h[4] -eq 0 -and $h[5] -eq 0 -and $h[6] -eq 0 -and $h[7] -gt 0 -and $h[7] -lt 32
}

# ---------------------------------------------------------------- ipa.conf
# Формат как у Linux-версии: KEY="value" # комментарий; $VAR и ${VAR} подставляются.
function Expand-Vars([string]$s, [hashtable]$vars) {
	[regex]::Replace($s, '\$(?:\{([A-Za-z_][A-Za-z0-9_]*)\}|([A-Za-z_][A-Za-z0-9_]*))', {
			param($m)
			$k = if ($m.Groups[1].Success) { $m.Groups[1].Value } else { $m.Groups[2].Value }
			if ($vars.ContainsKey($k)) { $vars[$k] } else { [Environment]::GetEnvironmentVariable($k) }
		})
}

function Read-Conf([string]$Path, [hashtable]$vars) {
	$n = 0
	foreach ($line in [IO.File]::ReadAllLines($Path)) {
		$n++
		if ($line -match '^\s*(#|$)') { continue }
		if ($line -notmatch '^\s*(?:export\s+)?([A-Za-z_][A-Za-z0-9_]*)=(.*)$') { Warn "ipa.conf:${n}: строка пропущена: $line"; continue }
		$key = $Matches[1]; $rest = $Matches[2]; $val = ''; $i = 0
		while ($i -lt $rest.Length -and $rest[$i] -notmatch '\s') {
			$c = $rest[$i]
			if ($c -eq '"') {
				$j = $i + 1; $sb = New-Object Text.StringBuilder
				while ($j -lt $rest.Length -and $rest[$j] -ne '"') {
					if ($rest[$j] -eq '\' -and $j + 1 -lt $rest.Length -and '"\$`'.IndexOf($rest[$j + 1]) -ge 0) { $j++ }
					[void]$sb.Append($rest[$j]); $j++
				}
				if ($j -ge $rest.Length) { Warn "ipa.conf:${n}: не закрыта кавычка" }
				$val += Expand-Vars $sb.ToString() $vars; $i = $j + 1
			} elseif ($c -eq "'") {
				$j = $rest.IndexOf("'", $i + 1); if ($j -lt 0) { $j = $rest.Length; Warn "ipa.conf:${n}: не закрыта кавычка" }
				$val += $rest.Substring($i + 1, $j - $i - 1); $i = $j + 1
			} else {
				$j = $i; while ($j -lt $rest.Length -and $rest[$j] -notmatch '[\s"'']') { $j++ }
				$val += Expand-Vars $rest.Substring($i, $j - $i) $vars; $i = $j
			}
		}
		$vars[$key] = $val
	}
}

# меняет (или дописывает) KEY="value" в тексте ipa.conf, сохраняя остальное
function Set-ConfValue([string]$Text, [string]$Key, [string]$Val) {
	$re = New-Object regex ('(?m)^([ \t]*(?:export[ \t]+)?' + $Key + '=)(?:"(?:[^"\\]|\\.)*"|''[^'']*''|[^\s#]*)')
	$q = '"' + ($Val -replace '([\\"$`])', '\$1') + '"'
	if ($re.IsMatch($Text)) { return $re.Replace($Text, { param($m) $m.Groups[1].Value + $q }) }
	$nl = if ($Text.Contains("`r`n")) { "`r`n" } else { "`n" }
	if ($Text -and -not $Text.EndsWith("`n")) { $Text += $nl }
	"$Text$Key=$q$nl"
}

function Split-Words([string]$s) { @($s -split '\s+' | Where-Object { $_ }) }
function Test-Yes([string]$s) { $s -match '^(1|yes|on|true|да)$' }

function Load-Project([string]$Dir) {
	$Dir = Clean-Arg $Dir
	$auto = -not $Dir -or $Dir -eq '.'
	if ($auto) { $Dir = '.' }
	if (-not (Test-Path -LiteralPath $Dir -PathType Container)) { Fail "нет папки $Dir" }
	$PROJ = (Resolve-Path -LiteralPath $Dir).ProviderPath.TrimEnd('\')
	if ($auto) {
		# без аргумента: ищем ipa.conf вверх по папкам, чтобы работало и из src\
		$up = $PROJ
		while ($up -and -not (Test-Path -LiteralPath (Join-Path $up 'ipa.conf'))) { $up = Split-Path $up }
		if ($up) { $PROJ = $up.TrimEnd('\') }
	}
	$confPath = Join-Path $PROJ 'ipa.conf'
	if (-not (Test-Path -LiteralPath $confPath)) { Fail "нет $confPath (новый проект: ipab new <папка>)" }
	$C = @{
		PROJ = $PROJ; IPAB_HOME = $IPAB_HOME; HOME = $env:USERPROFILE
		NAME = ''; BUNDLE_ID = ''; VERSION = '1.0'; BUILD = '1'; MIN_IOS = '15.0'; FRAMEWORKS = 'Foundation UIKit'; LIBS = ''
		CFLAGS = ''; LDFLAGS = ''; ICON = ''; ENTITLEMENTS = ''; DISPLAY_NAME = ''; RELEASES = ''; EXTRA_RES = ''; ORIENTATIONS = ''
		TYPE = 'app'; DEFINES = ''; INCLUDES = ''; PCH = ''; ARC = 'yes'; NO_ARC = ''; EMBED = ''; DEVICES = ''
		URL_SCHEMES = ''; FILE_SHARING = ''; BACKGROUND_MODES = ''; STATUS_BAR = ''; ALLOW_HTTP = ''; TIPA = ''
		FILTER = ''; INSTALL_NAME = ''; SWIFTFLAGS = ''; SWIFT_BRIDGING_HEADER = ''
	}
	Read-Conf $confPath $C
	$C.CONF = $confPath
	if ($C.MANIFEST) { Fail 'MANIFEST (сборка по манифесту) в Windows-версии не поддерживается' }
	if (-not $C.NAME) { Fail 'NAME пустой в ipa.conf' }
	if ($C.NAME.IndexOfAny([IO.Path]::GetInvalidFileNameChars()) -ge 0 -or $C.NAME -match '^\.|\.$|^\s|\s$') {
		Fail "NAME=`"$($C.NAME)`": имя файла с недопустимыми символами (\ / : * ? `" < > |, точка или пробел по краям)"
	}
	$C.TYPE = $C.TYPE.ToLowerInvariant()
	if ($C.TYPE -notin 'app', 'dylib', 'tool') { Fail "TYPE=`"$($C.TYPE)`": бывает app, dylib или tool" }
	if ($C.TYPE -eq 'app') {
		if (-not $C.BUNDLE_ID) { Fail 'BUNDLE_ID пустой в ipa.conf' }
		if ($C.BUNDLE_ID -notmatch '^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$') {
			Fail "BUNDLE_ID=`"$($C.BUNDLE_ID)`": можно только латиницу, цифры, точки и дефис, хотя бы одна точка (com.me.app). Подчёркивание и пробелы iOS не примет"
		}
	}
	if ($C.MIN_IOS -notmatch '^\d+(\.\d+){0,2}$') { Fail "MIN_IOS=`"$($C.MIN_IOS)`": нужна версия вида 15.0" }
	if ($C.TYPE -eq 'app') {
		if ($C.VERSION -notmatch '^\d+(\.\d+){0,2}$') { Warn "VERSION=`"$($C.VERSION)`": iOS ждёт числа через точку (1.2.3)" }
		if ($C.BUILD -notmatch '^\d+(\.\d+){0,2}$') { Warn "BUILD=`"$($C.BUILD)`": iOS ждёт число (42) или 1.2.3" }
	}
	if ($C.ORIENTATIONS -and $C.ORIENTATIONS -notin 'portrait', 'landscape') { Fail "ORIENTATIONS=`"$($C.ORIENTATIONS)`": portrait, landscape или пусто" }
	if ($C.DEVICES -and $C.DEVICES -notin 'iphone', 'ipad', 'both') { Fail "DEVICES=`"$($C.DEVICES)`": iphone, ipad или both" }
	$C
}

# ---------------------------------------------------------------- инструменты
function Find-Llvm([switch]$Soft) {
	$cands = @()
	if ($env:IPAB_LLVM) { $cands += $env:IPAB_LLVM }
	$f = Join-Path $TC 'llvm-bin.txt'
	if (Test-Path $f) { $cands += ([IO.File]::ReadAllText($f)).Trim() }
	$c = Get-Command clang.exe -ErrorAction SilentlyContinue
	if ($c) { $cands += Split-Path $c.Source }
	$cands += 'C:\msys64\ucrt64\bin', 'C:\msys64\clang64\bin'
	foreach ($d in $cands) {
		if ($d -and (Test-Path "$d\clang.exe") -and (Test-Path "$d\ld64.lld.exe")) { return $d }
	}
	if ($Soft) { return $null }
	Fail 'не найдены clang.exe и ld64.lld.exe, запусти setup.cmd'
}

# Swift для Windows (swift.org): папка со swiftc.exe. Рядом в Runtimes\ лежат DLL самого компилятора,
# их кладём в PATH, если установщик ещё не обновил PATH этого окна.
function Find-Swift([switch]$Soft) {
	$cands = @()
	if ($env:IPAB_SWIFT) { $cands += $env:IPAB_SWIFT }
	$f = Join-Path $TC 'swift-bin.txt'
	if (Test-Path $f) { $cands += ([IO.File]::ReadAllText($f)).Trim() }
	$c = Get-Command swiftc.exe -ErrorAction SilentlyContinue
	if ($c) { $cands += Split-Path $c.Source }
	foreach ($root in @((Join-Path $TC 'swift'), "$env:LOCALAPPDATA\Programs\Swift", "$env:ProgramFiles\Swift", 'C:\Library\Developer')) {
		$tcs = @(Get-ChildItem -LiteralPath (Join-Path $root 'Toolchains') -Directory -ErrorAction SilentlyContinue |
			Sort-Object { $v = $null; if ([version]::TryParse(($_.Name -replace '[^\d.].*$'), [ref]$v)) { $v } else { [version]'0.0' } } -Descending)
		foreach ($t in $tcs) { $cands += Join-Path $t.FullName 'usr\bin' }
	}
	foreach ($d in $cands) {
		if (-not ($d -and (Test-Path "$d\swiftc.exe"))) { continue }
		# ...\Swift\Toolchains\<ver>\usr\bin -> ...\Swift\Runtimes\<ver>\usr\bin
		$root = Split-Path (Split-Path (Split-Path (Split-Path $d)))
		foreach ($rt in @(Get-ChildItem -LiteralPath (Join-Path $root 'Runtimes') -Directory -ErrorAction SilentlyContinue | Sort-Object Name -Descending)) {
			$rb = Join-Path $rt.FullName 'usr\bin'
			if ((Test-Path $rb) -and ($env:PATH -split ';') -notcontains $rb) { $env:PATH = "$rb;$env:PATH" }
			break
		}
		return $d
	}
	if ($Soft) { return $null }
	Fail 'не найден swiftc.exe (Swift для Windows): запусти setup.cmd -Swift или задай IPAB_SWIFT'
}

function Find-Sdk([switch]$Soft) {
	if ($env:IPAB_SDK) {
		if (-not (Test-Path $env:IPAB_SDK)) { if ($Soft) { return $null }; Fail "IPAB_SDK: нет $env:IPAB_SDK" }
		return (Resolve-Path $env:IPAB_SDK).ProviderPath
	}
	$best = $null; $bv = $null
	foreach ($d in Get-ChildItem (Join-Path $IPAB_HOME 'sdks') -Directory -Filter 'iPhoneOS*.sdk' -ErrorAction SilentlyContinue) {
		$v = $null
		if ([version]::TryParse(($d.Name -replace '^iPhoneOS|\.sdk$' -replace '^(\d+)$', '$1.0'), [ref]$v) -and ($null -eq $bv -or $v -gt $bv)) { $best = $d.FullName; $bv = $v }
	}
	if (-not $best) { if ($Soft) { return $null }; Fail "не найден iOS SDK в $IPAB_HOME\sdks, запусти setup.cmd" }
	$best
}

# SDK из git-репозитория приходит с CRLF, а swiftc не читает .swiftinterface с CRLF
# («error extracting version from module interface»). Переводим в LF один раз на SDK.
function Repair-SdkSwift([string]$SDK) {
	$mark = Join-Path $SDK 'usr\lib\swift\.ipab-lf'
	if (Test-Path -LiteralPath $mark) { return }
	Say 'SDK: готовлю модули Swift (один раз)'
	$n = 0
	foreach ($f in Get-ChildItem -LiteralPath $SDK -Recurse -File -Filter '*.swiftinterface' -ErrorAction SilentlyContinue) {
		$t = [IO.File]::ReadAllText($f.FullName)
		if ($t.IndexOf("`r") -ge 0) { [IO.File]::WriteAllText($f.FullName, $t.Replace("`r`n", "`n"), $Utf8); $n++ }
	}
	[IO.File]::WriteAllText($mark, "$n`n", $Utf8)
}

function Get-Signer([switch]$Soft) {
	$s = Join-Path $TC 'bin\ipasign.exe'
	if (Test-Path $s) { return $s }
	if ($Soft) { return $null }
	Fail "нет $s, запусти setup.cmd"
}

# аргумент для response-файла clang (GNU-кавычки)
function Quote-Arg([string]$a) {
	if ($a -notmatch '[\s"''\\#]' -and $a) { return $a }
	'"' + ($a -replace '\\', '\\' -replace '"', '\"') + '"'
}

# вывод компилятора: ошибки красным, предупреждения жёлтым, всё — в build.log
function Show-Output([string]$Text) {
	foreach ($l in $Text -split "`r?`n") {
		Log $l
		if ($l -match ':\s(fatal )?error:') { $script:nerr++; Write-Host $l -ForegroundColor Red }
		elseif ($l -match ':\swarning:') { $script:nwarn++; Write-Host $l -ForegroundColor Yellow }
		elseif ($l -match ':\snote:') { Write-Host $l -ForegroundColor DarkGray }
		else { Write-Host $l }
		if ($l -match 'undefined symbol: (\S+)') { $script:undef.Add($Matches[1]) }
	}
}

# Запускает задачи параллельно. Задача: @{ Label; Exe; Args; Rsp; Output }. Возвращает $true, если все успешны.
function Invoke-Jobs([object[]]$Jobs, [int]$Max) {
	$queue = New-Object Collections.Queue
	foreach ($j in $Jobs) { $queue.Enqueue($j) }
	$running = New-Object Collections.ArrayList
	$ok = $true
	while ($queue.Count -or $running.Count) {
		while ($ok -and $queue.Count -and $running.Count -lt $Max) {
			$j = $queue.Dequeue()
			Write-Host "  $($j.Label)"; Log "  $($j.Label)"
			$q = ($j.Args | ForEach-Object { Quote-Arg $_ })
			if ($script:verbose) { $v = "    $(Quote-Arg $j.Exe) $($q -join ' ')"; Write-Host $v -ForegroundColor DarkGray; Log $v }
			[IO.File]::WriteAllText($j.Rsp, ($q -join "`n"), $Utf8)
			$psi = New-Object Diagnostics.ProcessStartInfo
			$psi.FileName = $j.Exe
			$psi.Arguments = '"@' + $j.Rsp + '"'
			$psi.UseShellExecute = $false
			$psi.CreateNoWindow = $true
			$psi.RedirectStandardOutput = $true
			$psi.RedirectStandardError = $true
			$psi.StandardOutputEncoding = $Utf8
			$psi.StandardErrorEncoding = $Utf8
			$p = [Diagnostics.Process]::Start($psi)
			[void]$running.Add(@{ P = $p; Out = $p.StandardOutput.ReadToEndAsync(); Err = $p.StandardError.ReadToEndAsync(); Job = $j })
		}
		if (-not $running.Count) { break }
		$fin = $null
		foreach ($r in $running) { if ($r.P.HasExited) { $fin = $r; break } }
		if (-not $fin) { Start-Sleep -Milliseconds 15; continue }
		$fin.P.WaitForExit()
		$text = ($fin.Out.Result + $fin.Err.Result).TrimEnd()
		if ($text -and $fin.Job.Filter) { $text = (@($text -split "`r?`n" | Where-Object { $_ -notmatch $fin.Job.Filter }) -join "`n").TrimEnd() }
		if ($text) { Show-Output $text }
		if ($fin.P.ExitCode -ne 0) {
			$ok = $false
			Write-Host "  ^ не получилось: $($fin.Job.Label)" -ForegroundColor Red; Log "  ^ не получилось: $($fin.Job.Label)"
			if ($fin.Job.Output) { Remove-Item -LiteralPath $fin.Job.Output -ErrorAction SilentlyContinue }
		}
		$running.Remove($fin)
	}
	$ok
}

# зависимости из .d (формат make), который пишет clang -MMD
function Read-Deps([string]$Path) {
	$t = [IO.File]::ReadAllText($Path) -replace '\\\r?\n', ' '
	$i = $t.IndexOf(': ')
	if ($i -lt 0) { return @() }
	$t = $t.Substring($i + 2)
	foreach ($w in [regex]::Split($t, '(?<!\\)\s+')) {
		if ($w) { $w -replace '\\([ #])', '$1' -replace '\$\$', '$' }
	}
}

# подсказки по «undefined symbol» от линкера: какой фреймворк или библиотека забыты
function Show-LinkHints([hashtable]$C) {
	$fwByPrefix = [ordered]@{
		AVPlayerViewController = 'AVKit'; AV = 'AVFoundation'; CL = 'CoreLocation'; WK = 'WebKit'; MTK = 'MetalKit'; MTL = 'Metal'
		SKStore = 'StoreKit'; SKPayment = 'StoreKit'; SKProduct = 'StoreKit'; SK = 'SpriteKit'; SCN = 'SceneKit'; GLK = 'GLKit'
		UN = 'UserNotifications'; PH = 'Photos'; CI = 'CoreImage'; MK = 'MapKit'; GK = 'GameKit'; CM = 'CoreMotion'
		CB = 'CoreBluetooth'; CN = 'Contacts'; EK = 'EventKit'; SF = 'SafariServices'; LA = 'LocalAuthentication'
		AR = 'ARKit'; MP = 'MediaPlayer'; CK = 'CloudKit'; NE = 'NetworkExtension'; QL = 'QuickLook'; AS = 'AuthenticationServices'
		CT = 'CoreTelephony'; CA = 'QuartzCore'; VN = 'Vision'; ML = 'CoreML'; NW = 'Network'; GC = 'GameController'; PK = 'PencilKit'
		CH = 'CoreHaptics'; UT = 'UniformTypeIdentifiers'; WC = 'WatchConnectivity'; HK = 'HealthKit'; INInteraction = 'Intents'
	}
	$fnByPrefix = [ordered]@{
		_CG = 'CoreGraphics'; _CF = 'CoreFoundation'; _Sec = 'Security'; _AudioServices = 'AudioToolbox'; _AudioQueue = 'AudioToolbox'
		_AudioUnit = 'AudioToolbox'; _AudioComponent = 'AudioToolbox'; _ExtAudio = 'AudioToolbox'; _MTL = 'Metal'; _CT = 'CoreText'
		_CV = 'CoreVideo'; _CM = 'CoreMedia'; _VT = 'VideoToolbox'; _SC = 'SystemConfiguration'; _glGen = 'OpenGLES'; _gl = 'OpenGLES'
		_IOSurface = 'IOSurface'; _UIGraphics = 'UIKit'; _UIImage = 'UIKit'; _CC_ = 'CommonCrypto (входит в libSystem)'
	}
	$libByPrefix = [ordered]@{ _sqlite3 = 'sqlite3'; _deflate = 'z'; _inflate = 'z'; _compress = 'z'; _crc32 = 'z'; _xml = 'xml2'; _BZ2 = 'bz2'; _archive_ = 'archive' }
	$have = Split-Words "$($C.FRAMEWORKS) $($C.LIBS)"
	$tips = [ordered]@{}
	foreach ($s in $script:undef) {
		$s = $s.Trim("'", '"')
		if ($s -match '^_OBJC_(?:CLASS|METACLASS)_\$_(\w+)') {
			$cls = $Matches[1]
			foreach ($p in $fwByPrefix.Keys) { if ($cls.StartsWith($p) -and $fwByPrefix[$p] -notin $have) { $tips["FRAMEWORKS += $($fwByPrefix[$p])"] = 1; break } }
		} elseif ($s -match '^__Z|^_ZN|std::|__cxa_|operator new') {
			$tips['C++: символ из libc++ — есть .cpp/.mm, а линкуется как C? Проверь, что исходники C++ лежат в src\'] = 1
		} else {
			$hit = $false
			foreach ($p in $libByPrefix.Keys) { if ($s.StartsWith($p) -and $libByPrefix[$p] -notin $have) { $tips["LIBS += $($libByPrefix[$p])"] = 1; $hit = $true; break } }
			if (-not $hit) { foreach ($p in $fnByPrefix.Keys) { if ($s.StartsWith($p) -and $fnByPrefix[$p] -notin $have) { $tips["FRAMEWORKS += $($fnByPrefix[$p])"] = 1; break } } }
		}
	}
	if ($tips.Count) {
		Write-Host '  подсказка: похоже, не хватает в ipa.conf:' -ForegroundColor DarkYellow; Log '  подсказка:'
		foreach ($t in $tips.Keys) { Write-Host "    $t" -ForegroundColor DarkYellow; Log "    $t" }
	}
}

# ---------------------------------------------------------------- plist: чтение (XML и бинарный) и запись
function Esc([string]$s) { [Security.SecurityElement]::Escape($s) }

function ConvertFrom-PlistNode($n) {
	switch ($n.LocalName) {
		'dict' {
			$d = [ordered]@{}; $key = $null
			foreach ($c in $n.ChildNodes) {
				if ($c.NodeType -ne [Xml.XmlNodeType]::Element) { continue }
				if ($c.LocalName -eq 'key') { $key = $c.InnerText } else { $d[$key] = ConvertFrom-PlistNode $c }
			}
			return $d
		}
		'array' {
			$a = @(foreach ($c in $n.ChildNodes) { if ($c.NodeType -eq [Xml.XmlNodeType]::Element) { ConvertFrom-PlistNode $c } })
			return , $a
		}
		'string' { return $n.InnerText }
		'integer' { return [long]$n.InnerText }
		'real' { return [double]::Parse($n.InnerText, [Globalization.CultureInfo]::InvariantCulture) }
		'true' { return $true }
		'false' { return $false }
		'date' { return [datetime]::Parse($n.InnerText, [Globalization.CultureInfo]::InvariantCulture) }
		'data' { return , [Convert]::FromBase64String(($n.InnerText -replace '\s', '')) }
	}
	throw "неизвестный тип <$($n.LocalName)>"
}

function Read-PlistText([string]$Text, [string]$Label) {
	$s = New-Object Xml.XmlReaderSettings
	$s.DtdProcessing = [Xml.DtdProcessing]::Ignore
	$s.XmlResolver = $null
	$doc = New-Object Xml.XmlDocument
	try {
		$doc.Load([Xml.XmlReader]::Create((New-Object IO.StringReader($Text)), $s))
		$root = $doc.DocumentElement
		if ($root.LocalName -eq 'plist') { $root = @($root.ChildNodes | Where-Object { $_.NodeType -eq [Xml.XmlNodeType]::Element })[0] }
		return ConvertFrom-PlistNode $root
	} catch {
		$e = $_.Exception; while ($e.InnerException) { $e = $e.InnerException }
		Fail "${Label}: не читается как plist: $($e.Message)"
	}
}

function Read-BE([byte[]]$b, [long]$p, [int]$n) {
	if ($n -eq 8) { $x = New-Object byte[] 8; [Array]::Copy($b, $p, $x, 0, 8); [Array]::Reverse($x); return [BitConverter]::ToInt64($x, 0) }
	[long]$v = 0
	for ($i = 0; $i -lt $n; $i++) { $v = $v * 256 + $b[$p + $i] }
	$v
}

function Read-BPObj([long]$idx) {
	$b = $script:bp.B; $rs = $script:bp.Rs
	$p = $script:bp.Offs[$idx]; $m = $b[$p]; $hi = $m -shr 4; $lo = $m -band 15
	$len = $lo; $s = $p + 1
	if ($hi -in 4, 5, 6, 10, 13 -and $lo -eq 15) {
		$k = [int][Math]::Pow(2, $b[$p + 1] -band 15)
		$len = Read-BE $b ($p + 2) $k; $s = $p + 2 + $k
	}
	switch ($hi) {
		0 { if ($lo -eq 8) { return $false }; if ($lo -eq 9) { return $true }; return $null }
		1 { return Read-BE $b ($p + 1) ([int][Math]::Pow(2, $lo)) }
		2 {
			$k = [int][Math]::Pow(2, $lo); $x = New-Object byte[] $k; [Array]::Copy($b, $p + 1, $x, 0, $k); [Array]::Reverse($x)
			if ($k -eq 4) { return [double][BitConverter]::ToSingle($x, 0) }; return [BitConverter]::ToDouble($x, 0)
		}
		3 { $x = New-Object byte[] 8; [Array]::Copy($b, $p + 1, $x, 0, 8); [Array]::Reverse($x); return ([datetime]'2001-01-01').AddSeconds([BitConverter]::ToDouble($x, 0)) }
		4 { $x = New-Object byte[] $len; [Array]::Copy($b, $s, $x, 0, $len); return , $x }
		5 { return [Text.Encoding]::GetEncoding(28591).GetString($b, $s, $len) }
		6 { return [Text.Encoding]::BigEndianUnicode.GetString($b, $s, $len * 2) }
		8 { return Read-BE $b ($p + 1) ($lo + 1) }
		10 { $a = @(for ($i = 0; $i -lt $len; $i++) { Read-BPObj (Read-BE $b ($s + $i * $rs) $rs) }); return , $a }
		13 {
			$d = [ordered]@{}
			for ($i = 0; $i -lt $len; $i++) {
				$k = Read-BPObj (Read-BE $b ($s + $i * $rs) $rs)
				$d[[string]$k] = Read-BPObj (Read-BE $b ($s + ($len + $i) * $rs) $rs)
			}
			return $d
		}
	}
	throw "bplist: неизвестный тип 0x$('{0:x2}' -f $m)"
}

function Read-Plist([byte[]]$Bytes, [string]$Label) {
	if ($Bytes.Length -ge 8 -and [Text.Encoding]::ASCII.GetString($Bytes, 0, 8) -eq 'bplist00') {
		try {
			$t = $Bytes.Length - 32
			$os = $Bytes[$t + 6]; $rs = $Bytes[$t + 7]
			$cnt = Read-BE $Bytes ($t + 8) 8; $top = Read-BE $Bytes ($t + 16) 8; $tbl = Read-BE $Bytes ($t + 24) 8
			$offs = New-Object long[] $cnt
			for ($i = 0; $i -lt $cnt; $i++) { $offs[$i] = Read-BE $Bytes ($tbl + $i * $os) $os }
			$script:bp = @{ B = $Bytes; Offs = $offs; Rs = $rs }
			return Read-BPObj $top
		} catch { Fail "${Label}: битый бинарный plist ($($_.Exception.Message))" }
	}
	Read-PlistText ($Utf8.GetString($Bytes).TrimStart([char]0xFEFF)) $Label
}

function Write-PlistValue([Text.StringBuilder]$sb, $v, [string]$ind) {
	if ($v -is [Collections.IDictionary]) {
		if (-not $v.Count) { [void]$sb.Append("$ind<dict/>`n"); return }
		[void]$sb.Append("$ind<dict>`n")
		foreach ($k in $v.Keys) { [void]$sb.Append("$ind`t<key>$(Esc $k)</key>`n"); Write-PlistValue $sb $v[$k] "$ind`t" }
		[void]$sb.Append("$ind</dict>`n")
	} elseif ($v -is [byte[]]) {
		[void]$sb.Append("$ind<data>$([Convert]::ToBase64String($v))</data>`n")
	} elseif ($v -is [Collections.IList]) {
		if (-not $v.Count) { [void]$sb.Append("$ind<array/>`n"); return }
		[void]$sb.Append("$ind<array>`n")
		foreach ($x in $v) { Write-PlistValue $sb $x "$ind`t" }
		[void]$sb.Append("$ind</array>`n")
	} elseif ($v -is [bool]) {
		[void]$sb.Append("$ind<$(if ($v) { 'true' } else { 'false' })/>`n")
	} elseif ($v -is [int] -or $v -is [long] -or $v -is [int16] -or $v -is [uint32] -or $v -is [byte]) {
		[void]$sb.Append("$ind<integer>$v</integer>`n")
	} elseif ($v -is [double] -or $v -is [single] -or $v -is [decimal]) {
		[void]$sb.Append("$ind<real>$(([double]$v).ToString('R', [Globalization.CultureInfo]::InvariantCulture))</real>`n")
	} elseif ($v -is [datetime]) {
		[void]$sb.Append("$ind<date>$($v.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ'))</date>`n")
	} else {
		[void]$sb.Append("$ind<string>$(Esc ([string]$v))</string>`n")
	}
}

function ConvertTo-PlistXml($Root) {
	$sb = New-Object Text.StringBuilder
	[void]$sb.Append("<?xml version=`"1.0`" encoding=`"UTF-8`"?>`n<!DOCTYPE plist PUBLIC `"-//Apple//DTD PLIST 1.0//EN`" `"http://www.apple.com/DTDs/PropertyList-1.0.dtd`">`n<plist version=`"1.0`">`n")
	Write-PlistValue $sb $Root ''
	[void]$sb.Append("</plist>`n")
	$sb.ToString()
}

# ---------------------------------------------------------------- new
function ConvertTo-Latin([string]$s) {
	$map = @{
		'а' = 'a'; 'б' = 'b'; 'в' = 'v'; 'г' = 'g'; 'ґ' = 'g'; 'д' = 'd'; 'е' = 'e'; 'ё' = 'e'; 'є' = 'ye'; 'ж' = 'zh'; 'з' = 'z'
		'и' = 'i'; 'і' = 'i'; 'ї' = 'yi'; 'й' = 'y'; 'к' = 'k'; 'л' = 'l'; 'м' = 'm'; 'н' = 'n'; 'о' = 'o'; 'п' = 'p'; 'р' = 'r'
		'с' = 's'; 'т' = 't'; 'у' = 'u'; 'ў' = 'u'; 'ф' = 'f'; 'х' = 'kh'; 'ц' = 'ts'; 'ч' = 'ch'; 'ш' = 'sh'; 'щ' = 'shch'
		'ъ' = ''; 'ы' = 'y'; 'ь' = ''; 'э' = 'e'; 'ю' = 'yu'; 'я' = 'ya'; 'ł' = 'l'; 'ß' = 'ss'; 'ø' = 'o'; 'æ' = 'ae'
	}
	$sb = New-Object Text.StringBuilder
	foreach ($ch in $s.ToCharArray()) {
		$k = [string]$ch
		if ($map.ContainsKey($k)) {
			$t = $map[$k]
			if ($t -and [char]::IsUpper($ch)) { $t = $t.Substring(0, 1).ToUpperInvariant() + $t.Substring(1) }
			[void]$sb.Append($t)
		} else { [void]$sb.Append($ch) }
	}
	# остальная латиница с диакритикой: ą → a, é → e
	$d = $sb.ToString().Normalize([Text.NormalizationForm]::FormD)
	-join ($d.ToCharArray() | Where-Object { [Globalization.CharUnicodeInfo]::GetUnicodeCategory($_) -ne 'NonSpacingMark' })
}

function Cmd-New([string]$Dir, [string]$Kind = 'objc') {
	$Dir = Clean-Arg $Dir; $Kind = (Clean-Arg $Kind).ToLowerInvariant()
	if (-not $Kind) { $Kind = 'objc' }
	if (-not $Dir) { Fail 'укажи папку: ipab new <папка> [objc|swift|swiftui|c|cpp|dylib|tool]' }
	if ($Kind -notin 'objc', 'swift', 'swiftui', 'c', 'cpp', 'dylib', 'tool') {
		Fail "неизвестный шаблон: $Kind (objc | swift | swiftui | c | cpp | dylib | tool)"
	}
	$Dir = [IO.Path]::GetFullPath([IO.Path]::Combine((Get-Location).ProviderPath, $Dir))
	if (Test-Path -LiteralPath $Dir) { Fail "$Dir уже существует" }
	$orig = Split-Path $Dir -Leaf
	$name = ((ConvertTo-Latin $orig) -replace '[^A-Za-z0-9 _-]', '' -replace '\s+', ' ').Trim()
	if (-not $name) { $name = 'App' }
	$id = ($name -replace '[^A-Za-z0-9]', '').ToLowerInvariant()
	if (-not $id) { $id = 'app' }
	if ($id -match '^\d') { $id = "app$id" }
	$disp = if ($orig -cne $name) { "DISPLAY_NAME=`"$orig`"`n" } else { '' }
	New-Item -ItemType Directory -Force (Join-Path $Dir 'src') | Out-Null

	$type = switch ($Kind) { 'dylib' { 'dylib' } 'tool' { 'tool' } default { 'app' } }
	$fws = switch ($Kind) { 'tool' { 'Foundation' } 'swiftui' { 'Foundation UIKit SwiftUI' } default { 'Foundation UIKit' } }
	$minIos = if ($Kind -eq 'swiftui') { '16.0' } else { '15.0' }
	$conf = @"
# Проект ipab. Формат: KEY="value", работают `$PROJ, `$NAME и другие переменные.
TYPE="$type"                      # app | dylib | tool
NAME="$name"
$($disp)BUNDLE_ID="com.example.$id"
VERSION="1.0"
BUILD="1"
MIN_IOS="$minIos"
FRAMEWORKS="$fws"
LIBS=""                         # -lX, напр. "sqlite3 z"
CFLAGS=""
LDFLAGS=""
DEFINES=""                      # напр. "USE_FOO=1 BAR"
ICON=""                         # PNG/JPG, лучше 1024x1024; нужные размеры ipab нарежет сам
ENTITLEMENTS=""                 # напр. app.entitlements

# Ещё ключи (подробно в README):
#   ORIENTATIONS="portrait"   DEVICES="iphone"   STATUS_BAR="hidden"   FILE_SHARING="yes"
#   URL_SCHEMES="myapp"   BACKGROUND_MODES="audio"   ALLOW_HTTP="yes"   EMBED="lib/Foo.framework"
#   NSCameraUsageDescription="Нужна камера, чтобы сканировать QR"   (любой ключ NS*/UI*/LS* идёт в Info.plist)

"@
	if ($Kind -like 'swift*') { $conf += "SWIFTFLAGS=`"`"                    # доп. флаги swiftc, напр. `"-strict-concurrency=complete`"`n" }
	if ($Kind -eq 'dylib') { $conf += "FILTER=`"com.apple.springboard`"    # для твиков: в какие приложения грузить (пишется $name.plist)`n" }
	[IO.File]::WriteAllText((Join-Path $Dir 'ipa.conf'), ($conf -replace "`r`n", "`n"), $Utf8)
	[IO.File]::WriteAllText((Join-Path $Dir '.gitignore'), "build/`n", $Utf8)

	$files = [ordered]@{}
	switch ($Kind) {
		'objc' {
			$files['main.m'] = @'
#import <UIKit/UIKit.h>

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@end

@implementation AppDelegate
- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)opts {
	self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
	UIViewController *vc = [UIViewController new];
	vc.view.backgroundColor = UIColor.systemBackgroundColor;
	UILabel *l = [[UILabel alloc] initWithFrame:vc.view.bounds];
	l.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
	l.textAlignment = NSTextAlignmentCenter;
	l.text = @"Привет из ipab (ObjC)";
	[vc.view addSubview:l];
	self.window.rootViewController = vc;
	[self.window makeKeyAndVisible];
	return YES;
}
@end

int main(int argc, char *argv[]) {
	@autoreleasepool {
		return UIApplicationMain(argc, argv, nil, NSStringFromClass(AppDelegate.class));
	}
}
'@
		}
		'swift' {
			$files['AppDelegate.swift'] = @'
import UIKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
	var window: UIWindow?

	func application(_ application: UIApplication,
	                 didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
		let vc = UIViewController()
		vc.view.backgroundColor = .systemBackground
		let label = UILabel()
		label.text = "Привет из ipab (Swift)"
		label.textAlignment = .center
		label.frame = vc.view.bounds
		label.autoresizingMask = [.flexibleWidth, .flexibleHeight]
		vc.view.addSubview(label)

		window = UIWindow(frame: UIScreen.main.bounds)
		window?.rootViewController = vc
		window?.makeKeyAndVisible()
		return true
	}
}
'@
		}
		'swiftui' {
			$files['App.swift'] = @'
import SwiftUI

@main
struct MainApp: App {
	var body: some Scene {
		WindowGroup {
			ContentView()
		}
	}
}
'@
			$files['ContentView.swift'] = @'
import SwiftUI

struct ContentView: View {
	@State private var count = 0

	var body: some View {
		VStack(spacing: 24) {
			Image(systemName: "swift")
				.font(.system(size: 64))
				.foregroundStyle(.orange)
			Text("Привет из ipab (SwiftUI)")
				.font(.title2.bold())
			Button("Нажато: \(count)") { count += 1 }
				.buttonStyle(.borderedProminent)
				.tint(.orange)
		}
		.padding()
	}
}
'@
		}
		'c' {
			$files['main.c'] = @'
// Чистый C: UIKit через objc runtime.
#include <objc/runtime.h>
#include <objc/message.h>
#include <CoreFoundation/CoreFoundation.h>
#include <CoreGraphics/CoreGraphics.h>

extern int UIApplicationMain(int, char **, void *, CFStringRef);

#define MSG(ret, ...) ((ret (*)(id, SEL, ##__VA_ARGS__))objc_msgSend)
#define CLS(n) ((id)objc_getClass(n))
#define SEL_(n) sel_registerName(n)

static BOOL did_finish(id self, SEL _cmd, id app, id opts) {
	id screen = MSG(id)(CLS("UIScreen"), SEL_("mainScreen"));
	CGRect b = MSG(CGRect)(screen, SEL_("bounds"));
	id win = MSG(id, CGRect)(MSG(id)(CLS("UIWindow"), SEL_("alloc")), SEL_("initWithFrame:"), b);
	id vc = MSG(id)(MSG(id)(CLS("UIViewController"), SEL_("alloc")), SEL_("init"));
	id view = MSG(id)(vc, SEL_("view"));
	MSG(void, id)(view, SEL_("setBackgroundColor:"), MSG(id)(CLS("UIColor"), SEL_("systemIndigoColor")));
	MSG(void, id)(win, SEL_("setRootViewController:"), vc);
	MSG(void)(win, SEL_("makeKeyAndVisible"));
	object_setInstanceVariable(self, "window", win);
	return YES;
}

int main(int argc, char *argv[]) {
	Class c = objc_allocateClassPair(objc_getClass("UIResponder"), "AppDelegate", 0);
	class_addIvar(c, "window", sizeof(id), 3, "@");
	class_addMethod(c, SEL_("application:didFinishLaunchingWithOptions:"), (IMP)did_finish, "B@:@@");
	objc_registerClassPair(c);
	return UIApplicationMain(argc, argv, NULL, CFSTR("AppDelegate"));
}
'@
		}
		'cpp' {
			$files['core.hpp'] = @'
#pragma once
#include <string>
#include <vector>

// Логика на чистом C++ — её можно гонять и тестировать отдельно от UI.
std::string greeting(const std::vector<int> &numbers);
'@
			$files['core.cpp'] = @'
#include "core.hpp"
#include <numeric>

std::string greeting(const std::vector<int> &numbers) {
	int sum = std::accumulate(numbers.begin(), numbers.end(), 0);
	return "C++ посчитал: " + std::to_string(sum);
}
'@
			$files['main.mm'] = @'
// Objective-C++: UIKit и C++ в одном файле.
#import <UIKit/UIKit.h>
#include "core.hpp"

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@end

@implementation AppDelegate
- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)opts {
	self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
	UIViewController *vc = [UIViewController new];
	vc.view.backgroundColor = UIColor.systemBackgroundColor;
	UILabel *l = [[UILabel alloc] initWithFrame:vc.view.bounds];
	l.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
	l.textAlignment = NSTextAlignmentCenter;
	std::string s = greeting({1, 2, 3, 4, 5});
	l.text = [NSString stringWithUTF8String:s.c_str()];
	[vc.view addSubview:l];
	self.window.rootViewController = vc;
	[self.window makeKeyAndVisible];
	return YES;
}
@end

int main(int argc, char *argv[]) {
	@autoreleasepool {
		return UIApplicationMain(argc, argv, nil, NSStringFromClass(AppDelegate.class));
	}
}
'@
		}
		'dylib' {
			$files['tweak.m'] = @'
// Динамическая библиотека: грузится в чужое приложение (инъекция через Sideloadly/ESign
// или твик на джейлбрейке) и подменяет методы через objc runtime.
#import <UIKit/UIKit.h>
#import <objc/runtime.h>

// Подменить реализацию метода. Возвращает старую — её можно вызвать из новой.
static IMP swizzle(Class cls, SEL sel, IMP imp) {
	Method m = class_getInstanceMethod(cls, sel);
	if (!m) return NULL;
	return method_setImplementation(m, imp);
}

static IMP orig_viewDidAppear;
static void my_viewDidAppear(UIViewController *self, SEL _cmd, BOOL animated) {
	((void (*)(id, SEL, BOOL))orig_viewDidAppear)(self, _cmd, animated);
	NSLog(@"[tweak] показан %@", NSStringFromClass(self.class));
}

__attribute__((constructor)) static void init(void) {
	NSLog(@"[tweak] загружен в %@", NSBundle.mainBundle.bundleIdentifier);
	orig_viewDidAppear = swizzle(UIViewController.class, @selector(viewDidAppear:), (IMP)my_viewDidAppear);
}
'@
		}
		'tool' {
			$files['main.m'] = @'
// Консольная утилита для iOS (джейлбрейк, TrollStore, ssh на устройство).
#import <Foundation/Foundation.h>
#include <stdio.h>

int main(int argc, char *argv[]) {
	@autoreleasepool {
		printf("ipab tool: %s\n", NSProcessInfo.processInfo.operatingSystemVersionString.UTF8String);
		for (int i = 1; i < argc; i++) printf("  arg %d: %s\n", i, argv[i]);
	}
	return 0;
}
'@
		}
	}
	foreach ($f in $files.Keys) {
		[IO.File]::WriteAllText((Join-Path $Dir "src\$f"), ($files[$f] -replace "`r`n", "`n") + "`n", $Utf8)
	}
	Say "создан $Dir ($Kind). Сборка: ipab build `"$Dir`""
	if ($orig -cne $name -and $type -eq 'app') { Write-Host "   NAME=$name (латиница для имени файла), под иконкой будет «$orig»" }
	elseif ($orig -cne $name) { Write-Host "   NAME=$name (латиница для имени файла)" }
}

# ---------------------------------------------------------------- Info.plist
function Get-InfoPlist([hashtable]$C, [string]$SdkVer, [string]$Proj) {
	$custom = Join-Path $Proj 'Info.plist'
	if (Test-Path -LiteralPath $custom) {
		# свой Info.plist: подставляем переменные в стиле Xcode, $(PRODUCT_BUNDLE_IDENTIFIER) и т.п.
		$sub = @{
			PRODUCT_BUNDLE_IDENTIFIER = $C.BUNDLE_ID; EXECUTABLE_NAME = $C.NAME; PRODUCT_NAME = $C.NAME; TARGET_NAME = $C.NAME
			MARKETING_VERSION = $C.VERSION; CURRENT_PROJECT_VERSION = $C.BUILD; DEVELOPMENT_LANGUAGE = 'en'
			IPHONEOS_DEPLOYMENT_TARGET = $C.MIN_IOS; PRODUCT_BUNDLE_PACKAGE_TYPE = 'APPL'; PRODUCT_MODULE_NAME = ($C.NAME -replace '\W', '_')
		}
		$t = [regex]::Replace([IO.File]::ReadAllText($custom), '\$\((\w+)(?::[^)]*)?\)|\$\{(\w+)\}', {
				param($m)
				$k = if ($m.Groups[1].Success) { $m.Groups[1].Value } else { $m.Groups[2].Value }
				if ($sub.ContainsKey($k)) { Esc $sub[$k] } elseif ($C.ContainsKey($k)) { Esc $C[$k] } else { $m.Value }
			})
		$d = Read-PlistText $t 'Info.plist'
		if ($d -isnot [Collections.IDictionary]) { Fail 'Info.plist: корень должен быть <dict>' }
		if ($d.CFBundleExecutable -and $d.CFBundleExecutable -ne $C.NAME) { Warn "Info.plist: CFBundleExecutable=$($d.CFBundleExecutable), а бинарь называется $($C.NAME): приложение не запустится" }
		if (-not $d.CFBundleExecutable) { $d.CFBundleExecutable = $C.NAME }
		return $d
	}

	$orient = {
		param($list)
		$r = @(foreach ($o in $list) {
				if ($C.ORIENTATIONS -eq 'portrait' -and $o -notlike 'Portrait*') { continue }
				if ($C.ORIENTATIONS -eq 'landscape' -and $o -notlike 'Landscape*') { continue }
				"UIInterfaceOrientation$o"
			})
		, $r
	}
	$disp = if ($C.DISPLAY_NAME) { $C.DISPLAY_NAME } else { $C.NAME }
	$d = [ordered]@{}
	$d.CFBundleDevelopmentRegion = 'en'
	$d.CFBundleExecutable = $C.NAME
	$d.CFBundleIdentifier = $C.BUNDLE_ID
	$d.CFBundleInfoDictionaryVersion = '6.0'
	$d.CFBundleName = $C.NAME
	$d.CFBundleDisplayName = $disp
	$d.CFBundlePackageType = 'APPL'
	$d.CFBundleShortVersionString = $C.VERSION
	$d.CFBundleVersion = $C.BUILD
	$d.CFBundleSupportedPlatforms = @('iPhoneOS')
	$d.DTPlatformName = 'iphoneos'
	$d.DTSDKName = "iphoneos$SdkVer"
	$d.DTPlatformVersion = $SdkVer
	$d.MinimumOSVersion = $C.MIN_IOS
	$d.LSRequiresIPhoneOS = $true
	$d.UIDeviceFamily = @(switch ($C.DEVICES) { 'iphone' { 1 } 'ipad' { 2 } default { 1; 2 } })
	$d.UIRequiredDeviceCapabilities = @('arm64')
	$d.UILaunchScreen = [ordered]@{}
	$d.UIApplicationSupportsIndirectInputEvents = $true
	$d.UISupportedInterfaceOrientations = & $orient @('Portrait', 'LandscapeLeft', 'LandscapeRight')
	$d['UISupportedInterfaceOrientations~ipad'] = & $orient @('Portrait', 'PortraitUpsideDown', 'LandscapeLeft', 'LandscapeRight')
	# iPad без всех ориентаций обязан быть полноэкранным (иначе нет Split View и ругается установка)
	if ($C.ORIENTATIONS) { $d.UIRequiresFullScreen = $true }
	if ($C.ICON) {
		# без Assets.car иконки ищутся по CFBundleIconFiles (имя без @2x/@3x и .png)
		$d.CFBundleIcons = [ordered]@{ CFBundlePrimaryIcon = [ordered]@{ CFBundleIconFiles = @('AppIcon60x60') } }
		$d['CFBundleIcons~ipad'] = [ordered]@{ CFBundlePrimaryIcon = [ordered]@{ CFBundleIconFiles = @('AppIcon60x60', 'AppIcon76x76', 'AppIcon83.5x83.5') } }
	}
	if (Test-Yes $C.FILE_SHARING) { $d.UIFileSharingEnabled = $true; $d.LSSupportsOpeningDocumentsInPlace = $true }
	if ($C.STATUS_BAR -eq 'hidden') { $d.UIStatusBarHidden = $true; $d.UIViewControllerBasedStatusBarAppearance = $false }
	elseif ($C.STATUS_BAR -in 'light', 'dark') {
		$d.UIStatusBarStyle = if ($C.STATUS_BAR -eq 'light') { 'UIStatusBarStyleLightContent' } else { 'UIStatusBarStyleDarkContent' }
		$d.UIViewControllerBasedStatusBarAppearance = $false
	}
	if (Test-Yes $C.ALLOW_HTTP) { $d.NSAppTransportSecurity = [ordered]@{ NSAllowsArbitraryLoads = $true } }
	if ($C.URL_SCHEMES) { $d.CFBundleURLTypes = @([ordered]@{ CFBundleURLName = $C.BUNDLE_ID; CFBundleURLSchemes = @(Split-Words $C.URL_SCHEMES) }) }
	if ($C.BACKGROUND_MODES) { $d.UIBackgroundModes = @(Split-Words $C.BACKGROUND_MODES) }

	# SwiftUI (App/WindowGroup) работает через сцены, как в шаблоне Xcode
	if ($C.SWIFTUI) { $d.UIApplicationSceneManifest = [ordered]@{ UIApplicationSupportsMultipleScenes = $true } }

	# любой ключ Info.plist прямо в ipa.conf: NSCameraUsageDescription="...", UIRequiresPersistentWiFi="yes"
	foreach ($k in @($C.Keys | Sort-Object)) {
		if ($k -cnotmatch '^(NS|UI|LS|ITS|GK|MK|WK)[A-Z]\w*$|^CFBundle[A-Z]\w*$') { continue }
		$v = $C[$k]
		if ($v -match '^(yes|true)$') { $v = $true } elseif ($v -match '^(no|false)$') { $v = $false }
		$d[$k] = $v
	}

	# Info.extra.plist: свои ключи поверх сгенерированных (целый plist или просто пары <key>…)
	$extraFile = Join-Path $Proj 'Info.extra.plist'
	if (Test-Path -LiteralPath $extraFile) {
		$t = [IO.File]::ReadAllText($extraFile).Trim()
		if ($t -notmatch '<plist|^(<\?xml[^>]*\?>\s*)?(<!DOCTYPE[^>]*>\s*)?<dict') { $t = "<dict>$t</dict>" }
		$x = Read-PlistText $t 'Info.extra.plist'
		if ($x -isnot [Collections.IDictionary]) { Fail 'Info.extra.plist: нужен <dict> с ключами' }
		foreach ($k in $x.Keys) { $d[$k] = $x[$k] }
	}
	$d
}

# ---------------------------------------------------------------- иконка
function Write-Icons([string]$Src, [string]$OutDir) {
	$stamp = Join-Path $OutDir 'source.stamp'
	$fi = New-Object IO.FileInfo($Src)
	$fp = "$($fi.FullName)|$($fi.Length)|$($fi.LastWriteTimeUtc.Ticks)|2"
	$sizes = [ordered]@{
		'AppIcon60x60@2x' = 120; 'AppIcon60x60@3x' = 180; 'AppIcon76x76' = 76; 'AppIcon76x76@2x' = 152; 'AppIcon83.5x83.5@2x' = 167
	}
	if ((Test-Path -LiteralPath $stamp) -and [IO.File]::ReadAllText($stamp) -eq $fp) { return @($sizes.Keys | ForEach-Object { Join-Path $OutDir "$_.png" }) }
	Add-Type -AssemblyName System.Drawing
	New-Item -ItemType Directory -Force $OutDir | Out-Null
	$ms = New-Object IO.MemoryStream(, [IO.File]::ReadAllBytes($Src))
	try { $img = [Drawing.Image]::FromStream($ms) } catch { Fail "ICON: $Src не картинка (нужен PNG или JPG)" }
	if ($img.Width -ne $img.Height) { Warn "иконка $($img.Width)x$($img.Height) не квадратная, будет растянута" }
	if ($img.Width -lt 180) { Warn "иконка всего $($img.Width)px, на экране будет мыльной (лучше 1024x1024)" }
	foreach ($n in $sizes.Keys) {
		$s = $sizes[$n]
		$bmp = New-Object Drawing.Bitmap($s, $s, [Drawing.Imaging.PixelFormat]::Format32bppArgb)
		$g = [Drawing.Graphics]::FromImage($bmp)
		$g.InterpolationMode = [Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
		$g.PixelOffsetMode = [Drawing.Drawing2D.PixelOffsetMode]::HighQuality
		$g.SmoothingMode = [Drawing.Drawing2D.SmoothingMode]::HighQuality
		$g.CompositingQuality = [Drawing.Drawing2D.CompositingQuality]::HighQuality
		$attr = New-Object Drawing.Imaging.ImageAttributes
		$attr.SetWrapMode([Drawing.Drawing2D.WrapMode]::TileFlipXY)   # без светлой каймы по краям
		$g.DrawImage($img, (New-Object Drawing.Rectangle(0, 0, $s, $s)), 0, 0, $img.Width, $img.Height, [Drawing.GraphicsUnit]::Pixel, $attr)
		$g.Dispose()
		$bmp.Save((Join-Path $OutDir "$n.png"), [Drawing.Imaging.ImageFormat]::Png)
		$bmp.Dispose()
	}
	$img.Dispose(); $ms.Dispose()
	[IO.File]::WriteAllText($stamp, $fp)
	@($sizes.Keys | ForEach-Object { Join-Path $OutDir "$_.png" })
}

# ---------------------------------------------------------------- копирование в бандл
# копирует, если файл изменился (время или размер), и запоминает путь: всё, что не запомнено, потом удаляется
function Sync-Item([string]$Src, [string]$Dst, [hashtable]$Keep) {
	if (Test-Path -LiteralPath $Src -PathType Container) {
		New-Item -ItemType Directory -Force $Dst | Out-Null
		$Keep[$Dst] = 1
		foreach ($e in Get-ChildItem -LiteralPath $Src -Force) { Sync-Item $e.FullName (Join-Path $Dst $e.Name) $Keep }
		return
	}
	$Keep[$Dst] = 1
	$s = New-Object IO.FileInfo($Src); $d = New-Object IO.FileInfo($Dst)
	if (-not $d.Exists -or $s.LastWriteTimeUtc -ne $d.LastWriteTimeUtc -or $s.Length -ne $d.Length) {
		New-Item -ItemType Directory -Force (Split-Path $Dst) | Out-Null
		[IO.File]::Copy($Src, $Dst, $true)
	}
}

function Remove-Stale([string]$Root, [hashtable]$Keep) {
	foreach ($f in @(Get-ChildItem -LiteralPath $Root -Recurse -Force -File)) {
		if (-not $Keep.ContainsKey($f.FullName)) { Remove-Item -LiteralPath $f.FullName -Force; Log "  удалён старый файл: $($f.FullName.Substring($Root.Length + 1))" }
	}
	foreach ($d in @(Get-ChildItem -LiteralPath $Root -Recurse -Force -Directory | Sort-Object { $_.FullName.Length } -Descending)) {
		if (-not $Keep.ContainsKey($d.FullName) -and -not (Get-ChildItem -LiteralPath $d.FullName -Force)) { Remove-Item -LiteralPath $d.FullName -Force }
	}
}

# отпечаток файла или папки: меняется, если что-то внутри изменилось
function Get-Fingerprint([string]$Path) {
	$items = if (Test-Path -LiteralPath $Path -PathType Container) { @(Get-ChildItem -LiteralPath $Path -Recurse -Force -File) } else { @(Get-Item -LiteralPath $Path) }
	($items | Sort-Object FullName | ForEach-Object { "$($_.FullName)|$($_.Length)|$($_.LastWriteTimeUtc.Ticks)" }) -join "`n"
}

# ---------------------------------------------------------------- .ipa (zip с unix-правами)
function Write-Ipa([string]$PayloadDir, [string]$Ipa, [bool]$Best) {
	Add-Type -AssemblyName System.IO.Compression
	$level = if ($Best) { [IO.Compression.CompressionLevel]::Optimal } else { [IO.Compression.CompressionLevel]::Fastest }
	$tmp = "$Ipa.tmp"
	try {
		$fs = [IO.File]::Open($tmp, [IO.FileMode]::Create)
		$zip = New-Object IO.Compression.ZipArchive($fs, [IO.Compression.ZipArchiveMode]::Create, $false, [Text.Encoding]::UTF8)
		$base = Split-Path $PayloadDir
		$attr = { param($m) [BitConverter]::ToInt32([BitConverter]::GetBytes([uint32]([uint64]$m * 65536)), 0) }
		$items = @(Get-Item -LiteralPath $PayloadDir) + @(Get-ChildItem -LiteralPath $PayloadDir -Recurse -Force) | Sort-Object FullName
		foreach ($it in $items) {
			$rel = $it.FullName.Substring($base.Length + 1) -replace '\\', '/'
			if ($it.PSIsContainer) {
				$e = $zip.CreateEntry("$rel/")
				$e.ExternalAttributes = (& $attr 0x41ED) -bor 0x10   # drwxr-xr-x + MS-DOS directory
				continue
			}
			$e = $zip.CreateEntry($rel, $level)
			$e.LastWriteTime = $it.LastWriteTime
			$mode = if (Test-MachO $it.FullName) { 0x81ED } else { 0x81A4 }   # rwxr-xr-x для всех Mach-O, остальное rw-r--r--
			$e.ExternalAttributes = & $attr $mode
			$w = $e.Open(); $r = [IO.File]::OpenRead($it.FullName)
			$r.CopyTo($w); $r.Dispose(); $w.Dispose()
		}
		$zip.Dispose(); $fs.Dispose()

		# "version made by": хост 3 (Unix), иначе распаковщики игнорируют права из ExternalAttributes
		$b = [IO.File]::ReadAllBytes($tmp)
		$eocd = -1
		for ($i = $b.Length - 22; $i -ge [Math]::Max(0, $b.Length - 65557); $i--) {
			if ($b[$i] -eq 0x50 -and $b[$i + 1] -eq 0x4b -and $b[$i + 2] -eq 5 -and $b[$i + 3] -eq 6) { $eocd = $i; break }
		}
		if ($eocd -lt 0) { Fail 'zip: не найден конец центрального каталога' }
		$cnt = [BitConverter]::ToUInt16($b, $eocd + 10)
		$p = [int][BitConverter]::ToUInt32($b, $eocd + 16)
		for ($k = 0; $k -lt $cnt; $k++) {
			if ([BitConverter]::ToUInt32($b, $p) -ne 0x02014b50) { Fail 'zip: битый центральный каталог' }
			$b[$p + 5] = 3
			if ($b[$p + 4] -lt 20) { $b[$p + 4] = 20 }
			$p += 46 + [BitConverter]::ToUInt16($b, $p + 28) + [BitConverter]::ToUInt16($b, $p + 30) + [BitConverter]::ToUInt16($b, $p + 32)
		}
		[IO.File]::WriteAllBytes($Ipa, $b)
		Remove-Item -LiteralPath $tmp
	} catch {
		if ($zip) { try { $zip.Dispose() } catch { } }
		if ($fs) { $fs.Dispose() }
		Remove-Item -LiteralPath $tmp -ErrorAction SilentlyContinue
		Fail "не записать $Ipa`: $($_.Exception.Message) (файл открыт в другой программе?)"
	}
}

# ---------------------------------------------------------------- build
function Parse-BuildArgs([string[]]$ArgList) {
	$o = @{ Release = $false; NoBump = $false; Clean = $false; Tipa = $false; Verbose = $false; Proj = '.'; Compdb = $false }
	$projSet = $false
	foreach ($a0 in $ArgList) {
		$a = Clean-Arg $a0
		if (-not $a) { continue }
		switch -Regex ($a) {
			'^(--release|-r|-release)$' { $o.Release = $true; break }
			'^--no-bump$' { $o.NoBump = $true; break }
			'^--clean$' { $o.Clean = $true; break }
			'^--tipa$' { $o.Tipa = $true; break }
			'^(-v|--verbose)$' { $o.Verbose = $true; break }
			'^--compdb$' { $o.Compdb = $true; break }
			'^-' { Fail "неизвестный флаг $a (есть: --release --no-bump --clean --tipa -v)" }
			default { if ($projSet) { Fail "две папки проекта: $($o.Proj) и $a" }; $o.Proj = $a; $projSet = $true }
		}
	}
	$o
}

function Cmd-Build([string[]]$ArgList) {
	$sw = [Diagnostics.Stopwatch]::StartNew()
	$opt = Parse-BuildArgs $ArgList
	$release = $opt.Release
	$script:verbose = $opt.Verbose
	$C = Load-Project $opt.Proj
	$PROJ = $C.PROJ; $NAME = $C.NAME; $TYPE = $C.TYPE

	$SDK = Find-Sdk
	$LLVM = Find-Llvm
	$env:PATH = "$LLVM;$env:PATH"
	$CC = Join-Path $LLVM 'clang.exe'; $CXX = Join-Path $LLVM 'clang++.exe'
	$jobsN = if ($env:IPAB_JOBS -match '^\d+$' -and [int]$env:IPAB_JOBS -gt 0) { [int]$env:IPAB_JOBS } else { [Environment]::ProcessorCount }

	$B = Join-Path $PROJ 'build'
	New-Item -ItemType Directory -Force $B | Out-Null
	if (-not $opt.Compdb) { $script:logPath = Join-Path $B 'build.log' }
	$mode = if ($release) { 'release' } else { 'debug' }
	if ($opt.Clean) {
		foreach ($x in 'obj', 'Payload', 'gen') { $p = Join-Path $B $x; if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Recurse -Force } }
	}
	if ($release -and -not $opt.NoBump) {
		if ($env:IPAB_VERSION) { $C.VERSION = $env:IPAB_VERSION }
		elseif ($C.VERSION -match '^(.*\D)?(\d+)$') { $C.VERSION = "$($Matches[1])$([long]$Matches[2] + 1)" }
		if ($C.BUILD -match '^(.*\D)?(\d+)$') { $C.BUILD = "$($Matches[1])$([long]$Matches[2] + 1)" }
	} elseif ($release -and $env:IPAB_VERSION) { $C.VERSION = $env:IPAB_VERSION }

	$OBJ = Join-Path $B "obj\$mode"
	$GEN = Join-Path $B 'gen'
	New-Item -ItemType Directory -Force $OBJ, $GEN, (Join-Path $CACHE 'rt'), (Join-Path $CACHE 'clang') | Out-Null

	# --- исходники
	$srcDir = Join-Path $PROJ 'src'
	$all = @(Get-ChildItem -LiteralPath $srcDir -Recurse -File -ErrorAction SilentlyContinue |
		Where-Object { $_.Extension -in '.c', '.m', '.mm', '.cpp', '.cc', '.cxx', '.c++', '.swift' } |
		ForEach-Object { $_.FullName.Substring($PROJ.Length + 1) })
	[Array]::Sort($all, [StringComparer]::Ordinal)
	$swift = @($all | Where-Object { $_ -like '*.swift' })
	$srcs = @($all | Where-Object { $_ -notlike '*.swift' })
	if (-not $srcs.Count -and -not $swift.Count) { Fail "в $srcDir нет исходников (.swift .c .m .mm .cpp .cc .cxx)" }
	$hasCxx = [bool]($srcs | Where-Object { $_ -match '\.(mm|cpp|cc|cxx|c\+\+)$' })
	$hdrs = @(Get-ChildItem -LiteralPath $srcDir -Recurse -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -in '.storyboard', '.xib' })
	if ($hdrs.Count) { Warn "storyboard/xib не компилируются (нет ibtool): $($hdrs.Name -join ', '). UI придётся делать кодом" }

	$TGT = @('-target', "arm64-apple-ios$($C.MIN_IOS)", '-isysroot', $SDK)
	$OPTL = if ($release) { @('-Os') } else { @('-O0') }
	$LDX = if ($release) { @('-Wl,-dead_strip', '-Wl,-x') } else { @() }
	$cflags = Split-Words $C.CFLAGS
	$defs = @(if ($release) { '-DNDEBUG' } else { '-DDEBUG=1' })
	foreach ($x in Split-Words $C.DEFINES) { $defs += "-D$x" }
	$incs = @("-I$srcDir", "-I$GEN")
	if (Test-Path -LiteralPath (Join-Path $PROJ 'include') -PathType Container) { $incs += '-I' + (Join-Path $PROJ 'include') }
	foreach ($x in Split-Words $C.INCLUDES) {
		$p = Join-Path $PROJ $x
		if (-not (Test-Path -LiteralPath $p -PathType Container)) { Warn "INCLUDES: нет папки $x" }
		$incs += "-I$p"
	}
	if ($C.PCH) {
		$pch = Join-Path $PROJ $C.PCH
		if (-not (Test-Path -LiteralPath $pch)) { Fail "нет $($C.PCH) (PCH)" }
		$incs += '-include', $pch
	}
	$BASE = $TGT + $OPTL + $incs + $defs
	# флаги по языкам (CFLAGS из ipa.conf идут после них и могут переопределить, напр. -std=)
	# C/ObjC — с модулями clang (кэш общий). C++/ObjC++ — без: в C++20 clang с -fmodules не видит методы
	# из категорий ObjC ([NSString stringWithUTF8String:] и т.п.). libc++ берётся только из SDK, не из MSYS2.
	$ARCF = if ($C.ARC -match '^(no|off|0|false)$') { '-fno-objc-arc' } else { '-fobjc-arc' }
	$MODS = @('-fmodules', "-fmodules-cache-path=$CACHE\clang")
	$CXXINC = @('-nostdinc++', '-isystem', "$SDK\usr\include\c++\v1")
	$LANG_C = $MODS + @('-std=gnu17')
	$LANG_M = $MODS + @($ARCF)
	$LANG_MM = @($ARCF, '-std=gnu++20') + $CXXINC
	$LANG_CXX = @('-std=gnu++20') + $CXXINC
	$noArc = @(Split-Words $C.NO_ARC)

	# --- библиотеки: FRAMEWORKS, LIBS, lib\*.a, EMBED
	$fw = @(); foreach ($x in Split-Words $C.FRAMEWORKS) { $fw += '-framework', $x }
	$libDir = Join-Path $PROJ 'lib'
	$libA = @()
	if (Test-Path -LiteralPath $libDir -PathType Container) {
		$fw += "-L$libDir", "-F$libDir"
		$libA = @(Get-ChildItem -LiteralPath $libDir -Filter '*.a' -File | ForEach-Object { $_.FullName })
	}
	foreach ($x in Split-Words $C.LIBS) { $fw += "-l$x" }
	$embeds = @()
	foreach ($x in Split-Words $C.EMBED) {
		$p = Join-Path $PROJ $x
		if (-not (Test-Path -LiteralPath $p)) { Fail "нет $x (EMBED)" }
		$leaf = Split-Path $p -Leaf
		if ($leaf -like '*.framework') {
			$bin = Join-Path $p ($leaf -replace '\.framework$')
			if (-not (Test-Path -LiteralPath $bin)) { Fail "EMBED: в $x нет бинаря $($leaf -replace '\.framework$')" }
			$fw += '-F' + (Split-Path $p), '-framework', ($leaf -replace '\.framework$')
		} elseif ($leaf -like '*.dylib') {
			$bin = $p; $fw += $p
		} else { Fail "EMBED: $x не .framework и не .dylib" }
		$embeds += @{ Src = $p; Leaf = $leaf; Bin = $bin }
	}
	$ent = if ($C.ENTITLEMENTS) { Join-Path $PROJ $C.ENTITLEMENTS } else { '' }
	if ($ent -and -not (Test-Path -LiteralPath $ent)) { Fail "нет $($C.ENTITLEMENTS) (ENTITLEMENTS)" }

	# stamp-файлы: сменил флаги в ipa.conf — пересоберётся только то, что они затрагивают
	$cstamp = Join-Path $OBJ 'cflags.stamp'; $lstamp = Join-Path $OBJ 'ldflags.stamp'
	if (-not $opt.Compdb) {
		[void](Write-IfChanged $cstamp (($CC, $CXX) + $BASE + $cflags + @('|') + $LANG_C + @('|') + $LANG_M + @('|') + $LANG_MM + @('|') + $LANG_CXX + @('|') + $noArc -join "`n"))
		[void](Write-IfChanged $lstamp "$TYPE $SDK $($TGT -join ' ') $LDX $($fw -join ' ') $($C.LDFLAGS) $ent $($C.BUNDLE_ID) $($C.INSTALL_NAME)`n$($srcs -join "`n")`n$($swift -join "`n")`n$($libA -join "`n")`n")
	}

	# рантайм-заглушка (__isPlatformVersionAtLeast), собирается один раз на SDK
	$rtSrc = Join-Path $IPAB_HOME 'runtime\availability.c'
	$RT = Join-Path $CACHE ("rt\availability-" + (Split-Path $SDK -Leaf) + '.o')
	$jobs = @()
	if ((Get-Mtime $RT) -eq [long]::MaxValue -or (Get-Mtime $rtSrc) -gt (Get-Mtime $RT)) {
		$jobs += @{ Label = 'CC     runtime/availability.c'; Exe = $CC; Rsp = "$RT.rsp"; Output = $RT
			Args = @('-target', 'arm64-apple-ios12.0', '-isysroot', $SDK, '-O2', '-c', $rtSrc, '-o', $RT) }
	}

	$what = switch ($TYPE) { 'dylib' { 'dylib' } 'tool' { 'утилита' } default { 'приложение' } }
	$langs = @(); if ($swift.Count) { $langs += "Swift $($swift.Count)" }; if ($srcs.Count) { $langs += "C/ObjC $($srcs.Count)" }
	if (-not $opt.Compdb) { Say "сборка $NAME ($what, $mode): исходников $($langs -join ', '), потоков $jobsN" }

	# --- Swift: весь модуль одним вызовом swiftc (-wmo) в один .o, до C/ObjC: им нужен сгенерированный <модуль>-Swift.h
	$objs = @(); $compdb = @()
	$C.SWIFTUI = $false
	if ($swift.Count) {
		$SWB = Find-Swift
		$SWIFTC = Join-Path $SWB 'swiftc.exe'
		Repair-SdkSwift $SDK
		$mv = [version]($C.MIN_IOS -replace '^(\d+)$', '$1.0')
		if ($mv -lt [version]'12.2') { Fail "MIN_IOS=$($C.MIN_IOS): Swift-рантайм есть в iOS только с 12.2 (поставь MIN_IOS=`"15.0`")" }
		$C.SWIFTUI = [bool]($swift | Where-Object { [IO.File]::ReadAllText((Join-Path $PROJ $_)) -match '(?m)^\s*(@\w+\s+)*import\s+SwiftUI\b' })
		if ($C.SWIFTUI -and $mv -lt [version]'13.0') { Fail "MIN_IOS=$($C.MIN_IOS): SwiftUI есть только с iOS 13 (а App/@main — с 14)" }
		if ($mv -lt [version]'15.0') { Warn "MIN_IOS=$($C.MIN_IOS): async/await и Task в Swift работают только с iOS 15" }
		$mod = $NAME -replace '\W', '_'
		if ($mod -match '^\d') { $mod = "_$mod" }
		$SDIR = Join-Path $OBJ 'swift'
		New-Item -ItemType Directory -Force $SDIR, (Join-Path $CACHE 'swift') | Out-Null
		$SO = Join-Path $SDIR 'module.o'
		$objs += $SO
		$sargs = @('-target', "arm64-apple-ios$($C.MIN_IOS)", '-sdk', $SDK, '-module-name', $mod,
			'-module-cache-path', "$CACHE\swift", '-runtime-compatibility-version', 'none', '-diagnostic-style', 'llvm',
			'-wmo')
		$sargs += if ($release) { '-O' } else { '-Onone', '-D', 'DEBUG' }
		if ($TYPE -eq 'dylib' -or -not ($swift | Where-Object { (Split-Path $_ -Leaf) -eq 'main.swift' })) { $sargs += '-parse-as-library' }
		foreach ($x in Split-Words $C.DEFINES) { $sargs += '-D', ($x -replace '=.*$'), '-Xcc', "-D$x" }
		foreach ($x in $incs) { if ($x -clike '-I*') { $sargs += $x, '-Xcc', $x } }
		foreach ($x in $fw) { if ($x -clike '-F*') { $sargs += $x } }
		$bh = if ($C.SWIFT_BRIDGING_HEADER) { Join-Path $PROJ $C.SWIFT_BRIDGING_HEADER } else {
			@(Get-ChildItem -LiteralPath $srcDir -Recurse -File -Filter '*-Bridging-Header.h' -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName })[0]
		}
		if ($bh) {
			if (-not (Test-Path -LiteralPath $bh)) { Fail "нет $($C.SWIFT_BRIDGING_HEADER) (SWIFT_BRIDGING_HEADER)" }
			$sargs += '-import-objc-header', $bh
		}
		if ($srcs | Where-Object { $_ -match '\.mm?$' }) { $sargs += '-emit-objc-header-path', (Join-Path $GEN "$mod-Swift.h") }
		$sargs += Split-Words $C.SWIFTFLAGS
		$sfiles = @($swift | ForEach-Object { Join-Path $PROJ $_ })
		$sargs += $sfiles + @('-c', '-o', $SO)
		if (-not $opt.Compdb) {
			$sstamp = Join-Path $SDIR 'swiftflags.stamp'
			[void](Write-IfChanged $sstamp (@($SWIFTC) + $sargs -join "`n"))
			$st = Get-Mtime $SO
			$need = $st -eq [long]::MaxValue -or (Get-Mtime $sstamp) -gt $st
			if (-not $need) {
				$deps = $sfiles + @(Get-ChildItem -LiteralPath $srcDir -Recurse -File -Filter '*.h' -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName })
				foreach ($x in $deps) { if ((Get-Mtime $x) -gt $st) { $need = $true; break } }
			}
			if ($need) {
				if (-not (Get-ChildItem -LiteralPath (Join-Path $CACHE 'swift') -Filter 'Swift-*' -ErrorAction SilentlyContinue)) {
					Write-Host '  (первая сборка Swift: swiftc строит кэш модулей SDK, это 1-3 минуты, дальше секунды)' -ForegroundColor DarkGray
				}
				$sj = @{ Label = "SWIFT  $($swift.Count) файл(ов) -> модуль $mod"; Exe = $SWIFTC; Rsp = "$SO.rsp"; Output = $SO
					Args = $sargs; Filter = 'Unable to locate libSwiftScan' }
				if (-not (Invoke-Jobs @($sj) 1)) { Fail "компиляция Swift не удалась (ошибок: $script:nerr). Полный лог: $script:logPath" }
				$script:mtimes = @{}
			}
		}
		$fw += "-L$SDK\usr\lib\swift", '-Wl,-rpath,/usr/lib/swift'
	}

	foreach ($f in $srcs) {
		$src = Join-Path $PROJ $f
		$o = Join-Path $OBJ "$f.o"; $d = Join-Path $OBJ "$f.d"
		$objs += $o
		$fcc = $CC
		$lang = switch -Regex ($f) {
			'\.c$' { $LANG_C; break }
			'\.m$' { $LANG_M; break }
			'\.mm$' { $fcc = $CXX; $LANG_MM; break }
			default { $fcc = $CXX; $LANG_CXX }
		}
		if ($noArc.Count -and $f -match '\.mm?$') {
			$relp = $f -replace '\\', '/'
			foreach ($pat in $noArc) { if ($relp -like ($pat -replace '\\', '/')) { $lang = @($lang | ForEach-Object { if ($_ -eq '-fobjc-arc') { '-fno-objc-arc' } else { $_ } }); break } }
		}
		$cargs = $BASE + $lang + $cflags
		$compdb += [ordered]@{ directory = $PROJ; file = $src; arguments = @($fcc) + $cargs + @('-c', $src, '-o', $o) }
		$need = $true
		$ot = Get-Mtime $o
		if ($ot -ne [long]::MaxValue -and (Test-Path -LiteralPath $d)) {
			$need = (Get-Mtime $src) -gt $ot -or (Get-Mtime $cstamp) -gt $ot
			if (-not $need) {
				foreach ($dep in Read-Deps $d) { if ((Get-Mtime $dep) -gt $ot) { $need = $true; break } }
			}
		}
		if ($need) {
			New-Item -ItemType Directory -Force (Split-Path $o) | Out-Null
			$jobs += @{ Label = "CC     $($f -replace '\\', '/')"; Exe = $fcc; Rsp = "$o.rsp"; Output = $o
				Args = $cargs + @('-MMD', '-MF', $d, '-MT', 'ipab', '-c', $src, '-o', $o) }
		}
	}

	# compile_commands.json для clangd (автодополнение и ошибки прямо в редакторе)
	$cdb = ConvertTo-Json -InputObject @($compdb) -Depth 5
	[void](Write-IfChanged (Join-Path $B 'compile_commands.json') $cdb)
	if ($opt.Compdb) { return }

	if ($jobs.Count -and -not (Invoke-Jobs $jobs $jobsN)) { Fail "компиляция не удалась (ошибок: $script:nerr). Полный лог: $script:logPath" }

	# --- линковка + подпись
	$outName = switch ($TYPE) { 'dylib' { "$NAME.dylib" } default { $NAME } }
	$exe = Join-Path $OBJ $outName
	$script:mtimes = @{}
	$et = Get-Mtime $exe
	$relink = $et -eq [long]::MaxValue
	foreach ($x in @($objs) + @($RT, $lstamp) + $libA + @($embeds | ForEach-Object { $_.Bin }) + @($ent | Where-Object { $_ })) { if ((Get-Mtime $x) -gt $et) { $relink = $true } }
	$sign = Get-Signer -Soft
	if ($relink) {
		$linker = if ($hasCxx) { $CXX } else { $CC }
		$kind = @()
		switch ($TYPE) {
			'dylib' {
				$inst = if ($C.INSTALL_NAME) { $C.INSTALL_NAME } else { "@rpath/$NAME.dylib" }
				$kind = @('-dynamiclib', "-Wl,-install_name,$inst", '-Wl,-rpath,@loader_path/Frameworks')
			}
			'tool' { $kind = @('-Wl,-rpath,@executable_path') }
			default { $kind = @('-Wl,-rpath,@executable_path/Frameworks') }
		}
		if ($release) { $kind += "-Wl,-map,$(Join-Path $B "$NAME.map")" }
		$largs = $TGT + @('-fuse-ld=lld', '-Wl,-adhoc_codesign') + $kind + $LDX + $objs + $libA + @($RT) + $fw + (Split-Words $C.LDFLAGS) + @('-o', $exe)
		$script:undef.Clear()
		if (-not (Invoke-Jobs @(@{ Label = "LD     $outName"; Exe = $linker; Args = $largs; Rsp = "$OBJ\link.rsp"; Output = $exe; Filter = 'auto-linked framework not found for -framework UIUtilities' }) 1)) {
			Show-LinkHints $C
			Fail "линковка не удалась. Полный лог: $script:logPath"
		}
		if ($sign) {
			$sargs = @(); if ($ent) { $sargs += "-S$ent" } else { $sargs += '-S' }
			$ident = if ($C.BUNDLE_ID) { $C.BUNDLE_ID } else { $NAME }
			$sargs += "-I$ident", $exe
			if ($script:verbose) { Write-Host "    $sign $($sargs -join ' ')" -ForegroundColor DarkGray }
			Write-Host "  SIGN   $outName"; Log "  SIGN   $outName"
			$out = Invoke-Tool $sign $sargs
			if ($script:rc) { Show-Output ($out -join "`n"); Remove-Item -LiteralPath $exe; Fail 'подпись не удалась' }
		} else {
			Warn "нет ipasign.exe: бинарь подписан только линкером, без entitlements (запусти setup.cmd)"
		}
	}

	$REL = if ($C.RELEASES) { $C.RELEASES } else { Join-Path $IPAB_HOME 'releases' }
	$verTag = "$NAME-$($C.VERSION)"
	if ($TYPE -ne 'app') {
		# dylib / утилита: бинарь в build\, без .ipa
		$artifact = Join-Path $B $outName
		Sync-Item $exe $artifact @{}
		$extra = @()
		if ($TYPE -eq 'dylib' -and $C.FILTER) {
			$flt = Join-Path $B "$NAME.plist"
			[void](Write-IfChanged $flt (ConvertTo-PlistXml ([ordered]@{ Filter = [ordered]@{ Bundles = @(Split-Words $C.FILTER) } })))
			$extra += $flt
		}
		Say "готово за $([Math]::Round($sw.Elapsed.TotalSeconds, 1)) с: $artifact ($([Math]::Ceiling((Get-Item -LiteralPath $artifact).Length / 1KB)) КБ)$(if ($script:nwarn) { ", предупреждений: $script:nwarn" })"
		if ($release) {
			New-Item -ItemType Directory -Force $REL | Out-Null
			$ext = [IO.Path]::GetExtension($outName)
			Get-ChildItem -LiteralPath $REL -File | Where-Object { $_.Name -match ('^' + [regex]::Escape($NAME) + '-\d+(\.\d+)*(\.dylib|\.plist|\.map)?$') } | Remove-Item
			Copy-Item -LiteralPath $artifact -Destination (Join-Path $REL "$verTag$ext")
			foreach ($x in $extra) { Copy-Item -LiteralPath $x -Destination (Join-Path $REL "$verTag.plist") }
			$map = Join-Path $B "$NAME.map"
			if (Test-Path -LiteralPath $map) { Copy-Item -LiteralPath $map -Destination (Join-Path $REL "$verTag.map") }
			Update-ConfVersion $C
			Say "релиз $($C.VERSION): $(Join-Path $REL "$verTag$ext")"
		}
		Save-Log
		return
	}

	# --- бандл .app: только изменившееся, лишние файлы удаляются
	$APP = Join-Path $B "Payload\$NAME.app"
	New-Item -ItemType Directory -Force $APP | Out-Null
	$keep = @{ $APP = 1 }
	Sync-Item $exe (Join-Path $APP $NAME) $keep
	$sdkVer = (Split-Path $SDK -Leaf) -replace '^iPhoneOS|\.sdk$'
	$keep[(Join-Path $APP 'Info.plist')] = 1; $keep[(Join-Path $APP 'PkgInfo')] = 1
	[void](Write-IfChanged (Join-Path $APP 'Info.plist') (ConvertTo-PlistXml (Get-InfoPlist $C $sdkVer $PROJ)))
	[void](Write-IfChanged (Join-Path $APP 'PkgInfo') 'APPL????')
	$reserved = @('Info.plist', 'PkgInfo', $NAME, '_CodeSignature', 'embedded.mobileprovision', 'SC_Info')
	$res = Join-Path $PROJ 'res'
	$skipped = @()
	if (Test-Path -LiteralPath $res -PathType Container) {
		foreach ($e in Get-ChildItem -LiteralPath $res -Force) {
			if ($e.Name -in $reserved) { Warn "res\$($e.Name) пропущен: это имя занято самим бандлом"; continue }
			if ($e.Name -like '*.xcassets' -or $e.Name -like '*.storyboard' -or $e.Name -like '*.xib') { $skipped += $e.Name; continue }
			Sync-Item $e.FullName (Join-Path $APP $e.Name) $keep
		}
	}
	if ($skipped.Count) { Warn "не копируются (нужны actool/ibtool из Xcode): $($skipped -join ', '). Картинки клади PNG-файлами" }
	foreach ($x in Split-Words $C.EXTRA_RES) {
		$p = Join-Path $PROJ $x
		if (-not (Test-Path -LiteralPath $p)) { Fail "нет $x (EXTRA_RES)" }
		$leaf = Split-Path $p -Leaf
		if ($leaf -in $reserved) { Warn "EXTRA_RES: $x пропущен, имя $leaf занято самим бандлом"; continue }
		Sync-Item $p (Join-Path $APP $leaf) $keep
	}
	if ($C.ICON) {
		$icon = Join-Path $PROJ $C.ICON
		if (-not (Test-Path -LiteralPath $icon -PathType Leaf)) { Fail "нет иконки $($C.ICON)" }
		foreach ($x in Write-Icons $icon (Join-Path $GEN 'icons')) { Sync-Item $x (Join-Path $APP (Split-Path $x -Leaf)) $keep }
	}
	# EMBED: свои .framework/.dylib в Frameworks\, каждый Mach-O внутри подписывается
	foreach ($e in $embeds) {
		$stage = Join-Path $GEN "embed\$($e.Leaf)"
		$stampF = "$stage.stamp"
		$fp = Get-Fingerprint $e.Src
		if (-not (Test-Path -LiteralPath $stampF) -or [IO.File]::ReadAllText($stampF) -ne $fp -or -not (Test-Path -LiteralPath $stage)) {
			if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force }
			New-Item -ItemType Directory -Force (Split-Path $stage) | Out-Null
			Copy-Item -LiteralPath $e.Src -Destination $stage -Recurse
			if ($sign) {
				$files = if (Test-Path -LiteralPath $stage -PathType Container) { @(Get-ChildItem -LiteralPath $stage -Recurse -File) } else { @(Get-Item -LiteralPath $stage) }
				foreach ($f in $files) {
					if (-not (Test-MachO $f.FullName)) { continue }
					Write-Host "  SIGN   Frameworks/$($e.Leaf)"; Log "  SIGN   Frameworks/$($e.Leaf)"
					$out = Invoke-Tool $sign @('-S', '-M', $f.FullName)
					if ($script:rc) { Show-Output ($out -join "`n"); Fail "не подписать $($f.FullName)" }
				}
			}
			[IO.File]::WriteAllText($stampF, $fp)
		}
		Sync-Item $stage (Join-Path $APP "Frameworks\$($e.Leaf)") $keep
	}
	Remove-Stale $APP $keep

	# --- .ipa: в Payload только это приложение
	foreach ($x in Get-ChildItem -LiteralPath (Join-Path $B 'Payload') -Force) {
		if ($x.FullName -ne $APP) { Remove-Item -LiteralPath $x.FullName -Recurse -Force }
	}
	$IPA = Join-Path $B "$NAME.ipa"
	Write-Ipa (Join-Path $B 'Payload') $IPA $release
	$tipa = $opt.Tipa -or (Test-Yes $C.TIPA)
	if ($tipa) { Copy-Item -LiteralPath $IPA -Destination (Join-Path $B "$NAME.tipa") -Force }
	$kb = [Math]::Ceiling((Get-Item -LiteralPath $IPA).Length / 1KB)
	Say "готово за $([Math]::Round($sw.Elapsed.TotalSeconds, 1)) с: $IPA ($kb КБ)$(if ($script:nwarn) { ", предупреждений: $script:nwarn" })"

	# release: новая версия в ipa.conf, в releases\ остаётся только свежий <имя>-<версия>.ipa
	if ($release) {
		New-Item -ItemType Directory -Force $REL | Out-Null
		Get-ChildItem -LiteralPath $REL -File | Where-Object { $_.Name -match ('^' + [regex]::Escape($NAME) + '-\d+(\.\d+)*\.(ipa|tipa|map)$') } | Remove-Item
		Copy-Item -LiteralPath $IPA -Destination (Join-Path $REL "$verTag.ipa")
		if ($tipa) { Copy-Item -LiteralPath $IPA -Destination (Join-Path $REL "$verTag.tipa") }
		$map = Join-Path $B "$NAME.map"
		if (Test-Path -LiteralPath $map) { Copy-Item -LiteralPath $map -Destination (Join-Path $REL "$verTag.map") }
		Update-ConfVersion $C
		Say "релиз $($C.VERSION) (сборка $($C.BUILD)): $(Join-Path $REL "$verTag.ipa")"
	}
	Save-Log
}

function Update-ConfVersion([hashtable]$C) {
	$t = [IO.File]::ReadAllText($C.CONF)
	$t2 = Set-ConfValue (Set-ConfValue $t 'VERSION' $C.VERSION) 'BUILD' $C.BUILD
	if ($t2 -cne $t) { [IO.File]::WriteAllText($C.CONF, $t2, $Utf8) }
}

function Cmd-Clean([string]$Dir = '.') {
	# только в папке проекта: чужой build\ не трогаем
	$C = Load-Project $Dir
	$b = Join-Path $C.PROJ 'build'
	if (Test-Path -LiteralPath $b) {
		try { Remove-Item -LiteralPath $b -Recurse -Force } catch { Fail "не удалить $b`: $($_.Exception.Message) (файл открыт в другой программе?)" }
	}
	Say "очищено $b"
}

# ---------------------------------------------------------------- watch
function Cmd-Watch([string[]]$ArgList) {
	$opt = Parse-BuildArgs $ArgList
	$C = Load-Project $opt.Proj
	$PROJ = $C.PROJ
	$skip = '\\(build|\.git|\.vscode|releases)(\\|$)'
	$snap = {
		$list = @(Get-ChildItem -LiteralPath $PROJ -Recurse -Force -File -ErrorAction SilentlyContinue |
			Where-Object { $_.FullName.Substring($PROJ.Length) -notmatch $skip } |
			ForEach-Object { "$($_.FullName)|$($_.Length)|$($_.LastWriteTimeUtc.Ticks)" })
		$list -join "`n"
	}
	$build = {
		Write-Host ''
		Write-Host "----- $(Get-Date -Format 'HH:mm:ss') -----" -ForegroundColor DarkGray
		& powershell -NoProfile -ExecutionPolicy Bypass -File $PSCommandPath build @ArgList
		if ($LASTEXITCODE) { Write-Host 'жду исправлений…' -ForegroundColor DarkGray } else { Write-Host 'жду изменений… (Ctrl+C — выход)' -ForegroundColor DarkGray }
	}
	Say "слежу за $PROJ (src, res, ipa.conf и всё остальное, кроме build\)"
	$last = & $snap
	& $build
	while ($true) {
		Start-Sleep -Milliseconds 600
		$now = & $snap
		if ($now -ceq $last) { continue }
		# ждём, пока редактор допишет файлы
		do { $last = $now; Start-Sleep -Milliseconds 300; $now = & $snap } while ($now -cne $last)
		& $build
		$last = & $snap
	}
}

# ---------------------------------------------------------------- vscode
function Cmd-Vscode([string]$Dir = '.') {
	$C = Load-Project $Dir
	$PROJ = $C.PROJ
	Cmd-Build @($PROJ, '--compdb')
	$vs = Join-Path $PROJ '.vscode'
	New-Item -ItemType Directory -Force $vs | Out-Null
	$LLVM = Find-Llvm -Soft
	$clangd = if ($LLVM -and (Test-Path "$LLVM\clangd.exe")) { "$LLVM\clangd.exe" } else { $null }
	$ipab = Join-Path $IPAB_HOME 'ipab.cmd'
	$j = { param($s) ($s | ConvertTo-Json) }
	$settings = @"
{
	"C_Cpp.intelliSenseEngine": "disabled",
	"clangd.arguments": ["--compile-commands-dir=build", "--header-insertion=never", "--background-index"],
$(if ($clangd) { "`t`"clangd.path`": $(& $j $clangd),`n" })	"files.associations": { "*.m": "objective-c", "*.mm": "objective-cpp", "*.h": "objective-c" },
	"files.exclude": { "build/obj": true, "build/gen": true }
}
"@
	$matcher = @'
{
				"owner": "ipab",
				"fileLocation": "autoDetect",
				"pattern": { "regexp": "^(.+?):(\\d+):(\\d+):\\s+(warning|error|fatal error|note):\\s+(.*)$", "file": 1, "line": 2, "column": 3, "severity": 4, "message": 5 }
			}
'@
	$task = {
		param($label, $argsJson, $isDefault)
		$grp = if ($isDefault) { '{ "kind": "build", "isDefault": true }' } else { '"build"' }
		@"
		{
			"label": "$label",
			"type": "process",
			"command": $(& $j $ipab),
			"args": $argsJson,
			"group": $grp,
			"problemMatcher": $matcher
		}
"@
	}
	$tasks = @"
{
	"version": "2.0.0",
	"tasks": [
$(& $task 'ipab: build' '["build", "${workspaceFolder}"]' $true),
$(& $task 'ipab: release' '["build", "${workspaceFolder}", "--release"]' $false),
$(& $task 'ipab: clean build' '["build", "${workspaceFolder}", "--clean"]' $false)
	]
}
"@
	$ext = "{`n`t`"recommendations`": [`"llvm-vs-code-extensions.vscode-clangd`"],`n`t`"unwantedRecommendations`": [`"ms-vscode.cpptools`"]`n}`n"
	foreach ($p in @(@('settings.json', $settings), @('tasks.json', $tasks), @('extensions.json', $ext))) {
		$f = Join-Path $vs $p[0]
		if (Test-Path -LiteralPath $f) { Write-Host "   .vscode\$($p[0]) уже есть, не трогаю" -ForegroundColor DarkGray; continue }
		[IO.File]::WriteAllText($f, ($p[1] -replace "`r`n", "`n"), $Utf8)
		Write-Host "   .vscode\$($p[0])"
	}
	Say "VS Code настроен: build\compile_commands.json для clangd, Ctrl+Shift+B — сборка"
	if (-not $clangd) {
		Write-Host '   clangd не найден. Поставь расширение clangd (оно предложит скачать clangd) или:' -ForegroundColor DarkYellow
		Write-Host '   C:\msys64\usr\bin\bash.exe -lc "pacman -S --noconfirm mingw-w64-ucrt-x86_64-clang-tools-extra"' -ForegroundColor DarkYellow
	}
	Write-Host '   compile_commands.json обновляется при каждой сборке; новый файл в src — пересобери или запусти ipab vscode ещё раз'
}

# ---------------------------------------------------------------- info / sign
function Read-ZipEntry($e) {
	$s = $e.Open(); $ms = New-Object IO.MemoryStream
	$s.CopyTo($ms); $s.Dispose()
	, $ms.ToArray()
}

function New-TempDir {
	$t = Join-Path ([IO.Path]::GetTempPath()) ("ipab-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
	New-Item -ItemType Directory -Force $t | Out-Null
	$t
}

function Format-Size([long]$n) {
	if ($n -ge 1MB) { return '{0:0.0} МБ' -f ($n / 1MB) }
	'{0:0} КБ' -f [Math]::Ceiling($n / 1KB)
}

function Show-Binary([string]$Bin, [string]$Sign) {
	$h = Invoke-Tool $Sign @('-h', $Bin)
	foreach ($l in $h) {
		$l = "$l"
		if (-not $l) { Write-Host ''; continue }
		$k, $v = $l -split ':\s*', 2
		$label = switch ($k) { 'arch' { 'Архитектура' } 'type' { 'Тип' } 'signature' { 'Подпись' } 'identifier' { 'Идентификатор' } 'pages' { 'Страниц' } 'execflags' { 'execflags' } 'entitlements' { 'Entitlements' } 'encrypted' { 'Зашифрован' } default { $k } }
		$color = if ($k -eq 'encrypted' -and $v -eq 'yes') { 'Red' } else { 'Gray' }
		Write-Host ('  {0,-15}{1}' -f $label, $v) -ForegroundColor $color
	}
	if ($h -match '^encrypted: yes') { Write-Host '  Бинарь зашифрован FairPlay (из App Store): переподпись не поможет, нужен расшифрованный IPA' -ForegroundColor Red }
	$e = (Invoke-Tool $Sign @('-e', $Bin)) -join "`n"
	if ($e.Trim()) { Write-Host "`n  Entitlements:" -ForegroundColor DarkYellow; foreach ($l in $e.TrimEnd() -split "`n") { Write-Host "    $l" } }
}

function Show-AppInfo($Info, [long]$Size, [long]$Unpacked, [string[]]$Fw, [string[]]$Ext) {
	$row = { param($k, $v) if ($null -ne $v -and "$v" -ne '') { Write-Host ('  {0,-15}' -f $k) -ForegroundColor DarkYellow -NoNewline; Write-Host $v } }
	$name = if ($Info.CFBundleDisplayName) { $Info.CFBundleDisplayName } else { $Info.CFBundleName }
	& $row 'Название' $name
	& $row 'Bundle ID' $Info.CFBundleIdentifier
	& $row 'Версия' "$($Info.CFBundleShortVersionString) ($($Info.CFBundleVersion))"
	& $row 'Мин. iOS' $Info.MinimumOSVersion
	$fam = @($Info.UIDeviceFamily | ForEach-Object { switch ([int]$_) { 1 { 'iPhone' } 2 { 'iPad' } default { "$_" } } }) -join ', '
	& $row 'Устройства' $fam
	& $row 'Бинарь' $Info.CFBundleExecutable
	if ($Info.DTSDKName) { & $row 'SDK' $Info.DTSDKName }
	if ($Size) { & $row 'Размер' "$(Format-Size $Size) (распакованный $(Format-Size $Unpacked))" }
	if ($Info.CFBundleURLTypes) { & $row 'URL-схемы' (@($Info.CFBundleURLTypes | ForEach-Object { $_.CFBundleURLSchemes }) -join ', ') }
	$perm = @($Info.Keys | Where-Object { $_ -like 'NS*UsageDescription' })
	if ($perm.Count) { & $row 'Разрешения' (($perm | ForEach-Object { $_ -replace '^NS|UsageDescription$' }) -join ', ') }
	if ($Fw.Count) { & $row 'Frameworks' ($Fw -join ', ') }
	if ($Ext.Count) { & $row 'Расширения' ($Ext -join ', ') }
}

function Cmd-Info([string]$Path) {
	$Path = Clean-Arg $Path
	if (-not $Path) { Fail 'укажи файл: ipab info <файл.ipa | папка.app | бинарь>' }
	if (-not (Test-Path -LiteralPath $Path)) { Fail "нет $Path" }
	$Path = (Resolve-Path -LiteralPath $Path).ProviderPath
	$sign = Get-Signer
	$tmp = New-TempDir
	$z = $null
	try {
		if (Test-Path -LiteralPath $Path -PathType Container) {
			$ip = Join-Path $Path 'Info.plist'
			if (-not (Test-Path -LiteralPath $ip)) { Fail "в $Path нет Info.plist" }
			$info = Read-Plist ([IO.File]::ReadAllBytes($ip)) 'Info.plist'
			$fw = @(Get-ChildItem -LiteralPath (Join-Path $Path 'Frameworks') -ErrorAction SilentlyContinue | ForEach-Object { $_.Name })
			$ext = @(Get-ChildItem -LiteralPath (Join-Path $Path 'PlugIns') -ErrorAction SilentlyContinue | ForEach-Object { $_.Name })
			$size = (Get-ChildItem -LiteralPath $Path -Recurse -File | Measure-Object Length -Sum).Sum
			Show-AppInfo $info 0 0 $fw $ext
			if ($size) { Write-Host ('  {0,-15}' -f 'Размер') -ForegroundColor DarkYellow -NoNewline; Write-Host (Format-Size $size) }
			$bin = Join-Path $Path $info.CFBundleExecutable
		} elseif (Test-MachO $Path) {
			$bin = $Path
		} else {
			Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
			try { $z = [IO.Compression.ZipFile]::OpenRead($Path) } catch { Fail "$Path не zip/ipa и не Mach-O" }
			$pl = $z.Entries | Where-Object { $_.FullName -match '^Payload/[^/]+\.app/Info\.plist$' } | Select-Object -First 1
			if (-not $pl) { Fail 'в архиве нет Payload/*.app/Info.plist' }
			$pre = $pl.FullName.Substring(0, $pl.FullName.Length - 'Info.plist'.Length)
			$info = Read-Plist (Read-ZipEntry $pl) 'Info.plist'
			$fw = @(); $ext = @(); [long]$unp = 0
			foreach ($e in $z.Entries) {
				$unp += $e.Length
				if ($e.FullName.StartsWith($pre) -and $e.FullName.Substring($pre.Length) -match '^Frameworks/([^/]+)') { if ($Matches[1] -notin $fw) { $fw += $Matches[1] } }
				if ($e.FullName.StartsWith($pre) -and $e.FullName.Substring($pre.Length) -match '^PlugIns/([^/]+)/') { if ($Matches[1] -notin $ext) { $ext += $Matches[1] } }
			}
			Show-AppInfo $info (Get-Item -LiteralPath $Path).Length $unp $fw $ext
			$be = $z.GetEntry($pre + $info.CFBundleExecutable)
			if (-not $be) { Fail "в архиве нет бинаря $($info.CFBundleExecutable)" }
			$bin = Join-Path $tmp 'bin'
			[IO.File]::WriteAllBytes($bin, (Read-ZipEntry $be))
		}
		Write-Host ''
		Show-Binary $bin $sign
	} finally {
		if ($z) { $z.Dispose() }
		Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
	}
}

function Cmd-Sign([string[]]$ArgList) {
	$in = ''; $entF = ''; $bid = ''; $out = ''
	for ($i = 0; $i -lt $ArgList.Count; $i++) {
		$a = Clean-Arg $ArgList[$i]
		switch -Regex ($a) {
			'^(-e|--entitlements)$' { $i++; $entF = Clean-Arg $ArgList[$i]; break }
			'^(-b|--bundle-id)$' { $i++; $bid = Clean-Arg $ArgList[$i]; break }
			'^(-o|--output)$' { $i++; $out = Clean-Arg $ArgList[$i]; break }
			'^-' { Fail "неизвестный флаг $a (есть: -e ent.plist, -b bundle.id, -o out.ipa)" }
			default { if ($a) { $in = $a } }
		}
	}
	if (-not $in) { Fail 'укажи .ipa: ipab sign <файл.ipa> [-e ent.plist] [-b новый.id] [-o выход.ipa]' }
	if (-not (Test-Path -LiteralPath $in -PathType Leaf)) { Fail "нет $in" }
	$in = (Resolve-Path -LiteralPath $in).ProviderPath
	if ($entF) {
		if (-not (Test-Path -LiteralPath $entF)) { Fail "нет $entF" }
		$entF = (Resolve-Path -LiteralPath $entF).ProviderPath
		[void](Read-Plist ([IO.File]::ReadAllBytes($entF)) $entF)
	}
	if ($bid -and $bid -notmatch '^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$') { Fail "-b $bid`: можно только латиницу, цифры, точки и дефис" }
	if (-not $out) { $out = [IO.Path]::Combine((Split-Path $in), [IO.Path]::GetFileNameWithoutExtension($in) + '-signed.ipa') }
	$out = [IO.Path]::GetFullPath([IO.Path]::Combine((Get-Location).ProviderPath, $out))
	$sign = Get-Signer
	$tmp = New-TempDir
	try {
		Say "распаковка $(Split-Path $in -Leaf)"
		Add-Type -AssemblyName System.IO.Compression.FileSystem
		try { [IO.Compression.ZipFile]::ExtractToDirectory($in, $tmp) } catch { Fail "не распаковать: $($_.Exception.InnerException.Message)$($_.Exception.Message)" }
		$app = Get-ChildItem -LiteralPath (Join-Path $tmp 'Payload') -Directory -Filter '*.app' -ErrorAction SilentlyContinue | Select-Object -First 1
		if (-not $app) { Fail 'в архиве нет Payload/*.app' }
		$ipPath = Join-Path $app.FullName 'Info.plist'
		$info = Read-Plist ([IO.File]::ReadAllBytes($ipPath)) 'Info.plist'
		$oldId = $info.CFBundleIdentifier
		if ($bid -and $bid -ne $oldId) {
			# главный бандл и расширения (их id начинаются со старого id)
			foreach ($p in @($ipPath) + @(Get-ChildItem -LiteralPath $app.FullName -Recurse -Filter 'Info.plist' -File | Where-Object { $_.FullName -ne $ipPath -and $_.FullName -match '\\PlugIns\\[^\\]+\.appex\\Info\.plist$' } | ForEach-Object { $_.FullName })) {
				$d = Read-Plist ([IO.File]::ReadAllBytes($p)) $p
				if ($d.CFBundleIdentifier -and $d.CFBundleIdentifier.StartsWith($oldId)) {
					$d.CFBundleIdentifier = $bid + $d.CFBundleIdentifier.Substring($oldId.Length)
					[IO.File]::WriteAllText($p, (ConvertTo-PlistXml $d), $Utf8)
				}
			}
			Write-Host "   bundle id: $oldId -> $bid"
			$info.CFBundleIdentifier = $bid
		}
		foreach ($d in @(Get-ChildItem -LiteralPath $app.FullName -Recurse -Force -Directory -Filter '_CodeSignature')) { Remove-Item -LiteralPath $d.FullName -Recurse -Force }
		$main = Join-Path $app.FullName $info.CFBundleExecutable
		if (-not (Test-Path -LiteralPath $main)) { Fail "нет бинаря $($info.CFBundleExecutable)" }
		if ((Invoke-Tool $sign @('-h', $main)) -match '^encrypted: yes') { Warn 'бинарь зашифрован FairPlay (из App Store): подписать можно, но запускаться он не будет. Нужен расшифрованный IPA' }
		# сначала вложенное (фреймворки, расширения), потом главный бинарь
		$bins = @(Get-ChildItem -LiteralPath $app.FullName -Recurse -Force -File | Where-Object { $_.FullName -ne $main -and (Test-MachO $_.FullName) } |
			Sort-Object { $_.FullName.Length } -Descending)
		$n = 0
		foreach ($f in $bins) {
			$o = Invoke-Tool $sign @('-S', '-M', $f.FullName)
			if ($script:rc) { Warn "пропущен $($f.FullName.Substring($app.FullName.Length + 1)): $($o -join ' ')" } else { $n++ }
		}
		$sargs = @(if ($entF) { "-S$entF" } else { '-S', '-M' }) + @("-I$($info.CFBundleIdentifier)", $main)
		$o = Invoke-Tool $sign $sargs
		if ($script:rc) { Fail "не подписать главный бинарь: $($o -join ' ')" }
		Write-Host "   подписано: главный бинарь + $n вложенных"
		Write-Ipa (Join-Path $tmp 'Payload') $out $true
		Say "готово: $out ($(Format-Size (Get-Item -LiteralPath $out).Length))"
		if (-not $entF) { Write-Host '   entitlements оставлены прежние (свои: -e файл.plist)' -ForegroundColor DarkGray }
	} finally {
		Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
	}
}

# ---------------------------------------------------------------- log (libimobiledevice)
function Find-IDevice([string]$Exe, [string]$Pkg) {
	$LLVM = Find-Llvm -Soft
	foreach ($d in @($LLVM, 'C:\msys64\ucrt64\bin') + @((Get-Command "$Exe.exe" -ErrorAction SilentlyContinue | ForEach-Object { Split-Path $_.Source }))) {
		if ($d -and (Test-Path -LiteralPath "$d\$Exe.exe")) { return "$d\$Exe.exe" }
	}
	Write-Host "нужен $Exe. Поставить через MSYS2:" -ForegroundColor DarkYellow
	Write-Host "   C:\msys64\usr\bin\bash.exe -lc `"pacman -S --noconfirm mingw-w64-ucrt-x86_64-$Pkg`""
	Write-Host 'Плюс драйвер Apple Mobile Device: он ставится вместе с iTunes или «Устройства Apple» из Microsoft Store.'
	exit 1
}

function Cmd-Log([string[]]$ArgList) {
	$tool = Find-IDevice 'idevicesyslog' 'libimobiledevice'
	$a = @()
	$p = if ($ArgList.Count) { Clean-Arg $ArgList[0] } else { '' }
	if ($p) { $a += '-p', $p }
	Say "лог устройства$(if ($p) { " (процесс $p)" }). Ctrl+C — выход"
	& $tool @a
	exit $LASTEXITCODE
}

# install: .ipa на подключённый iPhone. Ad-hoc подпись примет только джейлбрейк с AppSync
# или TrollStore; на обычном iPhone установка упадёт с ошибкой подписи — это нормально.
function Find-Ipasl([switch]$Soft) {
	$cands = @()
	if ($env:IPAB_IPASL) { $cands += $env:IPAB_IPASL }
	$cands += (Join-Path $TC 'bin\ipasl.exe'), (Join-Path $IPAB_HOME 'ipasl.exe'), (Join-Path $IPAB_HOME 'sideload\target\release\ipasl.exe')
	$c = Get-Command ipasl.exe -ErrorAction SilentlyContinue
	if ($c) { $cands += $c.Source }
	foreach ($f in $cands) { if ($f -and (Test-Path -LiteralPath $f -PathType Leaf)) { return $f } }
	if ($Soft) { return $null }
	Fail 'нет ipasl.exe: запусти setup.cmd (соберёт из sideload\ при наличии cargo) или скачай из релизов'
}

function Cmd-Sideload([string[]]$A) {
	$exe = Find-Ipasl
	& $exe @A
	exit $LASTEXITCODE
}

function Cmd-Install([string]$Target = '', [string]$Mode = '') {
	if ($Target -in '-a', '--apple') { $Target, $Mode = $Mode, $Target }
	$Target = Clean-Arg $Target
	if (-not $Target -or (Test-Path -LiteralPath $Target -PathType Container)) {
		$C = Load-Project $Target
		$Target = Join-Path $C.PROJ "build\$($C.NAME).ipa"
		if ($C.TYPE -ne 'app') { Fail "install только для приложений, а TYPE=$($C.TYPE)" }
		if (-not (Test-Path -LiteralPath $Target)) { Fail "нет $Target, сначала ipab build" }
	}
	if (-not (Test-Path -LiteralPath $Target -PathType Leaf)) { Fail "нет файла $Target" }
	if ($Mode -in '-a', '--apple') { Cmd-Sideload @('install', $Target) }
	$tool = Find-IDevice 'ideviceinstaller' 'ideviceinstaller'
	Say "ставлю $(Split-Path $Target -Leaf) на устройство"
	& $tool install $Target
	if ($LASTEXITCODE) { Fail 'не установилось. Телефон разблокирован и «Доверять этому компьютеру» нажато? Ad-hoc подпись без джейлбрейка/TrollStore iOS не примет' }
	Say 'установлено'
}

# ---------------------------------------------------------------- doctor
function Cmd-Doctor {
	$bad = 0
	$ok = { param($m) Write-Host '  [ok] ' -ForegroundColor Green -NoNewline; Write-Host $m }
	$no = { param($m, $fix) Write-Host '  [!!] ' -ForegroundColor Red -NoNewline; Write-Host $m; if ($fix) { Write-Host "       $fix" -ForegroundColor DarkYellow }; $script:doctorBad++ }
	$meh = { param($m, $fix) Write-Host '  [--] ' -ForegroundColor DarkYellow -NoNewline; Write-Host $m; if ($fix) { Write-Host "       $fix" -ForegroundColor DarkGray } }
	$script:doctorBad = 0
	Say "ipab: $IPAB_HOME"
	& $ok "PowerShell $($PSVersionTable.PSVersion)"

	$LLVM = Find-Llvm -Soft
	if ($LLVM) {
		$v = (& "$LLVM\clang.exe" --version)[0]
		& $ok "$v ($LLVM)"
		if (-not ((& "$LLVM\clang.exe" -print-targets) -match 'aarch64')) { & $no 'clang без AArch64' 'поставь clang из MSYS2 UCRT64: setup.cmd' }
		& $ok 'ld64.lld'
		if (Test-Path "$LLVM\clangd.exe") { & $ok 'clangd (для VS Code)' } else { & $meh 'clangd нет: для автодополнения в VS Code' 'pacman -S mingw-w64-ucrt-x86_64-clang-tools-extra' }
		if (Test-Path "$LLVM\idevicesyslog.exe") { & $ok 'libimobiledevice (ipab log)' } else { & $meh 'libimobiledevice нет: ipab log не будет работать' 'pacman -S mingw-w64-ucrt-x86_64-libimobiledevice' }
		if (Test-Path "$LLVM\ideviceinstaller.exe") { & $ok 'ideviceinstaller (ipab install)' } else { & $meh 'ideviceinstaller нет: ipab install не будет работать' 'pacman -S mingw-w64-ucrt-x86_64-ideviceinstaller' }
	} else { & $no 'нет clang.exe / ld64.lld.exe' 'запусти setup.cmd' }

	$sign = Get-Signer -Soft
	$src = Join-Path $IPAB_HOME 'tools\ipasign.c'
	if (-not $sign) { & $no 'нет toolchains\bin\ipasign.exe' 'запусти setup.cmd' }
	elseif ((Get-Item $src).LastWriteTimeUtc -gt (Get-Item $sign).LastWriteTimeUtc) { & $no 'ipasign.exe старее tools\ipasign.c' 'запусти setup.cmd, он пересоберёт' }
	elseif (-not ((Invoke-Tool $sign @()) -match '-h <mach-o>')) { & $no 'ipasign.exe старой версии' 'удали toolchains\bin\ipasign.exe и запусти setup.cmd' }
	else { & $ok 'ipasign' }

	$SDK = Find-Sdk -Soft
	if ($SDK) {
		& $ok "SDK $(Split-Path $SDK -Leaf)"
		$need = @('System\Library\Frameworks\UIKit.framework\UIKit.tbd', 'System\Library\Frameworks\Foundation.framework\Headers\Foundation.h',
			'usr\include\c++\v1\vector', 'usr\lib\libSystem.tbd', 'System\Library\Frameworks\IOKit.framework\IOKit.tbd')
		$miss = @($need | Where-Object { -not (Test-Path -LiteralPath (Join-Path $SDK $_)) })
		if ($miss.Count) { & $no "в SDK не хватает: $($miss -join ', ')" 'удали папку SDK и запусти setup.cmd заново' }
		$links = @(Get-ChildItem -LiteralPath (Join-Path $SDK 'System\Library\Frameworks\UIKit.framework') -File | Where-Object { $_.Length -lt 200 -and $_.Extension -eq '' })
		if ($links.Count) { & $no 'в SDK остались git-симлинки (файлы-заглушки)' 'запусти setup.cmd' }
		if (Test-Path -LiteralPath (Join-Path $SDK 'System\Library\PrivateFrameworks\UIKitCore.framework\UIKitCore.tbd')) { & $no 'не применены правки SDK (дамповые .tbd)' 'запусти setup.cmd' }
	} else { & $no 'нет iOS SDK' 'запусти setup.cmd' }

	$swb = Find-Swift -Soft
	if ($swb) {
		$v = if ("$(Invoke-Tool (Join-Path $swb 'swiftc.exe') @('--version') 2>$null)" -match 'Swift version \S+( \([^)]*\))?') { $Matches[0] }
		if ($v) { & $ok "$v (Swift / SwiftUI)" } else { & $no "swiftc.exe не запускается ($swb)" 'setup.cmd -Swift поставит заново' }
	} else { & $meh 'Swift нет: проекты .swift / SwiftUI не соберутся' 'setup.cmd -Swift (скачает ~2 ГБ со swift.org)' }

	$sl = Find-Ipasl -Soft
	if ($sl) { & $ok "ipasl ($sl)" } else { & $meh 'ipasl нет: ipab sl и установка с Apple ID не работают' 'setup.cmd соберёт его, если есть cargo; или возьми из релизов' }
	if (Get-Command git -ErrorAction SilentlyContinue) { & $ok 'git' } else { & $meh 'git не найден: нужен только setup.cmd для скачивания SDK' 'https://git-scm.com' }
	try {
		$lp = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem' -Name LongPathsEnabled -ErrorAction Stop).LongPathsEnabled
		if ($lp -eq 1) { & $ok 'длинные пути включены' } else { & $meh 'длинные пути (>260 символов) выключены' 'для проектов в глубоких папках: LongPathsEnabled=1 в реестре' }
	} catch { & $meh 'не удалось проверить LongPathsEnabled' '' }
	$inPath = @($env:PATH -split ';' | Where-Object { $_ -and ($_.TrimEnd('\') -eq $IPAB_HOME.TrimEnd('\')) }).Count
	if ($inPath) { & $ok 'ipab есть в PATH' } else { & $meh 'ipab нет в PATH: вызывай по полному пути' 'setup.cmd добавит его в PATH пользователя (нужен новый терминал)' }
	if (Test-Path $CACHE) {
		$cs = (Get-ChildItem -LiteralPath $CACHE -Recurse -File -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum
		& $ok "кэш модулей: $(Format-Size $cs) (cache\, можно удалить)"
	}

	# пробная сборка: компиляция, линковка с UIKit и подпись
	if ($LLVM -and $SDK -and $sign) {
		$t = New-TempDir
		try {
			[IO.File]::WriteAllText("$t\t.m", "#import <UIKit/UIKit.h>`nint main(void) { return UIApplication.class != nil ? 0 : 1; }`n")
			$o = Invoke-Tool "$LLVM\clang.exe" @('-target', 'arm64-apple-ios15.0', '-isysroot', $SDK, '-fobjc-arc', '-fmodules', "-fmodules-cache-path=$CACHE\clang", '-fuse-ld=lld', '-Wl,-adhoc_codesign', "$t\t.m", '-framework', 'UIKit', '-o', "$t\t")
			if ($script:rc) { & $no 'пробная сборка не удалась' (($o | Select-Object -First 3) -join ' | ') }
			else {
				$o = Invoke-Tool $sign @('-S', '-Itest', "$t\t")
				if ($script:rc) { & $no "пробная подпись не удалась: $o" '' } else { & $ok 'пробная сборка UIKit + подпись' }
			}
		} finally { Remove-Item -LiteralPath $t -Recurse -Force -ErrorAction SilentlyContinue }
	}
	if ($script:doctorBad) { Write-Host "`nпроблем: $script:doctorBad" -ForegroundColor Red; exit 1 }
	Write-Host "`nвсё в порядке" -ForegroundColor Green
}

# ---------------------------------------------------------------- main
function Show-Usage {
	$lines = Get-Content -LiteralPath $PSCommandPath -Encoding UTF8 -TotalCount 25
	foreach ($l in $lines) { if ($l -notmatch '^#') { break }; $l -replace '^# ?', '' }
}

$cmd = if ($args.Count) { Clean-Arg $args[0] } else { '' }
$rest = @(if ($args.Count -gt 1) { $args[1..($args.Count - 1)] | ForEach-Object { [string]$_ } })
switch ($cmd) {
	'new' { Cmd-New @rest }
	{ $_ -in 'build', 'b' } { Cmd-Build $rest }
	'clean' { Cmd-Clean @rest }
	'watch' { Cmd-Watch $rest }
	{ $_ -in 'vscode', 'code' } { Cmd-Vscode @rest }
	'info' { Cmd-Info @rest }
	'sign' { Cmd-Sign $rest }
	'log' { Cmd-Log $rest }
	{ $_ -in 'install', 'i' } { Cmd-Install @rest }
	{ $_ -in 'sideload', 'sl' } { Cmd-Sideload $rest }
	'doctor' { Cmd-Doctor }
	{ $_ -in 'help', '-h', '--help', '/?' } { Show-Usage; exit 0 }
	default {
		if ($cmd) { Write-Host "неизвестная команда: $cmd`n" -ForegroundColor Red }
		Show-Usage
		exit 1
	}
}
