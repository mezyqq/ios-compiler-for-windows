# ipab для Windows

[English](../README.md) · [Русский](README.ru.md) · **Українська** · [Беларуская](README.be.md) · [Polski](README.pl.md) · [Deutsch](README.de.md) · [Español](README.es.md) · [Français](README.fr.md) · [Português](README.pt.md) · [中文](README.zh.md)

Збирає iOS-застосунки, твіки та консольні утиліти просто у Windows. Без Mac, без Xcode, без віртуалок.
Пишеш на Swift (UIKit або SwiftUI), C, C++, Objective-C чи Objective-C++, а ipab робить із цього підписаний `.ipa` (або `.dylib`, або звичайний бінарник).
Встановлюється через TrollStore або через iloader / Sideloadly / AltStore — вони перепідпишуть його твоїм Apple ID.

Це Windows-версія [ios-compiler-for-linux](https://github.com/mezyqq/ios-compiler-for-linux), проєкти між ними переносяться без змін.

![вікно ipab](screenshot.png)

```powershell
ipab new MyApp objc          # шаблони: objc | swift | swiftui | c | cpp | dylib | tool
ipab build MyApp             # debug-збірка -> MyApp\build\MyApp.ipa
ipab build MyApp --release   # -Os і dead_strip, версія +1, копія в releases\
ipab watch MyApp             # перезбирати після кожного збереження
ipab-gui                     # те саме, тільки з кнопками
```

## Встановлення

Найпростіше завантажити `ipab-1.0.0-setup.exe` з [релізів](https://github.com/mezyqq/ios-compiler-for-windows/releases). Йому не потрібні права адміністратора, і наприкінці він може сам запустити setup. Є й портативний `ipab-1.0.0-windows-x64.zip`. В обох випадках setup потрібен MSYS2, звідти береться clang.

Через git:

Потрібні [MSYS2](https://www.msys2.org) і [git](https://git-scm.com). Далі:

```powershell
git clone https://github.com/mezyqq/ios-compiler-for-windows
cd ios-compiler-for-windows
.\setup.cmd
```

Що робить `setup.cmd` (під час повторного запуску пропускає вже зроблене):

1. знаходить MSYS2 (`C:\msys64` або `-Msys2 D:\шлях`) і ставить через pacman clang і lld з UCRT64;
2. збирає підписувач `ipasign` з `tools\ipasign.c` твоїм gcc;
3. завантажує лише теку `iPhoneOS26.5.sdk` з [xybp888/iOS-SDKs](https://github.com/xybp888/iOS-SDKs)
   (інша версія: `.\setup.cmd -SdkVersion 18.5`) і виправляє її під Windows (деталі нижче);
4. додає теку ipab до `PATH` користувача — після цього відкрий новий термінал.

Перевірити, що все на місці: `ipab doctor`.

## Вікно

`ipab-gui` (або подвійний клік по `ipab-gui.cmd`) відкриває невелику оболонку. Сама вона нічого не збирає: запускає `ipab` і показує вивід. Інтерфейс поки що російською.

- Проєкт відкривається через його `ipa.conf` або перетягуванням теки у вікно. Нещодавні проєкти ліворуч.
- **F5** — збірка, **Ctrl+F5** — реліз, **Shift+F5** — стоп. «Стежити» перезбирає після кожного збереження.
- Помилки червоні, попередження жовті. Подвійний клік по помилці відкриває файл на цьому рядку у VS Code (якщо його немає — у Блокноті).
- Після збірки з'являються кнопки: показати файл у провіднику, подивитися, що всередині, встановити на підключений iPhone.
- «Новий проєкт», «Що всередині .ipa» і «Перепідписати» працюють і без відкритого проєкту. Будь-який `.ipa` можна кинути у вікно, щоб його розібрати.

## iPhone: підпис своїм Apple ID

Кнопка **iPhone (Apple ID)** або `ipab sl` у терміналі підписує IPA безкоштовним Apple ID і ставить його на телефон через USB або Wi-Fi. Це робить `ipasl`, окрема утиліта на Rust у `sideload\`. Вона побудована на [isideload](https://github.com/nab138/isideload), тій самій бібліотеці, що й [iloader](https://github.com/nab138/iloader). Вміє все, що iloader, і ще:

- кілька Apple ID; список anisette-серверів із пінгом або свій сервер;
- нові назва, іконка й bundle id до підпису, друга копія того самого застосунку, твіки з `.dylib`, `.framework` або `.deb`;
- перевірка IPA до того, як на нього витрачено App ID: чи не зашифрований він і чи підходить телефону;
- список, у чого коли спливає підпис, і автопродовження раз на день;
- сертифікати, App ID, pairing-файли, SideStore і LiveContainer однією командою, інструменти для телефона (логи, скриншоти, батарея, файли).

```powershell
ipab sl account add you@icloud.com   # пароль і код 2FA вводиш сам
ipab install MyApp -a you            # зібрати, підписати цим Apple ID, встановити
ipab sl install Some.ipa --name "Game 2" --icon pic.png --clone 2
ipab sl refresh --within 2           # перепідписати те, що спливає найближчі 2 дні
```

Усі 100 функцій перелічено в [FEATURES.md](FEATURES.md). ipasl працює й сам по собі на Linux, FreeBSD і macOS. У релізах є `.deb`, `.rpm`, пакет для Arch, `.pkg` для FreeBSD і `.pkg` для macOS.

## Команди

| | |
|---|---|
| `ipab new <тека> [objc\|c\|cpp\|dylib\|tool]` | новий проєкт із шаблону. Кирилиця в назві не заважає: `NAME` транслітерується, оригінал іде в `DISPLAY_NAME` |
| `ipab build [тека] [прапорці]` | збірка. Без теки шукає `ipa.conf` у поточній і вище, тож працює і з `src\` |
| `  -r`, `--release` | `-Os`, dead_strip, збільшує `VERSION`/`BUILD` в `ipa.conf`, кладе результат (і карту лінкування) в `releases\` |
| `  --no-bump` | реліз без зміни версії |
| `  --clean` | перезібрати всі файли |
| `  --tipa` | поруч із `.ipa` покласти ще й `.tipa` (для TrollStore) |
| `  -v` | друкувати команди clang повністю |
| `ipab watch [тека]` | зібрати й перезбирати після кожного збереження. Якщо збірка впала, чекає на виправлення |
| `ipab clean [тека]` | видалити `build\` |
| `ipab vscode [тека]` | налаштувати VS Code: clangd з `compile_commands.json`, збірка по Ctrl+Shift+B, помилки на панелі «Проблеми» |
| `ipab info <файл>` | bundle id, версія, мінімальна iOS, архітектури, підпис, entitlements, дозволи та вкладені фреймворки будь-якого `.ipa`, `.app`, `.dylib` чи Mach-O |
| `ipab sign <.ipa> [-e ent.plist] [-b id] [-o out.ipa]` | ad-hoc перепідпис чужого `.ipa`, можна змінити bundle id і entitlements |
| `ipab install [.ipa\|тека]` | встановити на iPhone через USB (потрібен `ideviceinstaller`, див. нижче) |
| `ipab log [процес]` | живий лог із телефона (потрібен `libimobiledevice`) |
| `ipab doctor` | перевірити тулчейн, SDK і необов'язкові утиліти та підказати, як полагодити те, чого бракує |

Змінні середовища: `IPAB_SDK` (шлях до SDK), `IPAB_JOBS` (кількість потоків), `IPAB_VERSION` (версія для `--release`), `IPAB_LLVM` (тека з `clang.exe` і `ld64.lld.exe`).

Для `install` і `log`:

```powershell
C:\msys64\usr\bin\pacman -S mingw-w64-ucrt-x86_64-ideviceinstaller mingw-w64-ucrt-x86_64-libimobiledevice
```

Телефон має бути розблокований і довіряти комп'ютеру. Застосунок з ad-hoc підписом встановиться напряму лише на джейлбрейк (AppSync) або через TrollStore. В інших випадках — сайдлоад з Apple ID.

## Як влаштований проєкт

```
MyApp\
  ipa.conf            назва, bundle id, мінімальна iOS, фреймворки, прапорці
  src\                усі .c .m .mm .cpp .cc .cxx, рекурсивно
  res\                необов'язково: копіюється в корінь .app як є (зображення, json, шрифти…)
  lib\                необов'язково: усі *.a звідси лінкуються
  Info.plist          необов'язково: замість згенерованого; $(VAR) і ${VAR} підставляються
  Info.extra.plist    необов'язково: додаткові ключі поверх згенерованого
```

`ipa.conf` — рядки `KEY="value"`, коментарі через `#`, підстановка `$VAR` (`$PROJ` — тека проєкту).

| Ключ | |
|---|---|
| `TYPE` | `app` (типово), `dylib` або `tool` |
| `NAME`, `DISPLAY_NAME`, `BUNDLE_ID`, `VERSION`, `BUILD`, `MIN_IOS` | основне. `DISPLAY_NAME` — підпис під іконкою |
| `FRAMEWORKS`, `LIBS` | `-framework X` і `-lX` через пробіл |
| `CFLAGS`, `LDFLAGS`, `DEFINES`, `INCLUDES` | додаткові прапорці, макроси `-D`, теки із заголовками |
| `PCH` | префіксний заголовок, підключається в кожен файл |
| `ARC`, `NO_ARC` | ARC увімкнено типово. `ARC="no"` вимикає, у `NO_ARC` — файли, які збирати без нього |
| `ICON` | одна PNG або JPG, краще 1024×1024. Усі розміри іконок ipab наріже сам |
| `ENTITLEMENTS` | plist, який вшивається в підпис |
| `EMBED` | свої `.framework` / `.dylib` у `Frameworks\`, кожен підписується |
| `EXTRA_RES` | ще файли або теки, які треба покласти в `.app` |
| `ORIENTATIONS` | `portrait` або `landscape`; порожньо — усі |
| `DEVICES` | `iphone`, `ipad` або `both` |
| `URL_SCHEMES`, `BACKGROUND_MODES` | списки через пробіл |
| `FILE_SHARING`, `ALLOW_HTTP`, `STATUS_BAR` | `yes` — показувати файли застосунку у «Файлах», дозволити звичайний http; `hidden` — сховати статус-бар |
| `NS*`, `UI*`, `LS*`, `CFBundle*` … | будь-який ключ Info.plist просто в `ipa.conf`, наприклад `NSCameraUsageDescription="Сканувати QR"` |
| `FILTER`, `INSTALL_NAME` | для твіків: у які bundle id вантажитися (пишеться `NAME.plist`), install name у dylib |
| `TIPA` | `yes` — завжди робити `.tipa` |
| `RELEASES` | куди класти релізи (типово `releases\` у теці ipab) |

## Що полегшує життя

- **Швидке перезбирання.** Файли компілюються паралельно на всіх ядрах, перезбираються лише змінені (і ті, чиї заголовки змінилися). Змінив прапорці в `ipa.conf` — перезбереться те, чого це стосується.
- **Зрозумілі помилки лінкування.** На `undefined symbol: _OBJC_CLASS_$_AVPlayer` ipab підкаже додати `AVFoundation` у `FRAMEWORKS`. Знає близько 40 фреймворків і ходові C-бібліотеки (`sqlite3`, `z`, `xml2`…).
- **Перевірка конфігу.** Одрук у bundle id, кривий `MIN_IOS`, відсутня іконка чи зламаний plist зупиняють збірку зі зрозумілим повідомленням, а не дають застосунок, який не встановлюється.
- **Повний лог.** Усе, що вивів clang, лежить у `build\build.log`, карта лінкування — у `build\NAME.map`.
- **Будь-які шляхи.** Пробіли, кирилиця, дужки, апострофи та `&` у шляхах працюють.

## Чому не лише gcc

gcc під Windows уміє робити лише Windows-програми (PE/COFF). Айфону потрібен arm64 Mach-O, злінкований зі стабами `.tbd` з iOS SDK, а це вміють тільки clang і `ld64.lld`. gcc тут збирає підписувач.

## Що всередині

| | |
|---|---|
| `ipab.ps1` / `ipab.cmd` | збирач (PowerShell 5.1, є в будь-якій Windows) |
| `ipab-gui.ps1` / `ipab-gui.cmd` | вікно (WPF, нічого ставити не треба) |
| `setup.ps1` / `setup.cmd` | встановлення |
| `tools\ipasign.c` | ad-hoc підпис Mach-O з entitlements, заміна `ldid -S`. Пише CodeDirectory (SHA-256), порожні requirements, XML- і DER-entitlements (DER обов'язковий з iOS 15) |
| `runtime\availability.c` | маленька заміна compiler-rt, щоб працював `@available` |

### Виправлення SDK, які робить setup

- git на Windows без прав на симлінки кладе замість них текстові файли. setup замінює їх справжніми копіями.
- 28 файлів `.tbd` (здебільшого `PrivateFrameworks`), зроблених дампером із `flat_namespace`, перекривають справжні стаби всередині `UIKit.tbd` та інших, і lld не знаходить символи. setup перейменовує їх на `.tbd.dump`.

## Swift і SwiftUI

```powershell
.\setup.cmd -Swift          # один раз: компілятор Swift зі swift.org у toolchains\swift
ipab new MyUI swiftui        # App + ContentView, MIN_IOS 16.0
ipab new MyApp swift         # UIKit AppDelegate (Swift)
ipab build MyUI
```

`setup.cmd -Swift` завантажує офіційний інсталятор Swift для Windows (підписаний Apple Inc., підпис перевіряється), але не запускає його: дістає два потрібні MSI (компілятор і його DLL) і розкладає їх через `msiexec /a` у `toolchains\swift`, без прав адміністратора й без запису в систему. Уже встановлений Swift (`%LOCALAPPDATA%\Programs\Swift`, `swiftc` у `PATH` або `IPAB_SWIFT`) теж підходить.

- Усі `.swift` із `src\` — один модуль: один виклик `swiftc -wmo`, один об'єктний файл, лінкування lld разом з рештою. Рантайм Swift і SwiftUI беруться з самої iOS (`/usr/lib/swift`), тому `.ipa` маленький. Swift — з `MIN_IOS` 12.2, SwiftUI — з 13, `@main App` — з 14.
- Swift, C та Objective-C змішуються в одному проєкті: заголовки ObjC видно у Swift через `src\<Назва>-Bridging-Header.h` (або `SWIFT_BRIDGING_HEADER=` в `ipa.conf`), а `.m` може робити `#import "<Назва>-Swift.h"` — його генерує ipab.
- `SWIFTFLAGS=` в `ipa.conf` — власні прапорці swiftc. Debug: `-Onone -D DEBUG`, release: `-O`.
- Перша збірка Swift триває 1-3 хвилини (swiftc кешує модулі SDK у `cache\swift`), далі — секунди.

## Обмеження

- Немає пакетів Swift (SwiftPM), прев'ю SwiftUI та файлів проєкту Xcode.
- Немає `actool` / `ibtool`: `.xcassets`, `.storyboard` і `.xib` не компілюються. Інтерфейс — кодом, іконка — PNG.
- Режиму `MANIFEST` з Linux-версії немає.
- Підпис лише ad-hoc. На звичайний iPhone — через сайдлоад з Apple ID.

## Ліцензія

GPL-3.0, див. [LICENSE](../LICENSE).
