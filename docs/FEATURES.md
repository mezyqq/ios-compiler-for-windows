# What ipasl does, and why

Before writing the sideloading part I went through the issue trackers of
iloader, SideStore and AltStore, plus Reddit (r/sideloaded, r/jailbreak,
r/SideStore) and a few Discord FAQ dumps, and wrote down what people keep
asking for. Below is what made it in. Each line is a real complaint or
request I saw more than once.

Everything here is in the `ipasl` command (Rust, built on
[isideload](https://github.com/nab138/isideload), the same library iloader
uses). `ipab sideload ...` and the GUI call it too.

Legend: **done** = works and I tested it offline (patching, checks, CLI);
**done\*** = written against the library API but I couldn't test it without a
phone/Apple ID at hand, so treat it as beta and open an issue if it breaks.

## Accounts and login

| # | Feature | Command | State |
|---|---|---|---|
| 1 | Several Apple IDs, pick with `-a` (a unique prefix is enough) | `ipasl account add/list` | done\* |
| 2 | Default account | `ipasl account default` | done |
| 3 | Password kept encrypted (Windows DPAPI), or not at all with `--no-save-password` | | done |
| 4 | Password from stdin for scripts, never in argv | `--password-stdin` | done |
| 5 | 2FA code from a trusted device | | done\* |
| 6 | 2FA by SMS, with a choice of phone number (`sms:2`) | | done\* |
| 7 | Resend the code | type `resend` at the prompt | done\* |
| 8 | Choose a team when the Apple ID is in several; remembered per account | `ipasl teams --set ID` | done\* |
| 9 | Test a saved login without installing anything | `ipasl account check` | done\* |
| 10 | A wrong saved password is forgotten instead of looping | | done\* |

## Anisette

| # | Feature | Command | State |
|---|---|---|---|
| 11 | Built-in list of public servers with live ping | `ipasl anisette list` | done |
| 12 | Pick the fastest server automatically | `ipasl anisette set auto` | done |
| 13 | Your own server | `ipasl anisette set https://...` / `--anisette` | done |
| 14 | Reset the anisette identity (fixes most -36607 / -45061 loops) | `ipasl anisette reset` | done |
| 15 | Works behind a proxy (`HTTPS_PROXY` or the system proxy) | | done |
| 16 | Clear hint when the anisette server is the problem | | done |

## Installing

| # | Feature | Command | State |
|---|---|---|---|
| 17 | Install straight from a URL, downloads are cached | `ipasl install https://...` | done |
| 18 | Force a fresh download | `--redownload` | done |
| 19 | Batch install, one login for all | `ipasl install a.ipa b.ipa` | done\* |
| 20 | Install an unpacked `.app` folder | | done\* |
| 21 | Install an already signed IPA as is | `--no-sign` | done\* |
| 22 | Retry the transfer when the cable or the lock screen gets in the way | `--retries N` | done\* |
| 23 | Human hints for the common install errors (0xe8008015, Developer Mode, trust, storage, app limit) | | done |
| 24 | Free-space check before sending | | done\* |
| 25 | Warning when the 3-app limit of free accounts is already reached | | done\* |
| 26 | SideStore in one command, stable or nightly | `ipasl sidestore [--nightly]` | done\* |
| 27 | LiveContainer + SideStore | `ipasl sidestore --livecontainer` | done\* |
| 28 | Pairing file put into SideStore / LiveContainer automatically | | done\* |

## Changing the app before signing

| # | Feature | Flag | State |
|---|---|---|---|
| 29 | Rename (also fixes localized names in `*.lproj/InfoPlist.strings`) | `--name` | done |
| 30 | New icon from any PNG/JPEG, cropped and resized for iPhone and iPad | `--icon` | done |
| 31 | New bundle id, extensions follow | `--bundle-id` | done |
| 32 | Second copy of the same app | `--clone 2` | done |
| 33 | Drop app extensions (saves App IDs) | `--remove-extensions` | done |
| 34 | Or register every extension separately | `--register-all-extensions` | done\* |
| 35 | Drop the Watch app | `--remove-watch` | done |
| 36 | Remove `UISupportedDevices` (apps that refuse some models) | `--remove-supported-devices` | done |
| 37 | Lower `MinimumOSVersion` | `--min-os 14.0` | done |
| 38 | Show the app in the Files app | `--file-sharing` | done |
| 39 | Change the version string | `--set-version` | done |
| 40 | Set any Info.plist key | `--plist KEY=VALUE` | done |
| 41 | Delete Info.plist keys | `--plist-remove KEY` | done |
| 42 | Increased memory limit entitlement | `--increased-memory` | done\* |
| 43 | Delete any bundle or plugin by name | `--remove-bundle` | done |
| 44 | Inject a `.dylib` | `--inject x.dylib` | done |
| 45 | Inject a `.framework` | `--inject X.framework` | done |
| 46 | Inject a jailbreak `.deb` tweak (gz, xz, lzma, zst payloads) | `--inject tweak.deb` | done |
| 47 | Bundle CydiaSubstrate and relink tweaks to it | `--substrate` | done |
| 48 | Save the patched IPA without signing | `ipasl patch -o out.ipa` | done |
| 49 | Sign to a file instead of installing | `ipasl sign -o out.ipa` | done\* |
| 50 | Sign for a specific device without installing | `ipasl sign --for-device` | done\* |

## Checking an IPA

| # | Feature | Command | State |
|---|---|---|---|
| 51 | Detect encrypted (App Store, FairPlay) binaries before wasting an App ID | `ipasl check` | done |
| 52 | Check for arm64 | | done |
| 53 | Compare the minimum iOS with the phone | `ipasl check --device` | done |
| 54 | Catch iPad-only apps on an iPhone | | done |
| 55 | Show SHA-256, linked libraries, URL schemes, privacy keys, extensions | | done |

## Expiry and refresh

| # | Feature | Command | State |
|---|---|---|---|
| 56 | Every installed app is tracked with its exact expiry time | `ipasl apps` | done |
| 57 | Re-sign what expires soon | `ipasl refresh --within 2` | done\* |
| 58 | Refresh handles several accounts in one run | | done\* |
| 59 | Your patches (name, icon, tweaks...) are applied again on refresh | | done\* |
| 60 | Daily auto-refresh on Windows (Task Scheduler) | `ipasl schedule install --at 10:00` | done |
| 61 | Same on Linux with a systemd user timer | | done |
| 62 | Cron line on FreeBSD | | done |
| 63 | Export the list to CSV or JSON | `ipasl apps --export apps.csv` | done |
| 64 | Exit code 3 when something expires soon (for your own scripts) | `ipasl apps --expiring 1` | done |
| 65 | Stop tracking an app | `ipasl apps --forget NAME` | done |

## Certificates and App IDs

| # | Feature | Command | State |
|---|---|---|---|
| 66 | List certificates with the machine that made them | `ipasl certs list` | done\* |
| 67 | Revoke one | `ipasl certs revoke SERIAL` | done\* |
| 68 | Export certificate + key as `.p12` for other signers | `ipasl certs export-p12` | done\* |
| 69 | When both slots are full: choose which to revoke, or `--revoke-oldest` | | done\* |
| 70 | App IDs with expiry and how many are left this week | `ipasl appids list` | done\* |
| 71 | Delete an App ID | `ipasl appids delete` | done\* |
| 72 | Download the provisioning profile | `ipasl appids profile` | done\* |

## Device tools

| # | Feature | Command | State |
|---|---|---|---|
| 73 | List devices on USB and Wi-Fi (no duplicates) | `ipasl devices` | done\* |
| 74 | Device info: iOS, model, storage, Developer Mode, battery | `ipasl device info` | done\* |
| 75 | Developer Mode: status, show the toggle, enable | `ipasl device devmode reveal` | done\* |
| 76 | Installed apps, only sideloaded with `--sideloaded` | `ipasl device apps` | done\* |
| 77 | Uninstall by name or bundle id | `ipasl device uninstall SideStore` | done\* |
| 78 | Provisioning profiles on the phone; remove one or all expired | `ipasl device profiles / clean-profiles` | done\* |
| 79 | Screenshot | `ipasl device screenshot` | done\* |
| 80 | Live log with text and process filters | `ipasl device syslog --process MyApp` | done\* |
| 81 | Crash logs: list, pull, clear | `ipasl device crashes pull --filter MyApp` | done\* |
| 82 | Restart, shut down, sleep | `ipasl device restart` | done\* |
| 83 | Battery health, cycles and temperature | `ipasl device battery` | done\* |
| 84 | Save an app's icon as PNG | `ipasl device icon BUNDLE` | done\* |
| 85 | Save the wallpaper | `ipasl device wallpaper` | done\* |
| 86 | Back up and restore the home screen layout | `ipasl device layout-backup` | done\* |
| 87 | Fake GPS location (needs Developer Mode) | `ipasl device location 55.75 37.62` | done\* |
| 88 | Files: ls, pull, push, rm in Media or in an app's Documents | `ipasl device ls --app NAME` | done\* |
| 89 | Back up an app's Documents before reinstalling (game saves) | `ipasl device backup-docs` | done\* |
| 90 | Wi-Fi sync on/off | `ipasl device wifi on` | done\* |

## Pairing files

| # | Feature | Command | State |
|---|---|---|---|
| 91 | Export the pairing file, choose lockdown, RemotePairing or both | `ipasl pairing export --kind rp` | done\* |
| 92 | Find apps that want one (SideStore, StikDebug, Feather, ByeTunes...) and drop it in | `ipasl pairing apps / place` | done\* |
| 93 | Forget the saved RemotePairing record | `ipasl pairing reset` | done |

## For scripts and other tools

| # | Feature | Command | State |
|---|---|---|---|
| 94 | `--json`: progress and prompts as JSON lines, for GUIs | | done |
| 95 | Name shown on the certificate | `--machine-name` | done |
| 96 | Health check that keeps going after a failure | `ipasl doctor` | done |
| 97 | `-v`, `-vv`, `--log-file` | | done |
| 98 | Shell completions (bash, zsh, fish, PowerShell, elvish) | `ipasl completions powershell` | done |
| 99 | Export / import settings and the app list (no passwords) | `ipasl config export` | done |
| 100 | Native builds for Windows, Linux and FreeBSD | | done |

## Asked for, but not here (yet)

- **YubiKey / security keys for 2FA**: Apple's GSA flow for them isn't in isideload.
- **Open the app right after install**: needs the developer disk image and DVT; maybe later.
- **Bearer token for a private anisette server**: the provider in isideload has no header hook.
- **Import an existing .p12**: isideload creates its own key; importing would need a fork.
- **Apple TV**: no hardware to test on.

## Thanks

- [isideload](https://github.com/nab138/isideload) and [iloader](https://github.com/nab138/iloader) by nab138 (MIT)
- [idevice](https://github.com/jkcoxson/idevice) by jkcoxson
- SideStore, AltStore and LiveContainer people for the pairing file formats
