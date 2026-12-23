# Caby — Master Implementation Plan v2.0

> 2026-11-30 初稿，2026-12-01 同步教学与设置调整。注释代码合并到教学页顶部，由用户手动复制。未选中的三个候选功能不加入。本文档是范围与里程碑的唯一主入口，细节见 [知识设计](CURRICULUM_DESIGN.md)、[开源参考](OPEN_SOURCE_REFERENCES.md)、[交互规范](UI_UX_SPEC.md)、[协议规范](PROTOCOL_SPEC.md)。

## 1. 产品目标与范围

Caby 是 Bob 风格的 macOS 系统级划词代码/泛代码语法教师。选中代码或命令，触发快捷键，直接流式获得整体解释及尚未掌握的语法教学。熟悉度标记决定下次的讲解深度。讲解聚焦语法与 API 写法，面向已熟悉 LoRA/SFT 等概念但需要理解具体代码的用户。不做 IDE、代码执行器、通用聊天机器人、账号系统或云端学习服务。

- 原生 Swift 6、AppKit + SwiftUI，macOS 14+；零 Electron、零 WebView。Bob/Easydict/Maccy 风格的轻量 NSPanel、原生材质、SF Pro/SF Mono、系统深浅色。
- 全局快捷键默认 ⌥C 划词、⌥⇧C 手动输入；菜单栏常驻（LSUIElement），可选划词小图标，快捷键可编辑、清除和恢复默认，录制时提示冲突。权限不足时提供指引及手动输入。
- 首启可跳过的四步 Onboarding：系统权限（辅助功能、屏幕录制）、开发者身份/领域（单选主身份+标签/自定义）、常用语言多选、知识勾选；所有配置以后可修改。画像每次请求默认注入，用作教学视角而非自动判定已掌握。
- 保留 Python、C/C++、Java、Go、Rust、TypeScript、JavaScript、Shell/Linux、Git、通用编程十套清单和任意自定义语言；提供双向通用同步、单向继承 DAG、概念白名单、单条覆盖、防环、传递与可追溯来源。框架清单独立管理。
- 三种教学模式：仅逻辑概览、逻辑+语法教学（建议默认）、仅语法教学。切换复用当前会话已完成的内容，缺什么才请求什么；不因切换重置知识状态。
- 一个教学页。顶部代码框按模式显示原文或合成注释，支持自动换行、双向定位、折叠和复制。下方按模式显示整体解释、语法教学和熟悉度标记区。语法教学可在本地切换通览与逐卡。用户自行粘贴。
- 「读取完整上下文」默认关闭、手动开启；只读取当前来源文档的有限上下文，不遍历项目。支持状态提示、上下文预览。关闭不发送标题/路径/额外内容。
- Bob 式服务设置：预设多厂商、多个独立 Profile、可选择活动 Profile。用户选厂商后只需填 Key；Base URL 和 Model ID 预填且可编辑。隐藏无必要参数，保留高级配置和连接测试。支持 OpenAI-compatible、Anthropic SSE、本地服务。
- SQLite + JSON + 独立 SecretStore；本地知识状态、历史、缓存；无需登录。不做企业级安全系统。必要底线：不打印密钥、不进 Git/备份/导出、正式构建 Keychain，本地调试可使用 0600 文件。

## 2. 确认新增需求（全部纳入本规划）

| ID | 需求 | 验收行为 | 计划阶段 |
|---|---|---|---|
| F01 | 手动展开已掌握语法 | 临时查看指定已掌握知识，状态不变；缺内容才调用 API | 4 |
| F02 | 代码与语法双向定位 | 点击解释高亮原文，点击表达式定位对应卡片；多匹配不随意定位 | 4 |
| F03 | 划词追问 | 对当前片段或具体知识点轻量追问，继承本次上下文、语言、画像，不启动通用聊天 | 4 |
| F04 | 教学语言配置 | 默认简体中文，可切换英语等并保留术语；缓存按语言区分 | 1/4 |
| F05 | 知识库导入导出 | 可迁移画像、清单、掌握/覆盖、规则、框架与复习记录，不含 Key | 1/4 |
| F06 | 教学结果缓存 | 同一输入及教学条件复用已完成结果，状态/模型/Prompt 变化时正确失效 | 2 |
| F07 | 框架专属知识库 | 预置 PyTorch、Transformers、LangChain 等，可自定义及 AI 辅助收录。已实现按名称和别名识别自定义或已启用框架的导入与调用，将命中的知识点加入本次教学目录 | 1/4 |
| F08 | 截图代码教学 | 原生区域截图+Vision OCR，确认识别文本后进入同一教学管线 | 3/4 |
| F09 | 知识点复习 | 查看已掌握项、临时复习或主动恢复未掌握；不自动遗忘 | 1/4 |
| F10 | 快捷翻译与截图识字 | 支持划词、截图、输入翻译及从教学浮窗翻译原文。点击模型名可切换翻译服务或添加对照，翻译服务可与教学服务不同。每个翻译服务可选翻译预设（翻译、润色或自定义 Prompt 与参数）。独立浮窗可编辑原文、切换目标语言、流式显示和复制译文，可隐藏语言栏，划词和截图翻译分别记住原文框显隐。出现位置、注释符号处理与自动复制可在设置中调整。Markdown 原文的译文保持 Markdown 并渲染显示。截图识字在本地复制文字，按 ↩ 才翻译 | 4 |

暂不纳入：语言手动纠正、应用黑名单、API 用量统计。内部语言识别置信度、基础请求诊断和 API 错误处理不属于上述额外产品功能。框架库只讲表达方式、调用与参数，不自动展开算法原理。历史记录可关闭和删除；不要求学习统计面板，但保留原文历史及必要的本地学习进度统计。

## 3. 工程目录与选型

保持原有工作区组织，项目根目录由开发者自行选定（原规划 `/Users/michael.li/Projects/Caby` 可继续使用）。

| 路径 | 职责 |
|---|---|
| README.md | 功能、安装与运行指南 |
| Docs/ | 本五份规划 |
| Scripts/bundle.sh、generate_icon.swift、profile_memory.sh | Release app 打包签名、原生图标、RSS/PhysFootprint 基准 |
| Resources/Info.plist.template | LSUIElement、权限用途与 app 元数据 |
| Resources/DefaultChecklists/ | 十套语言、框架、规则种子及稳定 ID |
| Resources/ProviderPresets/ | 厂商、协议、URL、默认模型及内部能力参数 |
| App/Package.swift | Swift 6 / macOS 14+，CLI 与 Xcode 可打开 |
| App/Sources/CabyCore/Models、Domain、Persistence、Network | 纯 Swift 内核：MasteryResolver、SnippetDetector、PromptBuilder、StructuredStreamParser、AnnotationComposer/Validator、Cache、ImportExport、LLMClient |
| App/Sources/CabyApp/App、System、Windows、Views | 生命周期、PermissionManager、HotKeyManager、SelectionCapture、ContextCapture、SelectionBubble、ScreenshotCapture/OCR、NSPanel、Onboarding、Settings、原生 Markdown |
| App/Tests/CabyCoreTests、CabyAppTests | 单元、Mock 网络、可自动化的系统集成测试 |

保持 SwiftPM 和 Xcode 双入口、命令行 bundle.sh；同一编译器不保证构建配置相同。CLI 需安装可用的 Swift/Apple SDK 工具链；Xcode 用于签名、Instruments 和 UI 调试。正式分发再配置 Developer ID、公证、DMG；Sparkle 后续按需接入。

## 4. 系统架构

当前代码的依赖、状态所有权与重构记录见 [架构与治理记录](ARCHITECTURE.md)。

```mermaid
flowchart TD
  Trigger[全局热键 / 划词图标 / 手动输入 / 截图 OCR] --> Capture[SelectionCapture / ContextCapture]
  Capture --> Session[ExplanationSession + SourceSnapshot]
  Session --> Detect[SnippetDetector]
  Detect --> Mastery[MasteryResolver]
  Mastery --> Prompt[PromptBuilder]
  Prompt --> Cache[结果缓存]
  Cache -->|命中| Result[结构化教学结果]
  Cache -->|缺失| Client[LLMClient / Provider adapters]
  Client --> Parser[StructuredStreamParser]
  Parser --> Result
  Result --> Teach[教学视图]
  Result --> Annotate[AnnotationComposer]
  Annotate --> Code[顶部代码框 / 复制]
  Teach -->|标记熟悉度与复习| Mastery
  Teach -->|局部追问 / 展开已掌握| Prompt
  Mastery <--> DB[(SQLite + JSON + SecretStore)]
  Cache <--> DB
```

跨应用捕获、窗口管理与截图属于 App 层；知识、缓存、协议、注释合成属于 Core 层。UI 不直接解析厂商 SSE，不直接操作数据库。每个请求有独立 ID、取消句柄及源文本快照；旧请求不得覆盖新浮窗。共享状态采用简单 Actor/主线程隔离，不为本地单用户应用构建分布式架构。

## 5. 关键子系统

### 5.1 持久化（延续 CC Switch 风格）

`~/Library/Application Support/Caby/`：
- `caby.db`：系统 libsqlite3 封装（若原型证明 GRDB 能显著降低实现成本且满足内存目标，可选 GRDB），Schema 版本、事务、外键。表包括 learner_profile、api_profiles、tracks/topics/aliases、mastery_records、inheritance_rules/allowlists、review_records、explanation_history、explanation_cache。内置清单与用户项分离，不以显示名称为主键。
- `device-settings.json`：窗口位置/尺寸、默认教学模式、活动 Profile ID、翻译 Profile ID 列表、翻译预设与翻译浮窗显示、位置和原文处理选项、快捷键、划词图标开关、应用与菜单栏图标、上下文开关（初始 false）、通用同步开关（具体规则见知识设计）、主题等本机偏好；原子保存。规则与掌握数据以 DB 为准，跨设备导入时恢复规则设置。
- `SecretStore`：签名构建用 Keychain；ad-hoc 开发构建可用权限 0600 的独立 secrets.json（非加密，仅限开发；目录 0700）。复用成熟方案，无自制加密。API Key 不进入普通导出、日志、Git 或数据库备份；自定义 URL 变更时提醒目标服务变化。
- SQLite 启动/迁移前使用 Online Backup API 做轮转备份（最近 5 份）；不直接复制活跃 WAL 数据库。提供恢复、历史/缓存清理入口。缓存建议初始上限 100MB 或 500 条，LRU 淘汰，默认保留 30 天；均为可调整工程默认值。历史与缓存为独立控制项。

### 5.2 取词、上下文与截图

先验证并优先复用 SelectedTextKit，必要时采用 AXSelectedText → 浏览器/菜单复制（按支持与权限）→ 模拟 ⌘C 的成熟取词路径。记录来源 PID、Bundle ID、窗口与可用文档/选区范围，Electron 按需尝试 AXManualAccessibility。剪贴板快照包含所有可读取类型，changeCount 防止覆盖用户后续复制，动态等待有上限（原 150ms 作为快速路径目标）；失败绝不上传陈旧剪贴板。手动输入始终可用。悬浮窗 nonactivatingPanel、置顶/失焦自动隐藏、多屏和 Space 适配。

完整上下文默认关闭；开启后保留原规划的 import/声明及选区前后各 60 行、总预算 ≤4500 字符。优先可信编辑器缓冲区；AXDocument 磁盘文件作为候选，只有能可靠匹配选区且不明显过时时才用；无法定位则降级聚焦控件 AXValue/AXSelectedTextRange 或窗口标题。文件后缀辅助识别，不宣称 100% 准确。显示文件/行范围、缓冲区或仅标题状态，允许预览本次发送的数据。用户关闭立即停止使用额外上下文并使相应结果失效。截图采用系统区域截图能力/ScreenCaptureKit（按可行性）+ Vision OCR；截图原图本地处理，展示可编辑识别文字，保留缩进和多行布局，明确低置信度；确认后仅发送文本，不默认上传图片。

### 5.3 教学协议、模式与缓存

详见 [PROTOCOL_SPEC.md](PROTOCOL_SPEC.md)。保持 OVERVIEW/SYNTAX/TOPICS/END 标签协议和弱模型 Markdown 降级；加入每个 Lesson 的 topicID、原文引用与 span，允许本地过滤，支持 OpenAI 与 Anthropic SSE 统一事件。适配层丢弃模型推理字段。三种模式按缺失分区补充请求，顶部代码框使用已验证的教学结果。缓存使用源文本、实际发送上下文、教学语言、画像、有效知识状态、规则策略、模型/URL/Profile、思考强度、协议/Prompt 版本和请求分区等组成键；不使用 Key；只缓存成功完成且通过校验的分区，支持清除与重新生成。

### 5.4 教学页顶部代码框

三模式分别生成顶部 1–3 行功能摘要注释、顶部摘要+未掌握语法行注释、仅未掌握语法行注释。优先将现有教学摘要与已定位的 Lesson 转为本地注释插入操作，缺失必要资料时才请求模型；不要求 AI 重新输出源码。保持原始代码逐字不变（包含缩进、换行及原有注释）；不能安全插入时降级为语言允许的独立注释区，或仅复制原文并明确提示。支持只读代码视图、语法高亮、复制整个注释代码。未知/不允许注释的格式不伪造可运行代码。用户自行粘贴，不自动激活或修改来源编辑器。

### 5.5 API 服务配置

按 Bob 的“偏好设置 → 服务 → + → 选择厂商 → 填 Key”体验。预置厂商、默认 URL 与经过验证的模型，允许改 URL/Model ID、恢复默认值、多个 Profile、启用/切换、测试连接。每个服务可配置思考强度，默认「低」。输出长度由协议适配层管理，超时及适用的自定义协议选项放入高级区；支持不要求 Key 的本地服务。配置变动不影响正在运行的请求，下一次才采用新快照。实际候选与验证门槛见协议规范。禁止通过测试连接偷偷发送用户代码，使用固定无敏感测试文本。

## 6. 开发里程碑（原五阶段保留，增加 Phase 0）

| 阶段 | 实施任务 | 验收门槛 |
|---|---|---|
| 0 可行性验证 | 本地 Bob 行为记录、可选有授权 REA 分析；SelectedTextKit 取词、NSPanel 焦点/多屏、上下文、OCR、流式原生渲染、签名/Keychain 原型；确定依赖及许可证 | 在真实 Mac 上验证核心路径并记录不支持场景；不复制 Bob 专有资源 |
| 1 骨架与 Core | Package.swift、资源、脚本、十套清单及框架、数据与迁移、MasteryResolver、PromptBuilder、SnippetDetector、Parser、AnnotationComposer/Validator、导入导出与复习模型 | swift test；知识状态矩阵、协议/注释/持久化 fixtures 通过 |
| 2 多协议网络与缓存 | OpenAI compatible（DeepSeek/OpenRouter/Ollama 等）、Anthropic adapter、Provider presets、请求生命周期与 URLProtocol Mock、缓存 | 流式/取消/超时/截断/错误恢复、缺失分区补齐与缓存隔离 |
| 3 系统感知 | 热键、权限、AX/剪贴板、上下文、划词小图标、截图+OCR | IDE/终端/浏览器/PDF 测试矩阵；无陈旧选区、无自动回写 |
| 4 UI 与完整学习闭环 | Bob 风格 NSPanel、三模式与顶部代码框、图钉/失焦、原生 Markdown、双向定位、追问、展开已掌握、截图教学、四步引导、设置及导入导出/复习 | 所有 F01–F10、三模式及复制注释验收；真实深浅色截图 |
| 5 打包与质量 | bundle.sh、签名、Instruments、profile_memory.sh、端到端与视觉走查 | 通过全部验收，记录实测数据与已知限制 |

九项新增需求均列入本轮完整计划，不默认为二期；顶部代码框及注释复制纳入 Phase 4。自动写回不纳入任何已承诺阶段。后续可选 Sparkle 自动更新；不扩展其他未获确认功能。

## 7. 验证计划

### 自动化
- MasteryResolverTests：直接/未掌握/覆盖；两种继承教学方式；双向/单向按概念白名单；多来源、多跳、缺失中间映射、环检测、关闭规则撤销推导；独有语法与框架隔离、复习。
- SnippetDetectorTests：十套语言、框架、lsof/awk/git、后缀与冲突、未知语言兜底。
- PromptBuilderTests：画像、三模式、待教学项、继承简短模式、手动展开、追问、上下文关闭、教学语言。
- StructuredStreamParserTests：分隔标签跨 chunk、ID 校验、未知候选、JSON 不闪现、弱模型降级、提前结束、重复标签及源代码中的伪标签。
- AnnotationComposerTests：Python 缩进、多行字符串、Shell heredoc、Shebang、已有注释、JSON 不支持注释等；删除本次插入区后与原文精确一致。
- LLMClientTests：OpenAI/Anthropic SSE mock、非流错误、取消、超时、错误分类；CacheTests：按条件失效、分区复用、关闭/清理；ImportExportTests：版本、稳定 ID、冲突、无密钥、事务回滚。
- PersistenceTests：迁移、轮转备份、JSON 原子写、调试 0600 凭据、删除 Profile；OCR/SourceSpan tests：Unicode、缩进、重复片段与低置信度。

### 实机与性能
运行 `cd App && swift test`，项目根目录 `./Scripts/bundle.sh`、`codesign --verify --deep --strict build/Caby.app`、`./Scripts/profile_memory.sh`。固定 Release 构建、硬件、macOS、输入样例；分别记录 RSS 和 Physical Footprint，不混用。原目标：常驻 20–40MB、弹窗流式 45–75MB；验收上限分别 45MB、85MB（以 Physical Footprint 为主，RSS 单列）；热键首帧无白屏卡顿，记录 P50/P95、冷/热启动及连续 100 次请求后的内存趋势。网络首 token 单列，不算本地窗口延迟。目标未实测，未达到时优化并记录差距，不伪造结果。

### 人工验收
- 四步引导可跳过，后续可更改；角色不自动等同于掌握语法；十套清单与框架项正常显示。
- 辅助功能授权/撤销、热键录制、菜单栏、手动输入、图钉、失焦、多屏/全屏/深浅色，VS Code/Cursor/Xcode/JetBrains/Zed/Terminal/iTerm2/Chrome/Safari/Preview/PDF 逐项测试能力与降级。
- Bob 式添加厂商：默认填好 URL/Model，用户填 Key 即可测试；自定义可编辑并恢复默认，本地无 Key 也支持。
- 三模式切换无重复请求；顶部代码框在三模式下按需显示注释，复制结果保留原源码；一键复习和已掌握展开行为正确。
- 验证 `lsof -i :8080`、`git rebase -i HEAD~3`、Python AI 代码、框架新发现；继承的两种教学效果、双向及单向边界；重启保持知识。
- 完整上下文初始关闭，开启后显示来源及实际发送预览；截图教学识别后确认文字；网络异常、快速重复触发、取消和恢复均无串扰；缓存和导入导出可验证。

## 8. 变更说明与事实边界

本版保留原三份文档其他需求及原五阶段；F01–F09 全部已确认。早期规划取消自动注释写回。2026-12-01 将独立注释页合并到教学页顶部，并更新快捷键、服务配置和协议。继承优先级、默认概念白名单、缓存大小与具体阶段是授权给规划者的工程决策，不是实测结果。公开资料可核实 Bob 服务配置和 CC Switch 双层架构；没有访问用户 Bob.app、未反编译、未运行 Mac 原型、未真实请求各 API。正式开发前 Phase 0 复核。任何需求变更需显式记录；不允许开发 Agent 自行移除需求。

2026-12-16 新增 F10 划词翻译与截图翻译，截图翻译在本地 OCR 后立即发送识别文字，不记录翻译历史或缓存。

2026-12-16 扩展 F10，新增输入翻译、翻译与讲解互转、截图识字、正文软换行与断词整理、单词和标识符的词典式释义。F07 支持自定义及已启用框架识别。历史列表只加载摘要，选中后读取完整记录。

2026-12-16 翻译服务与教学服务分开选择，可多个服务同时翻译并逐个折叠，翻译浮窗可隐藏原文框和语言栏，参照 Bob 的翻译窗口设置。

2026-12-16 参照 Bob 偏好设置，翻译浮窗出现位置可选跟随鼠标、屏幕中央或上次位置；全是注释的原文默认去掉注释符号；可自动复制首个译文。浮窗中的服务折叠和教学浮窗的知识点展示方式也可在设置中调整。

2026-12-16 Markdown 原文跳过注释与断行整理，译文要求保持 Markdown 结构，翻译卡片复用教学浮窗的 Markdown 渲染，复制仍为 Markdown 源码。

2026-12-17 参照 Bob 的翻译服务模式新增翻译预设：内置「翻译」「润色」，可自定义角色设定与用户指令（Bob 同名变量 `$query.text` 等），每个预设可设温度、最大输出 token 数与深度思考，按服务选择，浮窗卡片可切换。按用户要求向用户开放这几项翻译参数，教学请求的参数仍由默认值管理。

2026-12-17 应用图标改为简笔画圆白菜（带叶脉的波浪外叶，不带表情），设置 → 通用可选四款程序坞图标（白菜、紫甘蓝、夜色、代码）和三款菜单栏图标（白菜、实心、代码）。

2026-12-22 新增阅读字号与教学结果高度记忆，熟悉度标记和清空追问支持撤销。历史按日期分组，可搜索原文、语言和知识点名称，并在教学浮窗中打开已保存的讲解。教学结果页支持 ⌘R 重试、继续生成或重新生成。

2026-12-23 教学和翻译浮窗共用 36 pt 单行顶栏。教学模式在顶栏切换，代码和整体逻辑使用内嵌表头。翻译支持逐服务停止与重试、⌘I 聚焦原文框和 ⌘C 复制首个展开服务的译文，位于选区上方时向上增高。
