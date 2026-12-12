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
        "concept.js_optional_nullish", "concept.js_optional_chain", "concept.js_nullish"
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
}

public struct InheritanceRule: Codable, Equatable, Sendable {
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

    public static func bundled() throws -> Curriculum {
        guard let url = Bundle.module.url(forResource: "curriculum", withExtension: "json", subdirectory: "DefaultChecklists")
                ?? Bundle.module.url(forResource: "curriculum", withExtension: "json")
        else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }

    public func track(named name: String) -> Track? {
        let key = Self.aliasKey(name)
        guard !key.isEmpty else { return nil }
        if let track = tracks.first(where: { $0.id == key }) { return track }
        let matches = tracks.filter { track in
            ([track.name] + track.aliases).contains { Self.aliasKey($0) == key }
        }
        return matches.count == 1 ? matches.first : nil
    }

    public func topic(named name: String, trackID: String) -> Topic? {
        let key = Self.aliasKey(name)
        guard !key.isEmpty else { return nil }
        let trackTopics = topics.filter { $0.trackID == trackID }
        if let topic = trackTopics.first(where: { $0.id == key }) { return topic }
        let matches = trackTopics.filter { topic in
            ([topic.name] + topic.aliases).contains { Self.aliasKey($0) == key }
        }
        return matches.count == 1 ? matches.first : nil
    }

    /// 以通用清单为模板给新清单生成知识点：保留名称、别名、概念、基础标记和父子关系，ID 加新清单前缀。
    public func templateTopics(for trackID: String, rootsOnly: Bool = false) -> [Topic] {
        topics.filter { $0.trackID == "general" && (!rootsOnly || $0.parentID == nil) }.map { topic in
            Topic(
                id: "\(trackID).\(topic.id)", trackID: trackID, name: topic.name,
                aliases: topic.aliases, conceptID: topic.conceptID,
                parentID: topic.parentID.map { "\(trackID).\($0)" },
                isBasic: topic.isBasic
            )
        }
    }

    public func topicsForBatch(trackID: String, basicOnly: Bool = false, dialect: String? = nil) -> [Topic] {
        topics.filter { topic in
            topic.trackID == trackID
                && (!basicOnly || topic.isBasic)
                && (dialect == nil || topic.dialect == nil || topic.dialect == dialect)
        }
    }

    public func topicsForBatch(topicID: String, dialect: String? = nil) -> [Topic] {
        var childrenByParent: [String: [String]] = [:]
        for topic in topics {
            if let parentID = topic.parentID {
                childrenByParent[parentID, default: []].append(topic.id)
            }
        }
        var topicIDs: Set<String> = [topicID]
        var pending = [topicID]
        while let parentID = pending.popLast() {
            for childID in childrenByParent[parentID, default: []] where topicIDs.insert(childID).inserted {
                pending.append(childID)
            }
        }
        return topics.filter { topic in
            topicIDs.contains(topic.id) && (dialect == nil || topic.dialect == nil || topic.dialect == dialect)
        }
    }

    private static func aliasKey(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }
}
