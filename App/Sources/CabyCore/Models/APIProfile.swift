import Foundation

public enum ProviderProtocol: String, Codable, CaseIterable, Sendable {
    case openAICompatible
    case anthropic
}

public struct APIProfile: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var presetID: String
    public var name: String
    public var protocolKind: ProviderProtocol
    public var baseURL: String
    public var modelID: String
    public var requiresKey: Bool
    public var timeout: Double
    public var maxOutputTokens: Int
    public var temperature: Double?

    public init(
        id: UUID = UUID(), presetID: String, name: String, protocolKind: ProviderProtocol,
        baseURL: String, modelID: String, requiresKey: Bool,
        timeout: Double = 45, maxOutputTokens: Int = 4096, temperature: Double? = nil
    ) {
        self.id = id
        self.presetID = presetID
        self.name = name
        self.protocolKind = protocolKind
        self.baseURL = baseURL
        self.modelID = modelID
        self.requiresKey = requiresKey
        self.timeout = timeout
        self.maxOutputTokens = maxOutputTokens
        self.temperature = temperature
    }
}
