# AGENTS.md — Caby for Windows 开发约定

## 1. 项目目标与技术边界

Caby for Windows 是面向本地单用户的 Windows 10/11 原生划词代码语法教学工具（Bob 风格轻巧悬浮窗体验，与 macOS 版 Caby 保持完整功能对齐）。优先保证真实功能完整可用、响应迅速、低内存占用、启动快与原生 Windows 11/10 Fluent 观感。

- 技术栈：C# 13 / .NET 10 LTS + Avalonia UI 11（FluentTheme + Windows 11 Mica/Acrylic + 托盘常驻）+ Windows Release NativeAOT（`PublishAot=true`）+ Win32/COM/WinRT 原生系统集成（UI Automation、剪贴板保护、全局热键、原生 `Windows.Media.Ocr`、DPAPI）。
- 零 Electron、零 WebView2、零本地后台 HTTP 服务器、零额外 OCR 模型打包。
- **功能优先，简单实现，直接开发。不要把本地桌面工具开发成企业级平台。**
- 严禁自动写回来源编辑器、模拟粘贴或修改用户来源文件；顶部代码框仅用于查看、定位与手动复制。
- 工作范围严格限制在当前仓库 `/Users/michael.li/Projects/Caby-for-win` 内；不要改动其他目录文件，不要向用户主目录写入多余全局缓存。

### 本地工具链与干净环境约定（macOS 交叉开发时）

- 本仓库已将 `.NET 10 SDK` 隔离安装在仓库内 `.cache/dotnet-sdk/`（已加入 `.gitignore`）。在 macOS 上执行构建与测试时，直接调用 `./Scripts/dotnet-local.sh`（如 `./Scripts/dotnet-local.sh build --no-restore`、`./Scripts/dotnet-local.sh test --no-restore`），脚本会自动定位仓库内 `.NET 10` 并将 `DOTNET_CLI_HOME`、`NUGET_PACKAGES` 隔离到 `.cache/`，不向用户主目录写入任何文件。
- 仓库根目录已配置 `nuget.config` 将 NuGet 包缓存在 `.cache/nuget`（已加入 `.gitignore`）。

## 2. 文档权威与阅读范围

- 用户及当前轮次明确指令优先；`Docs/PLAN.md` 决定产品范围、阶段与验收。
- `Docs/CURRICULUM_DESIGN.md`：十套语言清单、框架清单、熟悉度状态、双向同步、单向继承 DAG、复习与导入导出。
- `Docs/PROTOCOL_SPEC.md`：Prompt v5、Provider 适配、SSE 解析、源码双向定位、缓存语义与注释合成。
- `Docs/UI_UX_SPEC.md`：Windows 11/10 原生悬浮窗、教学三模式、通览/逐卡、侧边栏、追问、引导、设置与知识库交互。
- `Docs/WINDOWS_ARCHITECTURE.md`：Win32/UIA/WinRT OCR/DPAPI 桥接、NativeAOT 约束与依赖选型。
- 按当前任务只阅读相关文档，不必每轮重读全部文档。若发现实质冲突，明确指出并暂停确认。

## 3. 实现原则：禁止过度工程化

- 选择满足当前需求的最直接实现。能用普通 C# `record`、`class`、`enum`、纯函数、标准集合、轻量 `ObservableObject`/事件与原生 API 完成，就不要额外引入多层抽象、泛型框架、工厂、事件总线、插件架构、DI 容器（禁止引入 `Microsoft.Extensions.DependencyInjection` 搭架子）、MediatR 或自制状态机框架。
- 保持 `CabyCore`（纯 .NET 10 类库，零 UI/Win32 依赖）与 `CabyApp`（Avalonia UI + `Platform/Windows` 原生适配）两层清晰边界；不为每个类创建 `IFoo/FooManager/FooService/FooRepository` 四件套，仅在真正需要跨平台/测试隔离的边界（如 `IPlatformServices`、`ISecretStore`、`HttpMessageHandler`）定义极简接口。
- 始终保持 **NativeAOT 友好**：
  - 所有 JSON 序列化必须使用 `System.Text.Json` 源生成（`[JsonSerializable]` `JsonSerializerContext`），不依赖运行时反射序列化。
  - 所有 Avalonia XAML 绑定必须启用编译绑定（`AvaloniaUseCompiledBindingsByDefault=true` / `x:DataType`）。
  - Win32 P/Invoke 优先使用 `[LibraryImport]`（必要 COM/delegate 场景使用 `DllImport` 或显式 COM vtable）。
- 对正常、失败、取消、超时等真实路径做清楚而有限的处理；不层层重复校验，不为假设场景堆积 fallback/retry/guard/无意义异常类，不用静默吞错伪装成功。
- 不要新建与任务无关的 TODO、checklist、风险报告、审计文档或临时脚本；不为小改动重构无关代码。

## 4. 本地数据、缓存与凭据：保持简单

- 数据目录：`%LOCALAPPDATA%\Caby\`（macOS 预览调试时自动回退到标准应用数据目录），采用 CC Switch 风格双层结构：
  - `caby.db`：`Microsoft.Data.Sqlite`（WAL 模式、外键、`PRAGMA user_version`、在线备份 `SqliteConnection.BackupDatabase` 轮转保留最近 5 份）。
  - `device-settings.json`：本机窗口尺寸/位置、快捷键、默认模式、布局、侧边栏、主题、上下文开关等，临时文件 + 原子替换写入。
  - `SecretStore`：Windows 使用系统 DPAPI（`CryptProtectData` / `CryptUnprotectData`，`CurrentUser` 范围）加密存储独立凭据文件，不自制加密算法；非 Windows 本地开发预览回退到 `0600` 独立凭据文件。API Key 绝不写入日志、Git、普通知识导出或数据库备份。
- **严禁为了缓存或校验自行引入 SHA-256、MD5、HMAC、盐值、checksum 或文件内容指纹**。教学缓存键直接采用协议规定的确定性有序 JSON 序列化字节（比较完整原始文本、实际发送上下文、语言、画像、有效知识状态、模型/URL/Profile、思考强度、Prompt/协议版本与分区；不 trim 原文）。
- 选区、源码定位及注释合成直接基于文本快照、UTF-16 索引范围与词法扫描规则；保持原始代码逐字节不变，无法安全插入时按协议降级。
- HTTP 请求采用系统默认 TLS/HTTPS 证书验证，允许本地 `http://localhost` / `http://127.0.0.1` 模型服务，只向当前活动 Profile 发请求，完整上下文默认关闭。

## 5. 验证政策：最少必要验证，杜绝仪式化测试

- 日常轮次以交付可编译、可运行的真实功能为主。
- 严禁主动编写或运行冒烟测试（smoke test）、独立 smoke runner、临时验证脚本、全仓库自检脚本、覆盖率工程、fuzz/property/mutation testing、安全审计脚本或过度复杂的 Mock 框架。
- 核心业务按规划保留精炼、高价值的 xUnit 单元测试（`tests/CabyCore.Tests`）：`MasteryResolver`（推导/覆盖/防环/策略/框架隔离）、`SnippetDetector`、`PromptBuilder`（含教学配额与边界）、`StructuredStreamParser`（跨 chunk/伪标签/JSON 校验/降级）、`AnnotationComposer`（保留原文逐字节一致）、`LlmClient`（OpenAI/Anthropic SSE mock、思考参数兼容重试、取消/错误分类）、`TeachingCache`、`Persistence` & `KnowledgeTransfer`（迁移、在线备份、导入冲突与无 Key）。不为简单 DTO、getter/setter 或纯 UI 样式写测试。
- 每轮只做必要检查：`dotnet build` 与对应范围的 `dotnet test`。无新失败或实质改动时不重复跑相同命令。不得跳过编译错误、篡改测试或虚报通过。
- 在 macOS 上无法实测 Windows 运行时行为（UIA 取词、全局热键、WinRT OCR、Mica/Acrylic 渲染、NativeAOT 内存测量）时，不伪造实机结果；保持 Windows 平台代码可编译通过，并简短记录待 Windows 实机验证项。

## 6. 工作方式与交付

- 本项目按轮次由审阅方（supervisor）验收推进：每轮只聚焦当前明确指派的范围，完成后汇报变更文件、执行的构建/测试命令及结果、以及已知待验证项。
- **除非当前轮次明确要求，不要自行执行 `git commit` 或 `git push`**，保持变更在工作区便于审阅方核查并统一提交。
- 回复简洁直白，不写冗长自评、不逐行复述代码、不虚构未执行的测试。
