# Caby macOS 架构与治理记录

产品范围见 [PLAN](PLAN.md)，掌握规则见 [知识设计](CURRICULUM_DESIGN.md)，传输和缓存条款见 [协议](PROTOCOL_SPEC.md)，窗口行为见 [交互规范](UI_UX_SPEC.md)。本文记录代码里的职责、改动入口和取舍。当前治理进度和待办见 [重构任务池](REFACTORING.md)。

## 依赖和状态所有权

箭头从调用方指向被调用方。两个生产 target 之间只允许 `CabyApp → CabyCore`。框内的目录是同一 target 内的职责划分。

```mermaid
flowchart TD
  subgraph CabyApp
    Delegate[CabyDelegate] --> Shortcuts[CabyShortcut]
    Delegate --> Capture[SelectionCapture / ScreenshotCapture]
    Delegate --> Panels[TeachingPanelController / TranslationPanelController]
    Panels --> Views[SwiftUI 视图 / 原生文本与窗口]
    Views --> Shortcuts
    Views --> Translate[TranslationModel]
    Views --> Model[CabyModel]
    Translate --> Model
    Model --> Context[ContextCapture]
  end
  subgraph CabyCore
    Translation[TranslationText / TranslationPreset]
    Session[TeachingSession] --> Snapshot[ExplanationSession]
    Session --> Display[TeachingNavigation / AnnotationComposer]
    Snapshot --> Knowledge[KnowledgeData / Curriculum / MasteryResolver]
    Snapshot --> Prompt[SnippetDetector / PromptBuilder]
    Snapshot --> Key[TeachingCacheKey]
    Session --> History[TeachingHistoryEntry]
    Request[ExplanationSession.fulfill] --> Snapshot
    Request --> Stream[LLMClient]
    Request --> Parser[StructuredStreamParser]
    Stream --> Wire[ProviderRequest / ProviderStreamDecoder]
    Request --> Store[DataStore / TeachingCache]
    Store --> DB[SQLite / JSON / SecretStore]
    Store --> Key
    Store --> History
    Store --> Resources[BundledResources]
    Store --> Knowledge
    Transfer[KnowledgeTransfer] --> Knowledge
  end
  Model --> Session
  Model --> Request
  Model --> Store
  Views --> Transfer
  Translate --> Translation
  Translate --> Prompt
  Translate --> Stream
```

| 改动入口 | 唯一可写状态和规则 | 验证入口 |
| --- | --- | --- |
| 快捷键、选区、截图 | `CabyDelegate` 取消上次捕获、恢复置顶窗，在分发 Esc 前检查输入法。TeachingPanelController 管拖选和图标延迟任务。菜单项由 KeyboardShortcuts 绑定当前按键。阅读字号快捷键只在两种浮窗和历史窗口内处理。System 使用 KeyboardShortcuts、SelectedTextKit、AX 和 Vision。临时复制由 SelectionCapture 核对快照和变更次数，再调用 SelectedTextKit 还原。上下文默认关，ContextCapture 只读取当前来源。 | EditorContextTests、TextCopyTests、ShortcutTests，权限和焦点需在 Mac 上交互验证 |
| 复制与反馈 | 主动复制和截图识字经过 `NSPasteboard.copyText`。每个按钮或窗口持有自己的 `CopyFeedback`，按目标和实际文本显示成功，保留完整缩进、换行、注释和 Markdown。原生选区留给响应链。 | TextCopyTests、TranslationPanelTests |
| 教学、追问、复习 | CabyModel 在主线程持有请求和会话，处理教学服务切换，统一管理底栏的撤销与重新生成提示及其计时。TeachingSession 管结果、临时展开和导航，ExplanationSession 固定原文、语言、目录、熟悉度和实际上下文。复习不改掌握状态。 | TeachingSessionTests、TeachingNavigationTests、TeachingRequestTests、TeachingModeTests |
| 教学缓存 | TeachingCacheKey 决定键和可复用的分区，DataStore 持有清理、关闭和恢复后的失效计数。CabyModel.TeachingSubmission 在提交时记录缓存是否可用及当时的计数。读取上下文后和写回前分别核对计数。 | TeachingCacheTests、TeachingRequestTests、TeachingModeTests |
| 历史、只读讲解 | DataStore 读取摘要，搜索时补充原文和知识点字段，TeachingHistorySummary 按本地日历分组并匹配。HistoryView 与复习弹窗共用 ReadOnlyTeachingView。复习由 CabyModel 查找可见课文并记录，按时间索引从新到旧取第一条可展示内容。TeachingSession 恢复已存分区，打开时不发请求，删除成功后保留显示并禁止写回。保存失败单独提示，不中断教学补齐。 | TeachingHistoryTests、TeachingModeTests |
| 流式输出、注释 | LLMClient 管连接与兼容重试。ProviderStreamDecoder 管 SSE 分帧、可见正文上限和厂商结束信号。StructuredStreamParser 只解释教学标签和正文，SourceMap 负责定位，AnnotationComposer 保留原文字节。 | LLMClientTests、TeachingProtocolTests、AnnotationComposerTests |
| 知识库、导入 | KnowledgeData 接受编辑，MasteryResolver 推导来源和教学策略。CabyModel 在保存成功后发布数据与派生索引。导入先预览再按稳定 ID 合并。 | MasteryResolverTests、PersistenceTests |
| 翻译 | TranslationModel 持有草稿、已提交原文和各服务独立的流式请求、停止与重试状态。TranslationView 组合原文、语言栏、TranslationToolbar 和 TranslationServiceCard，顶栏与卡片共用 TranslationServiceControls。DeviceSettings 保存服务选择、折叠和预设。翻译不写历史和教学缓存。 | TranslationTests、TranslationPanelTests |
| 设置、凭据 | 设置表单持有草稿。CabyModel 写设置并联动。DataStore 管 SQLite 事务、备份和本机 JSON，SecretStore 单独持有 Key。 | PersistenceTests、ProfileSettingsTests |
| 面板、排版 | 控制器持有 NSPanel。TranslationPanelController 负责显示前测高、上下定位、拖动后的增长方向、编辑焦点和快捷复制。TeachingPanelLayout 提供共用顶栏高度并决定教学窗尺寸，TeachingPanelController 只在手动拖动结果页高度结束时保存独立高度。DeviceSettings 保存阅读字号，TextRenderKey 将字号纳入 Markdown 与代码缓存键。TeachingView 组合工具栏、输入、结果滚动区、语法卡片、侧边栏和追问底栏，各区域管理局部状态，共享追问焦点和定位目标。AppChrome 提供共用顶栏和内嵌表头的可折叠卡片。AppPalette 与原生文本视图负责配色、选中和复制。 | TeachingPanelLayoutTests、TranslationPanelTests |

## 技术选择和约束

- Swift 6、macOS 14+、SwiftPM。Core 使用 Foundation、CoreGraphics、NaturalLanguage、SQLite3 和 Security。AppKit、SwiftUI、Vision、系统权限和第三方快捷键依赖留在 App。
- 传输用 URLSession，测试用 URLProtocol。模型列表、流式请求和兼容重试共用同源跳转策略，协议、主机和有效端口一致才跟随。只在收到 400 或 422 且正文未开始时兼容重试一次。错误展示给对应窗口。传输层不将原文、凭据或服务响应写入日志。历史和缓存按各自的本机设置保存教学内容。
- `caby.db` 保存知识、服务、历史和缓存。缓存按分区和实际请求条件比较，`device-settings.json` 原子写入。正式构建用 Keychain，ad-hoc 调试可用独立文件。数据升级沿用已有版本和 SQLite 事务。备份的日期识别与轮转范围见 [ADR 0002](adr/0002-profile-selection.md#备份文件)。
- `App/Package.resolved` 固定依赖。[macOS CI](../.github/workflows/macos.yml) 构建 App 并测试 SwiftPM 中声明的测试目标，启用显式依赖导入检查。测试后由 SwiftPM 列出已发现的测试，Core 与 App 任一测试目标缺失都会失败。CI 核对所有 Core Swift 源码的归属，在 Debug 和 Release 条件下读取编译器识别的直接导入，分别检查领域、网络和存储可用的源文件集合。打包入口为 `Scripts/bundle.sh`，可由 `CABY_SWIFT_SDK`、`CABY_SIGN_IDENTITY` 分别指定 SDK 路径和签名身份。Windows 发布工作流单独检出 windows 分支。
- [ADR 0001](adr/0001-teaching-partitions.md) 说明流式预览、已完成分区和缓存各自可以复用的范围。
- [ADR 0002](adr/0002-profile-selection.md) 说明服务、凭据和本机选择如何一起发布。[ADR 0003](adr/0003-knowledge-validation.md) 说明导入、编辑与持久化怎样共用校验。
- [ADR 0004](adr/0004-translation-submission.md) 说明翻译草稿、提交和服务快照何时更新。[ADR 0005](adr/0005-core-dependencies.md) 记录 Core 依赖方向和编译检查的边界。
- [ADR 0006](adr/0006-selection-capture.md) 说明如何让划词图标、正文、坐标和临时复制使用同一个来源。

## 并行改动的边界

| 一起变更的内容 | 应保留的接口与契约 |
| --- | --- |
| 入口与采集 | `CabyShortcut.groups` 定义快捷动作、初始按键、菜单分组和设置文案。`CabyDelegate.run` 处理动作。跨进程取词、OCR 和剪贴板停在 App，Core 接受 `SourceSnapshot` 与已授权的 `PromptContext`。临时取词的剪贴板恢复与显式复制的语义不同。 |
| 教学与展示 | `TeachingMode.partitions` 决定需求，`TeachingResult.partition` 判定可复用内容。会话持有导航和临时展开。窗口只决定布局、焦点、滚动及用户动作。源码定位统一用 UTF-16，注释还原用原文字节。 |
| 知识与持久化 | `KnowledgeData` 管编辑，`Curriculum` 管目录与层级，`MasteryResolver` 管推导。稳定 ID、Codable 键及旧文件缺省值跨版本保留。数据库行与导出文档有各自的编码格式。 |
| 服务与网络 | 服务默认值来自 `providers.json`。设置表单可探测草稿，实际生成只用已选服务。兼容重试在 `LLMClient`，参数在 `ProviderRequest`。不要在视图再试一次或解析厂商流。 |
| 资源与工具链 | SwiftPM 处理 `App/Sources/CabyCore/Resources` 中的清单和预设。根目录 `Resources` 供打包使用。快捷键和 App 图标来自 App 层，`Scripts/generate_icon.swift` 产出打包资源。 |

Core 根目录的 `TeachingRequest.swift` 编排存储、网络和教学解析，调用入口仍为 `ExplanationSession.fulfill`。网络层与存储层各自依赖 Models 和 Domain，两个目录共同构成无存储、无请求的领域层。缓存键和历史内容可以在没有 SQLite 的情况下构造，`Bundle.module` 只在 Persistence 读取。App 的状态变化通过主线程模型发布，视图不持有 SQLite、SecretStore 或 URLSession。AppKit 回调通过闭包回到持有者，避免窗口和模型相互持有。改接口时在同一提交迁移调用点和相关行为测试。

## 历史重构进度与取舍

以下记录对应早期提交。本次隔离分支的验收与剩余工作见[重构任务池](REFACTORING.md#隔离分支验收)。

起点为 `2facdf6` 所在的主工作区，含既有本地改动。首轮基线通过 102 项 Core、5 项 App 测试。下表按行为归类，同一处改动的决策和验证随提交更新。

| 发现 | 处理方向 | 进度 |
| --- | --- | --- |
| 继承边和同步组在引导、编辑、升级和导入时分别定义身份 | 用 `InheritanceRule.ID` 表示方向，概念和成员集合共同标识同步组。删除清单后合并相同组，导入提示概念和复习记录冲突。 | 已完成，13 项相关测试通过 |
| 局部写入和整体导入的校验不同 | 两条路径共用 `validateRecords`，拒绝重复记录和无效引用，按行写入只比较有改动的表。 | 已完成，11 项相关测试通过 |
| 教学模式、缓存分区和请求各自组合章节 | `TeachingMode` 定义分区，`TeachingResult` 收拢正文、预览和分区提取。缓存按键读写指定的完整分区，模式切换只补缺项。 | 已完成，19 项相关测试通过 |
| 请求构造和兼容重试分别改写两种协议 | `ProviderRequest` 从同一配置生成请求，按协议处理地址、认证和参数。探测不带翻译覆盖值，重试保留指定的输出长度。 | 已完成，10 项相关测试通过 |
| 翻译服务选择、预设和默认值分散 | `DeviceSettings` 管选择、预设引用和旧配置缺省值。补翻沿用提交时的语言，预设决定参数覆盖。保存失败保留编辑内容。 | 已完成，16 项 Core 和 3 项 App 测试通过 |
| 服务默认值按字段手动复制，模型列表和任务可能过期 | 预设负责恢复配置，只保留 ID 和名称。表单用 SwiftUI 任务管理连接测试和读模型，地址或协议变更即清空本地候选。 | 已完成，5 项相关测试通过，表单交互待实机确认 |
| 教学、翻译、历史各自拼接卡片、代码区与提示，熟悉度标签重复 | `AppChrome` 维护共享外观、非激活浮窗提示和辅助功能标签。显式掌握记录映射到统一状态，再由 App 提供标题和颜色。 | 已完成，11 项 Core 和 1 项 App 测试通过，未做逐页视觉走查 |
| 缓存按整个地址删斜杠，可能混用查询值不同的响应 | 请求和缓存共用 `APIProfile.baseURLComponents`，查询串单列。常规地址保留旧键，带查询的旧键自然过期。 | 已复现 3 处命中偏差，修复后 6 项测试通过 |
| macOS 缺少合并前的自动检查 | SwiftPM 以锁定依赖构建可执行目标并运行行为测试，显式依赖导入检查设为 error。 | 已配置，首轮本地 110 项 Core 和 5 项 App 测试通过。远程 CI 未运行 |

### 第二轮复审

以 `ff3c71e` 为基线，结合变更频繁的入口、独立走查和 [术语表](../GLOSSARY.md) 选出下列任务。按实际改动更新验证结果。

| 改动 | 进度 |
| --- | --- |
| 1. 同次响应决定语法分区，互补残片仍需继续生成 | 已复现并修复。会话和缓存共用分区判定，13 项相关测试通过。 |
| 2. ⌘R 与卡片重试沿用已提交原文 | 已完成。草稿不随重试发送，空卡片等待确认，15 项 Core 和 3 项 App 测试通过。 |
| 3. 服务行、凭据与活动选择同时成功后发布 | 按 [ADR 0002](adr/0002-profile-selection.md) 撤回失败写入。设置、凭据和 SQL 失败路径在内的 6 项测试通过。 |
| 4. 新发现的收录与候选显示以当前教学结果为准 | 已完成。多重匹配不写入，候选状态随本次结果清除，15 项相关测试通过。 |
| 5. 追问或展开结束后只补齐明确切换的模式 | 已复现并修复。追问成功后补齐，失败或取消时不续发，8 项相关测试通过。 |
| 6. 导入预览与合并列出同一范围的偏好 | 已复现并修复。预览跟随当前知识库，标明五项偏好和同一 ID 下的不同记录。12 项相关测试通过。 |
| 7. 清单展示和批量操作共用方言筛选规则 | 已完成。树形展示保留深度，批量修改保持目录顺序，方言筛选为空时仍可切回。13 项相关测试通过。 |

### 复审后的修订

| 触发场景 | 处理和验证 |
| --- | --- |
| 未参与翻译的服务保存设置失败后按 ⌘R | 已复现。设置错误由窗口显示，卡片重试只处理翻译请求。16 项 Core 和 4 项 App 测试通过。 |
| 中断后切换模式，历史混入半段概览或缺少识别结果的语法 | 两种顺序均已复现。会话保留可见内容，历史只合并通过分区校验的主讲解。15 项 Core 和 1 项 App 测试通过。 |
| 复习页沿用上个清单的方言，候选全收录后仍显示进度提示 | 方言只限制当前清单，候选列表与提示共用待收录项。App 构建与 5 项相关 Core 测试通过，未实测界面操作。 |
| 单分区未命中缓存时重复构造 Prompt | 复用构造该键时的 Prompt，组合请求按缺失分区生成。19 项 Core 和 1 项 App 测试通过，包括关闭缓存时的组合请求。 |
| 画像编辑重复维护教学选项，空语言和标签在引导、翻译与教学中处理不一致 | 画像只提交 LearnerProfile。教学页管理语言、术语和继承策略。空白语言按简体中文发起请求，标签统一分隔和去重。26 项 Core 和 4 项 App 测试通过。 |
| 成功保存卡片设置清掉仍有效的输入错误 | 已复现。设置错误和超长原文分别管理，缩短原文后清除长度提示。16 项 Core 和 5 项 App 测试通过。 |
| SwiftPM 的包依赖检查无法限制 Core 直接导入界面框架 | 在工作流中检查 Core 的 Swift 导入语句。本地执行通过，改用 App 的源文件作对照时正确拦截 AppKit、SwiftUI 和 Vision。 |

### 历史验收范围

最后一批 Swift 改动为 `fe3e284`，本地以 Swift 6.4.2、macOS 26.5 SDK 构建。两种验证都使用锁定依赖并启用显式导入检查。

| 输入 | 结果 |
| --- | --- |
| 当前主工作区，含开工前的本地修改 | Release 构建成功。117 项 Core 和 8 项 App 测试通过。 |
| 单独导出已提交的 App 源码，复用本地 SwiftPM 依赖 | 可执行目标构建成功。115 项 Core 测试通过。`CabyApplication.swift` 仍有一条闭包捕获警告。 |

App 测试目标声明、部分测试和上述警告的修复在开工前就属于未提交改动，本轮没有代为提交。GitHub Actions 尚未在线执行。本地测试使用临时数据目录和受控响应，未接入真实模型，也未替换运行中的应用。系统授权、跨应用取词和窗口交互仍需实机验证。
