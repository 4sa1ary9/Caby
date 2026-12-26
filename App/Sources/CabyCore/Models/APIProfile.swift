import Foundation

public enum ProviderProtocol: String, Codable, CaseIterable, Sendable {
    case openAICompatible
    case anthropic

    /// 单次请求可见正文的 UTF-8 字节上限，独立于服务端的 token 设置。
    public static let maximumOutputBytes = 256 * 1_024

    public var supportsModelDiscovery: Bool { self == .openAICompatible }
}

public enum ThinkingEffort: String, Codable, CaseIterable, Sendable {
    case off, low, medium
}

public struct APIProfile: Codable, Equatable, Identifiable, Sendable {
    public static let defaultTimeout: TimeInterval = 45
    public static let defaultThinkingEffort: ThinkingEffort = .low

    public var id: UUID
    public var presetID: String
    public var name: String
    public var protocolKind: ProviderProtocol
    public var baseURL: String
    public var modelID: String
    public var requiresKey: Bool
    public var timeout: Double
    public var thinkingEffort: ThinkingEffort
    public var temperature: Double?
    /// 单次输出上限；nil 时由适配层决定（Anthropic 必填，OpenAI 兼容接口不传）。
    public var maxOutputTokens: Int?

    package var isCustom: Bool { presetID == "custom" }
    package var discoversModelsOnLoad: Bool {
        modelID.isEmpty && (presetID == "ollama" || presetID == "lmstudio")
    }

    /// 只移除路径末尾的斜杠。查询参数原样参与请求和缓存，片段不会发给服务。
    var baseURLComponents: URLComponents? {
        let address = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var parts = URLComponents(string: address),
              let scheme = parts.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = parts.host, !host.isEmpty else { return nil }
        var path = parts.percentEncodedPath
        while path.hasSuffix("/") { path.removeLast() }
        parts.percentEncodedPath = path
        parts.fragment = nil
        return parts
    }

    public init(
        id: UUID = UUID(), presetID: String, name: String, protocolKind: ProviderProtocol,
        baseURL: String, modelID: String, requiresKey: Bool,
        timeout: Double = Self.defaultTimeout, thinkingEffort: ThinkingEffort = Self.defaultThinkingEffort,
        temperature: Double? = nil
    ) {
        self.id = id
        self.presetID = presetID
        self.name = name
        self.protocolKind = protocolKind
        self.baseURL = baseURL
        self.modelID = modelID
        self.requiresKey = requiresKey
        self.timeout = timeout
        self.thinkingEffort = thinkingEffort
        self.temperature = temperature
    }

    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        id = try fields.decode(UUID.self, forKey: .id)
        presetID = try fields.decode(String.self, forKey: .presetID)
        name = try fields.decode(String.self, forKey: .name)
        protocolKind = try fields.decode(ProviderProtocol.self, forKey: .protocolKind)
        baseURL = try fields.decode(String.self, forKey: .baseURL)
        modelID = try fields.decode(String.self, forKey: .modelID)
        requiresKey = try fields.decode(Bool.self, forKey: .requiresKey)
        timeout = try fields.decode(Double.self, forKey: .timeout)
        thinkingEffort = try fields.decodeIfPresent(ThinkingEffort.self, forKey: .thinkingEffort) ?? Self.defaultThinkingEffort
        temperature = try fields.decodeIfPresent(Double.self, forKey: .temperature)
        maxOutputTokens = try fields.decodeIfPresent(Int.self, forKey: .maxOutputTokens)
    }
}
