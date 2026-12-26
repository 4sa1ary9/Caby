import Foundation

public struct TeachingCacheKey: Encodable, Equatable, Sendable {
    private let keyVersion = 2
    private let promptVersion = PromptBuilder.version
    private let protocolVersion = StructuredStreamParser.version
    private let partition: TeachingPartition
    private let requiredLessonIDs: [String]?
    private let input: String
    private let catalogVersion: Int
    private let inheritancePolicy: InheritancePolicy
    private let profileID: UUID
    private let protocolKind: ProviderProtocol
    private let baseURL: String
    private let query: String?
    private let modelID: String
    private let thinkingEffort: ThinkingEffort
    private let temperature: Double?
    private let maxOutputTokens: Int?
    private let presetID: String

    public init(
        partition: TeachingPartition, prompt: TeachingPrompt, catalogVersion: Int,
        inheritancePolicy: InheritancePolicy, profile: APIProfile
    ) {
        self.partition = partition
        requiredLessonIDs = partition == .syntax && !prompt.forceExplainTopicIDs.isEmpty
            ? prompt.forceExplainTopicIDs.sorted() : nil
        input = prompt.user
        self.catalogVersion = catalogVersion
        self.inheritancePolicy = inheritancePolicy
        profileID = profile.id
        protocolKind = profile.protocolKind
        var address = profile.baseURLComponents
        // 单独保存查询串，避免命中旧版本误删查询值末尾斜杠的键。
        query = address?.percentEncodedQuery
        address?.percentEncodedQuery = nil
        baseURL = address?.string ?? profile.baseURL
        modelID = profile.modelID
        thinkingEffort = profile.thinkingEffort
        temperature = profile.temperature
        maxOutputTokens = profile.maxOutputTokens
        presetID = profile.presetID
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }()

    func data() throws -> Data {
        try Self.encoder.encode(self)
    }

    func reusablePart(of result: TeachingResult) -> TeachingResult? {
        guard result.status == .structured, let part = result.partition(partition) else { return nil }
        if let requiredLessonIDs {
            let full = Set(part.lessons.lazy.filter { $0.depth == .full }.map(\.topicID))
            guard full.isSuperset(of: requiredLessonIDs) else { return nil }
        }
        return part
    }
}
