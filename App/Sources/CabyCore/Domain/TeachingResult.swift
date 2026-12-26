public struct Lesson: Codable, Equatable, Sendable, Identifiable {
    public let topicID: String
    public let depth: TeachingDepth
    public let sourceReferences: [SourceReference]
    public internal(set) var spans: [SourceSpan]
    public let title: String?
    public var body: String

    public init(
        topicID: String, depth: TeachingDepth, sourceReferences: [SourceReference] = [],
        spans: [SourceSpan] = [], title: String? = nil, body: String = ""
    ) {
        self.topicID = topicID
        self.depth = depth
        self.sourceReferences = sourceReferences
        self.spans = spans
        self.title = title
        self.body = body
    }

    public var id: String { topicID }
}

public struct DiscoveredTopic: Codable, Equatable, Sendable, Identifiable {
    public let candidateID: String
    public let track: String
    public let name: String
    public let aliases: [String]
    public let sourceReferences: [SourceReference]
    public var id: String { candidateID }

    enum CodingKeys: String, CodingKey {
        case candidateID = "candidate_id"
        case sourceReferences = "source_refs"
        case track, name, aliases
    }
}

public struct TopicMatches: Codable, Equatable, Sendable {
    public let matchedIDs: [String]
    public let discovered: [DiscoveredTopic]
    public let matchedReferences: [String: [SourceReference]]?

    public init(
        matchedIDs: [String], discovered: [DiscoveredTopic] = [],
        matchedReferences: [String: [SourceReference]]? = nil
    ) {
        self.matchedIDs = matchedIDs
        self.discovered = discovered
        self.matchedReferences = matchedReferences
    }

    enum CodingKeys: String, CodingKey {
        case matchedIDs = "matched_ids"
        case matchedReferences = "source_refs"
        case discovered
    }
}

public enum TeachingStatus: String, Codable, Sendable {
    case structured
    case partial
    case unstructured
    case invalid
}

public struct TeachingResult: Codable, Equatable, Sendable {
    public var overview: String?
    public var lessons: [Lesson]
    public var topics: TopicMatches?
    public var warnings: String?
    public var followup: String?
    public var markdownFallback: String?
    public var status: TeachingStatus
    public var completedSections: Set<TeachingSection>

    public init(
        overview: String? = nil, lessons: [Lesson] = [], topics: TopicMatches? = nil,
        warnings: String? = nil, followup: String? = nil, markdownFallback: String? = nil,
        status: TeachingStatus = .partial, completedSections: Set<TeachingSection> = []
    ) {
        self.overview = overview
        self.lessons = lessons
        self.topics = topics
        self.warnings = warnings
        self.followup = followup
        self.markdownFallback = markdownFallback
        self.status = status
        self.completedSections = completedSections
    }
}

public enum TeachingStreamEvent: Equatable, Sendable {
    case textDelta(section: TeachingSection, topicID: String?, text: String)
    case lessonStarted(Lesson)
    case lessonLocated(topicID: String, spans: [SourceSpan])
    case sectionCompleted(TeachingSection)
}

extension TeachingResult {
    var completedTeaching: Self? {
        var saved = Self()
        for part in TeachingMode.logicAndSyntax.partitions {
            if let complete = partition(part) { saved.merge(complete) }
        }
        guard !saved.completedSections.isEmpty else { return nil }
        if completedSections.contains(.warnings) { saved.completedSections.insert(.warnings) }
        return saved
    }

    func isComplete(_ partition: TeachingPartition) -> Bool {
        guard partition.sections.isSubset(of: completedSections) else { return false }
        switch partition {
        case .overview: return overview?.contains { !$0.isWhitespace } == true
        case .syntax: return topics != nil
        case .followup: return followup?.contains { !$0.isWhitespace } == true
        }
    }

    public func partition(_ partition: TeachingPartition) -> Self? {
        guard isComplete(partition) else { return nil }
        return TeachingResult(
            overview: partition == .overview ? overview : nil,
            lessons: partition == .syntax ? lessons : [],
            topics: partition == .syntax ? topics : nil,
            warnings: status == .structured || completedSections.contains(.warnings) ? warnings : nil,
            followup: partition == .followup ? followup : nil,
            status: status, completedSections: partition.sections
        )
    }

    public mutating func apply(_ event: TeachingStreamEvent) {
        switch event {
        case let .lessonStarted(lesson):
            lessons.append(lesson)
        case let .lessonLocated(topicID, spans):
            if let index = lessons.firstIndex(where: { $0.topicID == topicID }) {
                lessons[index].spans = spans
            }
        case let .textDelta(section, topicID, text):
            switch section {
            case .overview: overview = (overview ?? "") + text
            case .followup: followup = (followup ?? "") + text
            case .warnings: warnings = (warnings ?? "") + text
            case .topics: break
            case .syntax:
                if let index = lessons.firstIndex(where: { $0.topicID == topicID }) {
                    lessons[index].body += text
                }
            }
        case .sectionCompleted:
            break
        }
    }

    public mutating func merge(_ result: Self) {
        if let overview = result.overview { self.overview = overview }
        // 语法正文与知识点必须来自同一次响应，两次中断不能互相补成完整分区。
        let syntax = TeachingPartition.syntax.sections
        if !result.completedSections.isDisjoint(with: syntax) || result.topics != nil,
           result.isComplete(.syntax) || !isComplete(.syntax) {
            completedSections.subtract(syntax)
            lessons = result.completedSections.contains(.syntax) ? result.lessons : []
            topics = result.topics
        }
        if let warnings = result.warnings { self.warnings = warnings }
        if let followup = result.followup { self.followup = followup }
        markdownFallback = result.markdownFallback
        completedSections.formUnion(result.completedSections)
        status = result.status
    }
}
