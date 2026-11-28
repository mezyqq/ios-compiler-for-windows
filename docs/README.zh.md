# ipab（Windows 版）

[English](../README.md) · [Русский](README.ru.md) · [Українська](README.uk.md) · [Беларуская](README.be.md) · [Polski](README.pl.md) · [Deutsch](README.de.md) · [Español](README.es.md) · [Français](README.fr.md) · [Português](README.pt.md) · **中文**

直接在 Windows 上编译 iOS 应用、插件（tweak）和命令行工具。不需要 Mac，不需要 Xcode，也不需要虚拟机。
用 Swift（UIKit 或 SwiftUI）、C、C++、Objective-C 或 Objective-C++ 写代码，ipab 把它打包成签好名的 `.ipa`（也可以是 `.dylib` 或单独的二进制文件）。
装到手机上可以用 TrollStore，或者用 iloader / Sideloadly / AltStore，它们会用你的 Apple ID 重新签名。

这是 [ios-compiler-for-linux](https://github.com/mezyqq/ios-compiler-for-linux) 的 Windows 版本，两边的项目可以直接通用。

![ipab 窗口](screenshot.png)

```powershell
ipab new MyApp objc          # 模板：objc | swift | swiftui | c | cpp | dylib | tool
ipab build MyApp             # 调试构建 -> MyApp\build\MyApp.ipa
ipab build MyApp --release   # -Os + dead_strip，版本号 +1，复制到 releases\
ipab watch MyApp             # 每次保存都重新编译
ipab-gui                     # 同样的功能，带按钮
```

## 安装

最快的办法是从 [Releases](https://github.com/mezyqq/ios-compiler-for-windows/releases) 下载 `ipab-1.0.0-setup.exe`。不需要管理员权限，装完可以直接运行 setup。也有免安装的 `ipab-1.0.0-windows-x64.zip`。两种方式下 setup 都需要 MSYS2，clang 从那里来。

用 git：

需要先装好 [MSYS2](https://www.msys2.org) 和 [git](https://git-scm.com)。然后：

```powershell
git clone https://github.com/mezyqq/ios-compiler-for-windows
cd ios-compiler-for-windows
.\setup.cmd
```

`setup.cmd` 会做这几件事（再次运行时会跳过已经做完的步骤）：

1. 找到 MSYS2（`C:\msys64`，或者用 `-Msys2 D:\路径` 指定），用 pacman 安装 UCRT64 的 clang 和 lld；
2. 用你的 gcc 从 `tools\ipasign.c` 编译签名工具 `ipasign`；
3. 只从 [xybp888/iOS-SDKs](https://github.com/xybp888/iOS-SDKs) 下载 `iPhoneOS26.5.sdk` 这一个文件夹
   （要别的版本：`.\setup.cmd -SdkVersion 18.5`），并针对 Windows 做修补（详见下文）；
4. 把 ipab 文件夹加进用户 `PATH`，所以装完要重新开一个终端。

用 `ipab doctor` 检查是否一切就绪。

## 图形界面

运行 `ipab-gui`（或双击 `ipab-gui.cmd`）会打开一个小窗口。它本身不编译，只是调用 `ipab` 并显示输出。界面目前只有俄语。

- 选择项目的 `ipa.conf`，或者把文件夹拖进窗口，就能打开项目。最近的项目在左侧。
- **F5** 构建，**Ctrl+F5** 发布版，**Shift+F5** 停止。“监视”会在每次保存时重新构建。
- 错误显示为红色，警告为黄色。双击错误会在 VS Code 里打开对应文件并跳到那一行（没装 VS Code 就用记事本）。
- 构建完成后会出现几个按钮：在资源管理器中显示、查看包内容、安装到连接的 iPhone。
- “新建项目”“查看 .ipa 内容”和“重新签名”不打开项目也能用。把任意 `.ipa` 拖到窗口上就能查看它的内容。

## iPhone：用自己的 Apple ID 签名

**iPhone (Apple ID)** 按钮，或者终端里的 `ipab sl`，用免费的 Apple ID 给 IPA 签名，并通过 USB 或 Wi-Fi 装到手机上。这部分是 `ipasl`，`sideload\` 里单独的 Rust 工具，基于 [isideload](https://github.com/nab138/isideload)（[iloader](https://github.com/nab138/iloader) 用的同一个库）。iloader 能做的它都能做，另外还有：

- 多个 Apple ID；带延迟测试的 anisette 服务器列表，也可以用自己的服务器；
- 签名前改名、换图标、改 bundle id，同一个应用装第二份，从 `.dylib`、`.framework` 或 `.deb` 注入插件；
- 在花掉 App ID 之前检查 IPA：是否加密，是否适合这台手机；
- 列出什么时候过期，每天自动续签；
- 证书、App ID、配对文件，一条命令装 SideStore 和 LiveContainer，还有设备工具（日志、截图、电池、文件）。

```powershell
ipab sl account add you@icloud.com   # 密码和 2FA 验证码由你自己输入
ipab install MyApp -a you            # 编译，用这个 Apple ID 签名，安装
ipab sl install Some.ipa --name "Game 2" --icon pic.png --clone 2
ipab sl refresh --within 2           # 重新签名 2 天内过期的应用
```

全部 100 个功能见 [FEATURES.md](FEATURES.md)。ipasl 也可以单独在 Linux、FreeBSD 和 macOS 上用，Releases 里有 `.deb`、`.rpm`、Arch 包、FreeBSD `.pkg` 和 macOS `.pkg`。

## 命令

| | |
|---|---|
| `ipab new <目录> [objc\|c\|cpp\|dylib\|tool]` | 用模板新建项目。名称可以用非拉丁字母：`NAME` 会被转写成拉丁字母，原名放进 `DISPLAY_NAME` |
| `ipab build [目录] [参数]` | 构建。不指定目录时，会在当前目录及其上级查找 `ipa.conf`，所以在 `src\` 里也能直接运行 |
| `  -r`, `--release` | `-Os`、dead_strip，提升 `ipa.conf` 里的 `VERSION`/`BUILD`，把结果（以及链接映射）复制到 `releases\` |
| `  --no-bump` | 发布但不改版本号 |
| `  --clean` | 重新编译所有文件 |
| `  --tipa` | 在 `.ipa` 旁边再生成一个 `.tipa`（给 TrollStore 用） |
| `  -v` | 打印完整的 clang 命令行 |
| `ipab watch [目录]` | 构建一次，之后每次保存都重新构建。构建失败时会等你改好 |
| `ipab clean [目录]` | 删除 `build\` |
| `ipab vscode [目录]` | 配置 VS Code：clangd 读取 `compile_commands.json`，Ctrl+Shift+B 构建，错误显示在“问题”面板 |
| `ipab info <文件>` | 查看任意 `.ipa`、`.app`、`.dylib` 或 Mach-O 的 bundle id、版本、最低 iOS、架构、签名、entitlements、权限和内嵌框架 |
| `ipab sign <.ipa> [-e ent.plist] [-b id] [-o out.ipa]` | 对别人的 `.ipa` 做 ad-hoc 重签名，可以顺便改 bundle id 和 entitlements |
| `ipab install [.ipa\|目录]` | 通过 USB 安装到 iPhone（需要 `ideviceinstaller`，见下文） |
| `ipab log [进程]` | 实时查看手机日志（需要 `libimobiledevice`） |
| `ipab doctor` | 检查工具链、SDK 和可选工具，并告诉你缺的东西怎么补 |

环境变量：`IPAB_SDK`（SDK 路径）、`IPAB_JOBS`（并行任务数）、`IPAB_VERSION`（`--release` 用的版本号）、`IPAB_LLVM`（`clang.exe` 和 `ld64.lld.exe` 所在文件夹）。

`install` 和 `log` 需要：

```powershell
C:\msys64\usr\bin\pacman -S mingw-w64-ucrt-x86_64-ideviceinstaller mingw-w64-ucrt-x86_64-libimobiledevice
```

手机需要解锁并信任这台电脑。ad-hoc 签名的应用只能直接装到越狱设备（AppSync）上，或者通过 TrollStore 安装。其他情况请用 Apple ID 侧载。

## 项目结构

```
MyApp\
  ipa.conf            名称、bundle id、最低 iOS、框架、编译参数
  src\                所有 .c .m .mm .cpp .cc .cxx，递归查找
  res\                可选：原样复制到 .app 根目录（图片、json、字体……）
  lib\                可选：这里的所有 *.a 都会被链接
  Info.plist          可选：代替自动生成的那份；$(VAR) 和 ${VAR} 会被替换
  Info.extra.plist    可选：额外的键，合并进自动生成的那份
```

`ipa.conf` 由 `KEY="value"` 行组成，`#` 开头是注释，支持 `$VAR` 替换（`$PROJ` 是项目文件夹）。

| 键 | |
|---|---|
| `TYPE` | `app`（默认）、`dylib` 或 `tool` |
| `NAME`, `DISPLAY_NAME`, `BUNDLE_ID`, `VERSION`, `BUILD`, `MIN_IOS` | 基本信息。`DISPLAY_NAME` 是图标下面显示的名字 |
| `FRAMEWORKS`, `LIBS` | `-framework X` 和 `-lX`，用空格分隔 |
| `CFLAGS`, `LDFLAGS`, `DEFINES`, `INCLUDES` | 额外参数、`-D` 宏、头文件目录 |
| `PCH` | 前缀头文件，每个源文件都会包含 |
| `ARC`, `NO_ARC` | 默认开启 ARC。`ARC="no"` 关闭；`NO_ARC` 里列出不用 ARC 编译的文件 |
| `ICON` | 一张 PNG 或 JPG，最好是 1024×1024。各种尺寸的图标由 ipab 自动生成 |
| `ENTITLEMENTS` | 写进签名的 plist |
| `EMBED` | 放进 `Frameworks\` 的自定义 `.framework` / `.dylib`，每个都会签名 |
| `EXTRA_RES` | 其他要复制进 `.app` 的文件或文件夹 |
| `ORIENTATIONS` | `portrait` 或 `landscape`；留空表示全部方向 |
| `DEVICES` | `iphone`、`ipad` 或 `both` |
| `URL_SCHEMES`, `BACKGROUND_MODES` | 用空格分隔的列表 |
| `FILE_SHARING`, `ALLOW_HTTP`, `STATUS_BAR` | `yes`：在“文件”App 中显示应用文件、允许普通 http；`hidden`：隐藏状态栏 |
| `NS*`, `UI*`, `LS*`, `CFBundle*` …… | 任何 Info.plist 键都可以直接写在 `ipa.conf` 里，例如 `NSCameraUsageDescription="扫描二维码"` |
| `FILTER`, `INSTALL_NAME` | 用于插件：注入到哪些 bundle id（生成 `NAME.plist`），以及 dylib 的 install name |
| `TIPA` | `yes`：每次都生成 `.tipa` |
| `RELEASES` | 发布版放在哪里（默认是 ipab 文件夹下的 `releases\`） |

## 日常开发的便利之处

- **增量构建很快。** 所有 CPU 核心并行编译，只重新编译改动过的文件（以及头文件有改动的文件）。改了 `ipa.conf` 里的参数，受影响的部分会自动重编。
- **看得懂的链接错误。** 链接器报 `undefined symbol: _OBJC_CLASS_$_AVPlayer` 时，ipab 会提示你把 `AVFoundation` 加到 `FRAMEWORKS`。它认识大约 40 个框架和常用的 C 库（`sqlite3`、`z`、`xml2`……）。
- **配置检查。** bundle id 拼错、`MIN_IOS` 不对、图标缺失或 plist 损坏，都会让构建停下来并给出清楚的提示，而不是做出一个装不上的应用。
- **完整日志。** clang 输出的所有内容都在 `build\build.log`，链接映射在 `build\NAME.map`。
- **任意路径。** 路径里有空格、中文、西里尔字母、括号、撇号或 `&` 都没问题。

## 为什么不只用 gcc

Windows 上的 gcc 只能生成 Windows 程序（PE/COFF）。iPhone 需要的是 arm64 Mach-O，还要链接 iOS SDK 里的 `.tbd` 存根，这只有 clang 加 `ld64.lld` 能做到。gcc 仍然有用：签名工具就是用它编译的。

## 里面有什么

| | |
|---|---|
| `ipab.ps1` / `ipab.cmd` | 构建工具本体（PowerShell 5.1，Windows 自带） |
| `ipab-gui.ps1` / `ipab-gui.cmd` | 图形界面（WPF，不用额外安装） |
| `setup.ps1` / `setup.cmd` | 安装脚本 |
| `tools\ipasign.c` | 带 entitlements 的 Mach-O ad-hoc 签名工具，可替代 `ldid -S`。写入 CodeDirectory（SHA-256）、空的 requirements，以及 XML 和 DER 两种格式的 entitlements（iOS 15 起必须有 DER） |
| `runtime\availability.c` | compiler-rt 的小型替代，让 `@available` 能正常工作 |

### setup 对 SDK 做的修补

- 在没有符号链接权限的 Windows 上，git 会把符号链接检出成文本文件。setup 会把它们换成真正的副本。
- 有 28 个 `.tbd` 文件（大多在 `PrivateFrameworks` 里）是用 class dumper 生成的，带有 `flat_namespace`，会遮住 `UIKit.tbd` 等文件里真正的存根，导致 lld 找不到符号。setup 会把它们改名为 `.tbd.dump`。

## Swift 和 SwiftUI

```powershell
.\setup.cmd -Swift          # 只需一次：把 swift.org 的 Swift 编译器装到 toolchains\swift
ipab new MyUI swiftui        # App + ContentView, MIN_IOS 16.0
ipab new MyApp swift         # UIKit AppDelegate (Swift)
ipab build MyUI
```

`setup.cmd -Swift` 会下载官方的 Windows 版 Swift 安装包（Apple Inc. 签名，会校验签名），但不运行它：只取出需要的两个 MSI（编译器和它的 DLL），用 `msiexec /a` 解到 `toolchains\swift`，不需要管理员权限，也不往系统里写东西。已经装好的 Swift（`%LOCALAPPDATA%\Programs\Swift`、`PATH` 里的 `swiftc` 或 `IPAB_SWIFT`）也能用。

- `src\` 里所有 `.swift` 组成一个模块：一次 `swiftc -wmo` 调用，生成一个目标文件，和其他代码一起用 lld 链接。Swift 运行时和 SwiftUI 用的是 iOS 自带的（`/usr/lib/swift`），所以 `.ipa` 很小。Swift 需要 `MIN_IOS` 12.2+，SwiftUI 13+，`@main App` 14+。
- Swift、C 和 Objective-C 可以混在一个项目里：Swift 通过 `src\<名称>-Bridging-Header.h`（或 `ipa.conf` 里的 `SWIFT_BRIDGING_HEADER=`）看到 ObjC 头文件，`.m` 文件可以 `#import "<名称>-Swift.h"`，这个头文件由 ipab 生成。
- `ipa.conf` 里的 `SWIFTFLAGS=` 用来给 swiftc 传额外参数。Debug：`-Onone -D DEBUG`，release：`-O`。
- 第一次编译 Swift 要 1-3 分钟（swiftc 把 SDK 模块缓存到 `cache\swift`），之后只要几秒。

## 限制

- 不支持 Swift 包（SwiftPM）、SwiftUI 预览和 Xcode 工程文件。
- 没有 `actool` / `ibtool`：`.xcassets`、`.storyboard` 和 `.xib` 不会被编译。界面用代码写，图标用 PNG。
- 不支持 Linux 版的 `MANIFEST` 模式。
- 只有 ad-hoc 签名。普通 iPhone 请用 Apple ID 侧载。

## 许可证

GPL-3.0，见 [LICENSE](../LICENSE)。
