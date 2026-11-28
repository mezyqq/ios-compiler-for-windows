# ipab pour Windows

[English](../README.md) · [Русский](README.ru.md) · [Українська](README.uk.md) · [Беларуская](README.be.md) · [Polski](README.pl.md) · [Deutsch](README.de.md) · [Español](README.es.md) · **Français** · [Português](README.pt.md) · [中文](README.zh.md)

Compile des apps iOS, des tweaks et des outils en ligne de commande directement sous Windows. Pas de Mac, pas de Xcode, pas de VM.
Tu écris en Swift (UIKit ou SwiftUI), C, C++, Objective-C ou Objective-C++, et ipab en fait un `.ipa` signé (ou une `.dylib`, ou un binaire tout court).
Tu l'installes avec TrollStore, ou avec iloader / Sideloadly / AltStore, qui le re-signent avec ton identifiant Apple.

C'est la version Windows de [ios-compiler-for-linux](https://github.com/mezyqq/ios-compiler-for-linux). Les projets passent de l'un à l'autre sans modification.

![fenêtre d'ipab](screenshot.png)

```powershell
ipab new MyApp objc          # modèles : objc | swift | swiftui | c | cpp | dylib | tool
ipab build MyApp             # build debug -> MyApp\build\MyApp.ipa
ipab build MyApp --release   # -Os + dead_strip, version +1, copie dans releases\
ipab watch MyApp             # recompiler à chaque enregistrement
ipab-gui                     # pareil, avec des boutons
```

## Installation

Le plus simple : `ipab-1.0.0-setup.exe` depuis les [Releases](https://github.com/mezyqq/ios-compiler-for-windows/releases). Pas besoin de droits administrateur, et il peut lancer setup à la fin. Il existe aussi un `ipab-1.0.0-windows-x64.zip` portable. Dans les deux cas, setup a besoin de MSYS2, d’où vient clang.

Depuis git :

Il te faut [MSYS2](https://www.msys2.org) et [git](https://git-scm.com). Ensuite :

```powershell
git clone https://github.com/mezyqq/ios-compiler-for-windows
cd ios-compiler-for-windows
.\setup.cmd
```

Ce que fait `setup.cmd` (relancé, il saute ce qui est déjà fait) :

1. trouve MSYS2 (`C:\msys64`, ou passe `-Msys2 D:\chemin`) et installe clang et lld d'UCRT64 avec pacman ;
2. compile le signeur `ipasign` depuis `tools\ipasign.c` avec ton gcc ;
3. télécharge uniquement le dossier `iPhoneOS26.5.sdk` de [xybp888/iOS-SDKs](https://github.com/xybp888/iOS-SDKs)
   (autre version : `.\setup.cmd -SdkVersion 18.5`) et le corrige pour Windows (détails plus bas) ;
4. ajoute le dossier d'ipab à ton `PATH` utilisateur, donc ouvre un nouveau terminal ensuite.

Pour vérifier que tout est en place : `ipab doctor`.

## La fenêtre

`ipab-gui` (ou un double-clic sur `ipab-gui.cmd`) ouvre une petite interface. Elle ne compile rien elle-même : elle lance `ipab` et affiche la sortie. Pour l'instant, l'interface est en russe.

- On ouvre un projet en choisissant son `ipa.conf` ou en glissant le dossier dans la fenêtre. Les projets récents sont à gauche.
- **F5** compile, **Ctrl+F5** fait une release, **Shift+F5** arrête. « Surveiller » recompile à chaque enregistrement.
- Les erreurs sont en rouge, les avertissements en jaune. Un double-clic sur une erreur ouvre le fichier à la bonne ligne dans VS Code (dans le Bloc-notes s'il n'y a pas VS Code).
- Après le build, des boutons permettent d'afficher le fichier dans l'Explorateur, de regarder ce qu'il contient ou de l'envoyer sur un iPhone branché.
- « Nouveau projet », « Contenu du .ipa » et « Re-signer » marchent sans projet ouvert. N'importe quel `.ipa` déposé sur la fenêtre est analysé.

## iPhone : signer avec votre propre Apple ID

Le bouton **iPhone (Apple ID)**, ou `ipab sl` dans un terminal, signe une IPA avec un Apple ID gratuit et l’installe sur le téléphone par USB ou Wi-Fi. C’est `ipasl` qui s’en charge, un outil Rust à part dans `sideload\`. Il repose sur [isideload](https://github.com/nab138/isideload), la bibliothèque d’[iloader](https://github.com/nab138/iloader). Il fait tout ce que fait iloader, et en plus :

- plusieurs Apple ID, une liste de serveurs anisette avec ping, ou votre propre serveur ;
- nouveau nom, nouvelle icône et nouveau bundle id avant la signature, une deuxième copie de la même app, des tweaks en `.dylib`, `.framework` ou `.deb` ;
- une vérification de l’IPA avant d’y consacrer un App ID : chiffrée ou pas, compatible avec le téléphone ou pas ;
- la liste de ce qui expire et quand, et un renouvellement automatique chaque jour ;
- certificats, App ID, fichiers de pairing, SideStore et LiveContainer en une commande, outils pour l’appareil (logs, captures, batterie, fichiers).

```powershell
ipab sl account add you@icloud.com   # le mot de passe et le code 2FA, c’est vous qui les tapez
ipab install MyApp -a you            # compiler, signer avec cet Apple ID, installer
ipab sl install Some.ipa --name "Game 2" --icon pic.png --clone 2
ipab sl refresh --within 2           # resigner ce qui expire dans 2 jours
```

Les 100 fonctions sont listées dans [FEATURES.md](FEATURES.md). ipasl tourne aussi tout seul sous Linux, FreeBSD et macOS. La page des releases propose `.deb`, `.rpm`, un paquet Arch, un `.pkg` FreeBSD et un `.pkg` macOS.

## Commandes

| | |
|---|---|
| `ipab new <dossier> [objc\|c\|cpp\|dylib\|tool]` | nouveau projet à partir d'un modèle. Les noms non latins passent : `NAME` est translittéré, l'original va dans `DISPLAY_NAME` |
| `ipab build [dossier] [options]` | compiler. Sans dossier, il cherche `ipa.conf` dans le dossier courant puis au-dessus, donc ça marche aussi depuis `src\` |
| `  -r`, `--release` | `-Os`, dead_strip, incrémente `VERSION`/`BUILD` dans `ipa.conf`, copie le résultat (et la map de l'éditeur de liens) dans `releases\` |
| `  --no-bump` | release sans toucher à la version |
| `  --clean` | recompiler tous les fichiers |
| `  --tipa` | écrire aussi un `.tipa` à côté du `.ipa` (TrollStore) |
| `  -v` | afficher les commandes clang complètes |
| `ipab watch [dossier]` | compiler puis recompiler à chaque enregistrement. Si ça casse, il attend la correction |
| `ipab clean [dossier]` | supprimer `build\` |
| `ipab vscode [dossier]` | configurer VS Code : clangd avec `compile_commands.json`, Ctrl+Shift+B pour compiler, erreurs dans le panneau « Problèmes » |
| `ipab info <fichier>` | bundle id, version, iOS minimum, architectures, signature, entitlements, autorisations et frameworks embarqués de n'importe quel `.ipa`, `.app`, `.dylib` ou Mach-O |
| `ipab sign <.ipa> [-e ent.plist] [-b id] [-o out.ipa]` | re-signer en ad-hoc le `.ipa` de quelqu'un d'autre, en changeant si besoin le bundle id et les entitlements |
| `ipab install [.ipa\|dossier]` | installer sur un iPhone branché en USB (il faut `ideviceinstaller`, voir plus bas) |
| `ipab log [processus]` | log du téléphone en direct (il faut `libimobiledevice`) |
| `ipab doctor` | vérifier la toolchain, le SDK et les outils optionnels, et dire comment réparer ce qui manque |

Variables d'environnement : `IPAB_SDK` (chemin du SDK), `IPAB_JOBS` (tâches en parallèle), `IPAB_VERSION` (version pour `--release`), `IPAB_LLVM` (dossier contenant `clang.exe` et `ld64.lld.exe`).

Pour `install` et `log` :

```powershell
C:\msys64\usr\bin\pacman -S mingw-w64-ucrt-x86_64-ideviceinstaller mingw-w64-ucrt-x86_64-libimobiledevice
```

Le téléphone doit être déverrouillé et faire confiance à l'ordinateur. Une app signée en ad-hoc ne s'installe directement que sur un appareil jailbreaké (AppSync) ou via TrollStore. Sinon, sideload avec ton identifiant Apple.

## Organisation d'un projet

```
MyApp\
  ipa.conf            nom, bundle id, iOS minimum, frameworks, options
  src\                tous les .c .m .mm .cpp .cc .cxx, récursivement
  res\                facultatif : copié tel quel à la racine du .app (images, json, polices…)
  lib\                facultatif : chaque *.a ici est lié
  Info.plist          facultatif : remplace celui qui est généré ; $(VAR) et ${VAR} sont remplacés
  Info.extra.plist    facultatif : clés en plus, fusionnées dans celui qui est généré
```

`ipa.conf`, ce sont des lignes `KEY="value"`, des commentaires `#` et des substitutions `$VAR` (`$PROJ` est le dossier du projet).

| Clé | |
|---|---|
| `TYPE` | `app` (par défaut), `dylib` ou `tool` |
| `NAME`, `DISPLAY_NAME`, `BUNDLE_ID`, `VERSION`, `BUILD`, `MIN_IOS` | l'essentiel. `DISPLAY_NAME` est le nom sous l'icône |
| `FRAMEWORKS`, `LIBS` | `-framework X` et `-lX`, séparés par des espaces |
| `CFLAGS`, `LDFLAGS`, `DEFINES`, `INCLUDES` | options en plus, macros `-D`, dossiers d'en-têtes |
| `PCH` | en-tête préfixe inclus dans chaque fichier |
| `ARC`, `NO_ARC` | ARC est activé par défaut. `ARC="no"` le coupe ; `NO_ARC` liste les fichiers à compiler sans |
| `ICON` | un PNG ou JPG, idéalement 1024×1024. ipab génère toutes les tailles d'icône |
| `ENTITLEMENTS` | plist intégré à la signature |
| `EMBED` | tes propres `.framework` / `.dylib` à mettre dans `Frameworks\`, chacun est signé |
| `EXTRA_RES` | d'autres fichiers ou dossiers à copier dans le `.app` |
| `ORIENTATIONS` | `portrait` ou `landscape` ; vide veut dire toutes |
| `DEVICES` | `iphone`, `ipad` ou `both` |
| `URL_SCHEMES`, `BACKGROUND_MODES` | listes séparées par des espaces |
| `FILE_SHARING`, `ALLOW_HTTP`, `STATUS_BAR` | `yes` pour montrer les fichiers de l'app dans « Fichiers » et autoriser le http simple ; `hidden` pour masquer la barre d'état |
| `NS*`, `UI*`, `LS*`, `CFBundle*` … | n'importe quelle clé d'Info.plist directement dans `ipa.conf`, par ex. `NSCameraUsageDescription="Scanner des QR codes"` |
| `FILTER`, `INSTALL_NAME` | pour les tweaks : les bundle ids où s'injecter (écrit `NAME.plist`), install name de la dylib |
| `TIPA` | `yes` pour toujours produire un `.tipa` |
| `RELEASES` | où vont les releases (par défaut `releases\` dans le dossier d'ipab) |

## Ce qui simplifie la vie

- **Recompilation rapide.** Les fichiers sont compilés en parallèle sur tous les cœurs, et seuls ceux qui ont changé (ou dont les en-têtes ont changé) sont recompilés. Si tu changes des options dans `ipa.conf`, ce qui est concerné est recompilé.
- **Erreurs d'édition de liens lisibles.** Quand l'éditeur de liens affiche `undefined symbol: _OBJC_CLASS_$_AVPlayer`, ipab te dit d'ajouter `AVFoundation` à `FRAMEWORKS`. Il connaît une quarantaine de frameworks et les bibliothèques C courantes (`sqlite3`, `z`, `xml2`…).
- **Vérification de la config.** Une faute dans le bundle id, un `MIN_IOS` invalide, une icône introuvable ou un plist cassé arrêtent le build avec un message clair, au lieu de produire une app qui refuse de s'installer.
- **Log complet.** Tout ce que clang a affiché se trouve dans `build\build.log`, la map de liens dans `build\NAME.map`.
- **N'importe quel chemin.** Espaces, accents, cyrillique, parenthèses, apostrophes et `&` dans les chemins fonctionnent.

## Pourquoi pas juste gcc

Sous Windows, gcc ne produit que des programmes Windows (PE/COFF). Un iPhone a besoin de Mach-O arm64 lié aux stubs `.tbd` du SDK iOS, et seuls clang et `ld64.lld` savent faire ça. gcc sert quand même : il compile le signeur.

## Ce qu'il y a dedans

| | |
|---|---|
| `ipab.ps1` / `ipab.cmd` | le builder (PowerShell 5.1, fourni avec Windows) |
| `ipab-gui.ps1` / `ipab-gui.cmd` | la fenêtre (WPF, rien à installer) |
| `setup.ps1` / `setup.cmd` | l'installeur |
| `tools\ipasign.c` | signeur ad-hoc pour Mach-O avec entitlements, remplaçant de `ldid -S`. Écrit le CodeDirectory (SHA-256), des requirements vides, les entitlements en XML et en DER (DER obligatoire depuis iOS 15) |
| `runtime\availability.c` | petit remplaçant de compiler-rt pour que `@available` fonctionne |

### Corrections du SDK faites par setup

- git sous Windows sans droit de créer des liens symboliques les enregistre comme fichiers texte. setup les remplace par de vraies copies.
- 28 fichiers `.tbd` (surtout dans `PrivateFrameworks`) générés par un class dumper avec `flat_namespace` masquent les vrais stubs de `UIKit.tbd` et d'autres, et lld ne trouve plus les symboles. setup les renomme en `.tbd.dump`.

## Swift et SwiftUI

```powershell
.\setup.cmd -Swift          # une fois : le compilateur Swift de swift.org dans toolchains\swift
ipab new MyUI swiftui        # App + ContentView, MIN_IOS 16.0
ipab new MyApp swift         # UIKit AppDelegate (Swift)
ipab build MyUI
```

`setup.cmd -Swift` télécharge l'installeur officiel de Swift pour Windows (signé par Apple Inc., la signature est vérifiée), mais ne le lance pas : il en extrait les deux paquets MSI utiles (le compilateur et ses DLL) et les déploie avec `msiexec /a` dans `toolchains\swift`, sans droits administrateur et sans rien inscrire dans le système. Un Swift déjà installé (`%LOCALAPPDATA%\Programs\Swift`, `swiftc` dans le `PATH` ou `IPAB_SWIFT`) marche aussi.

- Tous les `.swift` de `src\` forment un module : un appel `swiftc -wmo`, un fichier objet, lié par lld avec le reste. Le runtime Swift et SwiftUI viennent d'iOS lui-même (`/usr/lib/swift`), donc le `.ipa` reste petit. Swift demande `MIN_IOS` 12.2+, SwiftUI 13+, `@main App` 14+.
- Swift, C et Objective-C se mélangent dans un projet : Swift voit les en-têtes ObjC via `src\<Nom>-Bridging-Header.h` (ou `SWIFT_BRIDGING_HEADER=` dans `ipa.conf`), et les `.m` peuvent faire `#import "<Nom>-Swift.h"`, généré par ipab.
- `SWIFTFLAGS=` dans `ipa.conf` passe des options à swiftc. Debug : `-Onone -D DEBUG`, release : `-O`.
- Le premier build Swift prend 1 à 3 minutes (swiftc met en cache les modules du SDK dans `cache\swift`), ensuite quelques secondes.

## Limites

- Pas de paquets Swift (SwiftPM), pas d'aperçus SwiftUI ni de fichiers de projet Xcode.
- Pas d'`actool` / `ibtool` : `.xcassets`, `.storyboard` et `.xib` ne sont pas compilés. L'interface se fait en code, l'icône en PNG.
- Le mode `MANIFEST` de la version Linux n'est pas pris en charge.
- Signature ad-hoc uniquement. Pour un iPhone normal, sideload avec ton identifiant Apple.

## Licence

GPL-3.0, voir [LICENSE](../LICENSE).
