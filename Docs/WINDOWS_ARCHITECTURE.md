# Caby for Windows — 原生架构与系统集成规范

> 本文档固化 Windows 10/11 原生集成方案、依赖边界与 NativeAOT 约束，避免实现阶段反复试错。

## 1. 技术选型与依赖边界

- **运行时与语言**：.NET 10 LTS（`net10.0` for `CabyCore` / `CabyCore.Tests`；`net10.0` + 条件 Windows 互操作 for `CabyApp`，保证在 macOS 上也能完整编译和测试 UI，在 Windows 上直接调用全部 Win32/COM/WinRT API 并支持 `PublishAot=true`）。
- **核心 NuGet 依赖（严格克制，零多余框架）**：
  - `Avalonia` / `Avalonia.Desktop` / `Avalonia.Themes.Fluent`（11.2+，MIT）：零 WebView 的原生级声明式 UI，支持 Windows 11 Mica/Acrylic、系统托盘 `TrayIcon`、中文 IME、编译绑定与 NativeAOT。
  - `Microsoft.Data.Sqlite`（MIT）：SQLite WAL、事务与 `SqliteConnection.BackupDatabase` 在线备份。
  - `xunit` + `Microsoft.NET.Test.Sdk`（仅测试工程）。
- **语法高亮与 Markdown**：
  - 不引入 WebView 或 JS 引擎。实现轻量纯 C# 词法高亮器（`CodeHighlighter`，覆盖 Python、C/C++、Java、Go、Rust、TypeScript/JavaScript、Shell/PowerShell、Git、SQL、JSON、通用关键字/字符串/注释/数字/符号，浅色与深色两套配色）输出 Avalonia `InlineCollection`，同时支持高亮原文与注释行且与 `SourceSpan` UTF-16 区间精确对齐。
  - 实现轻量纯 C# 原生 Markdown 渲染器（`LessonMarkdownView`），将标题、段落、加粗、行内代码、无序/有序列表与带语言标签的围栏代码块直接渲染为 Avalonia `SelectableTextBlock` + 代码卡片控件，流式更新零闪烁、零反射、零 WebView。

## 2. NativeAOT 与低内存约束

1. **JSON 源生成**：在 `CabyCore` 中定义 `CabyJsonContext : JsonSerializerContext`，为所有持久化、配置、协议请求/响应、导入导出与缓存键类型标注 `[JsonSerializable]`；严禁调用无 `JsonTypeInfo` 的反射 `JsonSerializer.Serialize/Deserialize`。
2. **Avalonia 编译绑定**：`CabyApp.csproj` 开启 `<AvaloniaUseCompiledBindingsByDefault>true</AvaloniaUseCompiledBindingsByDefault>`，全部 View 指定 `x:DataType`。
3. **按需创建与及时释放**：
   - 托盘常驻时仅持有 `CabyController` 与常驻轻量状态；设置窗、知识库窗、引导窗、历史窗、截图遮罩在关闭后释放实例。
   - 教学浮窗隐藏时不保留过期的大文本或截图位图；截图识别完成后立即释放 GDI/位图句柄。
4. **Windows Release 发布配置**：
   - 默认提供 `Scripts/publish-win.ps1`，支持标准单文件自包含（在 macOS/Windows 均可用）以及 `-Aot`（Windows NativeAOT：`PublishAot=true`、`InvariantGlobalization=false`、`StripSymbols=true`、`OptimizationPreference=Speed`）。

## 3. Windows 原生系统集成（`src/CabyApp/Platform/Windows/`）

所有操作系统能力收口在精简接口 `IPlatformServices` 后，Windows 下走 `WindowsPlatformServices`，非 Windows（如 macOS 开发预览）走 `StubPlatformServices`。

### 3.1 全局热键（`WindowsHotKeyService`）
- 创建隐藏的 message-only 窗口（`HWND_MESSAGE`）并调用 `RegisterHotKey` / `UnregisterHotKey`（`user32.dll`），响应 `WM_HOTKEY`。
- 热键清除时立即 `UnregisterHotKey` 释放系统占用；注册失败（如 `ERROR_HOTKEY_ALREADY_REGISTERED`）向上返回冲突提示。
- 默认快捷键：`Alt+C`（划词）、`Alt+Shift+C`（手动输入）、`Alt+Shift+S`（截图 OCR）。

### 3.2 跨应用取词与剪贴板保护（`WindowsSelectionCapture`）
1. **获取前景窗口上下文**：调用 `GetForegroundWindow`、`GetWindowThreadProcessId`、`GetWindowTextW`、进程可执行名（`QueryFullProcessImageNameW`）。
2. **路径 A（优先）— UI Automation `TextPattern`**：
   - 通过 COM `CUIAutomation` (`CLSID_CUIAutomation`) 查询 `GetFocusedElement` → `GetCurrentPattern(UIA_TextPatternId)` → `GetSelection()`，直接无副作用读取精确选区文本与选区屏幕矩形（`GetBoundingRectangles`）。
   - 同时检查 `UIA_ValuePatternId` 或完整 `DocumentRange` 供「完整上下文」开启时按需提取（前后各 60 行，上限 4,500 字符）。
3. **路径 B（回退）— 剪贴板快照 + 模拟 `Ctrl+C`**：
   - 记录当前 `GetClipboardSequenceNumber()`，完整快照剪贴板所有可读取格式（Unicode 文本、HTML、RTF、文件列表、常见标准格式数据块）到内存。
   - 释放可能正被用户按住的修饰键状态后，用 `SendInput` 发送 `Ctrl+C`，以小步长轮询等待 `GetClipboardSequenceNumber()` 变化（快速路径上限 220ms）。
   - 仅当序列号发生变化才读取新文本（**绝不读取陈旧剪贴板**），随后检查序列号是否仍为本次写入值——若用户未发起新复制，则立即还原原始剪贴板快照。
   - 失败时返回明确降级原因并引导用户使用手动输入。

### 3.3 划词小图标（`WindowsSelectionBubble`）
- 仅在用户开启「划词图标」时安装低级鼠标钩子 `SetWindowsHookExW(WH_MOUSE_LL)`；关闭时立即卸载，零后台开销。
- 检测左键拖动（位移超过阈值）或双击松开后，在短延迟后异步轻探是否产生有效选区，仅在确认后于光标附近显示非激活小图标（`WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW | WS_EX_TOPMOST`）；点击前绝不发起任何 API 请求。

### 3.4 非激活浮窗、Mica/Acrylic 与多屏定位（`WindowsWindowInterop`）
- 浮窗展示时对原生 `HWND` 设置 `WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW`（非输入态不抢来源窗口焦点；进入手动输入/OCR/追问时临时移除 `WS_EX_NOACTIVATE` 并 `SetForegroundWindow`）。
- 使用 `DwmSetWindowAttribute` 启用 Windows 11 圆角（`DWMWA_WINDOW_CORNER_PREFERENCE = DWMWCP_ROUND`）、深浅色标题栏同步（`DWMWA_USE_IMMERSIVE_DARK_MODE`）及 Mica/Acrylic 材质（配合 Avalonia `TransparencyLevelHint`）。
- 多屏与 DPI：通过 `MonitorFromPoint` + `GetMonitorInfoW` 读取目标显示器 `rcWork`（工作区，自动避开任务栏），换算为 DIP 后夹紧浮窗位置与最大高度（80%）。

### 3.5 区域截图与原生 Windows OCR（`WindowsScreenshotOcr`）
- **区域截图**：打开覆盖虚拟屏幕（`GetSystemMetrics(SM_XVIRTUALSCREEN/SM_YVIRTUALSCREEN/SM_CXVIRTUALSCREEN/SM_CYVIRTUALSCREEN)`）的无边框置顶透明 Avalonia 选区窗口；用户框选松手后隐藏遮罩并用 GDI `BitBlt`（`SRCCOPY`）截取目标区域位图到内存，不写磁盘。
- **原生本地 OCR**：在 Windows 10/11 上优先调用系统内置 **WinRT `Windows.Media.Ocr.OcrEngine`**（通过轻量 WinRT COM 激活或 PowerShell/WinRT 投影桥接，零第三方模型、零网络上传，支持中英混合识别并利用 `OcrWord.BoundingRect` 重建行与缩进）。若系统未安装对应 OCR 语言包，给出明确系统设置指引并允许用户手动输入。

### 3.6 凭据存储与开机自启
- **DPAPI SecretStore**：Windows 下调用 `crypt32.dll` 的 `CryptProtectData` / `CryptUnprotectData`（`CRYPTPROTECT_UI_FORBIDDEN`，当前用户范围），将加密后的 JSON 字节原子写入 `%LOCALAPPDATA%\Caby\secrets.dpapi`。绝不自制加密算法。
- **开机自启**：读写 `HKCU\Software\Microsoft\Windows\CurrentVersion\Run` 下的 `Caby` 键指向当前可执行文件路径（仅读写用户级注册表，无需管理员权限）。
