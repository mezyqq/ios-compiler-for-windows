First release with ready-made files. Pick the one for your system.

### Windows: ipab (build iOS apps) + ipasl (put them on the phone)
- `ipab-1.0.0-setup.exe` is the installer. It needs no admin rights, installs to `%LOCALAPPDATA%\Programs\ipab`, adds ipab to PATH and creates a shortcut. At the end it can run setup for you.
- `ipab-1.0.0-windows-x64.zip` is the same thing as a portable archive: unzip it and run `setup.cmd`.
- setup still needs [MSYS2](https://www.msys2.org), because clang and lld come from it. The iOS SDK is downloaded the first time setup runs.

### ipasl alone: sign with a free Apple ID and install, on any system
| System | File |
|---|---|
| Windows | `ipasl-1.0.0-windows-x86_64.zip` |
| Debian / Ubuntu | `ipasl_1.0.0_amd64.deb`, `ipasl_1.0.0_arm64.deb` |
| Fedora / RHEL / openSUSE | `ipasl-1.0.0-1.x86_64.rpm`, `ipasl-1.0.0-1.aarch64.rpm` |
| Arch | `ipasl-1.0.0-1-x86_64.pkg.tar.zst`, `ipasl-1.0.0-1-aarch64.pkg.tar.zst` |
| Any Linux | `ipasl-1.0.0-linux-x86_64.tar.gz`, `ipasl-1.0.0-linux-aarch64.tar.gz` |
| FreeBSD 14 | `ipasl-1.0.0-freebsd-amd64.pkg` (`pkg add`), `ipasl-1.0.0-freebsd-x86_64.tar.gz` |
| macOS (Intel and Apple Silicon) | `ipasl-1.0.0-macos-universal.pkg`, `.tar.gz` |

On Linux and FreeBSD, USB devices need `usbmuxd` (`apt install usbmuxd` / `pkg install usbmuxd`).

### What's new
- **ipasl** is a new Rust tool built on [isideload](https://github.com/nab138/isideload), the library behind iloader. It covers:
  - several Apple IDs;
  - anisette servers with ping, plus your own;
  - 2FA by device or SMS;
  - new name, icon and bundle id, and clones;
  - tweak injection (`.dylib`, `.framework`, `.deb`);
  - IPA checks before an App ID is spent;
  - expiry tracking and a daily auto-refresh;
  - certificates, App IDs and pairing files;
  - SideStore and LiveContainer;
  - device tools.

  The full list of 100 features is in [docs/FEATURES.md](https://github.com/mezyqq/ios-compiler-for-windows/blob/main/docs/FEATURES.md).
- The GUI has a new **iPhone (Apple ID)** window. You type the password and the 2FA code there yourself, and the password is kept only in memory.
- `ipab sl ...` and `ipab install -a you@icloud.com` work from the terminal.
- `setup.cmd -Shortcut` creates a desktop shortcut, and `-NoSdk` skips the SDK download.

Features marked **done\*** in FEATURES.md were written against the library API but haven't been tried on every phone and iOS version yet. If one of them breaks, please open an issue with the output of `ipasl -vv ...`.

`SHA256SUMS.txt` has checksums for every file.
