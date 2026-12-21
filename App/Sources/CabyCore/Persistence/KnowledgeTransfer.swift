import Foundation

public enum KnowledgeTransfer {
    public struct Preview: Equatable, Sendable {
        public var newTracks: Int
        public var newTopics: Int
        public var conflicts: [String]
        package var conflictDescriptions: [String] = []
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
        prepare(incoming, local: local, strategy: .merge()).preview
    }

    public static func applying(
        _ incoming: KnowledgeData, to local: KnowledgeData, strategy: Strategy = .merge()
    ) throws -> KnowledgeData {
        try prepare(incoming, local: local, strategy: strategy).result.get()
    }

    package static func prepare(
        _ incoming: KnowledgeData, local: KnowledgeData, strategy: Strategy
    ) -> (preview: Preview, result: Result<KnowledgeData, Error>) {
        let preferImported: Bool
        switch strategy {
        case .merge(let prefer): preferImported = prefer
        case .replace: preferImported = true
        }
        var conflicts: [String: Set<String>] = [:]
        var result = local

        func choose<Value: Equatable>(_ field: WritableKeyPath<KnowledgeData, Value>, _ name: String) {
            guard local[keyPath: field] != incoming[keyPath: field] else { return }
            conflicts[name, default: []].insert("偏好")
            if preferImported { result[keyPath: field] = incoming[keyPath: field] }
        }

        func merge<Item: Equatable, ID: Hashable>(
            _ field: WritableKeyPath<KnowledgeData, [Item]>, id: (Item) -> ID, _ kind: String
        ) {
            let preferred = (preferImported ? incoming : local)[keyPath: field]
            let other = (preferImported ? local : incoming)[keyPath: field]
            let byID = Dictionary(preferred.map { (id($0), $0) }, uniquingKeysWith: { first, _ in first })
            var combined = preferred
            for item in other {
                let key = id(item)
                if let selected = byID[key] {
                    if selected != item { conflicts[String(describing: key), default: []].insert(kind) }
                } else {
                    combined.append(item)
                }
            }
            result[keyPath: field] = combined
        }

        choose(\.learner, "学习画像")
        choose(\.teachingLanguage, "教学语言")
        choose(\.keepsEnglishTerms, "保留英文术语")
        choose(\.inheritancePolicy, "继承后的教学")
        choose(\.syncEnabled, "启用通用同步")
        merge(\.catalog.tracks, id: \.id, "清单")
        merge(\.catalog.topics, id: \.id, "知识点")
        merge(\.catalog.concepts, id: \.id, "概念")
        merge(\.catalog.inheritanceRules, id: \.id, "继承规则")
        merge(\.mastery, id: \.topicID, "掌握状态")
        merge(\.syncGroups, id: \.self, "同步组")
        merge(\.reviews, id: \.id, "复习记录")

        let preview = Preview(
            newTracks: result.catalog.tracks.count - local.catalog.tracks.count,
            newTopics: result.catalog.topics.count - local.catalog.topics.count,
            conflicts: conflicts.keys.sorted(),
            conflictDescriptions: conflicts.flatMap { id, kinds in kinds.map { "\($0) · \(id)" } }.sorted()
        )
        return (preview, Result {
            try validate(incoming)
            if case .replace = strategy { return incoming }
            result.catalog.version = max(local.catalog.version, incoming.catalog.version)
            result.catalog.defaultSyncConceptIDs.formUnion(incoming.catalog.defaultSyncConceptIDs)
            try validate(result)
            return result
        })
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
}
