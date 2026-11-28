# ipab para Windows

[English](../README.md) · [Русский](README.ru.md) · [Українська](README.uk.md) · [Беларуская](README.be.md) · [Polski](README.pl.md) · [Deutsch](README.de.md) · [Español](README.es.md) · [Français](README.fr.md) · **Português** · [中文](README.zh.md)

Compila apps de iOS, tweaks e ferramentas de linha de comando direto no Windows. Sem Mac, sem Xcode, sem máquina virtual.
Você escreve em Swift (UIKit ou SwiftUI), C, C++, Objective-C ou Objective-C++ e o ipab transforma isso num `.ipa` assinado (ou numa `.dylib`, ou num binário puro).
A instalação é pelo TrollStore, ou pelo iloader / Sideloadly / AltStore, que reassinam com o seu Apple ID.

É a versão para Windows do [ios-compiler-for-linux](https://github.com/mezyqq/ios-compiler-for-linux). Os projetos funcionam nos dois sem mudar nada.

![janela do ipab](screenshot.png)

```powershell
ipab new MyApp objc          # modelos: objc | swift | swiftui | c | cpp | dylib | tool
ipab build MyApp             # build de debug -> MyApp\build\MyApp.ipa
ipab build MyApp --release   # -Os + dead_strip, versão +1, cópia em releases\
ipab watch MyApp             # recompilar a cada vez que salvar
ipab-gui                     # a mesma coisa, com botões
```

## Instalação

O jeito mais rápido é baixar `ipab-1.0.0-setup.exe` em [Releases](https://github.com/mezyqq/ios-compiler-for-windows/releases). Não pede direitos de administrador e no final pode rodar o setup. Também tem um `ipab-1.0.0-windows-x64.zip` portátil. Nos dois casos o setup precisa do MSYS2, porque o clang vem de lá.

Pelo git:

Você precisa do [MSYS2](https://www.msys2.org) e do [git](https://git-scm.com). Depois:

```powershell
git clone https://github.com/mezyqq/ios-compiler-for-windows
cd ios-compiler-for-windows
.\setup.cmd
```

O que o `setup.cmd` faz (se rodar de novo, pula o que já foi feito):

1. encontra o MSYS2 (`C:\msys64`, ou passe `-Msys2 D:\caminho`) e instala clang e lld do UCRT64 pelo pacman;
2. compila o assinador `ipasign` a partir de `tools\ipasign.c` com o seu gcc;
3. baixa só a pasta `iPhoneOS26.5.sdk` de [xybp888/iOS-SDKs](https://github.com/xybp888/iOS-SDKs)
   (outra versão: `.\setup.cmd -SdkVersion 18.5`) e corrige ela para o Windows (detalhes abaixo);
4. adiciona a pasta do ipab ao `PATH` do usuário, então abra um terminal novo depois.

Para conferir se está tudo no lugar: `ipab doctor`.

## A janela

`ipab-gui` (ou dois cliques em `ipab-gui.cmd`) abre uma interface simples. Ela não compila nada sozinha: roda o `ipab` e mostra a saída. Por enquanto a interface está em russo.

- Você abre um projeto escolhendo o `ipa.conf` dele ou arrastando a pasta para a janela. Os projetos recentes ficam à esquerda.
- **F5** compila, **Ctrl+F5** gera release, **Shift+F5** para. "Observar" recompila a cada vez que você salva.
- Erros ficam em vermelho, avisos em amarelo. Dois cliques num erro abrem o arquivo naquela linha no VS Code (no Bloco de Notas se não tiver VS Code).
- Depois do build aparecem botões para mostrar o arquivo no Explorer, ver o que tem dentro ou mandar para um iPhone conectado.
- "Novo projeto", "O que tem no .ipa" e "Reassinar" funcionam sem projeto aberto. Qualquer `.ipa` solto na janela é analisado.

## iPhone: assinar com seu próprio Apple ID

O botão **iPhone (Apple ID)**, ou `ipab sl` no terminal, assina um IPA com um Apple ID gratuito e instala no telefone por USB ou Wi-Fi. Quem faz isso é o `ipasl`, uma ferramenta separada em Rust que fica em `sideload\`. Ela usa o [isideload](https://github.com/nab138/isideload), a mesma biblioteca do [iloader](https://github.com/nab138/iloader). Faz tudo o que o iloader faz e mais:

- vários Apple IDs, uma lista de servidores anisette com ping ou seu próprio servidor;
- novo nome, ícone e bundle id antes de assinar, uma segunda cópia do mesmo app, tweaks de `.dylib`, `.framework` ou `.deb`;
- checa o IPA antes de gastar um App ID com ele: se está criptografado e se serve para o telefone;
- uma lista do que expira e quando, e renovação automática todo dia;
- certificados, App IDs, arquivos de pareamento, SideStore e LiveContainer com um comando, e ferramentas para o aparelho (logs, capturas, bateria, arquivos).

```powershell
ipab sl account add you@icloud.com   # a senha e o código 2FA você mesmo digita
ipab install MyApp -a you            # compilar, assinar com esse Apple ID, instalar
ipab sl install Some.ipa --name "Game 2" --icon pic.png --clone 2
ipab sl refresh --within 2           # reassinar o que expira em 2 dias
```

As 100 funções estão em [FEATURES.md](FEATURES.md). O ipasl também roda sozinho no Linux, FreeBSD e macOS. Em Releases tem `.deb`, `.rpm`, pacote para Arch, `.pkg` para FreeBSD e `.pkg` para macOS.

## Comandos

| | |
|---|---|
| `ipab new <pasta> [objc\|c\|cpp\|dylib\|tool]` | projeto novo a partir de um modelo. Nomes com letras não latinas funcionam: `NAME` é transliterado e o original vai para `DISPLAY_NAME` |
| `ipab build [pasta] [opções]` | compilar. Sem pasta, procura `ipa.conf` na pasta atual e acima, então funciona de dentro de `src\` também |
| `  -r`, `--release` | `-Os`, dead_strip, aumenta `VERSION`/`BUILD` no `ipa.conf`, copia o resultado (e o mapa do linker) para `releases\` |
| `  --no-bump` | release sem mexer na versão |
| `  --clean` | recompilar todos os arquivos |
| `  --tipa` | gravar também um `.tipa` ao lado do `.ipa` (TrollStore) |
| `  -v` | mostrar os comandos completos do clang |
| `ipab watch [pasta]` | compilar e recompilar a cada salvamento. Se quebrar, espera a correção |
| `ipab clean [pasta]` | apagar `build\` |
| `ipab vscode [pasta]` | configurar o VS Code: clangd com `compile_commands.json`, Ctrl+Shift+B para compilar, erros no painel "Problemas" |
| `ipab info <arquivo>` | bundle id, versão, iOS mínimo, arquiteturas, assinatura, entitlements, permissões e frameworks embutidos de qualquer `.ipa`, `.app`, `.dylib` ou Mach-O |
| `ipab sign <.ipa> [-e ent.plist] [-b id] [-o out.ipa]` | reassinar ad-hoc o `.ipa` de outra pessoa, trocando o bundle id e os entitlements se quiser |
| `ipab install [.ipa\|pasta]` | instalar num iPhone via USB (precisa do `ideviceinstaller`, veja abaixo) |
| `ipab log [processo]` | log do telefone ao vivo (precisa do `libimobiledevice`) |
| `ipab doctor` | verificar toolchain, SDK e ferramentas opcionais, e dizer como resolver o que estiver faltando |

Variáveis de ambiente: `IPAB_SDK` (caminho do SDK), `IPAB_JOBS` (tarefas em paralelo), `IPAB_VERSION` (versão para `--release`), `IPAB_LLVM` (pasta com `clang.exe` e `ld64.lld.exe`).

Para `install` e `log`:

```powershell
C:\msys64\usr\bin\pacman -S mingw-w64-ucrt-x86_64-ideviceinstaller mingw-w64-ucrt-x86_64-libimobiledevice
```

O telefone precisa estar desbloqueado e confiar no computador. Um app com assinatura ad-hoc só instala direto com jailbreak (AppSync) ou pelo TrollStore. Nos outros casos, sideload com o seu Apple ID.

## Estrutura do projeto

```
MyApp\
  ipa.conf            nome, bundle id, iOS mínimo, frameworks, opções
  src\                todos os .c .m .mm .cpp .cc .cxx, recursivamente
  res\                opcional: copiado como está para a raiz do .app (imagens, json, fontes...)
  lib\                opcional: todo *.a daqui é linkado
  Info.plist          opcional: usado no lugar do gerado; $(VAR) e ${VAR} são substituídos
  Info.extra.plist    opcional: chaves extras mescladas no gerado
```

O `ipa.conf` são linhas `KEY="value"`, com comentários `#` e substituição de `$VAR` (`$PROJ` é a pasta do projeto).

| Chave | |
|---|---|
| `TYPE` | `app` (padrão), `dylib` ou `tool` |
| `NAME`, `DISPLAY_NAME`, `BUNDLE_ID`, `VERSION`, `BUILD`, `MIN_IOS` | o básico. `DISPLAY_NAME` é o nome embaixo do ícone |
| `FRAMEWORKS`, `LIBS` | `-framework X` e `-lX`, separados por espaço |
| `CFLAGS`, `LDFLAGS`, `DEFINES`, `INCLUDES` | opções extras, macros `-D`, pastas de headers |
| `PCH` | header de prefixo incluído em todo arquivo |
| `ARC`, `NO_ARC` | ARC vem ligado. `ARC="no"` desliga; `NO_ARC` lista arquivos compilados sem ele |
| `ICON` | um PNG ou JPG, de preferência 1024×1024. O ipab gera todos os tamanhos de ícone |
| `ENTITLEMENTS` | plist que vai dentro da assinatura |
| `EMBED` | seus próprios `.framework` / `.dylib` para `Frameworks\`, cada um é assinado |
| `EXTRA_RES` | mais arquivos ou pastas para copiar para o `.app` |
| `ORIENTATIONS` | `portrait` ou `landscape`; vazio significa todas |
| `DEVICES` | `iphone`, `ipad` ou `both` |
| `URL_SCHEMES`, `BACKGROUND_MODES` | listas separadas por espaço |
| `FILE_SHARING`, `ALLOW_HTTP`, `STATUS_BAR` | `yes` para mostrar os arquivos do app em "Arquivos" e liberar http comum; `hidden` para esconder a barra de status |
| `NS*`, `UI*`, `LS*`, `CFBundle*` ... | qualquer chave do Info.plist direto no `ipa.conf`, ex.: `NSCameraUsageDescription="Ler QR codes"` |
| `FILTER`, `INSTALL_NAME` | para tweaks: em quais bundle ids injetar (grava `NAME.plist`), install name da dylib |
| `TIPA` | `yes` para sempre gerar `.tipa` |
| `RELEASES` | para onde vão as releases (padrão `releases\` na pasta do ipab) |

## O que ajuda no dia a dia

- **Recompilação rápida.** Os arquivos compilam em paralelo em todos os núcleos e só o que mudou (ou cujos headers mudaram) é recompilado. Mudou opções no `ipa.conf`? Recompila o que for afetado.
- **Erros de link que dá para entender.** Quando o linker solta `undefined symbol: _OBJC_CLASS_$_AVPlayer`, o ipab diz para adicionar `AVFoundation` em `FRAMEWORKS`. Ele conhece uns 40 frameworks e as bibliotecas C mais comuns (`sqlite3`, `z`, `xml2`...).
- **Checagem da configuração.** Erro de digitação no bundle id, `MIN_IOS` inválido, ícone que não existe ou plist quebrado param o build com uma mensagem clara, em vez de gerar um app que não instala.
- **Log completo.** Tudo o que o clang imprimiu fica em `build\build.log`, e o mapa do linker em `build\NAME.map`.
- **Qualquer caminho.** Espaços, acentos, cirílico, parênteses, apóstrofos e `&` nos caminhos funcionam.

## Por que não só gcc

No Windows o gcc só gera programas para Windows (PE/COFF). O iPhone precisa de Mach-O arm64 linkado com os stubs `.tbd` do SDK do iOS, e isso só o clang com o `ld64.lld` fazem. O gcc continua sendo usado para compilar o assinador.

## O que tem dentro

| | |
|---|---|
| `ipab.ps1` / `ipab.cmd` | o builder (PowerShell 5.1, já vem com o Windows) |
| `ipab-gui.ps1` / `ipab-gui.cmd` | a janela (WPF, nada para instalar) |
| `setup.ps1` / `setup.cmd` | instalador |
| `tools\ipasign.c` | assinador ad-hoc de Mach-O com entitlements, substituto do `ldid -S`. Grava CodeDirectory (SHA-256), requirements vazios e entitlements em XML e DER (DER é obrigatório desde o iOS 15) |
| `runtime\availability.c` | pequeno substituto do compiler-rt para o `@available` funcionar |

### Correções no SDK feitas pelo setup

- O git no Windows sem permissão para links simbólicos grava eles como arquivos de texto. O setup troca por cópias de verdade.
- 28 arquivos `.tbd` (quase todos de `PrivateFrameworks`) gerados por um class dumper com `flat_namespace` escondem os stubs reais dentro de `UIKit.tbd` e outros, e o lld não acha os símbolos. O setup renomeia eles para `.tbd.dump`.

## Swift e SwiftUI

```powershell
.\setup.cmd -Swift          # uma vez: o compilador Swift do swift.org em toolchains\swift
ipab new MyUI swiftui        # App + ContentView, MIN_IOS 16.0
ipab new MyApp swift         # UIKit AppDelegate (Swift)
ipab build MyUI
```

`setup.cmd -Swift` baixa o instalador oficial do Swift para Windows (assinado pela Apple Inc., a assinatura é verificada), mas não o executa: extrai os dois pacotes MSI necessários (o compilador e suas DLLs) e os desempacota com `msiexec /a` em `toolchains\swift`, sem direitos de administrador e sem mexer no sistema. Um Swift já instalado (`%LOCALAPPDATA%\Programs\Swift`, `swiftc` no `PATH` ou `IPAB_SWIFT`) também serve.

- Todos os `.swift` de `src\` formam um módulo: uma chamada `swiftc -wmo`, um arquivo objeto, linkado pelo lld junto com o resto. O runtime do Swift e o SwiftUI vêm do próprio iOS (`/usr/lib/swift`), então o `.ipa` fica pequeno. Swift precisa de `MIN_IOS` 12.2+, SwiftUI 13+, `@main App` 14+.
- Swift, C e Objective-C se misturam no mesmo projeto: o Swift vê os headers ObjC por `src\<Nome>-Bridging-Header.h` (ou `SWIFT_BRIDGING_HEADER=` no `ipa.conf`), e os `.m` podem fazer `#import "<Nome>-Swift.h"`, gerado pelo ipab.
- `SWIFTFLAGS=` no `ipa.conf` passa flags próprias ao swiftc. Debug: `-Onone -D DEBUG`, release: `-O`.
- O primeiro build Swift leva 1-3 minutos (o swiftc faz cache dos módulos do SDK em `cache\swift`); depois, segundos.

## Limitações

- Sem pacotes Swift (SwiftPM), sem previews do SwiftUI e sem arquivos de projeto do Xcode.
- Sem `actool` / `ibtool`: `.xcassets`, `.storyboard` e `.xib` não são compilados. A interface é feita em código, o ícone vai em PNG.
- O modo `MANIFEST` da versão para Linux não é suportado.
- Só assinatura ad-hoc. Para um iPhone comum, sideload com o seu Apple ID.

## Licença

GPL-3.0, veja [LICENSE](../LICENSE).
