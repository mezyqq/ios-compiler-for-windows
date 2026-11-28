# ipab for Windows

**English** · [Русский](docs/README.ru.md) · [Українська](docs/README.uk.md) · [Беларуская](docs/README.be.md) · [Polski](docs/README.pl.md) · [Deutsch](docs/README.de.md) · [Español](docs/README.es.md) · [Français](docs/README.fr.md) · [Português](docs/README.pt.md) · [中文](docs/README.zh.md)

Build iOS apps, tweaks and command line tools on Windows. No Mac, no Xcode, no VM.
You write Swift (UIKit or SwiftUI), C, C++, Objective-C or Objective-C++, ipab turns it into a signed `.ipa` (or `.dylib`, or a bare binary).
Install the result with TrollStore, or with iloader / Sideloadly / AltStore, which re-sign it with your Apple ID.

This is the Windows port of [ios-compiler-for-linux](https://github.com/mezyqq/ios-compiler-for-linux). Project files are compatible between the two.

![ipab window](docs/screenshot.png)

```powershell
ipab new MyApp objc          # templates: objc | swift | swiftui | c | cpp | dylib | tool
ipab build MyApp             # debug build -> MyApp\build\MyApp.ipa
ipab build MyApp --release   # -Os + dead_strip, bumps the version, copies to releases\
ipab watch MyApp             # rebuild every time you save a file
ipab-gui                     # same thing with buttons
```

## Install

The quickest way is `ipab-1.0.0-setup.exe` from [Releases](https://github.com/mezyqq/ios-compiler-for-windows/releases). It needs no admin rights and can run setup at the end. There is also a portable `ipab-1.0.0-windows-x64.zip`. Either way, setup needs MSYS2 for clang.

From git:

You need [MSYS2](https://www.msys2.org) and [git](https://git-scm.com). Then:

```powershell
git clone https://github.com/mezyqq/ios-compiler-for-windows
cd ios-compiler-for-windows
.\setup.cmd
```

`setup.cmd` does this, and skips whatever is already done if you run it again:

1. finds MSYS2 (`C:\msys64`, or pass `-Msys2 D:\path`) and installs clang and lld from UCRT64 with pacman;
2. builds the `ipasign` signer from `tools\ipasign.c` with your gcc;
3. downloads only the `iPhoneOS26.5.sdk` folder from [xybp888/iOS-SDKs](https://github.com/xybp888/iOS-SDKs)
   (another version: `.\setup.cmd -SdkVersion 18.5`) and fixes it up for Windows (see below);
4. adds the ipab folder to your user `PATH`, so open a new terminal afterwards.

For Swift and SwiftUI also run `.\setup.cmd -Swift` once (about 2 GB, see [Swift and SwiftUI](#swift-and-swiftui)).

Check that everything is in place with `ipab doctor`.

## The window

`ipab-gui` (or double-click `ipab-gui.cmd`) opens a small front end. It doesn't build anything itself, it runs `ipab` and shows the output. The window speaks Russian for now.

- Open a project by picking its `ipa.conf` or by dragging the folder into the window. Recent projects are on the left.
- **F5** builds, **Ctrl+F5** makes a release, **Shift+F5** stops. "Watch" keeps rebuilding on save.
- Errors are red, warnings yellow. Double-click an error and the file opens at that line in VS Code (Notepad if there's no VS Code).
- After a build you get buttons to show the file in Explorer, look inside it, or push it to a connected iPhone.
- "New project", "What's inside .ipa" and "Re-sign" work without opening a project. Drop any `.ipa` on the window to inspect it.

## iPhone: sign with your own Apple ID

The **iPhone (Apple ID)** button, or `ipab sl` in a terminal, signs an IPA with a free Apple ID and puts it on the phone over USB or Wi-Fi. This is `ipasl`, a separate Rust tool in `sideload\`, built on [isideload](https://github.com/nab138/isideload), the library behind [iloader](https://github.com/nab138/iloader). It does what iloader does, and also:

- several Apple IDs, and a list of anisette servers with ping, or your own server;
- a new name, icon and bundle id before signing, a second copy of the same app, and tweaks from `.dylib`, `.framework` or `.deb`;
- a check that the IPA isn't encrypted and fits the phone, before an App ID gets spent on it;
- a list of what expires and when, plus a daily auto-refresh;
- certificates, App IDs, pairing files, SideStore and LiveContainer in one command, and device tools (logs, screenshots, battery, files).

```powershell
ipab sl account add you@icloud.com   # you type the password and the 2FA code yourself
ipab install MyApp -a you            # build, sign with that Apple ID, install
ipab sl install Some.ipa --name "Game 2" --icon pic.png --clone 2
ipab sl refresh --within 2           # re-sign what expires within 2 days
```

All 100 features are listed in [docs/FEATURES.md](docs/FEATURES.md). ipasl also runs on its own on Linux, FreeBSD and macOS. The releases page has `.deb`, `.rpm`, Arch, FreeBSD `.pkg` and macOS `.pkg` builds.

## Commands

| | |
|---|---|
| `ipab new <dir> [objc\|c\|cpp\|dylib\|tool]` | new project from a template. Non-Latin names are fine: `NAME` gets transliterated, the original goes to `DISPLAY_NAME` |
| `ipab build [dir] [flags]` | build. Without a folder it looks for `ipa.conf` in the current folder and upwards, so it works from `src\` too |
| `  -r`, `--release` | `-Os`, dead_strip, bumps `VERSION`/`BUILD` in `ipa.conf`, copies the result (and the link map) to `releases\` |
| `  --no-bump` | release without touching the version |
| `  --clean` | rebuild every file |
| `  --tipa` | also write a `.tipa` next to the `.ipa` (TrollStore) |
| `  -v` | print full clang command lines |
| `ipab watch [dir]` | build, then rebuild on every save. A broken build waits for the fix |
| `ipab clean [dir]` | delete `build\` |
| `ipab vscode [dir]` | set up VS Code: clangd with `compile_commands.json`, Ctrl+Shift+B to build, errors in the Problems panel |
| `ipab info <file>` | bundle id, version, min iOS, architectures, signature, entitlements, permissions, embedded frameworks of any `.ipa`, `.app`, `.dylib` or Mach-O |
| `ipab sign <.ipa> [-e ent.plist] [-b id] [-o out.ipa]` | ad-hoc re-sign someone else's `.ipa`, optionally changing the bundle id and entitlements |
| `ipab install [.ipa\|dir]` | install on a USB-connected iPhone (needs `ideviceinstaller`, see below) |
| `ipab log [process]` | live syslog from the phone (needs `libimobiledevice`) |
| `ipab doctor` | check the toolchain, SDK and optional tools, and say how to fix what's missing |

Environment variables: `IPAB_SDK` (SDK path), `IPAB_JOBS` (parallel jobs), `IPAB_VERSION` (version for `--release`), `IPAB_LLVM` (folder with `clang.exe` and `ld64.lld.exe`).

For `install` and `log`:

```powershell
C:\msys64\usr\bin\pacman -S mingw-w64-ucrt-x86_64-ideviceinstaller mingw-w64-ucrt-x86_64-libimobiledevice
```

The phone must be unlocked and must trust the computer. An ad-hoc signed app only installs directly on a jailbroken phone (AppSync) or through TrollStore. Otherwise sideload it with your Apple ID.

## Project layout

```
MyApp\
  ipa.conf            name, bundle id, min iOS, frameworks, flags
  src\                every .c .m .mm .cpp .cc .cxx, recursively
  res\                optional, copied into the root of .app as is (images, json, fonts...)
  lib\                optional, every *.a here is linked
  Info.plist          optional, used instead of the generated one; $(VAR) and ${VAR} get substituted
  Info.extra.plist    optional, extra keys merged into the generated one
```

`ipa.conf` is `KEY="value"` lines with `#` comments and `$VAR` substitution (`$PROJ` is the project folder).

| Key | |
|---|---|
| `TYPE` | `app` (default), `dylib` or `tool` |
| `NAME`, `DISPLAY_NAME`, `BUNDLE_ID`, `VERSION`, `BUILD`, `MIN_IOS` | the basics. `DISPLAY_NAME` is the name under the icon |
| `FRAMEWORKS`, `LIBS` | `-framework X` and `-lX`, space separated |
| `CFLAGS`, `LDFLAGS`, `DEFINES`, `INCLUDES` | extra flags, `-D` macros, include folders |
| `PCH` | prefix header included into every file |
| `ARC`, `NO_ARC` | ARC is on by default. `ARC="no"` turns it off; `NO_ARC` lists files to build without it |
| `ICON` | one PNG or JPG, 1024×1024 is best. All icon sizes are generated |
| `ENTITLEMENTS` | plist embedded into the signature |
| `EMBED` | your own `.framework` / `.dylib` to put into `Frameworks\`, each one gets signed |
| `EXTRA_RES` | more files or folders to copy into `.app` |
| `ORIENTATIONS` | `portrait` or `landscape`; empty means all |
| `DEVICES` | `iphone`, `ipad` or both |
| `URL_SCHEMES`, `BACKGROUND_MODES` | space separated lists |
| `FILE_SHARING`, `ALLOW_HTTP`, `STATUS_BAR` | `yes` to show the app's files in Files, allow plain http, `hidden` to hide the status bar |
| `NS*`, `UI*`, `LS*`, `CFBundle*` ... | any Info.plist key straight from `ipa.conf`, e.g. `NSCameraUsageDescription="Scans QR codes"` |
| `FILTER`, `INSTALL_NAME` | for tweaks: bundle ids to inject into (writes `NAME.plist`), dylib install name |
| `TIPA` | `yes` to always write `.tipa` |
| `RELEASES` | where releases go (default `releases\` in the ipab folder) |

## Things that help day to day

- **Fast rebuilds.** Files compile in parallel on all cores and only changed files (and files whose headers changed) get rebuilt. Changing flags in `ipa.conf` rebuilds what needs rebuilding.
- **Readable link errors.** When the linker says `undefined symbol: _OBJC_CLASS_$_AVPlayer`, ipab tells you to add `AVFoundation` to `FRAMEWORKS`. It knows about 40 frameworks and the common C libraries (`sqlite3`, `z`, `xml2`...).
- **Config checks.** Typos in the bundle id, bad `MIN_IOS`, a missing icon or a broken plist stop the build with a clear message instead of an app that won't install.
- **Full log.** Everything clang printed is in `build\build.log`, the link map in `build\NAME.map`.
- **Any path.** Spaces, Cyrillic, brackets, apostrophes and `&` in paths all work.

## Why not just gcc

gcc on Windows only makes Windows programs (PE/COFF). An iPhone needs arm64 Mach-O linked against the `.tbd` stubs from the iOS SDK, and only clang with `ld64.lld` can do that. gcc is still used, to build the signer.

## Swift and SwiftUI

```powershell
.\setup.cmd -Swift          # once: the Swift compiler from swift.org, into toolchains\swift
ipab new MyUI swiftui        # App + ContentView, MIN_IOS 16.0
ipab new MyApp swift         # UIKit AppDelegate in Swift
ipab build MyUI
```

`setup.cmd -Swift` downloads the official Swift for Windows installer (signed by Apple Inc., the signature is checked), but does not run it.
It takes out the two MSI packages that matter (the compiler and its DLLs) and unpacks them with `msiexec /a` into `toolchains\swift`:
no admin rights, nothing registered in the system. Another version: `-SwiftVersion 6.4.3`. An already installed Swift
(`%LOCALAPPDATA%\Programs\Swift`, `swiftc` in `PATH`, or `IPAB_SWIFT`) works too.

- All `.swift` files in `src\` form one module, compiled in one `swiftc -wmo` call into one object file and linked with lld like the rest.
  The Swift runtime and SwiftUI are taken from iOS itself (`/usr/lib/swift`), so the `.ipa` stays small. Swift needs `MIN_IOS` 12.2+, SwiftUI 13+, `@main App` 14+.
- Swift, C and Objective-C mix in one project. Objective-C headers reach Swift through `src\<Name>-Bridging-Header.h` (or `SWIFT_BRIDGING_HEADER=` in `ipa.conf`),
  and `.m` files can `#import "<Name>-Swift.h"`, which ipab generates.
- `SWIFTFLAGS=` in `ipa.conf` passes extra flags to swiftc. Debug builds get `-Onone -D DEBUG`, release builds `-O`.
- The first Swift build takes 1-3 minutes while swiftc caches the SDK modules (in `cache\swift`). After that a rebuild takes seconds.
- Swift Package Manager packages are not fetched. Put their sources into `src\` if you need them.

## What's inside

| | |
|---|---|
| `ipab.ps1` / `ipab.cmd` | the builder (PowerShell 5.1, ships with Windows) |
| `ipab-gui.ps1` / `ipab-gui.cmd` | the window (WPF, nothing to install) |
| `setup.ps1` / `setup.cmd` | installer |
| `tools\ipasign.c` | ad-hoc Mach-O signer with entitlements, a replacement for `ldid -S`. Writes CodeDirectory (SHA-256), empty requirements, XML and DER entitlements (DER is required on iOS 15+) |
| `runtime\availability.c` | small replacement for compiler-rt so `@available` works |

### SDK fixes done by setup

- git on Windows without symlink rights checks out symlinks as text files. setup replaces them with real copies.
- 28 `.tbd` files (mostly `PrivateFrameworks`) made by a class dumper with `flat_namespace` hide the real stubs inside `UIKit.tbd` and others, so lld can't find symbols. setup renames them to `.tbd.dump`.
- The `.swiftinterface` files come out of git with CRLF line endings, which swiftc can't read. On the first Swift build ipab converts them to LF.

## Limits

- No Swift packages (SwiftPM), no SwiftUI previews and no Xcode project files.
- No `actool` / `ibtool`: `.xcassets`, `.storyboard` and `.xib` are not compiled. Build the UI in code, give the icon as a PNG.
- The `MANIFEST` mode of the Linux version is not supported.
- Signing is ad-hoc only. For a normal iPhone, sideload with your Apple ID.

## License

GPL-3.0, see [LICENSE](LICENSE).
