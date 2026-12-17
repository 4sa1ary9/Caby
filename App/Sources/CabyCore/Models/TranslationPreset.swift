import Foundation

/// 翻译预设：参照 Bob 的服务模式。内置「翻译」「润色」使用固定 Prompt，自定义预设填写角色设定与用户指令；
/// 三者都可设温度、最大输出 token 数和深度思考，选「默认」时不向服务传该参数。
public struct TranslationPreset: Codable, Equatable, Identifiable, Sendable {
    public enum Mode: String, Codable, Sendable {
        case translate, polish, custom
    }

    public var id: UUID
    public var name: String
    public var mode: Mode
    /// 角色设定（system message），仅自定义预设使用。
    public var systemPrompt: String
    /// 用户指令（user message），仅自定义预设使用；留空时只发送原文。
    public var userPrompt: String
    public var temperature: Double?
    public var maxOutputTokens: Int?
    public var thinkingEffort: ThinkingEffort

    public init(
        id: UUID = UUID(), name: String, mode: Mode, systemPrompt: String = "", userPrompt: String = "$query.text",
        temperature: Double? = nil, maxOutputTokens: Int? = nil, thinkingEffort: ThinkingEffort = .off
    ) {
        self.id = id
        self.name = name
        self.mode = mode
        self.systemPrompt = systemPrompt
        self.userPrompt = userPrompt
        self.temperature = temperature
        self.maxOutputTokens = maxOutputTokens
        self.thinkingEffort = thinkingEffort
    }

    public static let translate = TranslationPreset(
        id: UUID(uuidString: "00000000-0000-0000-0000-00000000C0A1")!, name: "翻译", mode: .translate
    )
    public static let polish = TranslationPreset(
        id: UUID(uuidString: "00000000-0000-0000-0000-00000000C0A2")!, name: "润色", mode: .polish
    )

    public static func custom(named name: String) -> TranslationPreset {
        TranslationPreset(
            name: name, mode: .custom,
            systemPrompt: "你是资深软件工程师兼技术翻译。把用户发来的$query.detectFromLang内容翻译成$query.detectToLang，术语准确，代码、标识符和 URL 保持原样。只输出译文，不添加解释。"
        )
    }

    /// Bob 风格的变量：原文、原文语言与目标语言。
    public static let variables: [(name: String, meaning: String)] = [
        ("$query.text", "原文"),
        ("$query.detectFromLang", "原文语言"),
        ("$query.detectToLang", "目标语言"),
    ]

    /// 一次替换全部变量，原文里出现的变量名保持原样。
    public static func fill(_ template: String, text: String, from: String, to: String) -> String {
        template.replacing(/\$query\.(text|detectFromLang|detectToLang)/) { match in
            switch match.output.1 {
            case "text": text
            case "detectFromLang": from
            default: to
            }
        }
    }
}
