import Foundation

public enum KnowledgeTransfer {
    public struct Preview: Equatable, Sendable {
        public var newTracks: Int
        public var newTopics: Int
        public var conflicts: [String]
    }

    public enum Strategy: Sendable {
        case merge(preferImported: Bool = false)
        case replace
    }

    private struct Document: Codable {
        let version: Int
        let knowledge: KnowledgeData
    }

    public static func export(_ knowledge: KnowledgeData) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(Document(version: 1, knowledge: knowledge))
    }

    public static func read(_ data: Data) throws -> KnowledgeData {
        let decoder = JSONDecoder()
        let version = try decoder.decode(Version.self, from: data).version
        guard version == 1 else { throw DataStoreError.unsupportedVersion(version) }
        return try decoder.decode(Document.self, from: data).knowledge
    }

    public static func preview(_ incoming: KnowledgeData, local: KnowledgeData) -> Preview {
        let localTracks = Set(local.catalog.tracks.map(\.id))
        let localTopics = Set(local.catalog.topics.map(\.id))
        let conflicts = differences(local.catalog.tracks, incoming.catalog.tracks, id: \.id)
            + differences(local.catalog.topics, incoming.catalog.topics, id: \.id)
            + differences(local.mastery, incoming.mastery, id: \.topicID)
            + differences(local.catalog.concepts, incoming.catalog.concepts, id: \.id)
            + differences(local.catalog.inheritanceRules, incoming.catalog.inheritanceRules, id: \.id)
            + differences(local.reviews, incoming.reviews, id: \.id)
        return Preview(
            newTracks: incoming.catalog.tracks.filter { !localTracks.contains($0.id) }.count,
            newTopics: incoming.catalog.topics.filter { !localTopics.contains($0.id) }.count,
            conflicts: Array(Set(conflicts)).sorted()
        )
    }

    public static func applying(
        _ incoming: KnowledgeData, to local: KnowledgeData, strategy: Strategy = .merge()
    ) throws -> KnowledgeData {
        try validate(incoming)
        switch strategy {
        case .replace:
            return incoming
        case let .merge(preferImported):
            var result = preferImported ? incoming : local
            result.catalog.version = max(local.catalog.version, incoming.catalog.version)
            result.catalog.tracks = merge(local.catalog.tracks, incoming.catalog.tracks, id: \.id, preferImported)
            result.catalog.topics = merge(local.catalog.topics, incoming.catalog.topics, id: \.id, preferImported)
            result.catalog.concepts = merge(local.catalog.concepts, incoming.catalog.concepts, id: \.id, preferImported)
            result.catalog.inheritanceRules = merge(
                local.catalog.inheritanceRules, incoming.catalog.inheritanceRules, id: \.id, preferImported
            )
            result.catalog.defaultSyncConceptIDs.formUnion(incoming.catalog.defaultSyncConceptIDs)
            result.mastery = merge(local.mastery, incoming.mastery, id: \.topicID, preferImported)
            result.syncGroups = merge(local.syncGroups, incoming.syncGroups, id: \.self, preferImported)
            result.reviews = merge(local.reviews, incoming.reviews, id: \.id, preferImported)
            try validate(result)
            return result
        }
    }

    static func validateRecords(_ knowledge: KnowledgeData, topics: Set<String>) throws {
        guard Set(knowledge.mastery.lazy.map(\.topicID)).count == knowledge.mastery.count,
              Set(knowledge.reviews.lazy.map(\.id)).count == knowledge.reviews.count
        else { throw DataStoreError.invalidKnowledge("掌握或复习记录存在重复 ID。") }
        guard knowledge.mastery.allSatisfy({ topics.contains($0.topicID) }),
              knowledge.reviews.allSatisfy({ topics.contains($0.topicID) })
        else { throw DataStoreError.invalidKnowledge("记录引用了不存在的知识点。") }
    }

    public static func validate(_ knowledge: KnowledgeData) throws {
        let catalog = knowledge.catalog
        let tracks = Set(catalog.tracks.map(\.id))
        let topics = Set(catalog.topics.map(\.id))
        try validateRecords(knowledge, topics: topics)
        guard tracks.count == catalog.tracks.count, topics.count == catalog.topics.count,
              Set(catalog.concepts.map(\.id)).count == catalog.concepts.count,
              Set(catalog.inheritanceRules.map(\.id)).count == catalog.inheritanceRules.count,
              Set(knowledge.syncGroups).count == knowledge.syncGroups.count,
              !(tracks.union(topics).contains { $0.isEmpty || $0.contains("\0") })
        else { throw DataStoreError.invalidKnowledge("存在重复或空 ID。") }
        guard catalog.topics.allSatisfy({ tracks.contains($0.trackID) }),
              Set(knowledge.learner.primaryTrackIDs + knowledge.learner.enabledFrameworkIDs).isSubset(of: tracks)
        else { throw DataStoreError.invalidKnowledge("记录引用了不存在的清单或知识点。") }
        let topicsByID = Dictionary(uniqueKeysWithValues: catalog.topics.map { ($0.id, $0) })
        for topic in catalog.topics {
            var parent = topic.parentID
            var visited = Set([topic.id])
            while let id = parent {
                guard let item = topicsByID[id], item.trackID == topic.trackID, visited.insert(id).inserted else {
                    throw DataStoreError.invalidKnowledge("知识点 \(topic.id) 的父项关系无效。")
                }
                parent = item.parentID
            }
        }
        try knowledge.resolver().validate()
    }

    private struct Version: Decodable { let version: Int }

    private static func merge<Item, ID: Hashable>(
        _ local: [Item], _ incoming: [Item], id: (Item) -> ID, _ preferImported: Bool
    ) -> [Item] {
        let preferred = preferImported ? incoming : local
        let other = preferImported ? local : incoming
        let keys = Set(preferred.map(id))
        return preferred + other.filter { !keys.contains(id($0)) }
    }

    private static func differences<Item: Equatable, ID: Hashable>(
        _ local: [Item], _ incoming: [Item], id: (Item) -> ID
    ) -> [String] {
        let byID = Dictionary(local.map { (id($0), $0) }, uniquingKeysWith: { first, _ in first })
        return incoming.compactMap { item in
            let key = id(item)
            guard let original = byID[key], original != item else { return nil }
            return String(describing: key)
        }
    }
}
