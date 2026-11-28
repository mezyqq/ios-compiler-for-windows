# ipab dla Windows

[English](../README.md) · [Русский](README.ru.md) · [Українська](README.uk.md) · [Беларуская](README.be.md) · **Polski** · [Deutsch](README.de.md) · [Español](README.es.md) · [Français](README.fr.md) · [Português](README.pt.md) · [中文](README.zh.md)

Buduje aplikacje na iOS, tweaki i narzędzia konsolowe bezpośrednio na Windowsie. Bez Maca, bez Xcode, bez maszyny wirtualnej.
Piszesz w Swifcie (UIKit albo SwiftUI), C, C++, Objective-C albo Objective-C++, a ipab robi z tego podpisany `.ipa` (albo `.dylib`, albo zwykłą binarkę).
Instalujesz przez TrollStore albo przez iloader / Sideloadly / AltStore, które podpiszą go ponownie twoim Apple ID.

To wersja na Windowsa projektu [ios-compiler-for-linux](https://github.com/mezyqq/ios-compiler-for-linux). Projekty działają w obu bez zmian.

![okno ipab](screenshot.png)

```powershell
ipab new MyApp objc          # szablony: objc | swift | swiftui | c | cpp | dylib | tool
ipab build MyApp             # build debug -> MyApp\build\MyApp.ipa
ipab build MyApp --release   # -Os i dead_strip, wersja +1, kopia w releases\
ipab watch MyApp             # przebudowuj po każdym zapisie
ipab-gui                     # to samo, tylko z przyciskami
```

## Instalacja

Najprościej pobrać `ipab-1.0.0-setup.exe` z [Releases](https://github.com/mezyqq/ios-compiler-for-windows/releases). Nie potrzebuje uprawnień administratora, a na końcu może sam uruchomić setup. Jest też przenośny `ipab-1.0.0-windows-x64.zip`. W obu przypadkach setup potrzebuje MSYS2, bo stamtąd bierze się clang.

Z gita:

Potrzebujesz [MSYS2](https://www.msys2.org) i [gita](https://git-scm.com). Potem:

```powershell
git clone https://github.com/mezyqq/ios-compiler-for-windows
cd ios-compiler-for-windows
.\setup.cmd
```

Co robi `setup.cmd` (przy kolejnym uruchomieniu pomija to, co już zrobione):

1. znajduje MSYS2 (`C:\msys64` albo `-Msys2 D:\ścieżka`) i instaluje pacmanem clang i lld z UCRT64;
2. kompiluje twoim gcc program do podpisywania `ipasign` z `tools\ipasign.c`;
3. pobiera tylko folder `iPhoneOS26.5.sdk` z [xybp888/iOS-SDKs](https://github.com/xybp888/iOS-SDKs)
   (inna wersja: `.\setup.cmd -SdkVersion 18.5`) i poprawia go pod Windowsa (szczegóły niżej);
4. dodaje folder ipab do `PATH` użytkownika, więc potem otwórz nowy terminal.

Czy wszystko jest na miejscu, sprawdzisz przez `ipab doctor`.

## Okno

`ipab-gui` (albo dwuklik na `ipab-gui.cmd`) otwiera prostą nakładkę. Sama niczego nie kompiluje: uruchamia `ipab` i pokazuje, co wypisał. Interfejs jest na razie po rosyjsku.

- Projekt otwierasz, wskazując jego `ipa.conf` albo przeciągając folder do okna. Ostatnie projekty są po lewej.
- **F5** to build, **Ctrl+F5** release, **Shift+F5** stop. „Obserwuj” przebudowuje po każdym zapisie.
- Błędy są czerwone, ostrzeżenia żółte. Dwuklik na błędzie otwiera plik w tej linii w VS Code (a jak go nie ma, w Notatniku).
- Po buildzie pojawiają się przyciski: pokaż plik w Eksploratorze, zajrzyj do środka, wyślij na podłączonego iPhone'a.
- „Nowy projekt”, „Co jest w .ipa” i „Podpisz ponownie” działają też bez otwartego projektu. Każdy `.ipa` możesz upuścić na okno, żeby go rozebrać.

## iPhone: podpis własnym Apple ID

Przycisk **iPhone (Apple ID)** albo `ipab sl` w terminalu podpisuje IPA darmowym Apple ID i instaluje je na telefonie przez USB lub Wi-Fi. Robi to `ipasl`, osobne narzędzie w Rust w `sideload\`. Jest zbudowane na [isideload](https://github.com/nab138/isideload), tej samej bibliotece co [iloader](https://github.com/nab138/iloader). Potrafi wszystko, co iloader, a do tego:

- kilka Apple ID; lista serwerów anisette z pingiem albo własny serwer;
- nowa nazwa, ikona i bundle id przed podpisem, druga kopia tej samej aplikacji, tweaki z `.dylib`, `.framework` lub `.deb`;
- sprawdzenie IPA, zanim pójdzie na nie App ID: czy nie jest zaszyfrowane i czy pasuje do telefonu;
- lista, co kiedy wygasa, i codzienne automatyczne odnawianie;
- certyfikaty, App ID, pliki parowania, SideStore i LiveContainer jednym poleceniem, narzędzia do telefonu (logi, zrzuty ekranu, bateria, pliki).

```powershell
ipab sl account add you@icloud.com   # hasło i kod 2FA wpisujesz sam
ipab install MyApp -a you            # zbuduj, podpisz tym Apple ID, zainstaluj
ipab sl install Some.ipa --name "Game 2" --icon pic.png --clone 2
ipab sl refresh --within 2           # podpisz ponownie to, co wygasa w ciągu 2 dni
```

Wszystkie 100 funkcji jest w [FEATURES.md](FEATURES.md). ipasl działa też samodzielnie na Linuksie, FreeBSD i macOS. W Releases są paczki `.deb`, `.rpm`, dla Archa, `.pkg` dla FreeBSD i `.pkg` dla macOS.

## Polecenia

| | |
|---|---|
| `ipab new <folder> [objc\|c\|cpp\|dylib\|tool]` | nowy projekt z szablonu. Nazwy spoza alfabetu łacińskiego są OK: `NAME` jest transliterowane, oryginał trafia do `DISPLAY_NAME` |
| `ipab build [folder] [flagi]` | build. Bez folderu szuka `ipa.conf` w bieżącym i wyżej, więc działa też z `src\` |
| `  -r`, `--release` | `-Os`, dead_strip, podbija `VERSION`/`BUILD` w `ipa.conf`, kopiuje wynik (i mapę linkera) do `releases\` |
| `  --no-bump` | release bez zmiany wersji |
| `  --clean` | przebuduj wszystkie pliki |
| `  --tipa` | obok `.ipa` zapisz też `.tipa` (dla TrollStore) |
| `  -v` | wypisuj pełne komendy clanga |
| `ipab watch [folder]` | zbuduj i przebudowuj po każdym zapisie. Jak build się wywali, czeka na poprawkę |
| `ipab clean [folder]` | usuń `build\` |
| `ipab vscode [folder]` | skonfiguruj VS Code: clangd z `compile_commands.json`, build pod Ctrl+Shift+B, błędy w panelu „Problemy” |
| `ipab info <plik>` | bundle id, wersja, minimalny iOS, architektury, podpis, entitlements, uprawnienia i osadzone frameworki dowolnego `.ipa`, `.app`, `.dylib` albo Mach-O |
| `ipab sign <.ipa> [-e ent.plist] [-b id] [-o out.ipa]` | podpisz ad-hoc cudzy `.ipa`, opcjonalnie ze zmianą bundle id i entitlements |
| `ipab install [.ipa\|folder]` | zainstaluj na iPhonie przez USB (wymaga `ideviceinstaller`, patrz niżej) |
| `ipab log [proces]` | log z telefonu na żywo (wymaga `libimobiledevice`) |
| `ipab doctor` | sprawdź toolchain, SDK i opcjonalne narzędzia, i podpowiedz, jak naprawić to, czego brakuje |

Zmienne środowiskowe: `IPAB_SDK` (ścieżka do SDK), `IPAB_JOBS` (ile wątków), `IPAB_VERSION` (wersja dla `--release`), `IPAB_LLVM` (folder z `clang.exe` i `ld64.lld.exe`).

Dla `install` i `log`:

```powershell
C:\msys64\usr\bin\pacman -S mingw-w64-ucrt-x86_64-ideviceinstaller mingw-w64-ucrt-x86_64-libimobiledevice
```

Telefon musi być odblokowany i ufać komputerowi. Aplikacja z podpisem ad-hoc zainstaluje się bezpośrednio tylko na jailbreaku (AppSync) albo przez TrollStore. W pozostałych przypadkach — sideload z Apple ID.

## Struktura projektu

```
MyApp\
  ipa.conf            nazwa, bundle id, minimalny iOS, frameworki, flagi
  src\                wszystkie .c .m .mm .cpp .cc .cxx, rekurencyjnie
  res\                opcjonalnie: kopiowane do katalogu głównego .app bez zmian (obrazki, json, fonty…)
  lib\                opcjonalnie: każdy *.a stąd jest linkowany
  Info.plist          opcjonalnie: zamiast wygenerowanego; $(VAR) i ${VAR} są podstawiane
  Info.extra.plist    opcjonalnie: dodatkowe klucze dołączane do wygenerowanego
```

`ipa.conf` to linie `KEY="value"`, komentarze po `#`, podstawianie `$VAR` (`$PROJ` to folder projektu).

| Klucz | |
|---|---|
| `TYPE` | `app` (domyślnie), `dylib` albo `tool` |
| `NAME`, `DISPLAY_NAME`, `BUNDLE_ID`, `VERSION`, `BUILD`, `MIN_IOS` | podstawy. `DISPLAY_NAME` to napis pod ikoną |
| `FRAMEWORKS`, `LIBS` | `-framework X` i `-lX`, oddzielone spacjami |
| `CFLAGS`, `LDFLAGS`, `DEFINES`, `INCLUDES` | dodatkowe flagi, makra `-D`, foldery z nagłówkami |
| `PCH` | nagłówek prefiksowy dołączany do każdego pliku |
| `ARC`, `NO_ARC` | ARC jest domyślnie włączony. `ARC="no"` go wyłącza, w `NO_ARC` są pliki budowane bez niego |
| `ICON` | jeden PNG albo JPG, najlepiej 1024×1024. Wszystkie rozmiary ikon ipab zrobi sam |
| `ENTITLEMENTS` | plist wszywany w podpis |
| `EMBED` | własne `.framework` / `.dylib` do `Frameworks\`, każdy jest podpisywany |
| `EXTRA_RES` | dodatkowe pliki albo foldery do skopiowania do `.app` |
| `ORIENTATIONS` | `portrait` albo `landscape`; puste oznacza wszystkie |
| `DEVICES` | `iphone`, `ipad` albo `both` |
| `URL_SCHEMES`, `BACKGROUND_MODES` | listy oddzielone spacjami |
| `FILE_SHARING`, `ALLOW_HTTP`, `STATUS_BAR` | `yes` — pokaż pliki aplikacji w „Plikach”, pozwól na zwykły http; `hidden` — ukryj pasek statusu |
| `NS*`, `UI*`, `LS*`, `CFBundle*` … | dowolny klucz Info.plist prosto w `ipa.conf`, np. `NSCameraUsageDescription="Skanowanie kodów QR"` |
| `FILTER`, `INSTALL_NAME` | dla tweaków: do których bundle id się wstrzykiwać (zapisuje `NAME.plist`), install name biblioteki |
| `TIPA` | `yes` — zawsze rób `.tipa` |
| `RELEASES` | gdzie trafiają release'y (domyślnie `releases\` w folderze ipab) |

## Co ułatwia życie

- **Szybkie przebudowy.** Pliki kompilują się równolegle na wszystkich rdzeniach, przebudowywane są tylko zmienione (i te, których nagłówki się zmieniły). Zmienisz flagi w `ipa.conf` — przebuduje się to, czego to dotyczy.
- **Zrozumiałe błędy linkera.** Gdy linker rzuci `undefined symbol: _OBJC_CLASS_$_AVPlayer`, ipab podpowie, żeby dodać `AVFoundation` do `FRAMEWORKS`. Zna około 40 frameworków i popularne biblioteki C (`sqlite3`, `z`, `xml2`…).
- **Sprawdzanie konfiguracji.** Literówka w bundle id, zły `MIN_IOS`, brakująca ikona czy zepsuty plist zatrzymują build z jasnym komunikatem, zamiast dać aplikację, która się nie zainstaluje.
- **Pełny log.** Wszystko, co wypisał clang, jest w `build\build.log`, mapa linkera w `build\NAME.map`.
- **Dowolne ścieżki.** Spacje, polskie znaki, cyrylica, nawiasy, apostrofy i `&` w ścieżkach działają.

## Czemu nie sam gcc

gcc na Windowsie robi tylko programy na Windowsa (PE/COFF). iPhone potrzebuje arm64 Mach-O zlinkowanego ze stubami `.tbd` z iOS SDK, a to potrafią tylko clang i `ld64.lld`. gcc i tak się przydaje: kompiluje program do podpisywania.

## Co jest w środku

| | |
|---|---|
| `ipab.ps1` / `ipab.cmd` | builder (PowerShell 5.1, jest w każdym Windowsie) |
| `ipab-gui.ps1` / `ipab-gui.cmd` | okno (WPF, nic nie trzeba instalować) |
| `setup.ps1` / `setup.cmd` | instalator |
| `tools\ipasign.c` | podpis ad-hoc Mach-O z entitlements, zamiennik `ldid -S`. Zapisuje CodeDirectory (SHA-256), puste requirements, entitlements w XML i DER (DER jest wymagany od iOS 15) |
| `runtime\availability.c` | mały zamiennik compiler-rt, żeby działało `@available` |

### Poprawki SDK, które robi setup

- git na Windowsie bez uprawnień do symlinków zapisuje je jako pliki tekstowe. setup zamienia je na prawdziwe kopie.
- 28 plików `.tbd` (głównie `PrivateFrameworks`) zrobionych dumperem z `flat_namespace` przykrywa prawdziwe stuby w `UIKit.tbd` i innych, przez co lld nie znajduje symboli. setup zmienia ich nazwy na `.tbd.dump`.

## Swift i SwiftUI

```powershell
.\setup.cmd -Swift          # raz: kompilator Swifta ze swift.org do toolchains\swift
ipab new MyUI swiftui        # App + ContentView, MIN_IOS 16.0
ipab new MyApp swift         # UIKit AppDelegate (Swift)
ipab build MyUI
```

`setup.cmd -Swift` pobiera oficjalny instalator Swifta dla Windows (podpisany przez Apple Inc., podpis jest sprawdzany), ale go nie uruchamia: wyciąga dwa potrzebne pakiety MSI (kompilator i jego DLL) i rozkłada je przez `msiexec /a` do `toolchains\swift`, bez praw administratora i bez zapisu w systemie. Już zainstalowany Swift (`%LOCALAPPDATA%\Programs\Swift`, `swiftc` w `PATH` albo `IPAB_SWIFT`) też działa.

- Wszystkie `.swift` z `src\` to jeden moduł: jedno wywołanie `swiftc -wmo`, jeden plik obiektowy, linkowanie lld razem z resztą. Runtime Swifta i SwiftUI pochodzą z samego iOS (`/usr/lib/swift`), więc `.ipa` jest mały. Swift wymaga `MIN_IOS` 12.2+, SwiftUI 13+, `@main App` 14+.
- Swift, C i Objective-C mieszają się w jednym projekcie: nagłówki ObjC trafiają do Swifta przez `src\<Nazwa>-Bridging-Header.h` (albo `SWIFT_BRIDGING_HEADER=` w `ipa.conf`), a plik `.m` może zrobić `#import "<Nazwa>-Swift.h"`, który generuje ipab.
- `SWIFTFLAGS=` w `ipa.conf` to dodatkowe flagi swiftc. Debug: `-Onone -D DEBUG`, release: `-O`.
- Pierwsza kompilacja Swifta trwa 1-3 minuty (swiftc cache'uje moduły SDK w `cache\swift`), potem sekundy.

## Ograniczenia

- Brak pakietów Swifta (SwiftPM), podglądu SwiftUI i plików projektu Xcode.
- Brak `actool` / `ibtool`: `.xcassets`, `.storyboard` i `.xib` nie są kompilowane. Interfejs robisz w kodzie, ikonę dajesz jako PNG.
- Tryb `MANIFEST` z wersji na Linuksa nie jest obsługiwany.
- Podpis tylko ad-hoc. Na zwykłego iPhone'a — sideload z Apple ID.

## Licencja

GPL-3.0, patrz [LICENSE](../LICENSE).
