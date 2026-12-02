# Caby for Windows

Caby for Windows 是面向 Windows 10/11 的原生划词代码语法教学工具（Bob 风格轻巧悬浮窗体验），零 Electron、零 WebView2。基于 C# / .NET 10 LTS + Avalonia UI 11（Fluent 主题、Mica/Acrylic）构建，Windows 正式发布支持 NativeAOT 编译为快速启动、低内存占用的原生可执行文件。

## 核心能力

- 系统托盘常驻与全局热键（默认 `Alt+C` 划词教学、`Alt+Shift+C` 手动输入、`Alt+Shift+S` 区域截图 OCR），支持可选划词浮标与自定义快捷键。
- 跨应用取词：优先 Windows UI Automation `TextPattern`，回退带完整剪贴板快照保护的 `Ctrl+C`，不覆盖用户剪贴板、绝不自动写回来源编辑器。
- 截图代码教学：原生区域选框截图 + Windows 10/11 内置 WinRT `Windows.Media.Ocr` 本地识别，预览编辑确认后再发送纯文本。
- 教学浮窗：三种模式（逻辑概览 / 逻辑 + 语法 / 仅语法）、顶部高亮注释代码框（支持自动换行、双向定位、折叠与复制）、通览/逐卡切换、页末/可调宽侧边栏知识点熟悉度阶梯、局部追问与已掌握项临时展开。
- 知识库与画像：首次启动 3 步可跳过引导、10 套语言 + 3 套 AI 框架预置清单、双向通用同步与单向继承 DAG（含防环与覆盖）、知识点复习与版本化 JSON 导入导出。
- 服务配置与存储：Bob 式厂商预设（OpenAI / Claude / DeepSeek / OpenRouter / Ollama / LM Studio / 自定义）、OpenAI-compatible & Anthropic SSE 流式解析、思考强度设置；本地 SQLite + `device-settings.json` + Windows DPAPI 独立凭据。

## 构建与运行

### Windows（本地开发与正式 NativeAOT 发布）

需要 Windows 10 (1903+) / Windows 11 与 .NET 10 SDK（NativeAOT 发布需安装 Visual Studio Build Tools 的「使用 C++ 的桌面开发」工作负载）：

```powershell
# 运行核心测试
dotnet test

# 调试运行
dotnet run --project src/CabyApp

# 发布 Windows x64 单文件（标准自包含）
.\Scripts\publish-win.ps1

# 发布 Windows x64 NativeAOT（启动最快、内存最低）
.\Scripts\publish-win.ps1 -Aot
```

### macOS（开发构建、测试与界面预览）

本仓库支持在 macOS 上编译完整方案、运行 `CabyCore` 全部测试并启动界面预览（Windows 专属系统钩子自动降级为开发桩）：

```zsh
export DOTNET_BIN="/opt/homebrew/opt/dotnet@10/bin/dotnet"
export DOTNET_CLI_HOME="$PWD/.cache/dotnet"
export NUGET_PACKAGES="$PWD/.cache/nuget"
export DOTNET_CLI_TELEMETRY_OPTOUT=1
export DOTNET_NOLOGO=1

"$DOTNET_BIN" test
"$DOTNET_BIN" run --project src/CabyApp
```

卸载清理只需删除本仓库内的 `.cache/`（或整目录）并在需要时运行 `brew uninstall dotnet@10`。

## 开发文档

1. [主计划](Docs/PLAN.md)
2. [知识清单、继承与复习](Docs/CURRICULUM_DESIGN.md)
3. [原生界面与交互](Docs/UI_UX_SPEC.md)
4. [Provider、流式协议、缓存与注释](Docs/PROTOCOL_SPEC.md)
5. [Windows 架构与系统集成](Docs/WINDOWS_ARCHITECTURE.md)
