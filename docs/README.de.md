# ipab für Windows

[English](../README.md) · [Русский](README.ru.md) · [Українська](README.uk.md) · [Беларуская](README.be.md) · [Polski](README.pl.md) · **Deutsch** · [Español](README.es.md) · [Français](README.fr.md) · [Português](README.pt.md) · [中文](README.zh.md)

Baut iOS-Apps, Tweaks und Kommandozeilen-Tools direkt unter Windows. Kein Mac, kein Xcode, keine VM.
Du schreibst Swift (UIKit oder SwiftUI), C, C++, Objective-C oder Objective-C++, ipab macht daraus eine signierte `.ipa` (oder eine `.dylib`, oder ein nacktes Binary).
Installiert wird mit TrollStore oder mit iloader / Sideloadly / AltStore, die das Ergebnis mit deiner Apple-ID neu signieren.

Das ist die Windows-Version von [ios-compiler-for-linux](https://github.com/mezyqq/ios-compiler-for-linux). Projekte laufen in beiden ohne Änderungen.

![ipab-Fenster](screenshot.png)

```powershell
ipab new MyApp objc          # Vorlagen: objc | swift | swiftui | c | cpp | dylib | tool
ipab build MyApp             # Debug-Build -> MyApp\build\MyApp.ipa
ipab build MyApp --release   # -Os + dead_strip, Version +1, Kopie nach releases\
ipab watch MyApp             # bei jedem Speichern neu bauen
ipab-gui                     # dasselbe mit Knöpfen
```

## Installation

Am schnellsten geht es mit `ipab-1.0.0-setup.exe` aus den [Releases](https://github.com/mezyqq/ios-compiler-for-windows/releases). Es braucht keine Adminrechte und kann am Ende gleich setup starten. Es gibt auch ein portables `ipab-1.0.0-windows-x64.zip`. In beiden Fällen braucht setup MSYS2, weil clang von dort kommt.

Aus git:

Du brauchst [MSYS2](https://www.msys2.org) und [git](https://git-scm.com). Dann:

```powershell
git clone https://github.com/mezyqq/ios-compiler-for-windows
cd ios-compiler-for-windows
.\setup.cmd
```

Was `setup.cmd` macht (beim nächsten Aufruf wird übersprungen, was schon erledigt ist):

1. sucht MSYS2 (`C:\msys64` oder `-Msys2 D:\Pfad`) und installiert clang und lld aus UCRT64 per pacman;
2. baut den Signierer `ipasign` aus `tools\ipasign.c` mit deinem gcc;
3. lädt nur den Ordner `iPhoneOS26.5.sdk` aus [xybp888/iOS-SDKs](https://github.com/xybp888/iOS-SDKs) herunter
   (andere Version: `.\setup.cmd -SdkVersion 18.5`) und passt ihn für Windows an (Details unten);
4. trägt den ipab-Ordner in deinen Benutzer-`PATH` ein, danach also ein neues Terminal öffnen.

Ob alles da ist, zeigt `ipab doctor`.

## Das Fenster

`ipab-gui` (oder Doppelklick auf `ipab-gui.cmd`) öffnet eine kleine Oberfläche. Sie baut selbst nichts, sondern startet `ipab` und zeigt die Ausgabe. Die Oberfläche ist vorerst auf Russisch.

- Ein Projekt öffnest du über seine `ipa.conf` oder indem du den Ordner ins Fenster ziehst. Die letzten Projekte stehen links.
- **F5** baut, **Ctrl+F5** macht ein Release, **Shift+F5** bricht ab. „Beobachten“ baut bei jedem Speichern neu.
- Fehler sind rot, Warnungen gelb. Ein Doppelklick auf einen Fehler öffnet die Datei an der Stelle in VS Code (ohne VS Code im Editor).
- Nach dem Build gibt es Knöpfe: Datei im Explorer zeigen, reinschauen, auf ein angeschlossenes iPhone spielen.
- „Neues Projekt“, „Was steckt in der .ipa“ und „Neu signieren“ gehen auch ohne offenes Projekt. Jede `.ipa` kann man aufs Fenster ziehen, um sie zu untersuchen.

## iPhone: mit der eigenen Apple-ID signieren

Der Knopf **iPhone (Apple ID)** oder `ipab sl` im Terminal signiert eine IPA mit einer kostenlosen Apple-ID und installiert sie über USB oder WLAN auf dem Telefon. Das macht `ipasl`, ein eigenes Rust-Tool in `sideload\`. Es baut auf [isideload](https://github.com/nab138/isideload) auf, derselben Bibliothek wie [iloader](https://github.com/nab138/iloader). Es kann alles, was iloader kann, und dazu:

- mehrere Apple-IDs, eine Liste von Anisette-Servern mit Ping oder ein eigener Server;
- neuer Name, neues Icon und neue Bundle-ID vor dem Signieren, eine zweite Kopie derselben App, Tweaks aus `.dylib`, `.framework` oder `.deb`;
- eine Prüfung der IPA, bevor eine App-ID dafür draufgeht: verschlüsselt oder nicht, passt sie zum Telefon;
- eine Liste, was wann abläuft, und tägliches automatisches Erneuern;
- Zertifikate, App-IDs, Pairing-Dateien, SideStore und LiveContainer mit einem Befehl, Werkzeuge fürs Gerät (Logs, Screenshots, Akku, Dateien).

```powershell
ipab sl account add you@icloud.com   # Passwort und 2FA-Code tippst du selbst ein
ipab install MyApp -a you            # bauen, mit dieser Apple-ID signieren, installieren
ipab sl install Some.ipa --name "Game 2" --icon pic.png --clone 2
ipab sl refresh --within 2           # neu signieren, was in 2 Tagen abläuft
```

Alle 100 Funktionen stehen in [FEATURES.md](FEATURES.md). ipasl läuft auch allein unter Linux, FreeBSD und macOS. Auf der Release-Seite gibt es `.deb`, `.rpm`, Arch-Pakete, `.pkg` für FreeBSD und `.pkg` für macOS.

## Befehle

| | |
|---|---|
| `ipab new <ordner> [objc\|c\|cpp\|dylib\|tool]` | neues Projekt aus einer Vorlage. Nicht-lateinische Namen gehen: `NAME` wird transliteriert, das Original landet in `DISPLAY_NAME` |
| `ipab build [ordner] [flags]` | bauen. Ohne Ordner sucht es `ipa.conf` im aktuellen Ordner und darüber, klappt also auch aus `src\` |
| `  -r`, `--release` | `-Os`, dead_strip, erhöht `VERSION`/`BUILD` in `ipa.conf`, kopiert das Ergebnis (und die Link-Map) nach `releases\` |
| `  --no-bump` | Release ohne Versionsänderung |
| `  --clean` | alle Dateien neu bauen |
| `  --tipa` | neben die `.ipa` auch eine `.tipa` legen (TrollStore) |
| `  -v` | vollständige clang-Aufrufe ausgeben |
| `ipab watch [ordner]` | bauen und bei jedem Speichern neu bauen. Ist der Build kaputt, wartet es auf den Fix |
| `ipab clean [ordner]` | `build\` löschen |
| `ipab vscode [ordner]` | VS Code einrichten: clangd mit `compile_commands.json`, Build per Ctrl+Shift+B, Fehler im Panel „Probleme“ |
| `ipab info <datei>` | Bundle-ID, Version, minimales iOS, Architekturen, Signatur, Entitlements, Berechtigungen und eingebettete Frameworks jeder `.ipa`, `.app`, `.dylib` oder Mach-O-Datei |
| `ipab sign <.ipa> [-e ent.plist] [-b id] [-o out.ipa]` | fremde `.ipa` ad-hoc neu signieren, auf Wunsch mit anderer Bundle-ID und anderen Entitlements |
| `ipab install [.ipa\|ordner]` | per USB aufs iPhone installieren (braucht `ideviceinstaller`, siehe unten) |
| `ipab log [prozess]` | Live-Log vom Telefon (braucht `libimobiledevice`) |
| `ipab doctor` | Toolchain, SDK und optionale Tools prüfen und sagen, wie man Fehlendes nachrüstet |

Umgebungsvariablen: `IPAB_SDK` (SDK-Pfad), `IPAB_JOBS` (parallele Jobs), `IPAB_VERSION` (Version für `--release`), `IPAB_LLVM` (Ordner mit `clang.exe` und `ld64.lld.exe`).

Für `install` und `log`:

```powershell
C:\msys64\usr\bin\pacman -S mingw-w64-ucrt-x86_64-ideviceinstaller mingw-w64-ucrt-x86_64-libimobiledevice
```

Das Telefon muss entsperrt sein und dem Rechner vertrauen. Eine ad-hoc signierte App lässt sich direkt nur auf einem Gerät mit Jailbreak (AppSync) oder über TrollStore installieren. Sonst per Sideload mit deiner Apple-ID.

## Projektaufbau

```
MyApp\
  ipa.conf            Name, Bundle-ID, minimales iOS, Frameworks, Flags
  src\                alle .c .m .mm .cpp .cc .cxx, rekursiv
  res\                optional, wird unverändert ins Wurzelverzeichnis der .app kopiert (Bilder, json, Schriften…)
  lib\                optional, jede *.a hier wird gelinkt
  Info.plist          optional, statt der generierten; $(VAR) und ${VAR} werden ersetzt
  Info.extra.plist    optional, zusätzliche Schlüssel, die in die generierte eingemischt werden
```

`ipa.conf` besteht aus Zeilen `KEY="value"`, Kommentaren mit `#` und `$VAR`-Ersetzung (`$PROJ` ist der Projektordner).

| Schlüssel | |
|---|---|
| `TYPE` | `app` (Standard), `dylib` oder `tool` |
| `NAME`, `DISPLAY_NAME`, `BUNDLE_ID`, `VERSION`, `BUILD`, `MIN_IOS` | das Grundlegende. `DISPLAY_NAME` steht unter dem Icon |
| `FRAMEWORKS`, `LIBS` | `-framework X` und `-lX`, durch Leerzeichen getrennt |
| `CFLAGS`, `LDFLAGS`, `DEFINES`, `INCLUDES` | zusätzliche Flags, `-D`-Makros, Include-Ordner |
| `PCH` | Prefix-Header, der in jede Datei eingebunden wird |
| `ARC`, `NO_ARC` | ARC ist standardmäßig an. `ARC="no"` schaltet es ab, `NO_ARC` listet Dateien, die ohne ARC gebaut werden |
| `ICON` | ein PNG oder JPG, am besten 1024×1024. Alle Icon-Größen erzeugt ipab selbst |
| `ENTITLEMENTS` | plist, die in die Signatur kommt |
| `EMBED` | eigene `.framework` / `.dylib` für `Frameworks\`, jede wird signiert |
| `EXTRA_RES` | weitere Dateien oder Ordner, die in die `.app` sollen |
| `ORIENTATIONS` | `portrait` oder `landscape`; leer heißt alle |
| `DEVICES` | `iphone`, `ipad` oder `both` |
| `URL_SCHEMES`, `BACKGROUND_MODES` | Listen, durch Leerzeichen getrennt |
| `FILE_SHARING`, `ALLOW_HTTP`, `STATUS_BAR` | `yes` zeigt die Dateien der App in „Dateien“ bzw. erlaubt normales http; `hidden` blendet die Statusleiste aus |
| `NS*`, `UI*`, `LS*`, `CFBundle*` … | jeder Info.plist-Schlüssel direkt in `ipa.conf`, z. B. `NSCameraUsageDescription="QR-Codes scannen"` |
| `FILTER`, `INSTALL_NAME` | für Tweaks: in welche Bundle-IDs geladen wird (schreibt `NAME.plist`), Install-Name der dylib |
| `TIPA` | `yes`, um immer eine `.tipa` zu erzeugen |
| `RELEASES` | wohin Releases gehen (Standard: `releases\` im ipab-Ordner) |

## Was den Alltag leichter macht

- **Schnelle Rebuilds.** Dateien werden parallel auf allen Kernen kompiliert, neu gebaut wird nur, was sich geändert hat (oder dessen Header sich geändert haben). Wer Flags in `ipa.conf` ändert, bekommt genau das neu gebaut, was davon betroffen ist.
- **Verständliche Linkerfehler.** Bei `undefined symbol: _OBJC_CLASS_$_AVPlayer` sagt ipab dir, dass `AVFoundation` in `FRAMEWORKS` fehlt. Es kennt rund 40 Frameworks und die üblichen C-Bibliotheken (`sqlite3`, `z`, `xml2`…).
- **Konfigurationsprüfung.** Ein Tippfehler in der Bundle-ID, ein falsches `MIN_IOS`, ein fehlendes Icon oder eine kaputte plist stoppen den Build mit einer klaren Meldung, statt eine App zu liefern, die sich nicht installieren lässt.
- **Vollständiges Log.** Alles, was clang ausgegeben hat, steht in `build\build.log`, die Link-Map in `build\NAME.map`.
- **Beliebige Pfade.** Leerzeichen, Umlaute, Kyrillisch, Klammern, Apostrophe und `&` in Pfaden funktionieren.

## Warum nicht einfach gcc

gcc unter Windows erzeugt nur Windows-Programme (PE/COFF). Ein iPhone braucht arm64-Mach-O, gelinkt gegen die `.tbd`-Stubs aus dem iOS-SDK, und das können nur clang und `ld64.lld`. gcc wird trotzdem gebraucht, nämlich für den Signierer.

## Was drin ist

| | |
|---|---|
| `ipab.ps1` / `ipab.cmd` | der Builder (PowerShell 5.1, ist bei Windows dabei) |
| `ipab-gui.ps1` / `ipab-gui.cmd` | das Fenster (WPF, nichts zu installieren) |
| `setup.ps1` / `setup.cmd` | Installer |
| `tools\ipasign.c` | Ad-hoc-Signierer für Mach-O mit Entitlements, Ersatz für `ldid -S`. Schreibt CodeDirectory (SHA-256), leere Requirements, Entitlements als XML und DER (DER ist ab iOS 15 Pflicht) |
| `runtime\availability.c` | kleiner Ersatz für compiler-rt, damit `@available` funktioniert |

### SDK-Korrekturen durch setup

- git unter Windows ohne Symlink-Rechte legt Symlinks als Textdateien ab. setup ersetzt sie durch echte Kopien.
- 28 `.tbd`-Dateien (meist `PrivateFrameworks`), von einem Class-Dumper mit `flat_namespace` erzeugt, verdecken die echten Stubs in `UIKit.tbd` und anderen, sodass lld Symbole nicht findet. setup benennt sie in `.tbd.dump` um.

## Swift und SwiftUI

```powershell
.\setup.cmd -Swift          # einmal: Swift-Compiler von swift.org nach toolchains\swift
ipab new MyUI swiftui        # App + ContentView, MIN_IOS 16.0
ipab new MyApp swift         # UIKit AppDelegate (Swift)
ipab build MyUI
```

`setup.cmd -Swift` lädt den offiziellen Swift-Installer für Windows (signiert von Apple Inc., die Signatur wird geprüft), startet ihn aber nicht: Es holt die zwei nötigen MSI-Pakete (Compiler und seine DLLs) heraus und entpackt sie mit `msiexec /a` nach `toolchains\swift`, ohne Adminrechte und ohne Einträge im System. Ein schon installiertes Swift (`%LOCALAPPDATA%\Programs\Swift`, `swiftc` im `PATH` oder `IPAB_SWIFT`) geht auch.

- Alle `.swift`-Dateien in `src\` sind ein Modul: ein `swiftc -wmo`-Aufruf, eine Objektdatei, gelinkt mit lld wie der Rest. Swift-Runtime und SwiftUI kommen aus iOS selbst (`/usr/lib/swift`), die `.ipa` bleibt klein. Swift braucht `MIN_IOS` 12.2+, SwiftUI 13+, `@main App` 14+.
- Swift, C und Objective-C lassen sich mischen: ObjC-Header sieht Swift über `src\<Name>-Bridging-Header.h` (oder `SWIFT_BRIDGING_HEADER=` in `ipa.conf`), und `.m`-Dateien können `#import "<Name>-Swift.h"` nutzen, das ipab erzeugt.
- `SWIFTFLAGS=` in `ipa.conf` gibt swiftc eigene Flags. Debug: `-Onone -D DEBUG`, Release: `-O`.
- Der erste Swift-Build dauert 1-3 Minuten (swiftc cacht die SDK-Module in `cache\swift`), danach Sekunden.

## Grenzen

- Keine Swift-Pakete (SwiftPM), keine SwiftUI-Previews und keine Xcode-Projektdateien.
- Kein `actool` / `ibtool`: `.xcassets`, `.storyboard` und `.xib` werden nicht kompiliert. Die Oberfläche kommt aus dem Code, das Icon als PNG.
- Der `MANIFEST`-Modus der Linux-Version wird nicht unterstützt.
- Nur Ad-hoc-Signatur. Für ein normales iPhone per Sideload mit Apple-ID.

## Lizenz

GPL-3.0, siehe [LICENSE](../LICENSE).
