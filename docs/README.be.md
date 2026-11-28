# ipab для Windows

[English](../README.md) · [Русский](README.ru.md) · [Українська](README.uk.md) · **Беларуская** · [Polski](README.pl.md) · [Deutsch](README.de.md) · [Español](README.es.md) · [Français](README.fr.md) · [Português](README.pt.md) · [中文](README.zh.md)

Збірае iOS-праграмы, твікі і кансольныя ўтыліты проста ў Windows. Без Mac, без Xcode, без віртуалак.
Пішаш на Swift (UIKit ці SwiftUI), C, C++, Objective-C ці Objective-C++, а ipab робіць з гэтага падпісаны `.ipa` (або `.dylib`, або звычайны бінарнік).
Ставіцца праз TrollStore або праз iloader / Sideloadly / AltStore — яны перападпішуць яго тваім Apple ID.

Гэта Windows-версія [ios-compiler-for-linux](https://github.com/mezyqq/ios-compiler-for-linux), праекты паміж імі пераносяцца як ёсць.

![акно ipab](screenshot.png)

```powershell
ipab new MyApp objc          # шаблоны: objc | swift | swiftui | c | cpp | dylib | tool
ipab build MyApp             # debug-зборка -> MyApp\build\MyApp.ipa
ipab build MyApp --release   # -Os і dead_strip, версія +1, копія ў releases\
ipab watch MyApp             # перазбіраць пры кожным захаванні
ipab-gui                     # тое ж самае, толькі з кнопкамі
```

## Усталёўка

Найпрасцей спампаваць `ipab-1.0.0-setup.exe` з [рэлізаў](https://github.com/mezyqq/ios-compiler-for-windows/releases). Яму не патрэбныя правы адміністратара, і напрыканцы ён можа сам запусціць setup. Ёсць і партатыўны `ipab-1.0.0-windows-x64.zip`. У абодвух выпадках setup патрэбны MSYS2, адтуль бярэцца clang.

Праз git:

Патрэбныя [MSYS2](https://www.msys2.org) і [git](https://git-scm.com). Далей:

```powershell
git clone https://github.com/mezyqq/ios-compiler-for-windows
cd ios-compiler-for-windows
.\setup.cmd
```

Што робіць `setup.cmd` (пры паўторным запуску прапускае ўжо зробленае):

1. знаходзіць MSYS2 (`C:\msys64` або `-Msys2 D:\шлях`) і ставіць праз pacman clang і lld з UCRT64;
2. збірае падпісальнік `ipasign` з `tools\ipasign.c` тваім gcc;
3. спампоўвае толькі тэчку `iPhoneOS26.5.sdk` з [xybp888/iOS-SDKs](https://github.com/xybp888/iOS-SDKs)
   (іншая версія: `.\setup.cmd -SdkVersion 18.5`) і папраўляе яе пад Windows (падрабязнасці ніжэй);
4. дадае тэчку ipab у карыстальніцкі `PATH` — пасля гэтага адкрый новы тэрмінал.

Праверыць, што ўсё на месцы: `ipab doctor`.

## Акно

`ipab-gui` (або падвойны клік па `ipab-gui.cmd`) адкрывае невялікую абалонку. Сама яна нічога не збірае: запускае `ipab` і паказвае вывад. Інтэрфейс пакуль па-руску.

- Праект адкрываецца праз яго `ipa.conf` або перацягваннем тэчкі ў акно. Нядаўнія праекты злева.
- **F5** — зборка, **Ctrl+F5** — рэліз, **Shift+F5** — стоп. «Сачыць» перазбірае пры кожным захаванні.
- Памылкі чырвоныя, папярэджанні жоўтыя. Падвойны клік па памылцы адкрывае файл на гэтым радку ў VS Code (калі яго няма — у Нататніку).
- Пасля зборкі з'яўляюцца кнопкі: паказаць файл у правадніку, паглядзець, што ўнутры, паставіць на падключаны iPhone.
- «Новы праект», «Што ўнутры .ipa» і «Перападпісаць» працуюць і без адкрытага праекта. Любы `.ipa` можна кінуць у акно, каб яго разабраць.

## iPhone: подпіс сваім Apple ID

Кнопка **iPhone (Apple ID)** або `ipab sl` у тэрмінале падпісвае IPA бясплатным Apple ID і ставіць яго на тэлефон праз USB або Wi-Fi. Гэта робіць `ipasl`, асобная ўтыліта на Rust у `sideload\`. Яна пабудавана на [isideload](https://github.com/nab138/isideload), той самай бібліятэцы, што і [iloader](https://github.com/nab138/iloader). Умее ўсё, што iloader, і яшчэ:

- некалькі Apple ID; спіс anisette-сервераў з пінгам або свой сервер;
- новыя назва, іконка і bundle id да подпісу, другая копія той самай праграмы, твікі з `.dylib`, `.framework` або `.deb`;
- праверка IPA да таго, як на яго патрачаны App ID: ці не зашыфраваны ён і ці падыходзіць тэлефону;
- спіс, у чаго калі сканчаецца подпіс, і аўтападаўжэнне раз на дзень;
- сертыфікаты, App ID, pairing-файлы, SideStore і LiveContainer адной камандай, інструменты для тэлефона (логі, здымкі экрана, батарэя, файлы).

```powershell
ipab sl account add you@icloud.com   # пароль і код 2FA уводзіш сам
ipab install MyApp -a you            # сабраць, падпісаць гэтым Apple ID, паставіць
ipab sl install Some.ipa --name "Game 2" --icon pic.png --clone 2
ipab sl refresh --within 2           # перападпісаць тое, што сканчаецца ў бліжэйшыя 2 дні
```

Усе 100 функцый пералічаныя ў [FEATURES.md](FEATURES.md). ipasl працуе і сам па сабе на Linux, FreeBSD і macOS. У рэлізах ёсць `.deb`, `.rpm`, пакет для Arch, `.pkg` для FreeBSD і `.pkg` для macOS.

## Каманды

| | |
|---|---|
| `ipab new <тэчка> [objc\|c\|cpp\|dylib\|tool]` | новы праект з шаблона. Кірыліца ў назве не перашкаджае: `NAME` транслітаруецца, арыгінал ідзе ў `DISPLAY_NAME` |
| `ipab build [тэчка] [сцягі]` | зборка. Без тэчкі шукае `ipa.conf` у бягучай і вышэй, так што працуе і з `src\` |
| `  -r`, `--release` | `-Os`, dead_strip, павялічвае `VERSION`/`BUILD` у `ipa.conf`, кладзе вынік (і карту лінкоўкі) у `releases\` |
| `  --no-bump` | рэліз без змены версіі |
| `  --clean` | перазабраць усе файлы |
| `  --tipa` | побач з `.ipa` пакласці яшчэ і `.tipa` (для TrollStore) |
| `  -v` | друкаваць каманды clang цалкам |
| `ipab watch [тэчка]` | сабраць і перазбіраць пры кожным захаванні. Калі зборка ўпала, чакае выпраўлення |
| `ipab clean [тэчка]` | выдаліць `build\` |
| `ipab vscode [тэчка]` | наладзіць VS Code: clangd з `compile_commands.json`, зборка па Ctrl+Shift+B, памылкі на панэлі «Праблемы» |
| `ipab info <файл>` | bundle id, версія, мінімальная iOS, архітэктуры, подпіс, entitlements, дазволы і ўкладзеныя фрэймворкі любога `.ipa`, `.app`, `.dylib` ці Mach-O |
| `ipab sign <.ipa> [-e ent.plist] [-b id] [-o out.ipa]` | ad-hoc перападпіс чужога `.ipa`, можна змяніць bundle id і entitlements |
| `ipab install [.ipa\|тэчка]` | паставіць на iPhone праз USB (патрэбны `ideviceinstaller`, гл. ніжэй) |
| `ipab log [працэс]` | жывы лог з тэлефона (патрэбны `libimobiledevice`) |
| `ipab doctor` | праверыць тулчэйн, SDK і неабавязковыя ўтыліты і падказаць, як выправіць тое, чаго не хапае |

Зменныя асяроддзя: `IPAB_SDK` (шлях да SDK), `IPAB_JOBS` (колькі патокаў), `IPAB_VERSION` (версія для `--release`), `IPAB_LLVM` (тэчка з `clang.exe` і `ld64.lld.exe`).

Для `install` і `log`:

```powershell
C:\msys64\usr\bin\pacman -S mingw-w64-ucrt-x86_64-ideviceinstaller mingw-w64-ucrt-x86_64-libimobiledevice
```

Тэлефон павінен быць разблакаваны і давяраць камп'ютару. Праграма з ad-hoc подпісам стане напрамую толькі на джэйлбрэйк (AppSync) або праз TrollStore. У астатніх выпадках — сайдлоад з Apple ID.

## Як уладкаваны праект

```
MyApp\
  ipa.conf            імя, bundle id, мінімальная iOS, фрэймворкі, сцягі
  src\                усе .c .m .mm .cpp .cc .cxx, рэкурсіўна
  res\                неабавязкова: капіюецца ў корань .app як ёсць (выявы, json, шрыфты…)
  lib\                неабавязкова: усе *.a адсюль лінкуюцца
  Info.plist          неабавязкова: замест згенераванага; $(VAR) і ${VAR} падстаўляюцца
  Info.extra.plist    неабавязкова: дадатковыя ключы паверх згенераванага
```

`ipa.conf` — радкі `KEY="value"`, каментары праз `#`, падстаноўка `$VAR` (`$PROJ` — тэчка праекта).

| Ключ | |
|---|---|
| `TYPE` | `app` (па змаўчанні), `dylib` або `tool` |
| `NAME`, `DISPLAY_NAME`, `BUNDLE_ID`, `VERSION`, `BUILD`, `MIN_IOS` | асноўнае. `DISPLAY_NAME` — подпіс пад іконкай |
| `FRAMEWORKS`, `LIBS` | `-framework X` і `-lX` праз прабел |
| `CFLAGS`, `LDFLAGS`, `DEFINES`, `INCLUDES` | дадатковыя сцягі, макрасы `-D`, тэчкі з загалоўкамі |
| `PCH` | прэфіксны загаловак, падключаецца ў кожны файл |
| `ARC`, `NO_ARC` | ARC уключаны па змаўчанні. `ARC="no"` выключае, у `NO_ARC` — файлы, якія збіраць без яго |
| `ICON` | адна PNG або JPG, лепш 1024×1024. Усе памеры іконак ipab нарэжа сам |
| `ENTITLEMENTS` | plist, які ўшываецца ў подпіс |
| `EMBED` | свае `.framework` / `.dylib` у `Frameworks\`, кожны падпісваецца |
| `EXTRA_RES` | яшчэ файлы або тэчкі, якія трэба пакласці ў `.app` |
| `ORIENTATIONS` | `portrait` або `landscape`; пуста — усе |
| `DEVICES` | `iphone`, `ipad` або `both` |
| `URL_SCHEMES`, `BACKGROUND_MODES` | спісы праз прабел |
| `FILE_SHARING`, `ALLOW_HTTP`, `STATUS_BAR` | `yes` — паказваць файлы праграмы ў «Файлах», дазволіць звычайны http; `hidden` — схаваць статус-бар |
| `NS*`, `UI*`, `LS*`, `CFBundle*` … | любы ключ Info.plist проста ў `ipa.conf`, напрыклад `NSCameraUsageDescription="Сканаваць QR"` |
| `FILTER`, `INSTALL_NAME` | для твікаў: у якія bundle id загружацца (пішацца `NAME.plist`), install name у dylib |
| `TIPA` | `yes` — заўсёды рабіць `.tipa` |
| `RELEASES` | куды класці рэлізы (па змаўчанні `releases\` у тэчцы ipab) |

## Што палягчае жыццё

- **Хуткая перазборка.** Файлы кампілююцца паралельна на ўсіх ядрах, перазбіраюцца толькі змененыя (і тыя, чые загалоўкі памяняліся). Змяніў сцягі ў `ipa.conf` — перазбярэцца тое, чаго гэта датычыцца.
- **Зразумелыя памылкі лінкоўкі.** На `undefined symbol: _OBJC_CLASS_$_AVPlayer` ipab падкажа дадаць `AVFoundation` у `FRAMEWORKS`. Ведае каля 40 фрэймворкаў і ходкія C-бібліятэкі (`sqlite3`, `z`, `xml2`…).
- **Праверка канфіга.** Памылка ў bundle id, крывы `MIN_IOS`, адсутная іконка ці пашкоджаны plist спыняюць зборку з выразным паведамленнем, а не даюць праграму, якая не ставіцца.
- **Поўны лог.** Усё, што вывеў clang, ляжыць у `build\build.log`, карта лінкоўкі — у `build\NAME.map`.
- **Любыя шляхі.** Прабелы, кірыліца, дужкі, апострафы і `&` у шляхах працуюць.

## Чаму не толькі gcc

gcc пад Windows умее рабіць толькі Windows-праграмы (PE/COFF). Айфону патрэбны arm64 Mach-O, злінкаваны са стабамі `.tbd` з iOS SDK, а гэта ўмеюць толькі clang і `ld64.lld`. gcc тут збірае падпісальнік.

## Што ўнутры

| | |
|---|---|
| `ipab.ps1` / `ipab.cmd` | зборшчык (PowerShell 5.1, ёсць у любой Windows) |
| `ipab-gui.ps1` / `ipab-gui.cmd` | акно (WPF, нічога ставіць не трэба) |
| `setup.ps1` / `setup.cmd` | усталёўка |
| `tools\ipasign.c` | ad-hoc подпіс Mach-O з entitlements, замена `ldid -S`. Піша CodeDirectory (SHA-256), пустыя requirements, XML- і DER-entitlements (DER абавязковы з iOS 15) |
| `runtime\availability.c` | маленькая замена compiler-rt, каб працаваў `@available` |

### Праўкі SDK, якія робіць setup

- git на Windows без правоў на сімлінкі кладзе замест іх тэкставыя файлы. setup замяняе іх сапраўднымі копіямі.
- 28 файлаў `.tbd` (у асноўным `PrivateFrameworks`), зробленых дамперам з `flat_namespace`, перакрываюць сапраўдныя стабы ўнутры `UIKit.tbd` і іншых, і lld не знаходзіць сімвалы. setup перайменоўвае іх у `.tbd.dump`.

## Swift і SwiftUI

```powershell
.\setup.cmd -Swift          # адзін раз: кампілятар Swift са swift.org у toolchains\swift
ipab new MyUI swiftui        # App + ContentView, MIN_IOS 16.0
ipab new MyApp swift         # UIKit AppDelegate (Swift)
ipab build MyUI
```

`setup.cmd -Swift` спампоўвае афіцыйны ўсталёўшчык Swift для Windows (падпісаны Apple Inc., подпіс правяраецца), але не запускае яго: дастае два патрэбныя MSI (кампілятар і яго DLL) і раскладвае іх праз `msiexec /a` у `toolchains\swift`, без правоў адміністратара і без запісу ў сістэму. Ужо ўсталяваны Swift (`%LOCALAPPDATA%\Programs\Swift`, `swiftc` у `PATH` ці `IPAB_SWIFT`) таксама падыходзіць.

- Усе `.swift` з `src\` — адзін модуль: адзін выклік `swiftc -wmo`, адзін аб'ектны файл, лінкоўка lld разам з астатнім. Рантайм Swift і SwiftUI бяруцца з самой iOS (`/usr/lib/swift`), таму `.ipa` маленькі. Swift — з `MIN_IOS` 12.2, SwiftUI — з 13, `@main App` — з 14.
- Swift, C і Objective-C змешваюцца ў адным праекце: загалоўкі ObjC бачныя ў Swift праз `src\<Назва>-Bridging-Header.h` (ці `SWIFT_BRIDGING_HEADER=` у `ipa.conf`), а `.m` можа рабіць `#import "<Назва>-Swift.h"` — яго генеруе ipab.
- `SWIFTFLAGS=` у `ipa.conf` — свае сцягі swiftc. Debug: `-Onone -D DEBUG`, release: `-O`.
- Першая зборка Swift ідзе 1-3 хвіліны (swiftc кэшуе модулі SDK у `cache\swift`), далей — секунды.

## Абмежаванні

- Няма пакетаў Swift (SwiftPM), прэв'ю SwiftUI і файлаў праекта Xcode.
- Няма `actool` / `ibtool`: `.xcassets`, `.storyboard` і `.xib` не кампілююцца. Інтэрфейс — кодам, іконка — PNG.
- Рэжыму `MANIFEST` з Linux-версіі няма.
- Подпіс толькі ad-hoc. На звычайны iPhone — праз сайдлоад з Apple ID.

## Ліцэнзія

GPL-3.0, гл. [LICENSE](../LICENSE).
