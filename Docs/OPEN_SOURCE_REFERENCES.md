# Caby 开源架构调研与参考矩阵

> v2.0 · 原参考项目全部保留。原热度为历史估计，不作为当前核实值；性能数字为待验证目标。

本文档汇总 Caby 各核心技术模块所参考的 GitHub 高星开源项目（仅选取社区广泛验证的头部项目，作为架构与工程模式的洁净室参考，不直接抄袭闭源代码）。

---

## 1. 模块级 Top 开源参考总表

| 技术领域 | 参考项目（Top 3） | 社区热度（约） | 核心借鉴点 | 在 Caby 中的落地方式 |
| :--- | :--- | :--- | :--- | :--- |
| **划词取词与悬浮窗体验** | 1. [tisfeng/Easydict](https://github.com/tisfeng/Easydict)<br>2. [pot-app/pot-desktop](https://github.com/pot-app/pot-desktop)<br>3. [ripperhe/Bob](https://github.com/ripperhe/Bob)（公开交互范式） | ~15.5k ★<br>~13k+ ★<br>~9.8k ★ | • **Easydict**：`AXUIElement` 优先 → 浏览器脚本辅助 → 静音模拟 `⌘+C` 剪贴板回退的多级取词策略；迷你悬浮窗 + 主窗口分层；划词小图标防误触。<br>• **Bob**：菜单栏常驻、毛玻璃悬浮窗、图钉置顶/失焦自动隐藏、顶部原文折叠卡 + 底部流式结果卡。<br>• **Pot**：多 AI 服务统一 Prompt 调度与结果流式展示思路。 | 100% 原生 Swift `NSPanel` 实现 Bob/Easydict 级轻量交互；放弃 Pot 的 WebView 前端以将内存控制在极低水平。 |
| **配置持久化与密钥管理** | 1. [farion1231/cc-switch](https://github.com/farion1231/cc-switch)<br>2. [groue/GRDB.swift](https://github.com/groue/GRDB.swift)<br>3. [kishikawakatsumi/KeychainAccess](https://github.com/kishikawakatsumi/KeychainAccess) | ~157k+ ★<br>~8.8k ★<br>~8.3k ★ | • **cc-switch**：经典的 **SQLite + JSON 双层持久化**（SQLite 存可迁移/可备份的结构化实体与轮转备份；JSON 存本机窗口位置、当前激活项等设备态）+ 安全凭据与无缝多 Provider 切换。<br>• **GRDB.swift**：Swift 生态成熟的 SQLite 类型安全与 Schema Migration 模式。<br>• **KeychainAccess**：macOS Keychain 最佳实践。 | 借鉴 **cc-switch 双层架构**：`caby.db`（SQLite，含 Schema 迁移与自动轮转备份）+ `device-settings.json`（设备态）；密钥层抽象 `SecretStore`（正式签名走 Keychain，本地开发无证书模式可选 `0600` 本地凭据，零弹窗打扰）。 |
| **原生菜单栏、低内存底座与跨应用取词** | 1. [jordanbaird/Ice](https://github.com/jordanbaird/Ice)<br>2. [p0deje/Maccy](https://github.com/p0deje/Maccy)<br>3. [lwouis/alt-tab-macos](https://github.com/lwouis/alt-tab-macos) | ~30k+ ★<br>~22k+ ★<br>~17k ★ | • **Ice**：100% 原生 Swift 菜单栏应用现代架构，极低常驻内存。<br>• **Maccy**：无激活 `NSPanel`（`.nonactivatingPanel` 不抢焦点）、多类型 `NSPasteboard` 完整快照保存与还原、剪贴板事务与恢复（仅参考取词，不实现回写）。<br>• **AltTab**：深度 `AXUIElement` 跨应用窗口/文档查询、权限状态实时监控与 Electron `AXManualAccessibility` 兼容处理。 | 直接指导 Caby 的菜单栏常驻架构、`SelectionCaptureService`、`ContextCaptureService` 与剪贴板保护机制。 |
| **全局快捷键与流式 Markdown 渲染** | 1. [gonzalezreal/swift-markdown-ui](https://github.com/gonzalezreal/swift-markdown-ui)<br>2. [sindresorhus/KeyboardShortcuts](https://github.com/sindresorhus/KeyboardShortcuts)<br>3. [microsoft/SwiftStreamingMarkdown](https://github.com/microsoft/SwiftStreamingMarkdown) | ~3.9k ★<br>~2.7k ★<br>微软官方 | • **KeyboardShortcuts**：Maccy 等顶级 Swift 应用标配的全局热键录制器 UI 与系统冲突检测。<br>• **swift-markdown-ui / SwiftStreamingMarkdown**：纯原生 SwiftUI / TextKit 2 流式渲染 GFM、行内代码与代码块，彻底摆脱 WebView。 | 热键管理支持可视化录制与冲突提示；Markdown 采用原生 SwiftUI / TextKit 2 渲染，以无明显白屏、低内存为验收目标。 |
| **后续分发与自动更新（Phase 2 可选）** | 1. [sparkle-project/Sparkle](https://github.com/sparkle-project/Sparkle) | ~10k+ ★ | macOS 独立原生软件事实标准的签名增量自动更新框架。 | 架构预留菜单栏「检查更新」入口，待正式打包签名发布时按需接入。 |

---

## 2. 重点借鉴拆解：为什么重点参考 `cc-switch` 的持久化方案？

`farion1231/cc-switch`（v3.8+）从单一 JSON 演进到 **SQLite + JSON 双层架构**，非常契合 Caby 同时拥有「高频勾选知识状态 + 多 API Profile + 继承规则 + 本机窗口偏好」的数据特征：

1. **SQLite 层（`~/Library/Application Support/Caby/caby.db`）— 结构化可迁移数据**
   - 存放：**开发者画像（Onboarding 身份与默认语言）**、**API Profiles 元数据**、**语言/泛代码知识清单（Tracks & Topics）**、**用户掌握记录与单条覆盖（Mastery & Overrides）**、**单向语法继承规则（Inheritance Rules）**、**最近教学历史与统计**。
   - 优势：原子事务写入（事务正确使用时降低并发写入风险）、支持版本化 Schema Migration、方便导出单个 `.db` 或 JSON 快照跨 Mac 同步、支持自动轮转备份（保留最近 N 份快照防误操作）。
2. **JSON 层（`~/Library/Application Support/Caby/device-settings.json`）— 设备级易变状态**
   - 存放：悬浮窗上次位置与尺寸、默认教学模式、当前激活的 API Profile ID、本机快捷键绑定、划词小图标开关、上下文读取开关状态。
   - 优势：与本机屏幕分辨率和习惯绑定，跨设备同步核心学习进度时不互相覆盖。
3. **凭据隔离层（`SecretStore` 协议）**
   - `caby.db` 不直接明文混存 API Key，而是通过 `profile_id` 关联到独立凭据层：
     - **正式签名 / 本地自签证书构建（推荐，搭配 Xcode 或本地开发证书）**：接入 macOS 原生 **Keychain**（借鉴 `KeychainAccess`）。
     - **纯命令行 ad-hoc 调试构建**：仅开发构建可使用权限严格为 `0600` 的独立凭据存储（借鉴 `cc-switch` 独立 auth 凭据文件思路），避免每次重编译触发系统 Keychain 密码弹窗。

---

## 3. 为什么坚持纯原生 Swift（而非 Electron / Tauri）？

用户明确关注 **原生、占存小、美观** 三大指标，以下是架构选型对比：

| 维度 | Electron（含 Chromium + Node） | Tauri（含 WKWebView） | **Caby：纯原生 Swift 6（AppKit + SwiftUI）** |
| :--- | :--- | :--- | :--- |
| **常驻后台内存（RSS）** | ~250 – 500 MB | ~80 – 160 MB（弹窗后常驻 WebContent 进程） | **~20 – 40 MB**（无 WebContent 渲染进程） |
| **悬浮窗弹出与流式峰值内存** | ~400 – 700 MB | ~150 – 280 MB | **~45 – 75 MB** |
| **冷启动 / 热键唤起延迟** | 800ms – 2s / 80 – 150ms | 300ms / 50 – 100ms | **< 150ms 冷启动 / < 15ms 热键唤起** |
| **macOS 视觉与交互一致性** | 模拟毛玻璃，边缘与字体渲染略生硬 | Web CSS 模拟，易出现闪烁或滚动弹性差异 | **原生 `NSVisualEffectView`、SF Pro / SF Mono、原生深浅色与系统阴影、无明显白屏为目标** |
| **系统 API 深度集成** | 需 Native Node Addon 桥接 | 需 Rust ObjC FFI 桥接 | **直接调用 `AppKit` / `Accessibility` / `Carbon` / `Security`，无需跨语言 UI 桥接** |

### 关于 Xcode 与构建工具链
- **运行时完全一致**：SwiftPM（`swift build`）与 Xcode 底层使用同一个 Apple `swiftc` 编译器，可产出同类原生 Mach-O；优化、链接、签名及配置不同会影响实际性能。
- **支持随时用 Xcode 打开**：在 `App/` 中提供标准 `Package.swift`（Xcode 可直接打开 `App/Package.swift` 调试、运行 **Instruments Allocations/Leaks 内存体检**、配置稳定签名并验证 Keychain 授权体验），同时也保留 `Scripts/bundle.sh` 支持命令行一键编译打包，无需完整 Xcode GUI 也可尝试 CLI 构建，但须具备兼容 Swift/Apple SDK、签名工具与真实 Mac 验证环境。

## 4. v2 新增调研与直接复用决策（2026-11-30）

优先成熟且许可证允许的组件，能直接依赖就不重复造轮子；Star 只是成熟度参考，须验证 macOS 14、Swift 6、性能和传递依赖许可证。尚未下载、编译或实测这些项目。

| 项目 | 使用策略 | 具体用途 |
|---|---|---|
| [SelectedTextKit](https://github.com/tisfeng/SelectedTextKit)（MIT） | 优先直接 SPM 引入，Phase 0 验证 | AX/浏览器/复制等多级取词、剪贴板保护；覆盖不了再补 adapter |
| [KeyboardShortcuts](https://github.com/sindresorhus/KeyboardShortcuts)（MIT） | 优先直接引入 | 全局热键与录制器 |
| [CC Switch](https://github.com/farion1231/cc-switch)（MIT） | 借鉴成熟实现；Rust/Tauri 部分不直接带入 | Provider presets、SQLite/JSON、独立凭据、配置切换 |
| [Easydict](https://github.com/tisfeng/Easydict)（GPL-3.0） | 行为和架构参考；若直接复用需先确定整个分发许可 | 悬浮窗、取词、OCR、服务列表 |
| [SwiftStreamingMarkdown](https://github.com/microsoft/SwiftStreamingMarkdown)（MIT） | 测试原生流式渲染候选 | 流式文本、代码块；校验最低 OS |
| [swift-markdown-ui](https://github.com/gonzalezreal/swift-markdown-ui)、[Textual](https://github.com/gonzalezreal/textual) | 备选，按 macOS 14/Swift 6 可用性及性能择一 | SwiftUI 富文本，不叠加多个渲染器 |
| [AXSwift](https://github.com/tmandry/AXSwift) | 有额外需求再引入（避免与 SelectedTextKit 重复） | AX 查询、上下文抓取 |
| [Tree-sitter](https://github.com/tree-sitter/tree-sitter) | 候选，仅按需要加载语言 grammar | 源码定位、注释合法插入点、语言识别；不是完整语义等价证明 |
| [HighlightSwift](https://github.com/appstefan/HighlightSwift) | 原型候选，检查是否满足零 WebView | 原生代码高亮 |
| [Vision](https://developer.apple.com/documentation/vision)、[ScreenCaptureKit](https://developer.apple.com/documentation/screencapturekit) | Apple 原生优先 | OCR、区域截图与权限 |
| [SQLite Online Backup API](https://www.sqlite.org/backup.html) | 官方原生能力 | 一致性备份 |

Bob 不是可直接复制源码的开源参考；只借鉴交互、窗口风格与服务配置，不复制品牌/专有资源。可选 [REA](https://rea.tools/) 用于有权分析的本地 Bob 二进制，仅记录可验证行为和系统 API 调用；无本地 Bob.app，未实际逆向。Phase 0 应补充每项依赖的固定版本/commit、许可证文本、引用位置、测试结果、采用理由。许可证未核实的项目先作为候选，不未经审核复制代码；保留第三方版权声明。

## 5. Bob 式 Provider 体验的依据

- [Bob 添加服务](https://bobtranslate.com/guide/advance/service.html)：服务商列表与添加流程。
- [Bob OpenAI](https://bobtranslate.com/service/translate/openai)：选择服务商并填 Key。
- [Bob LM Studio](https://bobtranslate.com/service/translate/lmstudio.html)：预设模型与自定义模型输入。
- [Bob 服务目录](https://bobtranslate.com/service/)：包括多家云端与本地服务；Caby 不要求第一版全部照搬。
- [CC Switch CONTRIBUTING](https://github.com/farion1231/cc-switch/blob/main/CONTRIBUTING.md)、[设置实现](https://github.com/farion1231/cc-switch/blob/main/src-tauri/src/settings.rs)、[MIT 许可证](https://github.com/farion1231/cc-switch/blob/main/LICENSE)：SQLite SSOT、设备态 JSON 的公开依据。

复刻配置体验而非 Bob 私有代码。Caby 只选择一个活动 Profile 进行一次教学；不同时向多个服务商广播用户代码。预设版本随应用更新维护，用户自定义值不被静默覆盖。

## 6. 性能基准注意事项

第 3 节 Electron/Tauri 对比数字沿用历史估算，仅作设计背景，不是统一基准结果；原 Swift 内存范围为目标，<150ms 冷启动、<15ms 热键为探索目标，不承诺达成。以 PLAN.md 验收口径为准。Release 固定设备和系统、分别测 RSS/Physical Footprint、P50/P95、冷/热、持续 100 次、长代码及窗口关闭后的回落。无实际 Mac 实测数据，不以 Star 数量替代测量。

## 7. Phase 0 本机验证

- Apple M5、macOS 27.2.1、Swift 6.4.2。命令行工具的 27.2 SDK 无法加载新版 SwiftUI 宏。使用 26.5 SDK 后，macOS 14 部署目标可编译。实机只有一块屏幕，多屏和 macOS 14 实机行为留到对应阶段验收。
- 非激活 NSPanel 能显示并保留前台应用；Vision 从本地代码图片准确读出测试行。辅助功能和屏幕录制预检通过，尚未执行跨应用取词、缓冲区定位及区域截图矩阵。临时条目通过 Keychain 新增、读取和删除。当前没有正式签名身份。
- 本机装有 Bob 1.22.0，通过公开操作手册确认窗口的 Esc 关闭、钉住、宽度调整和内容自适应高度，以及服务预设和自定义模型入口。[Bob 翻译窗口](https://bobtranslate.com/guide/quickstart/translate.html)、[Bob 服务配置](https://bobtranslate.com/guide/advance/service.html)
- SelectedTextKit 2.6.7 使用 MIT 许可证，传递依赖 AXSwift 0.3.7 与 KeySender 0.0.5 也采用 MIT。浏览器 AppleScript 路径会裁剪空白，需使用保留选区原样的取词路径。剪贴板空快照和恢复条件由取词适配层处理。[SelectedTextKit 源码](https://github.com/tisfeng/SelectedTextKit/tree/2.6.7)
- KeyboardShortcuts 1.15.0（MIT）在本机可编译运行，Carbon 可注册三个默认组合键。MarkdownUI 2.4.1（MIT）及 Highlightr 2.3.0（MIT，内置 highlight.js 为 BSD-3-Clause）通过 macOS 14 部署目标的本机编译。后者的快速渲染路径能保留样例中的中文、emoji、制表符和 CRLF。SwiftStreamingMarkdown 0.7.0 的发布版本依赖 Git revision，SwiftPM 拒绝按稳定版本引入。[KeyboardShortcuts](https://github.com/sindresorhus/KeyboardShortcuts/tree/1.15.0)、[MarkdownUI](https://github.com/gonzalezreal/swift-markdown-ui/tree/2.4.1)、[Highlightr](https://github.com/raspu/Highlightr/tree/2.3.0)
