import Foundation

public enum CurriculumOrigin: String, Codable, Sendable {
    case builtIn
    case user
}

public struct AgnosticConcept: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }

    static let identicalSyntaxIDs: Set<String> = [
        "concept.js_optional_nullish", "concept.js_optional_chain", "concept.js_nullish",
        "concept.js_scope", "concept.js_destructuring", "concept.js_template_string",
        "concept.js_array_methods", "concept.js_equality", "concept.js_prototype",
    ]
}

public struct Track: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case language
        case tool
        case general
        case framework
    }

    public var id: String
    public var name: String
    public var kind: Kind
    public var aliases: [String]
    public var origin: CurriculumOrigin

    public init(
        id: String,
        name: String,
        kind: Kind = .language,
        aliases: [String] = [],
        origin: CurriculumOrigin = .user
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.aliases = aliases
        self.origin = origin
    }
}

public struct Topic: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var trackID: String
    public var name: String
    public var aliases: [String]
    public var conceptID: String?
    public var parentID: String?
    public var version: Int
    public var origin: CurriculumOrigin
    public var dialect: String?
    public var frameworkVersion: String?
    public var isBasic: Bool

    package init(trackID: String, name: String, aliases: [String] = [], parentID: String? = nil, dialect: String? = nil) {
        self.init(
            id: "\(trackID).user.\(UUID().uuidString.lowercased())", trackID: trackID, name: name,
            aliases: aliases, parentID: parentID, dialect: dialect
        )
    }

    public init(
        id: String,
        trackID: String,
        name: String,
        aliases: [String] = [],
        conceptID: String? = nil,
        parentID: String? = nil,
        version: Int = 1,
        origin: CurriculumOrigin = .user,
        dialect: String? = nil,
        frameworkVersion: String? = nil,
        isBasic: Bool = false
    ) {
        self.id = id
        self.trackID = trackID
        self.name = name
        self.aliases = aliases
        self.conceptID = conceptID
        self.parentID = parentID
        self.version = version
        self.origin = origin
        self.dialect = dialect
        self.frameworkVersion = frameworkVersion
        self.isBasic = isBasic
    }

    fileprivate func matches(dialect filter: String?) -> Bool {
        filter == nil || dialect == nil || dialect == filter
    }
}

public struct InheritanceRule: Codable, Equatable, Identifiable, Sendable {
    public struct ID: Hashable, Sendable, CustomStringConvertible {
        let source: String
        let target: String
        public var description: String { "\(source) → \(target)" }
    }

    public var id: ID { ID(source: sourceTrackID, target: targetTrackID) }
    public var sourceTrackID: String
    public var targetTrackID: String
    public var allowedConceptIDs: Set<String>
    public var isEnabled: Bool

    public init(
        sourceTrackID: String,
        targetTrackID: String,
        allowedConceptIDs: Set<String> = [],
        isEnabled: Bool = true
    ) {
        self.sourceTrackID = sourceTrackID
        self.targetTrackID = targetTrackID
        self.allowedConceptIDs = allowedConceptIDs
        self.isEnabled = isEnabled
    }
}

public struct Curriculum: Codable, Equatable, Sendable {
    public var version: Int
    public var tracks: [Track]
    public var topics: [Topic]
    public var concepts: [AgnosticConcept]
    public var inheritanceRules: [InheritanceRule]
    public var defaultSyncConceptIDs: Set<String>

    public init(
        version: Int = 1,
        tracks: [Track],
        topics: [Topic],
        concepts: [AgnosticConcept] = [],
        inheritanceRules: [InheritanceRule] = [],
        defaultSyncConceptIDs: Set<String> = []
    ) {
        self.version = version
        self.tracks = tracks
        self.topics = topics
        self.concepts = concepts
        self.inheritanceRules = inheritanceRules
        self.defaultSyncConceptIDs = defaultSyncConceptIDs
    }

    /// 内置清单当前版本，与 curriculum.json 的 version 保持一致；已有数据库低于它时启动时升级。
    public static let bundledVersion = 3

    public static func bundled() throws -> Curriculum {
        guard let url = Bundle.module.url(forResource: "curriculum", withExtension: "json", subdirectory: "DefaultChecklists")
                ?? Bundle.module.url(forResource: "curriculum", withExtension: "json")
        else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }

    public func track(named name: String) -> Track? {
        let matches = matchingTracks(named: name)
        return matches.count == 1 ? matches.first : nil
    }

    func matchingTracks(named name: String) -> [Track] {
        let key = Self.aliasKey(name)
        guard !key.isEmpty else { return [] }
        if let track = tracks.first(where: { $0.id == key }) { return [track] }
        return tracks.filter { track in
            ([track.name] + track.aliases).contains { Self.aliasKey($0) == key }
        }
    }

    public func topic(named name: String, trackID: String) -> Topic? {
        let key = Self.aliasKey(name)
        let matches = matchingTopics(named: [name], trackID: trackID)
        if let topic = matches.first(where: { $0.id == key }) { return topic }
        return matches.count == 1 ? matches.first : nil
    }

    func matchingTopics(named names: [String], trackID: String, replacing old: Topic? = nil) -> [Topic] {
        var keys = Set(names.map(Self.aliasKey)).subtracting([""])
        // 旧清单可能有重名。编辑只检查新增的名称，以便仍能修改原记录或逐个消除歧义。
        if let old, old.trackID == trackID { keys.subtract(([old.name] + old.aliases).map(Self.aliasKey)) }
        guard !keys.isEmpty else { return [] }
        return topics.filter { topic in
            topic.trackID == trackID && (keys.contains(topic.id) || keys.contains(Self.aliasKey(topic.name))
                || topic.aliases.contains { keys.contains(Self.aliasKey($0)) })
        }
    }

    /// 换成新版内置清单：内置清单、知识点和概念按稳定 ID 取新版（内置项不可在应用内编辑），新增内置项按新版顺序加入；
    /// 用户自建项与新版不再包含的旧内置项原样留在后面。继承规则的开关与用户调整过的白名单保持不变，
    /// 只把新版首次出现的概念加入对应内置边的白名单。
    public func upgraded(to bundled: Curriculum) -> Curriculum {
        func merge<Item>(_ latest: [Item], _ current: [Item], id: (Item) -> String) -> [Item] {
            let ids = Set(latest.map(id))
            return latest + current.filter { !ids.contains(id($0)) }
        }
        let newConceptIDs = Set(bundled.concepts.map(\.id)).subtracting(concepts.map(\.id))
        var result = self
        result.version = bundled.version
        result.tracks = merge(bundled.tracks, tracks, id: \.id)
        result.topics = merge(bundled.topics, topics, id: \.id)
        result.concepts = merge(bundled.concepts, concepts, id: \.id)
        result.defaultSyncConceptIDs.formUnion(bundled.defaultSyncConceptIDs)
        for index in result.inheritanceRules.indices {
            let rule = result.inheritanceRules[index]
            guard let latest = bundled.inheritanceRules.first(where: { $0.id == rule.id }) else { continue }
            result.inheritanceRules[index].allowedConceptIDs.formUnion(latest.allowedConceptIDs.intersection(newConceptIDs))
        }
        return result
    }

    /// 以通用清单为模板给新清单生成知识点：保留名称、别名、概念、基础标记和父子关系，ID 加新清单前缀。
    public func templateTopics(for trackID: String) -> [Topic] {
        topics.filter { $0.trackID == "general" }.map { topic in
            Topic(
                id: "\(trackID).\(topic.id)", trackID: trackID, name: topic.name,
                aliases: topic.aliases, conceptID: topic.conceptID,
                parentID: topic.parentID.map { "\(trackID).\($0)" },
                isBasic: topic.isBasic
            )
        }
    }

    public var inheritanceTracks: [Track] { tracks.filter { $0.kind != .framework } }

    public func syncTracks(for conceptID: String) -> [Track] {
        let mapped = Set(topics.lazy.filter { $0.conceptID == conceptID }.map(\.trackID))
        return inheritanceTracks.filter { mapped.contains($0.id) }
    }

    public func sharedConceptIDs(for rule: InheritanceRule) -> Set<String> {
        func concepts(in trackID: String) -> Set<String> {
            Set(topics.lazy.filter { $0.trackID == trackID }.compactMap(\.conceptID))
        }
        return concepts(in: rule.sourceTrackID).intersection(concepts(in: rule.targetTrackID))
    }

    package struct TopicRow: Identifiable, Sendable {
        package let topic: Topic
        package let depth: Int
        package var id: String { topic.id }
    }

    package func orderedTopics(trackID: String, dialect: String? = nil) -> [TopicRow] {
        hierarchy(in: topics.filter { $0.trackID == trackID }, dialect: dialect)
    }

    public func topicsForBatch(trackID: String, basicOnly: Bool = false, dialect: String? = nil) -> [Topic] {
        topics.filter { $0.trackID == trackID && (!basicOnly || $0.isBasic) && $0.matches(dialect: dialect) }
    }

    public func topicsForBatch(topicID: String, dialect: String? = nil) -> [Topic] {
        guard let root = topics.first(where: { $0.id == topicID }) else { return [] }
        let track = topics.filter { $0.trackID == root.trackID }
        let ids = Set(hierarchy(in: track, root: root, dialect: dialect).map(\.id))
        return track.filter { ids.contains($0.id) }
    }

    private func hierarchy(in items: [Topic], root: Topic? = nil, dialect: String?) -> [TopicRow] {
        let children = Dictionary(grouping: items, by: \.parentID)
        let roots = root.map { [$0] } ?? children[nil, default: []]
        var pending = roots.reversed().map { TopicRow(topic: $0, depth: 0) }
        var visited = Set<String>()
        var rows: [TopicRow] = []
        while let row = pending.popLast() {
            guard visited.insert(row.id).inserted else { continue }
            if row.topic.matches(dialect: dialect) { rows.append(row) }
            for child in children[row.id, default: []].reversed() {
                pending.append(TopicRow(topic: child, depth: row.depth + 1))
            }
        }
        return rows
    }

    private static func aliasKey(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }
}
