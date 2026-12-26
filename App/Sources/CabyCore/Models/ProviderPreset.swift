import Foundation

public struct ProviderPreset: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let protocolKind: ProviderProtocol
    public let baseURL: String
    public let modelID: String
    public let suggestedModels: [String]
    public let requiresKey: Bool
    public let version: Int

    public func newProfile() -> APIProfile {
        APIProfile(
            presetID: id, name: name, protocolKind: protocolKind,
            baseURL: baseURL, modelID: modelID, requiresKey: requiresKey
        )
    }

    public func restoringDefaults(for profile: APIProfile) -> APIProfile {
        var defaults = newProfile()
        defaults.id = profile.id
        defaults.name = profile.name
        return defaults
    }
}
