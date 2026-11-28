# ipasl

Puts iOS apps on your iPhone or iPad with a free Apple ID. It signs them,
patches them and installs them, and re-signs them before the 7 days run out.
You don't need a Mac, a jailbreak or AltServer running in the background.

It works on Windows, Linux, FreeBSD and macOS. It is built on
[isideload](https://github.com/nab138/isideload), the library behind iloader,
and [idevice](https://github.com/jkcoxson/idevice).

## Install

Download the file for your system from the
[releases page](https://github.com/mezyqq/ios-compiler-for-windows/releases):

| System | File |
|---|---|
| Windows | `ipab-*-setup.exe` (with the GUI), or `ipasl-*-windows-x86_64.zip` |
| Debian / Ubuntu | `ipasl_*_amd64.deb` / `_arm64.deb` → `sudo apt install ./ipasl_*.deb` |
| Fedora / openSUSE | `ipasl-*.x86_64.rpm` → `sudo dnf install ./ipasl-*.rpm` |
| Arch | `ipasl-*.pkg.tar.zst` → `sudo pacman -U ipasl-*.pkg.tar.zst` |
| Other Linux | `ipasl-*-linux-x86_64.tar.gz` (glibc 2.35+, e.g. Ubuntu 22.04 and newer) |
| FreeBSD | `ipasl-*-freebsd-amd64.pkg` → `pkg add ipasl-*.pkg` |
| macOS | `ipasl-*-macos-universal.pkg` |

A USB connection needs a usbmuxd service:
- **Windows** gets it from Apple Devices or iTunes.
- **Linux** needs the `usbmuxd` package (`sudo apt install usbmuxd`).
- **FreeBSD** uses `pkg install usbmuxd`, then `service usbmuxd onestart`.
- **macOS** has it built in.

## First run

```sh
ipasl account add you@icloud.com     # asks for the password and the 2FA code
ipasl devices                        # the phone must be unlocked and trust this computer
ipasl install Some.ipa
```

The password is never read from the command line. It is either typed at the
prompt or passed with `--password-stdin`. On Windows it is saved encrypted with
DPAPI. On other systems it goes in `~/.config/ipasl` with mode 0600. Use
`--no-save-password` if you don't want it saved at all.

## What else

```sh
ipasl install app.ipa --name "My App" --icon pic.png --inject tweak.deb
ipasl install https://example.com/app.ipa --clone 2
ipasl check app.ipa --device         # is it encrypted, does it fit this phone
ipasl apps                           # what expires when
ipasl refresh --within 2             # re-sign what expires in 2 days
ipasl schedule install --at 10:00    # do that every day (Task Scheduler, systemd or cron)
ipasl sidestore --livecontainer      # SideStore + LiveContainer with the pairing file
ipasl anisette set auto              # fastest anisette server
ipasl certs list / appids list       # what's left on the free account this week
ipasl device info / syslog / screenshot / battery
ipasl doctor
```

`--json` prints JSON lines so other programs, like the ipab GUI, can drive it.
The full list of 100 features is in [docs/FEATURES.md](../docs/FEATURES.md).

## Build from source

```sh
cd sideload
cargo build --release      # Rust 1.85+; target/release/ipasl
```

License: GPL-3.0-only.
