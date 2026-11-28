# ipab para Windows

[English](../README.md) · [Русский](README.ru.md) · [Українська](README.uk.md) · [Беларуская](README.be.md) · [Polski](README.pl.md) · [Deutsch](README.de.md) · **Español** · [Français](README.fr.md) · [Português](README.pt.md) · [中文](README.zh.md)

Compila apps de iOS, tweaks y herramientas de consola directamente en Windows. Sin Mac, sin Xcode, sin máquina virtual.
Escribes en Swift (UIKit o SwiftUI), C, C++, Objective-C u Objective-C++ y ipab lo convierte en un `.ipa` firmado (o en una `.dylib`, o en un binario a secas).
Lo instalas con TrollStore, o con iloader / Sideloadly / AltStore, que lo vuelven a firmar con tu Apple ID.

Es la versión para Windows de [ios-compiler-for-linux](https://github.com/mezyqq/ios-compiler-for-linux). Los proyectos funcionan en las dos sin tocar nada.

![ventana de ipab](screenshot.png)

```powershell
ipab new MyApp objc          # plantillas: objc | swift | swiftui | c | cpp | dylib | tool
ipab build MyApp             # build de depuración -> MyApp\build\MyApp.ipa
ipab build MyApp --release   # -Os + dead_strip, versión +1, copia en releases\
ipab watch MyApp             # recompilar cada vez que guardas
ipab-gui                     # lo mismo, con botones
```

## Instalación

Lo más rápido es bajar `ipab-1.0.0-setup.exe` de [Releases](https://github.com/mezyqq/ios-compiler-for-windows/releases). No pide permisos de administrador y al final puede lanzar setup. También hay un `ipab-1.0.0-windows-x64.zip` portátil. En los dos casos setup necesita MSYS2, porque clang sale de ahí.

Desde git:

Necesitas [MSYS2](https://www.msys2.org) y [git](https://git-scm.com). Después:

```powershell
git clone https://github.com/mezyqq/ios-compiler-for-windows
cd ios-compiler-for-windows
.\setup.cmd
```

Lo que hace `setup.cmd` (si lo vuelves a lanzar, se salta lo que ya está hecho):

1. busca MSYS2 (`C:\msys64`, o pásale `-Msys2 D:\ruta`) e instala clang y lld de UCRT64 con pacman;
2. compila el firmador `ipasign` desde `tools\ipasign.c` con tu gcc;
3. descarga solo la carpeta `iPhoneOS26.5.sdk` de [xybp888/iOS-SDKs](https://github.com/xybp888/iOS-SDKs)
   (otra versión: `.\setup.cmd -SdkVersion 18.5`) y la arregla para Windows (más abajo, los detalles);
4. añade la carpeta de ipab a tu `PATH` de usuario, así que luego abre una terminal nueva.

Para comprobar que está todo: `ipab doctor`.

## La ventana

`ipab-gui` (o doble clic en `ipab-gui.cmd`) abre una interfaz sencilla. No compila nada por su cuenta: lanza `ipab` y enseña la salida. Por ahora la interfaz está en ruso.

- Abres un proyecto eligiendo su `ipa.conf` o arrastrando la carpeta a la ventana. Los proyectos recientes están a la izquierda.
- **F5** compila, **Ctrl+F5** saca una release, **Shift+F5** para. «Vigilar» recompila cada vez que guardas.
- Los errores salen en rojo y los avisos en amarillo. Con doble clic en un error se abre el archivo en esa línea en VS Code (en el Bloc de notas si no tienes VS Code).
- Al terminar aparecen botones para ver el archivo en el Explorador, mirar qué lleva dentro o mandarlo a un iPhone conectado.
- «Proyecto nuevo», «Qué hay dentro del .ipa» y «Volver a firmar» funcionan sin abrir ningún proyecto. Cualquier `.ipa` que sueltes en la ventana se analiza.

## iPhone: firmar con tu propio Apple ID

El botón **iPhone (Apple ID)**, o `ipab sl` en la terminal, firma una IPA con un Apple ID gratuito y la instala en el teléfono por USB o Wi-Fi. Lo hace `ipasl`, una herramienta aparte en Rust que está en `sideload\`. Usa [isideload](https://github.com/nab138/isideload), la misma biblioteca que [iloader](https://github.com/nab138/iloader). Hace todo lo que hace iloader y además:

- varios Apple ID, una lista de servidores anisette con ping o tu propio servidor;
- nuevo nombre, icono y bundle id antes de firmar, una segunda copia de la misma app, tweaks desde `.dylib`, `.framework` o `.deb`;
- revisa la IPA antes de gastar un App ID en ella: si está cifrada y si sirve para tu teléfono;
- una lista de qué caduca y cuándo, y renovación automática diaria;
- certificados, App IDs, archivos de emparejamiento, SideStore y LiveContainer con un solo comando, y herramientas para el dispositivo (logs, capturas, batería, archivos).

```powershell
ipab sl account add you@icloud.com   # la contraseña y el código 2FA los escribes tú
ipab install MyApp -a you            # compilar, firmar con ese Apple ID, instalar
ipab sl install Some.ipa --name "Game 2" --icon pic.png --clone 2
ipab sl refresh --within 2           # volver a firmar lo que caduca en 2 días
```

Las 100 funciones están en [FEATURES.md](FEATURES.md). ipasl también funciona solo en Linux, FreeBSD y macOS. En Releases hay `.deb`, `.rpm`, paquete para Arch, `.pkg` para FreeBSD y `.pkg` para macOS.

## Comandos

| | |
|---|---|
| `ipab new <carpeta> [objc\|c\|cpp\|dylib\|tool]` | proyecto nuevo a partir de una plantilla. Los nombres con letras no latinas valen: `NAME` se translitera y el original va a `DISPLAY_NAME` |
| `ipab build [carpeta] [opciones]` | compilar. Sin carpeta busca `ipa.conf` en la actual y hacia arriba, así que también funciona desde `src\` |
| `  -r`, `--release` | `-Os`, dead_strip, sube `VERSION`/`BUILD` en `ipa.conf`, copia el resultado (y el mapa del enlazador) a `releases\` |
| `  --no-bump` | release sin cambiar la versión |
| `  --clean` | recompilar todos los archivos |
| `  --tipa` | dejar también un `.tipa` junto al `.ipa` (TrollStore) |
| `  -v` | mostrar las órdenes de clang completas |
| `ipab watch [carpeta]` | compilar y recompilar con cada guardado. Si falla, espera a que lo arregles |
| `ipab clean [carpeta]` | borrar `build\` |
| `ipab vscode [carpeta]` | preparar VS Code: clangd con `compile_commands.json`, Ctrl+Shift+B para compilar, errores en el panel «Problemas» |
| `ipab info <archivo>` | bundle id, versión, iOS mínimo, arquitecturas, firma, entitlements, permisos y frameworks incluidos de cualquier `.ipa`, `.app`, `.dylib` o Mach-O |
| `ipab sign <.ipa> [-e ent.plist] [-b id] [-o out.ipa]` | volver a firmar ad-hoc un `.ipa` ajeno, cambiando si quieres el bundle id y los entitlements |
| `ipab install [.ipa\|carpeta]` | instalar en un iPhone por USB (necesita `ideviceinstaller`, ver abajo) |
| `ipab log [proceso]` | log del teléfono en directo (necesita `libimobiledevice`) |
| `ipab doctor` | revisar toolchain, SDK y herramientas opcionales, y decirte cómo arreglar lo que falte |

Variables de entorno: `IPAB_SDK` (ruta del SDK), `IPAB_JOBS` (tareas en paralelo), `IPAB_VERSION` (versión para `--release`), `IPAB_LLVM` (carpeta con `clang.exe` y `ld64.lld.exe`).

Para `install` y `log`:

```powershell
C:\msys64\usr\bin\pacman -S mingw-w64-ucrt-x86_64-ideviceinstaller mingw-w64-ucrt-x86_64-libimobiledevice
```

El teléfono tiene que estar desbloqueado y confiar en el ordenador. Una app con firma ad-hoc solo se instala directamente con jailbreak (AppSync) o a través de TrollStore. En el resto de casos, sideload con tu Apple ID.

## Estructura del proyecto

```
MyApp\
  ipa.conf            nombre, bundle id, iOS mínimo, frameworks, opciones
  src\                todos los .c .m .mm .cpp .cc .cxx, recursivamente
  res\                opcional: se copia tal cual a la raíz del .app (imágenes, json, fuentes...)
  lib\                opcional: se enlaza cada *.a que haya aquí
  Info.plist          opcional: sustituye al generado; $(VAR) y ${VAR} se reemplazan
  Info.extra.plist    opcional: claves extra que se añaden al generado
```

`ipa.conf` son líneas `KEY="value"`, con comentarios `#` y sustitución de `$VAR` (`$PROJ` es la carpeta del proyecto).

| Clave | |
|---|---|
| `TYPE` | `app` (por defecto), `dylib` o `tool` |
| `NAME`, `DISPLAY_NAME`, `BUNDLE_ID`, `VERSION`, `BUILD`, `MIN_IOS` | lo básico. `DISPLAY_NAME` es el nombre bajo el icono |
| `FRAMEWORKS`, `LIBS` | `-framework X` y `-lX`, separados por espacios |
| `CFLAGS`, `LDFLAGS`, `DEFINES`, `INCLUDES` | opciones extra, macros `-D`, carpetas de cabeceras |
| `PCH` | cabecera de prefijo que se incluye en cada archivo |
| `ARC`, `NO_ARC` | ARC viene activado. `ARC="no"` lo desactiva; `NO_ARC` lista archivos que se compilan sin él |
| `ICON` | un PNG o JPG, mejor de 1024×1024. Todos los tamaños de icono los genera ipab |
| `ENTITLEMENTS` | plist que va dentro de la firma |
| `EMBED` | tus propios `.framework` / `.dylib` para `Frameworks\`, cada uno se firma |
| `EXTRA_RES` | más archivos o carpetas que copiar al `.app` |
| `ORIENTATIONS` | `portrait` o `landscape`; vacío significa todas |
| `DEVICES` | `iphone`, `ipad` o `both` |
| `URL_SCHEMES`, `BACKGROUND_MODES` | listas separadas por espacios |
| `FILE_SHARING`, `ALLOW_HTTP`, `STATUS_BAR` | `yes` para ver los archivos de la app en «Archivos» y permitir http normal; `hidden` para ocultar la barra de estado |
| `NS*`, `UI*`, `LS*`, `CFBundle*` ... | cualquier clave de Info.plist directamente en `ipa.conf`, p. ej. `NSCameraUsageDescription="Escanear códigos QR"` |
| `FILTER`, `INSTALL_NAME` | para tweaks: en qué bundle ids se inyecta (escribe `NAME.plist`), install name de la dylib |
| `TIPA` | `yes` para generar siempre `.tipa` |
| `RELEASES` | dónde van las releases (por defecto `releases\` en la carpeta de ipab) |

## Lo que te facilita el día a día

- **Recompilación rápida.** Los archivos se compilan en paralelo en todos los núcleos y solo se recompila lo que ha cambiado (y lo que depende de cabeceras que han cambiado). Si cambias opciones en `ipa.conf`, se recompila lo que toque.
- **Errores de enlazado que se entienden.** Cuando el enlazador suelta `undefined symbol: _OBJC_CLASS_$_AVPlayer`, ipab te dice que añadas `AVFoundation` a `FRAMEWORKS`. Conoce unos 40 frameworks y las bibliotecas de C habituales (`sqlite3`, `z`, `xml2`...).
- **Revisión de la configuración.** Una errata en el bundle id, un `MIN_IOS` mal puesto, un icono que no está o un plist roto paran la compilación con un mensaje claro, en vez de darte una app que no se instala.
- **Log completo.** Todo lo que imprimió clang está en `build\build.log`, y el mapa del enlazador en `build\NAME.map`.
- **Cualquier ruta.** Espacios, tildes, eñes, cirílico, paréntesis, apóstrofos y `&` en las rutas funcionan.

## Por qué no solo gcc

gcc en Windows solo genera programas de Windows (PE/COFF). Un iPhone necesita Mach-O arm64 enlazado con los stubs `.tbd` del SDK de iOS, y eso solo lo hacen clang y `ld64.lld`. gcc se sigue usando para compilar el firmador.

## Qué hay dentro

| | |
|---|---|
| `ipab.ps1` / `ipab.cmd` | el compilador en sí (PowerShell 5.1, viene con Windows) |
| `ipab-gui.ps1` / `ipab-gui.cmd` | la ventana (WPF, no hay que instalar nada) |
| `setup.ps1` / `setup.cmd` | instalador |
| `tools\ipasign.c` | firmador ad-hoc de Mach-O con entitlements, sustituto de `ldid -S`. Escribe CodeDirectory (SHA-256), requirements vacíos y entitlements en XML y DER (DER es obligatorio desde iOS 15) |
| `runtime\availability.c` | pequeño sustituto de compiler-rt para que funcione `@available` |

### Arreglos del SDK que hace setup

- git en Windows sin permiso para enlaces simbólicos los guarda como archivos de texto. setup los cambia por copias de verdad.
- 28 archivos `.tbd` (casi todos de `PrivateFrameworks`) generados por un class dumper con `flat_namespace` tapan los stubs reales de `UIKit.tbd` y otros, y lld no encuentra los símbolos. setup los renombra a `.tbd.dump`.

## Swift y SwiftUI

```powershell
.\setup.cmd -Swift          # una vez: el compilador de Swift de swift.org en toolchains\swift
ipab new MyUI swiftui        # App + ContentView, MIN_IOS 16.0
ipab new MyApp swift         # UIKit AppDelegate (Swift)
ipab build MyUI
```

`setup.cmd -Swift` descarga el instalador oficial de Swift para Windows (firmado por Apple Inc., se comprueba la firma), pero no lo ejecuta: saca los dos paquetes MSI necesarios (el compilador y sus DLL) y los despliega con `msiexec /a` en `toolchains\swift`, sin permisos de administrador y sin tocar el sistema. También sirve un Swift ya instalado (`%LOCALAPPDATA%\Programs\Swift`, `swiftc` en el `PATH` o `IPAB_SWIFT`).

- Todos los `.swift` de `src\` forman un módulo: una llamada a `swiftc -wmo`, un archivo objeto, enlazado con lld junto con el resto. El runtime de Swift y SwiftUI vienen del propio iOS (`/usr/lib/swift`), así que el `.ipa` es pequeño. Swift necesita `MIN_IOS` 12.2+, SwiftUI 13+, `@main App` 14+.
- Swift, C y Objective-C se mezclan en un proyecto: Swift ve las cabeceras ObjC a través de `src\<Nombre>-Bridging-Header.h` (o `SWIFT_BRIDGING_HEADER=` en `ipa.conf`), y los `.m` pueden hacer `#import "<Nombre>-Swift.h"`, que genera ipab.
- `SWIFTFLAGS=` en `ipa.conf` pasa flags propios a swiftc. Debug: `-Onone -D DEBUG`, release: `-O`.
- La primera compilación de Swift tarda 1-3 minutos (swiftc cachea los módulos del SDK en `cache\swift`); después, segundos.

## Limitaciones

- Sin paquetes de Swift (SwiftPM), sin previsualizaciones de SwiftUI y sin archivos de proyecto de Xcode.
- Sin `actool` / `ibtool`: `.xcassets`, `.storyboard` y `.xib` no se compilan. La interfaz se hace en código y el icono va en PNG.
- El modo `MANIFEST` de la versión de Linux no está soportado.
- Solo firma ad-hoc. Para un iPhone normal, sideload con tu Apple ID.

## Licencia

GPL-3.0, ver [LICENSE](../LICENSE).
