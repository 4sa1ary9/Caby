# AGENTS.md — Caby for Windows 开发约定

## 1. 项目目标与技术边界

Caby for Windows 是面向本地单用户的 Windows 10/11 原生划词代码语法教学工具（Bob 风格轻巧悬浮窗体验，与 macOS 版 Caby 保持完整功能对齐）。优先保证真实功能完整可用、响应迅速、低内存占用、启动快与原生 Windows 11/10 Fluent 观感。

- 技术栈：C# 13 / .NET 10 LTS + Avalonia UI 11（FluentTheme + Windows 11 Mica/Acrylic + 托盘常驻）+ Windows Release NativeAOT（`PublishAot=true`）+ Win32/COM/WinRT 原生系统集成（UI Automation、剪贴板保护、全局热键、原生 `Windows.Media.Ocr`、DPAPI）。
- 零 Electron、零 WebView2、零本地后台 HTTP 服务器、零额外 OCR 模型打包。
- **功能优先，简单实现，直接开发。不要把本地桌面工具开发成企业级平台。**
- 严禁自动写回来源编辑器、模拟粘贴或修改用户来源文件；顶部代码框仅用于查看、定位与手动复制。
- 工作范围严格限制在当前仓库根目录内；不要改动其他目录文件，不要向用户主目录写入多余全局缓存。

### 当前进度与 Windows 接手方式

- `CabyCore`（模型、知识体系、DAG 继承/防环、Prompt v5、多协议 SSE 流式解析与客户端、本地注释合成、SQLite/缓存/导入导出、DPAPI 凭据）与 `CabyApp`（Windows 原生平台层、托盘、教学浮窗、引导、五页设置、我的知识库、历史记录）均已完成初版开发，核心单测 164 项全部通过，Release AOT/Trim 静态分析 0 警告。
- 当前阶段重点是 **Windows 10/11 实机验证、真实行为调优与 NativeAOT 正式构建**，具体接手检查顺序、命令与已知风险点见 `Docs/WINDOWS_VERIFICATION.md`。

### 本地工具链与干净环境约定

- **Windows（主力开发与发布）**：需要 .NET 10 SDK（NativeAOT 发布另需 Visual Studio Build Tools 的「使用 C++ 的桌面开发」工作负载）。直接运行 `dotnet test`、`dotnet build`、`dotnet run --project src/CabyApp`、`.\Scripts\publish-win.ps1`（加 `-Aot` 为 NativeAOT）及 `.\Scripts\measure-memory.ps1`。
- 仓库根目录已配置 `nuget.config` 将 NuGet 包缓存在仓库内 `.cache/nuget`（已加入 `.gitignore`），可配合 `DOTNET_CLI_TELEMETRY_OPTOUT=1` 与 `AVALONIA_TELEMETRY_OPTOUT=1` 避免写入额外本机遥测。
- **macOS（仅交叉开发/预览时）**：若使用隔离安装的 `.NET 10 SDK`，调用 `./Scripts/dotnet-local.sh`；Windows 下无需此脚本。

## 2. 文档权威与阅读范围

- 用户最新明确指令优先；`Docs/PLAN.md` 决定产品范围与验收口径。
- `Docs/WINDOWS_VERIFICATION.md`：Windows 实机接手顺序、构建/测量命令、逐项验证矩阵与已知风险处置。
- `Docs/CURRICULUM_DESIGN.md`：十套语言清单、框架清单、熟悉度状态、双向同步、单向继承 DAG、复习与导入导出。
- `Docs/PROTOCOL_SPEC.md`：Prompt v5、Provider 适配、SSE 解析、源码双向定位、缓存语义与注释合成。
- `Docs/UI_UX_SPEC.md`：Windows 11/10 原生悬浮窗、教学三模式、通览/逐卡、侧边栏、追问、引导、设置与知识库交互。
- `Docs/WINDOWS_ARCHITECTURE.md`：Win32/UIA/WinRT OCR/DPAPI 桥接、NativeAOT 约束与依赖选型。
- 按当前任务只阅读相关文档，不必每次重读全部文档。若发现实质冲突，明确指出并暂停确认。

## 3. 实现原则：禁止过度工程化

- 选择满足当前需求的最直接实现。能用普通 C# `record`、`class`、`enum`、纯函数、标准集合、轻量事件与原生 API 完成，就不要额外引入多层抽象、泛型框架、工厂、事件总线、插件架构、DI 容器（禁止引入 `Microsoft.Extensions.DependencyInjection` 搭架子）、MediatR 或自制状态机框架。
- 保持 `CabyCore`（纯 .NET 10 类库，零 UI/Win32 依赖）与 `CabyApp`（Avalonia UI + `Platform/Windows` 原生适配）两层清晰边界；不为每个类创建 `IFoo/FooManager/FooService/FooRepository` 四件套，仅在真正需要跨平台/测试隔离的边界（如 `IPlatformServices`、`ISecretStore`、`HttpMessageHandler`）定义极简接口。
- 始终保持 **NativeAOT 友好**：
  - 所有 JSON 序列化必须使用 `System.Text.Json` 源生成（`[JsonSerializable]` `JsonSerializerContext`），不依赖运行时反射序列化。
  - 所有 Avalonia XAML 绑定必须启用编译绑定（`AvaloniaUseCompiledBindingsByDefault=true` / `x:DataType`）。
  - Win32 P/Invoke 优先使用 `[LibraryImport]`；COM/WinRT 调用使用原生显式 vtable 指针或 `[GeneratedComInterface]`（`BuiltInComInteropSupport=false`），绝不依赖内置 COM 运行时封送或动态反射。
- 对正常、失败、取消、超时等真实路径做清楚而有限的处理；不层层重复校验，不为假设场景堆积 fallback/retry/guard/无意义异常类，不用静默吞错伪装成功。
- 不要新建与任务无关的 TODO、checklist、风险报告、审计文档或临时脚本；不为小改动重构无关代码。

## 4. 本地数据、缓存与凭据：保持简单

- 数据目录：`%LOCALAPPDATA%\Caby\`（非 Windows 预览时回退标准应用数据目录），采用 CC Switch 风格双层结构：
  - `caby.db`：`Microsoft.Data.Sqlite`（WAL 模式、外键、`PRAGMA user_version`、在线备份 `SqliteConnection.BackupDatabase` 轮转保留最近 5 份）。
  - `device-settings.json`：本机窗口尺寸/位置、快捷键、默认模式、布局、侧边栏、主题、上下文开关等，临时文件 + 原子替换写入。
  - `SecretStore`：Windows 使用系统 DPAPI（`CryptProtectData` / `CryptUnprotectData`，`CurrentUser` 范围）加密存储 `secrets.dpapi`，不自制加密算法；非 Windows 本地开发预览回退到 `0600` 独立 `secrets.json`。API Key 绝不写入日志、Git、普通知识导出或数据库备份。
- **严禁为了缓存或校验自行引入 SHA-256、MD5、HMAC、盐值、checksum 或文件内容指纹**。教学缓存键直接采用协议规定的确定性有序 JSON 序列化字节（比较完整原始文本、实际发送上下文、语言、画像、有效知识状态、模型/URL/Profile、思考强度、Prompt/协议版本与分区；不 trim 原文）。
- 选区、源码定位及注释合成直接基于文本快照、UTF-16 索引范围与词法扫描规则；保持原始代码逐字节不变，无法安全插入时按协议降级。
- HTTP 请求采用系统默认 TLS/HTTPS 证书验证，允许本地或局域网 `http://` 模型服务，只向当前活动 Profile 发请求，完整上下文默认关闭。

## 5. 验证政策：最少必要验证，杜绝仪式化测试

- 日常开发以完成真实功能与修复实机缺陷为主。纯文档或文案修改不执行编译或测试。
- 严禁主动编写或运行冒烟测试（smoke test）、独立 smoke runner、临时验证脚本、全仓库自检脚本、覆盖率工程、fuzz/property/mutation testing、安全审计脚本或过度复杂的 Mock 框架。
- 核心业务保留精炼、高价值的 xUnit 单元测试（`tests/CabyCore.Tests`）：`MasteryResolver`、`SnippetDetector`、`PromptBuilder`、`StructuredStreamParser`、`AnnotationComposer`、`LlmClient`、`ExplanationSession`、`TeachingCache`、`Persistence` & `KnowledgeTransfer`、`ContextExtractor`、`HotKeySpec`。不为简单 DTO、getter/setter 或纯 UI 样式写测试。
- 改动代码后只跑与改动范围对应的必要检查（如 `dotnet build`、相关 `dotnet test` 或 `.\Scripts\publish-win.ps1 -Aot`）。无新失败或实质改动时不重复跑相同命令。不得跳过编译错误、篡改测试或虚报通过。

## 6. 工作方式与交付

- 理解目标、阅读相关代码/文档、选最直接的方案修改并做必要验证。
- 完成更新并通过必要验证后，按需创建本地 Git 提交（提交前检查暂存区，只纳入本次改动，保留用户已有修改）；若用户要求先审阅不提交则保持在工作区。未经用户明确要求，不要执行 `git push` 或破坏性操作。
- 回复简洁直白：说明完成了什么、关键变更文件、实际做过的检查与结果、以及仍存在的限制；不写冗长自评、不逐行复述代码、不虚构未执行的测试。
