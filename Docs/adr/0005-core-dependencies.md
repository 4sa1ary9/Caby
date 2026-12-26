# 0005　用 Swift 类型检查限制 Core 内部依赖

已采纳。现有用户通过 `import CabyCore` 使用同一组公开类型。继续保留两个生产 target，可以维持 SwiftPM 资源名称、导入路径和已有的访问级别。拆成更多 target 会要求在多个模块间重新导出类型，单靠检查 import 又发现不了同一 target 内的反向引用。

[macOS 工作流](../../.github/workflows/macos.yml) 在 SwiftPM 构建后按三组源码独立执行类型检查。Debug 和 Release 使用各自的编译条件。目录名对应 `App/Sources/CabyCore` 下的路径。

| 检查对象 | 可以引用的工程代码 |
| --- | --- |
| 领域层 | Domain 与 Models。包括教学标签解析、缓存键、历史内容和知识校验。 |
| 网络层 | 领域层与 Network。负责 URLSession、请求参数、协议帧和错误。 |
| 持久化层 | 领域层、Persistence 和 SwiftPM 生成的资源入口。负责 SQL、文件、凭据和资源读取。 |

根目录的 `TeachingRequest.swift` 组合网络、持久化与领域逻辑，只有完整构建包含它。导入限制由 Swift 编译器列出模块，SQLite3 和 Security 只留在持久化层。Provider 的持久 ID、菜单选项和本地模型加载条件由 LLMClientTests 保护。清单版本和升级由 PersistenceTests 保护。

新增文件放在拥有相应规则的目录，提交时一并加入 Git。CI 将全部已跟踪的 Core Swift 源码与三组检查和编排入口的并集比较。新增根目录文件或未纳入分层的新目录会导致检查失败，现有层下的子目录自动纳入检查。若 SwiftPM 改变资源入口文件名，随工作流更新查找路径。检查只覆盖直接导入和类型引用，Foundation 内部提供的磁盘、网络等 API 仍需代码复审。
