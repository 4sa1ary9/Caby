<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset=".github/assets/banner-dark.svg">
    <source media="(prefers-color-scheme: light)" srcset=".github/assets/banner-light.svg">
    <img alt="Caby：选中代码，讲清语法，跳过你已经会的" src=".github/assets/banner-light.svg" width="100%">
  </picture>
</p>

<p align="center">
  <a href="https://github.com/4sa1ary9/Caby/releases/latest"><img alt="Release" src="https://img.shields.io/github/v/release/4sa1ary9/Caby?style=flat-square&color=2E407D&label=release"></a>
  <a href="https://github.com/4sa1ary9/Caby/releases"><img alt="Downloads" src="https://img.shields.io/github/downloads/4sa1ary9/Caby/total?style=flat-square&color=2E407D"></a>
  <a href="LICENSE"><img alt="License: MIT" src="https://img.shields.io/github/license/4sa1ary9/Caby?style=flat-square&color=2E407D"></a>
  <img alt="macOS 14+" src="https://img.shields.io/badge/macOS-14%2B-111111?style=flat-square&logo=apple&logoColor=white">
  <img alt="Windows 10 | 11" src="https://img.shields.io/badge/Windows-10%20%7C%2011-0078D4?style=flat-square&logo=data%3Aimage%2Fsvg%2Bxml%3Bbase64%2CPHN2ZyB4bWxucz0naHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmcnIHZpZXdCb3g9JzAgMCAxNiAxNic%2BPHBhdGggZmlsbD0nd2hpdGUnIGQ9J00wIDBoNy41djcuNUgwek04LjUgMEgxNnY3LjVIOC41ek0wIDguNWg3LjVWMTZIMHpNOC41IDguNUgxNlYxNkg4LjV6Jy8%2BPC9zdmc%2B">
  <img alt="Swift 6" src="https://img.shields.io/badge/Swift-6-F05138?style=flat-square&logo=swift&logoColor=white">
  <img alt=".NET 10" src="https://img.shields.io/badge/.NET-10-512BD4?style=flat-square&logo=dotnet&logoColor=white">
</p>

<p align="center">
  <b>简体中文</b> &nbsp;·&nbsp; <a href="README.en.md">English</a> &nbsp;·&nbsp; <a href="README.ja.md">日本語</a>
</p>

<p align="center">
  <a href="#下载与安装">下载与安装</a> ·
  <a href="#功能">功能</a> ·
  <a href="#快速上手">快速上手</a> ·
  <a href="#从源码构建">从源码构建</a> ·
  <a href="#隐私">隐私</a>
</p>

---

Caby 是一款原生桌面应用，在你读代码时帮你讲语法。在任意应用里选中一段代码或命令，按下快捷键，浮窗会流式讲解这段代码在做什么、用到了哪些语法。你已经掌握的知识点直接跳过或一句带过，没学过的才完整展开。

它不是 IDE 插件，也不是聊天机器人。Caby 常驻在菜单栏（Windows 上为系统托盘），只在需要时出现；知识状态全部保存在本机，模型由你自己选择。

## 下载与安装

| 平台 | 系统要求 | 下载 | 状态 |
| :-- | :-- | :-- | :-- |
| **macOS** | macOS 14 Sonoma 及以上，Apple 芯片 | [`Caby-macOS-arm64.zip`](https://github.com/4sa1ary9/Caby/releases/latest/download/Caby-macOS-arm64.zip) | 正式版 |
| **Windows** | Windows 10 1903 及以上 / Windows 11，x64 | [`Caby-Windows-x64.zip`](https://github.com/4sa1ary9/Caby/releases/latest/download/Caby-Windows-x64.zip) | 预览版 |

所有版本见 [Releases](https://github.com/4sa1ary9/Caby/releases)。

### macOS

**命令行安装（推荐）**：下载、解压到「应用程序」并打开。升级时先从菜单栏退出 Caby，再执行同样的命令。

```bash
curl -fL -o /tmp/Caby.zip https://github.com/4sa1ary9/Caby/releases/latest/download/Caby-macOS-arm64.zip
rm -rf /Applications/Caby.app && ditto -x -k /tmp/Caby.zip /Applications
open /Applications/Caby.app
```

**下载安装**：

1. 下载 `Caby-macOS-arm64.zip`，双击解压，把 `Caby.app` 拖进「应用程序」文件夹。
2. Caby 尚未经过 Apple 公证，首次打开时 macOS 会提示无法验证开发者。打开「系统设置 → 隐私与安全性」，在页面底部点击「仍要打开」。也可以在终端执行一次：

   ```bash
   xattr -dr com.apple.quarantine /Applications/Caby.app
   ```

用 `curl` 下载的文件不带隔离标记，所以命令行安装不会遇到这个提示。

### Windows（预览版）

> [!NOTE]
> Windows 版功能与 macOS 版对齐，目前仍在实机验证阶段。遇到问题欢迎提交 [Issue](https://github.com/4sa1ary9/Caby/issues)。

**PowerShell 安装（推荐）**：下载并解压到 `%LOCALAPPDATA%\Programs\Caby`，然后启动。升级时先从托盘退出 Caby，再执行同样的命令。

```powershell
$dir = "$env:LOCALAPPDATA\Programs\Caby"
Invoke-WebRequest https://github.com/4sa1ary9/Caby/releases/latest/download/Caby-Windows-x64.zip -OutFile "$env:TEMP\Caby.zip" -UseBasicParsing
Expand-Archive "$env:TEMP\Caby.zip" -DestinationPath $dir -Force
Start-Process "$dir\Caby.exe"
```

**下载安装**：

1. 下载 `Caby-Windows-x64.zip`，解压到任意文件夹，运行其中的 `Caby.exe`。压缩包里的其他文件是运行所需的原生库，请保持在同一目录。
2. 安装包暂未进行代码签名。如果 SmartScreen 提示「Windows 已保护你的电脑」，点击「更多信息 → 仍要运行」。

## 功能

- **划词即讲**：选中代码后按快捷键，浮窗流式输出整体解释和逐项语法教学。也可以手动输入，或截图后用系统 OCR 识别代码。提供「逻辑概览」「逻辑 + 语法」「仅语法」三种模式，切换时复用已生成的内容。
- **按你的水平讲**：每个知识点可以标记为「已读懂」「已熟悉」「已掌握」。标记决定下次的讲解深度：完整讲解、精简提示，或者直接跳过。
- **内置知识库**：预置 Python、C / C++、Java、Go、Rust、TypeScript、JavaScript、Shell / Linux、Git 和通用编程清单，以及 PyTorch、Transformers / PEFT、LangChain / LangGraph 三套框架清单，共 315 个知识点。其他语言可以基于通用模板新建。
- **跨语言迁移**：内置「TypeScript → JavaScript」「C / C++ → Python」等单向继承规则，也可以按概念开启双向同步。在一门语言里掌握的写法，另一门语言里同形的语法不再重复讲。
- **注释代码视图**：顶部代码框可在原文和逐行注释版之间切换，支持代码与讲解双向定位、折叠和复制。Caby 不会写回你的编辑器。
- **追问与复习**：针对当前片段或某个知识点追问；在知识库中回看已掌握的项，随时恢复为未掌握；画像、清单和学习记录可导入导出为 JSON。
- **你自己的模型**：预置 OpenAI、Claude、DeepSeek、OpenRouter，以及 Ollama、LM Studio 等本地模型，也支持任意 OpenAI 兼容服务。

### 熟悉度如何影响讲解

| 标记 | 下次遇到时 |
| :-- | :-- |
| 未标记 | 完整讲解；若已从其他语言继承或同步为掌握，则按设置跳过或精简 |
| 已读懂 | 完整讲解 |
| 已熟悉 | 精简提示 |
| 已掌握 | 跳过，可随时手动展开 |

## 快速上手

1. 首次启动时完成三步引导：身份、常用语言、已经掌握的知识点。每一步都可以跳过，以后在设置里修改。
2. 打开「设置 → 服务」，选择厂商并填写 API Key。本地模型（Ollama、LM Studio）无需 Key。
3. macOS 上，划词需要「辅助功能」权限，截图需要「屏幕录制」权限。Caby 的「设置 → 通用 → 系统权限」可以直接跳转到对应页面。
4. 在任意应用中选中代码，按下快捷键。

| 操作 | macOS | Windows |
| :-- | :-- | :-- |
| 划词讲解 | <kbd>⌥</kbd> <kbd>C</kbd> | <kbd>Alt</kbd> + <kbd>C</kbd> |
| 手动输入 | <kbd>⌥</kbd> <kbd>⇧</kbd> <kbd>C</kbd> | <kbd>Alt</kbd> + <kbd>Shift</kbd> + <kbd>C</kbd> |
| 截图识别 | <kbd>⌥</kbd> <kbd>⇧</kbd> <kbd>S</kbd> | <kbd>Alt</kbd> + <kbd>Shift</kbd> + <kbd>S</kbd> |

快捷键都可以在设置中修改或清除。

<details>
<summary><b>macOS 权限授予后仍不生效？</b></summary>

1. 点击菜单栏中的 Caby 图标，打开「设置… → 通用」，在「系统权限」中点击对应项目的「前往设置」。
2. 在「系统设置 → 隐私与安全性」中，分别打开「辅助功能」和「录屏与系统录音」里的 Caby 开关。部分 macOS 版本把后者显示为「屏幕与系统音频录制」或「屏幕录制」。
3. 更新后如果仍显示未授权，先选中旧条目点「−」移除；列表里没有 Caby 时，点「＋」选择 `/Applications/Caby.app` 再打开开关。
4. 授予屏幕录制权限后，如果 macOS 提示「退出并重新打开」，按提示操作，或在 Caby 的「系统权限」中点击「重启 Caby」。

始终从 `/Applications/Caby.app` 启动，避免系统设置里选到其他位置的旧副本。

</details>

## 隐私

- 没有账号，也没有云端服务。知识状态、讲解历史和缓存只保存在本机的 SQLite 数据库中。
- 请求只发送到你当前选中的服务。「读取完整上下文」默认关闭，关闭时不会发送选区以外的源码、文件路径或窗口标题。
- API Key 保存在 macOS 钥匙串或 Windows DPAPI 中，不会写入日志、备份或导出文件。

## 从源码构建

两个平台的源码分别位于不同分支：

| 分支 | 内容 |
| :-- | :-- |
| [`main`](https://github.com/4sa1ary9/Caby/tree/main) | macOS 版：Swift 6、AppKit + SwiftUI，以及产品与设计文档 |
| [`windows`](https://github.com/4sa1ary9/Caby/tree/windows) | Windows 版：C#、.NET 10、Avalonia UI，Release 采用 NativeAOT |

**macOS**：需要 Swift 6.3 或更新版本，部署目标为 macOS 14。

```bash
git clone https://github.com/4sa1ary9/Caby.git && cd Caby
./Scripts/bundle.sh release             # 输出 build/Caby.app
./Scripts/bundle.sh release --install   # 构建并替换 /Applications/Caby.app
```

<details>
<summary><b>本机签名</b></summary>

脚本优先使用 `CABY_SIGN_IDENTITY` 指定的签名身份，其次查找本机名为 `Caby Local Dev` 的证书，最后使用 ad-hoc 签名。ad-hoc 签名与每次构建的代码绑定，重新构建后 macOS 可能要求重新授权；经常更新时，请固定使用同一个签名身份和安装路径。

只在自己的 Mac 上开发时，可以在「钥匙串访问 → 证书助理 → 创建证书」中创建名为 `Caby Local Dev` 的自签名根证书，证书类型选「代码签名」。如果 `security find-identity -v -p codesigning` 的结果中没有它，在证书详情中把「代码签名」的信任设为「始终信任」。

```bash
CABY_SIGN_IDENTITY='Caby Local Dev' ./Scripts/bundle.sh release --install
```

仅安装 Command Line Tools 且存在 26.5 SDK 时，脚本会自动使用该 SDK，也可以通过 `CABY_SWIFT_SDK` 指定。

</details>

**Windows**：需要 .NET 10 SDK；发布 NativeAOT 还需要 Visual Studio 生成工具中的「使用 C++ 的桌面开发」工作负载。

```powershell
git clone -b windows https://github.com/4sa1ary9/Caby.git Caby-windows; cd Caby-windows
dotnet test
.\Scripts\publish-win.ps1 -Aot          # 输出 publish\win-x64-aot
```

## 文档

- [主计划](Docs/PLAN.md)
- [知识清单、继承与复习](Docs/CURRICULUM_DESIGN.md)
- [原生界面与交互](Docs/UI_UX_SPEC.md)
- [Provider、流式协议、缓存与注释](Docs/PROTOCOL_SPEC.md)
- [开源参考和本机验证](Docs/OPEN_SOURCE_REFERENCES.md)

## 致谢

交互体验参考了 [Bob](https://bobtranslate.com) 与 [Easydict](https://github.com/tisfeng/Easydict)。macOS 版使用 [SelectedTextKit](https://github.com/tisfeng/SelectedTextKit)、[KeyboardShortcuts](https://github.com/sindresorhus/KeyboardShortcuts)、[AXSwift](https://github.com/tmandry/AXSwift) 和 [KeySender](https://github.com/jordanbaird/KeySender)；Windows 版使用 [Avalonia UI](https://github.com/AvaloniaUI/Avalonia) 与 [Microsoft.Data.Sqlite](https://github.com/dotnet/efcore)。以上项目均采用 MIT 许可证，第三方许可证与版权声明随应用一同分发。

## 许可证

Caby 基于 [MIT 许可证](LICENSE) 开源。
