# Windows 实机接手与验证指南

> 本文档面向在 Windows 10/11 环境下接手本仓库的 AI 助手与开发者。代码主体已在 macOS 交叉编译环境下完成 5 轮开发并通过 164 项核心单元测试与 AOT/Trim 静态分析；接手后的核心工作是 **Windows 实机联调、NativeAOT 打包验证与真机缺陷修复**。

## 1. 当前仓库状态

已完成并验证通过的模块：
- **`src/CabyCore`**：全部领域逻辑、Prompt v5、OpenAI-compatible / Anthropic SSE 流式解析与客户端、会话配额与分区缓存、逐字节可还原本地注释合成、SQLite WAL + 在线轮转备份、DPAPI 凭据存储、版本化知识导入导出。`tests/CabyCore.Tests` 共 164 项单元测试全绿，Release AOT/Trim 分析 0 警告。
- **`src/CabyApp/Platform/Windows`**：全局热键（`WindowsHotKeyService`）、UI Automation + 剪贴板快照取词（`WindowsSelectionCapture` / `WindowsClipboardCapture`）、划词与失焦监控（`WindowsInteractionMonitor`）、非激活浮窗与多屏 DPI/DWM（`WindowsWindowInterop`）、GDI 区域抓图 + WinRT `Windows.Media.Ocr`（`WindowsScreenshotOcr`）、注册表开机自启（`WindowsAutoStart`）。全部 19 处 COM/WinRT vtable 槽位已对照 `windows-rs` 核实。
- **`src/CabyApp/Views` & `Styling`**：Fluent 浅/深色主题、纯 C# 语法高亮与 Markdown 渲染、系统托盘、非激活教学浮窗、顶部高亮注释代码框双向定位、通览/逐卡、侧边栏、追问抽屉、划词浮标、区域截图遮罩、三步首启引导、五页设置窗、我的知识库（含复习与跨语言规则）及历史记录窗。所有窗口均按需惰性创建并在关闭/隐藏后释放实例。
- **`Scripts/`**：`publish-win.ps1`（标准单文件 / `-Aot` NativeAOT 发布）、`measure-memory.ps1`（冷启动与常驻内存测量）。

## 2. 接手第一步：检查环境与基线构建

在 Windows PowerShell 仓库根目录执行：

```powershell
# 1. 确认 .NET 10 SDK 已就绪
dotnet --version

# 2. 跑核心单测（首次会自动还原 NuGet 到仓库内 .cache/nuget）
dotnet test

# 3. 调试启动（验证托盘与首启引导）
dotnet run --project src/CabyApp
```

若需要发布 NativeAOT（启动最快、内存最低），需先确认已安装 Visual Studio Build Tools（含「使用 C++ 的桌面开发」工作负载与 Windows SDK），再运行：

```powershell
# 编译 NativeAOT 正式版（输出到 publish\win-x64-aot\）
.\Scripts\publish-win.ps1 -Aot

# 如暂未安装 C++ 工具链，可先编标准自包含单文件（输出到 publish\win-x64-single\）
.\Scripts\publish-win.ps1
```

## 3. Windows 实机逐项验证矩阵

按优先级逐项验证；遇到实机问题时直接定位并做最小修复（遵守 `AGENTS.md`：不引入新重型依赖、保持 NativeAOT 0 警告、不写冒烟测试脚本）：

### A. NativeAOT 运行、冷启动与内存测量
1. 运行 `publish\win-x64-aot\Caby.exe`，完成或跳过首次引导，再从系统托盘右键点「退出」。
2. 执行 `.\Scripts\measure-memory.ps1` 记录：
   - `StartupToTrayReadyMs`（目标冷启动 < 200 ms）
   - `WorkingSetMB` / `PrivateMemoryMB`（目标托盘常驻 20–45 MB，打开浮窗流式峰值 45–85 MB，隐藏浮窗释放后回落）
3. 核查 NativeAOT 运行时有无裁剪导致的缺失类型、JSON 序列化异常、Avalonia 编译绑定异常或 SQLite 原生库加载失败（注意 NativeAOT 需保留输出目录内 `e_sqlite3.dll` 等原生依赖）。

### B. 凭据存储与 API 连接
1. 打开「设置 → 服务」，通过「+ 添加厂商」配置任一真实云端或本地服务（Ollama / LM Studio），点「测试连接」验证流式探测。
2. 退出并重启 Caby，确认 API Key 通过 DPAPI（`%LOCALAPPDATA%\Caby\secrets.dpapi`）正常持久化读取，且日志与知识导出中绝不出现 Key。

### C. 全局热键与冲突处理
1. 验证默认快捷键 `Alt+C`（划词）、`Alt+Shift+C`（手动输入）、`Alt+Shift+S`（截图 OCR）。
2. 在「设置 → 快捷键」重录已被其他程序占用的组合键，确认弹出冲突提示且旧热键不被破坏；点「清除」确认立即释放系统占位且重启保留未设置状态。

### D. 跨应用取词与剪贴板保护（高优）
分别在 **VS Code / 浏览器（Edge/Chrome）/ Windows Terminal / 记事本 / PDF 阅读器** 中测试：
1. 先复制一段文本或图片到剪贴板，再选中代码按 `Alt+C`。
2. 确认：优先走 UIA `TextPattern` 零副作用取词；走剪贴板回退时能准确读取新选区、保留原始缩进换行，且取词后在其他应用 `Ctrl+V` 验证原剪贴板未被破坏、无陈旧剪贴板误发。
3. 开启「设置 → 通用 → 划词小图标」，拖选或双击代码确认小浮标出现在光标旁、点击前不发请求；关闭开关后钩子立即卸载不再弹出。
4. 开启当前会话「完整上下文」，确认正确提取选区前后上下文并在 Flyout 预览实际发送文本；关闭后立刻停止发送额外上下文。

### E. 浮窗体验、多屏 DPI 与主题
1. 浅色 / 深色切换即时生效；Windows 11 验证 Mica / Acrylic 背景与系统圆角阴影。
2. 多屏与混合 DPI（如 100% + 125%/150%）下验证浮窗紧邻选区/光标、不越界、不被任务栏遮挡。
3. 验证非激活弹出（不抢来源编辑器焦点）、点击外部/失焦自动隐藏、图钉置顶持久化、进入手动输入/OCR/追问时自动切为可聚焦并响应 `Ctrl+Enter`、`Esc`/`Ctrl+W` 关闭并取消请求。
4. 验证三种模式切换复用已完成分区、顶部注释代码框复制保留原文逐字节一致、点击代码与卡片双向定位、通览/逐卡与 `←`/`→` 翻页、侧边栏拖拽调宽持久化与熟悉度三档阶梯同步。

### F. 区域截图与 Windows 原生 OCR（已知重点关注项）
1. 按 `Alt+Shift+S` 框选跨屏或单屏代码区域，确认遮罩正常隐藏、GDI 抓图无偏移、`Windows.Media.Ocr` 识别文本与大致缩进正确进入可编辑预览框。
2. **已知兼容性风险**：微软文档注明部分 Windows 版本对无 MSIX 包标识的未打包桌面 EXE 调用 `Windows.Media.Ocr` 可能返回 `0x80073D54`。当前 `WindowsScreenshotOcr.cs` 已捕获该 HRESULT 并给出明确提示与手动输入降级。
   - 若实机测试正常通过：在本节记录实测 Windows 版本号即可。
   - 若实机触发 `0x80073D54`：优先评估为发布产物增加最小外部位置 MSIX 包清单（Sparse Package Identity），或与用户确认替换为轻量本地 OCR 方案，不引入重型运行时。

### G. 开机自启与数据管理
1. 「设置 → 通用」开关开机自启，在任务管理器「启动应用」或 `HKCU\Software\Microsoft\Windows\CurrentVersion\Run` 核验写入与清除。
2. 「设置 → 数据」测试知识库 JSON 导出（确认不含 Key）、导入冲突预览与合并/替换、数据库在线备份与恢复（以及恢复后变更 URL 服务的凭据清理提示）、历史与缓存清理。
3. 「我的知识库」验证自定义语言/框架创建与删除、复习记录、双向同步组与单向继承 DAG 规则的实时防环校验。

## 4. 接手修复后的基本约定

- 仅修改与实机问题直接相关的代码，保持 `CabyCore` 与 `CabyApp` 分层清晰，维持 `EnableAotAnalyzer=true` 与 `EnableTrimAnalyzer=true` 零警告。
- 修复业务逻辑时在 `tests/CabyCore.Tests` 补充对应回归测试；纯 Win32/UI 修复在真机复验后直接提交并更新本文件末尾的实测记录。
- 排查问题如需临时日志，用完立即清理，不要把日志或 API Key 提交进仓库。
