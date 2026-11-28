# ipab для Windows

[English](../README.md) · **Русский** · [Українська](README.uk.md) · [Беларуская](README.be.md) · [Polski](README.pl.md) · [Deutsch](README.de.md) · [Español](README.es.md) · [Français](README.fr.md) · [Português](README.pt.md) · [中文](README.zh.md)

Собирает iOS-приложения, твики и консольные утилиты прямо в Windows. Без Mac, без Xcode, без виртуалок.
Пишешь на Swift (UIKit или SwiftUI), C, C++, Objective-C или Objective-C++, ipab делает из этого подписанный `.ipa` (или `.dylib`, или голый бинарь).
Ставится через TrollStore или через iloader / Sideloadly / AltStore — они переподпишут его твоим Apple ID.

Это Windows-версия [ios-compiler-for-linux](https://github.com/mezyqq/ios-compiler-for-linux), проекты между ними переносятся как есть.

![окно ipab](screenshot.png)

```powershell
ipab new MyApp objc          # шаблоны: objc | swift | swiftui | c | cpp | dylib | tool
ipab build MyApp             # debug-сборка -> MyApp\build\MyApp.ipa
ipab build MyApp --release   # -Os и dead_strip, версия +1, копия в releases\
ipab watch MyApp             # пересобирать при каждом сохранении
ipab-gui                     # то же самое, только с кнопками
```

## Установка

Проще всего скачать `ipab-1.0.0-setup.exe` из [релизов](https://github.com/mezyqq/ios-compiler-for-windows/releases). Ему не нужны права админа, и в конце он может сам запустить setup. Есть и портативный `ipab-1.0.0-windows-x64.zip`. В обоих случаях setup нужен MSYS2, оттуда берётся clang.

Через git:

Нужны [MSYS2](https://www.msys2.org) и [git](https://git-scm.com). Дальше:

```powershell
git clone https://github.com/mezyqq/ios-compiler-for-windows
cd ios-compiler-for-windows
.\setup.cmd
```

Что делает `setup.cmd` (при повторном запуске пропускает уже сделанное):

1. находит MSYS2 (`C:\msys64` или `-Msys2 D:\путь`) и ставит через pacman clang и lld из UCRT64;
2. собирает подписывалку `ipasign` из `tools\ipasign.c` твоим gcc;
3. скачивает только папку `iPhoneOS26.5.sdk` из [xybp888/iOS-SDKs](https://github.com/xybp888/iOS-SDKs)
   (другая версия: `.\setup.cmd -SdkVersion 18.5`) и правит её под Windows (подробности ниже);
4. добавляет папку ipab в пользовательский `PATH` — после этого открой новый терминал.

Проверить, что всё на месте: `ipab doctor`.

## Окно

`ipab-gui` (или двойной клик по `ipab-gui.cmd`) открывает небольшую оболочку. Сама она ничего не собирает: запускает `ipab` и показывает вывод.

- Проект открывается через его `ipa.conf` или перетаскиванием папки в окно. Недавние проекты слева.
- **F5** — сборка, **Ctrl+F5** — релиз, **Shift+F5** — стоп. «Следить» пересобирает при каждом сохранении.
- Ошибки красные, предупреждения жёлтые. Двойной клик по ошибке открывает файл на этой строке в VS Code (если его нет — в Блокноте).
- После сборки появляются кнопки: показать файл в проводнике, посмотреть, что внутри, поставить на подключённый iPhone.
- «Новый проект», «Что внутри .ipa» и «Переподписать» работают и без открытого проекта. Любой `.ipa` можно бросить в окно, чтобы его разобрать.

## iPhone: подпись своим Apple ID

Кнопка **iPhone (Apple ID)** или `ipab sl` в терминале подписывает IPA бесплатным Apple ID и ставит его на телефон по USB или Wi-Fi. Это делает `ipasl`, отдельная утилита на Rust в `sideload\`. Она построена на [isideload](https://github.com/nab138/isideload), той же библиотеке, что и [iloader](https://github.com/nab138/iloader). Умеет всё, что iloader, и ещё:

- несколько Apple ID; список anisette-серверов с пингом или свой сервер;
- новые имя, иконка и bundle id до подписи, вторая копия того же приложения, твики из `.dylib`, `.framework` или `.deb`;
- проверка IPA до того, как на него потрачен App ID: не зашифрован ли он и подходит ли телефону;
- список, у чего когда кончается подпись, и автопродление раз в день;
- сертификаты, App ID, pairing-файлы, SideStore и LiveContainer одной командой, инструменты для телефона (логи, скриншоты, батарея, файлы).

```powershell
ipab sl account add you@icloud.com   # пароль и код 2FA вводишь сам
ipab install MyApp -a you            # собрать, подписать этим Apple ID, поставить
ipab sl install Some.ipa --name "Game 2" --icon pic.png --clone 2
ipab sl refresh --within 2           # переподписать то, что истекает в ближайшие 2 дня
```

Все 100 функций перечислены в [FEATURES.md](FEATURES.md). ipasl работает и сам по себе на Linux, FreeBSD и macOS. В релизах есть `.deb`, `.rpm`, пакет для Arch, `.pkg` для FreeBSD и `.pkg` для macOS.

## Команды

| | |
|---|---|
| `ipab new <папка> [objc\|c\|cpp\|dylib\|tool]` | новый проект из шаблона. Кириллица в названии — не проблема: `NAME` транслитерируется, оригинал уходит в `DISPLAY_NAME` |
| `ipab build [папка] [флаги]` | сборка. Без папки ищет `ipa.conf` в текущей и выше, так что работает и из `src\` |
| `  -r`, `--release` | `-Os`, dead_strip, увеличивает `VERSION`/`BUILD` в `ipa.conf`, кладёт результат (и карту линковки) в `releases\` |
| `  --no-bump` | релиз без смены версии |
| `  --clean` | пересобрать все файлы |
| `  --tipa` | рядом с `.ipa` положить ещё и `.tipa` (для TrollStore) |
| `  -v` | печатать команды clang целиком |
| `ipab watch [папка]` | собрать и пересобирать при каждом сохранении. Если сборка упала, ждёт исправления |
| `ipab clean [папка]` | удалить `build\` |
| `ipab vscode [папка]` | настроить VS Code: clangd с `compile_commands.json`, сборка по Ctrl+Shift+B, ошибки в панели «Проблемы» |
| `ipab info <файл>` | bundle id, версия, минимальная iOS, архитектуры, подпись, entitlements, разрешения и вложенные фреймворки любого `.ipa`, `.app`, `.dylib` или Mach-O |
| `ipab sign <.ipa> [-e ent.plist] [-b id] [-o out.ipa]` | ad-hoc переподпись чужого `.ipa`, можно сменить bundle id и entitlements |
| `ipab install [.ipa\|папка]` | поставить на iPhone по USB (нужен `ideviceinstaller`, см. ниже) |
| `ipab log [процесс]` | живой лог с телефона (нужен `libimobiledevice`) |
| `ipab doctor` | проверить тулчейн, SDK и необязательные утилиты и подсказать, как починить недостающее |

Переменные окружения: `IPAB_SDK` (путь к SDK), `IPAB_JOBS` (сколько потоков), `IPAB_VERSION` (версия для `--release`), `IPAB_LLVM` (папка с `clang.exe` и `ld64.lld.exe`).

Для `install` и `log`:

```powershell
C:\msys64\usr\bin\pacman -S mingw-w64-ucrt-x86_64-ideviceinstaller mingw-w64-ucrt-x86_64-libimobiledevice
```

Телефон должен быть разблокирован и доверять компьютеру. Приложение с ad-hoc подписью встанет напрямую только на джейлбрейк (AppSync) или через TrollStore. В остальных случаях — сайдлоад с Apple ID.

## Как устроен проект

```
MyApp\
  ipa.conf            имя, bundle id, минимальная iOS, фреймворки, флаги
  src\                все .c .m .mm .cpp .cc .cxx, рекурсивно
  res\                необязательно: копируется в корень .app как есть (картинки, json, шрифты…)
  lib\                необязательно: все *.a отсюда линкуются
  Info.plist          необязательно: вместо сгенерированного; $(VAR) и ${VAR} подставляются
  Info.extra.plist    необязательно: дополнительные ключи поверх сгенерированного
```

`ipa.conf` — строки `KEY="value"`, комментарии через `#`, подстановка `$VAR` (`$PROJ` — папка проекта).

| Ключ | |
|---|---|
| `TYPE` | `app` (по умолчанию), `dylib` или `tool` |
| `NAME`, `DISPLAY_NAME`, `BUNDLE_ID`, `VERSION`, `BUILD`, `MIN_IOS` | основное. `DISPLAY_NAME` — подпись под иконкой |
| `FRAMEWORKS`, `LIBS` | `-framework X` и `-lX` через пробел |
| `CFLAGS`, `LDFLAGS`, `DEFINES`, `INCLUDES` | доп. флаги, макросы `-D`, папки с заголовками |
| `PCH` | префиксный заголовок, подключается в каждый файл |
| `ARC`, `NO_ARC` | ARC включён по умолчанию. `ARC="no"` выключает, в `NO_ARC` — файлы, которые собирать без него |
| `ICON` | одна PNG или JPG, лучше 1024×1024. Все размеры иконок ipab нарежет сам |
| `ENTITLEMENTS` | plist, который зашивается в подпись |
| `EMBED` | свои `.framework` / `.dylib` в `Frameworks\`, каждый подписывается |
| `EXTRA_RES` | ещё файлы или папки, которые надо положить в `.app` |
| `ORIENTATIONS` | `portrait` или `landscape`; пусто — все |
| `DEVICES` | `iphone`, `ipad` или `both` |
| `URL_SCHEMES`, `BACKGROUND_MODES` | списки через пробел |
| `FILE_SHARING`, `ALLOW_HTTP`, `STATUS_BAR` | `yes` — показывать файлы приложения в «Файлах», разрешить обычный http; `hidden` — спрятать статус-бар |
| `NS*`, `UI*`, `LS*`, `CFBundle*` … | любой ключ Info.plist прямо в `ipa.conf`, например `NSCameraUsageDescription="Сканировать QR"` |
| `FILTER`, `INSTALL_NAME` | для твиков: в какие bundle id грузиться (пишется `NAME.plist`), install name у dylib |
| `TIPA` | `yes` — всегда делать `.tipa` |
| `RELEASES` | куда класть релизы (по умолчанию `releases\` в папке ipab) |

## Что облегчает жизнь

- **Быстрая пересборка.** Файлы компилируются параллельно на всех ядрах, пересобираются только изменённые (и те, чьи заголовки поменялись). Сменил флаги в `ipa.conf` — пересоберётся то, чего это касается.
- **Понятные ошибки линковки.** На `undefined symbol: _OBJC_CLASS_$_AVPlayer` ipab подскажет добавить `AVFoundation` в `FRAMEWORKS`. Знает около 40 фреймворков и ходовые C-библиотеки (`sqlite3`, `z`, `xml2`…).
- **Проверка конфига.** Опечатка в bundle id, кривой `MIN_IOS`, пропавшая иконка или битый plist останавливают сборку с внятным сообщением, а не дают приложение, которое не ставится.
- **Полный лог.** Всё, что вывел clang, лежит в `build\build.log`, карта линковки — в `build\NAME.map`.
- **Любые пути.** Пробелы, кириллица, скобки, апострофы и `&` в путях работают.

## Почему не только gcc

gcc под Windows умеет делать только Windows-программы (PE/COFF). Айфону нужен arm64 Mach-O, слинкованный со стабами `.tbd` из iOS SDK, а это умеют только clang и `ld64.lld`. gcc здесь собирает подписывалку.

## Что внутри

| | |
|---|---|
| `ipab.ps1` / `ipab.cmd` | сборщик (PowerShell 5.1, есть в любой Windows) |
| `ipab-gui.ps1` / `ipab-gui.cmd` | окно (WPF, ставить ничего не надо) |
| `setup.ps1` / `setup.cmd` | установка |
| `tools\ipasign.c` | ad-hoc подпись Mach-O с entitlements, замена `ldid -S`. Пишет CodeDirectory (SHA-256), пустые requirements, XML- и DER-entitlements (DER обязателен с iOS 15) |
| `runtime\availability.c` | маленькая замена compiler-rt, чтобы работал `@available` |

### Правки SDK, которые делает setup

- git на Windows без прав на симлинки кладёт вместо них текстовые файлы. setup заменяет их настоящими копиями.
- 28 файлов `.tbd` (в основном `PrivateFrameworks`), сделанных дампером с `flat_namespace`, перекрывают настоящие стабы внутри `UIKit.tbd` и других, и lld не находит символы. setup переименовывает их в `.tbd.dump`.

## Swift и SwiftUI

```powershell
.\setup.cmd -Swift          # один раз: компилятор Swift со swift.org в toolchains\swift
ipab new MyUI swiftui        # App + ContentView, MIN_IOS 16.0
ipab new MyApp swift         # UIKit AppDelegate (Swift)
ipab build MyUI
```

`setup.cmd -Swift` скачивает официальный установщик Swift для Windows (подписан Apple Inc., подпись проверяется), но не запускает его: достаёт два нужных MSI (компилятор и его DLL) и раскладывает их через `msiexec /a` в `toolchains\swift`, без прав администратора и без записи в систему. Уже стоящий Swift (`%LOCALAPPDATA%\Programs\Swift`, `swiftc` в `PATH` или `IPAB_SWIFT`) тоже подходит.

- Все `.swift` из `src\` — один модуль: один вызов `swiftc -wmo`, один объектник, линковка lld вместе с остальным. Рантайм Swift и SwiftUI берутся из самой iOS (`/usr/lib/swift`), поэтому `.ipa` маленький. Swift — с `MIN_IOS` 12.2, SwiftUI — с 13, `@main App` — с 14.
- Swift, C и Objective-C смешиваются в одном проекте: заголовки ObjC видны в Swift через `src\<Имя>-Bridging-Header.h` (или `SWIFT_BRIDGING_HEADER=` в `ipa.conf`), а `.m` может делать `#import "<Имя>-Swift.h"` — его генерирует ipab.
- `SWIFTFLAGS=` в `ipa.conf` — свои флаги swiftc. Debug: `-Onone -D DEBUG`, release: `-O`.
- Первая сборка Swift идёт 1-3 минуты (swiftc кэширует модули SDK в `cache\swift`), дальше — секунды.

## Ограничения

- Нет пакетов Swift (SwiftPM), превью SwiftUI и файлов проекта Xcode.
- Нет `actool` / `ibtool`: `.xcassets`, `.storyboard` и `.xib` не компилируются. Интерфейс — кодом, иконка — PNG.
- Режима `MANIFEST` из Linux-версии нет.
- Подпись только ad-hoc. На обычный iPhone — через сайдлоад с Apple ID.

## Лицензия

GPL-3.0, см. [LICENSE](../LICENSE).
