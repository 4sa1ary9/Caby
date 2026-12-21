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

    public static func bundled() throws -> [Self] {
        guard let url = Bundle.module.url(forResource: "providers", withExtension: "json") else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try JSONDecoder().decode([Self].self, from: Data(contentsOf: url))
    }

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
