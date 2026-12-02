# Caby for Windows — Master Implementation Plan

> Windows 10/11 原生版本主计划，与 macOS 版 Caby v2.0 保持完整功能对齐。细节见 [知识设计](CURRICULUM_DESIGN.md)、[协议规范](PROTOCOL_SPEC.md)、[交互规范](UI_UX_SPEC.md)、[Windows 架构](WINDOWS_ARCHITECTURE.md)。

## 1. 产品目标与范围

Caby for Windows 是 Bob 风格的 Windows 系统级划词代码/泛代码语法教师。选中任意应用中的代码或命令，触发快捷键，直接流式获得整体解释及尚未掌握的语法教学。熟悉度标记决定下次讲解深度；讲解聚焦语法与 API 写法。不做 IDE、代码执行器、通用聊天机器人、账号系统或云端学习服务。

- **技术栈**：C# 13 / .NET 10 LTS + Avalonia UI 11（FluentTheme、Windows 11 Mica/Acrylic、Segoe UI Variable / Microsoft YaHei UI / Cascadia Code、系统深浅色）+ Windows Release NativeAOT（`PublishAot=true`）；零 Electron、零 WebView2、零本地 HTTP 后台服务。
- **性能与体积目标**：冷启动 < 200ms（NativeAOT），托盘常驻工作集目标 20–45 MB，浮窗流式峰值目标 45–85 MB，关闭浮窗后及时释放瞬态渲染资源。
- **全局热键与托盘**：系统托盘常驻（不占任务栏），默认 `Alt+C` 划词教学、`Alt+Shift+C` 手动输入、`Alt+Shift+S` 截图 OCR，均可重录、清除、恢复默认并提示冲突；支持可选划词小图标。
- **首启引导**：可跳过的三步 Onboarding（身份/领域、主力语言与框架、快速勾选清单），随时可在「我的知识库」修改；画像每次请求默认注入，仅作教学视角而非自动判定掌握。
- **知识体系**：十套预置语言清单（Python、C/C++、Java、Go、Rust、TypeScript、JavaScript、Shell/Linux、Git、通用编程）+ 三套 AI 框架（PyTorch、Transformers/PEFT、LangChain/LangGraph）+ 自定义语言/框架；双向通用同步、单向继承 DAG、概念白名单、单条覆盖、防环、传递与来源追溯。
- **教学页与注释代码**：三种模式（逻辑概览 / 逻辑 + 语法 / 仅语法）共用一个教学页，切换复用已完成分区。顶部代码框按模式显示原文或本地合成注释，支持自动换行、语法高亮、双向定位、折叠和手动复制。语法教学支持本地切换通览/逐卡；知识点区支持页末与右侧可调宽侧边栏。严禁自动写回编辑器。
- **完整上下文**：默认关闭，手动开启后仅读取当前来源文档/控件前后各 60 行及 import/声明（上限 4500 字符），支持状态提示与预览；关闭不发送窗口标题、路径或额外内容。
- **Bob 式服务设置**：预设 OpenAI / Claude / DeepSeek / OpenRouter / Ollama / LM Studio / 自定义，支持多 Profile、活动切换、思考强度（不思考/低/中，默认低）、测试连接、高级超时配置及本地免 Key 服务。
- **持久化**：`%LOCALAPPDATA%\Caby\` 下 `caby.db`（SQLite + 轮转备份）+ `device-settings.json`（原子写入）+ Windows DPAPI 独立凭据存储（非 Windows 预览为 `0600` 文件）。

## 2. 确认功能清单（F01–F09 全部纳入）

| ID | 需求 | 验收行为 |
|---|---|---|
| F01 | 手动展开已掌握语法 | 临时查看指定已掌握知识，状态不变；缺内容才调用 API |
| F02 | 代码与语法双向定位 | 点击解释高亮原文，点击表达式定位对应卡片；多匹配展示候选，不随意定位 |
| F03 | 划词追问 | 对当前片段或指定知识点轻量追问，继承本次上下文、语言、画像，不启动通用聊天 |
| F04 | 教学语言配置 | 默认简体中文，可切换英语等并保留术语；缓存按语言区分 |
| F05 | 知识库导入导出 | 迁移画像、清单、掌握/覆盖、规则、框架与复习记录，不含 Key |
| F06 | 教学结果缓存 | 同一输入及教学条件复用已完成结果，状态/模型/Prompt 变化时正确失效 |
| F07 | 框架专属知识库 | 预置 PyTorch、Transformers/PEFT、LangChain/LangGraph，支持自定义与 AI 新发现收录 |
| F08 | 截图代码教学 | 原生区域截图 + Windows 内置 WinRT `Windows.Media.Ocr`，编辑确认文本后进入统一教学管线 |
| F09 | 知识点复习 | 查看已掌握项、临时复习或主动恢复未掌握；不自动遗忘 |

暂不纳入：语言手动纠正、应用黑名单、API 用量统计、自动写回编辑器。

## 3. 仓库结构

| 路径 | 职责 |
|---|---|
| `Caby.sln` | .NET 10 解决方案 |
| `src/CabyCore/` | 纯 .NET 10 内核：`Models/`、`Domain/`、`Persistence/`、`Network/`、`Resources/DefaultChecklists/curriculum.json`、`Resources/ProviderPresets/providers.json` |
| `src/CabyApp/` | Avalonia UI 11 桌面应用：`App/`（状态与控制器）、`Platform/`（`IPlatformServices` + `Platform/Windows/` Win32/UIA/OCR/DPAPI 实现 + 非 Windows 预览桩）、`Views/`（教学浮窗、代码框、引导、设置、知识库、截图选区遮罩）、`Styling/`（Fluent 主题、卡片、语法高亮色板） |
| `tests/CabyCore.Tests/` | 精炼核心业务单元测试（xUnit） |
| `Scripts/` | `publish-win.ps1`（NativeAOT / 单文件打包）、`measure-memory.ps1`（Windows 内存测量脚本） |
| `Docs/` | 产品与架构规范 |

## 4. 分轮开发里程碑

| 轮次 | 范围 | 验收标准 |
|---|---|---|
| 1 | 解决方案骨架、`CabyCore` 全部模型/领域算法/持久化/缓存/导入导出 + 核心单测 | `dotnet test` 通过，零密码学哈希，NativeAOT JSON 源生成就绪 |
| 2 | `LlmClient`（OpenAI/Anthropic SSE、兼容重试、模型发现、连接测试）、`StructuredStreamParser`、`ExplanationSession` 与请求协调 + Mock HTTP 单测 | `dotnet test` 通过，覆盖流式跨 chunk、截断、取消、缓存复用与失效 |
| 3 | `CabyApp` Windows 原生平台层（全局热键、UIA + 剪贴板快照取词、上下文读取、划词小图标、区域截图 + WinRT OCR、DPAPI 凭据、非激活窗口/Mica/多屏定位/开机自启）与跨平台编译桩 | `dotnet build`（本机与 `-r win-x64`）零错误零警告阻塞 |
| 4 | Avalonia 教学核心界面（托盘、非激活教学浮窗、顶部高亮注释代码框与双向定位、三模式、通览/逐卡、页末/可调宽侧边栏、熟悉度阶梯、追问、手动输入与 OCR 预览编辑） | `dotnet build` + `dotnet test` + 本机 UI 预览检查 |
| 5 | 三步 Onboarding、Fluent 双栏五页设置窗、我的知识库（清单/复习/DAG 规则/导入导出）、Windows 打包脚本与实机测量脚本 | 全量构建、测试、`dotnet publish -r win-x64` 检查与最终审计 |
