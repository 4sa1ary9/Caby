import Foundation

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

public struct StructuredStreamParser: Sendable {
    private static let decoder = JSONDecoder()
    public static let version = 1

    public private(set) var result = TeachingResult()

    private let source: SourceMap
    private let requestedSections: Set<TeachingSection>
    private let depthByTopicID: [String: TeachingDepth]
    private let forceExplainTopicIDs: Set<String>
    private let maximumOutputBytes: Int
    private var cursor = Cursor.start
    private var pending = ""
    private var emittedLineBytes = 0
    private var content = ""
    private var preamble = ""
    private var activeLesson: Lesson?
    private var seenLessonIDs: Set<String> = []
    private var invalidSections: Set<TeachingSection> = []
    private var lastSection: TeachingSection?
    private var markdownFence: MarkdownFence?
    private var bytesReceived = 0
    private var sawTag = false
    private var hasProtocolError = false
    private var exceededLimit = false
    private var finished = false

    public init(
        source: String, requestedSections: Set<TeachingSection>, depthByTopicID: [String: TeachingDepth],
        forceExplainTopicIDs: Set<String> = [], maximumOutputBytes: Int = 256 * 1_024
    ) {
        self.source = SourceMap(source)
        self.requestedSections = requestedSections
        self.depthByTopicID = depthByTopicID
        self.forceExplainTopicIDs = forceExplainTopicIDs
        self.maximumOutputBytes = maximumOutputBytes
    }

    public mutating func append(_ delta: String) -> [TeachingStreamEvent] {
        guard !finished, !exceededLimit else { return [] }
        let count = delta.utf8.count
        guard maximumOutputBytes >= bytesReceived, count <= maximumOutputBytes - bytesReceived else {
            exceededLimit = true
            return []
        }
        bytesReceived += count
        pending.append(delta)
        var events = processLines(atEnd: false)
        streamPendingProse(events: &events)
        return events
    }

    public mutating func finish(providerCompleted: Bool) -> TeachingResult {
        guard !finished else { return result }
        _ = processLines(atEnd: true)
        finished = true

        if !sawTag, !hasProtocolError, !exceededLimit, let markdown = Self.nonBlank(preamble) {
            result.markdownFallback = markdown
            result.status = providerCompleted ? .unstructured : .partial
            return result
        }

        if case let .prose(section) = cursor, let text = Self.nonBlank(content) {
            store(text, for: section)
        }
        let required = requestedSections.subtracting([.warnings])
        if providerCompleted, !exceededLimit, !hasProtocolError, cursor == .ended,
           !required.isEmpty, required.isSubset(of: result.completedSections) {
            result.status = .structured
        } else if !result.completedSections.isEmpty || result.overview != nil || !result.lessons.isEmpty
                    || result.topics != nil || result.followup != nil || result.warnings != nil {
            result.status = .partial
        } else {
            result.status = .invalid
        }
        return result
    }

    private mutating func processLines(atEnd: Bool) -> [TeachingStreamEvent] {
        var events: [TeachingStreamEvent] = []
        var start = pending.startIndex
        while let end = pending[start...].firstIndex(where: \.isNewline) {
            let next = pending.index(after: end)
            if !atEnd, pending[end] == "\r", next == pending.endIndex { break }
            consume(String(pending[start..<end]), separator: String(pending[end]), events: &events)
            emittedLineBytes = 0
            start = next
        }
        if atEnd, start < pending.endIndex {
            consume(String(pending[start...]), separator: "", events: &events)
            pending.removeAll(keepingCapacity: true)
        } else {
            pending.removeSubrange(..<start)
        }
        return events
    }

    private mutating func consume(
        _ line: String, separator: String, events: inout [TeachingStreamEvent]
    ) {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        let isInFence: Bool
        switch cursor {
        case .start, .prose, .lessonBody:
            isInFence = trackMarkdownFence(line)
        default:
            isInFence = false
        }

        if !isInFence, let marker = Marker(rawValue: trimmed) {
            if !sawTag, Self.nonBlank(preamble) != nil {
                reject()
            }
            sawTag = true
            consume(marker, events: &events)
            return
        }
        let isMetadata = !isInFence && Self.looksLikeProtocolMetadata(trimmed)
        let escaped = !isInFence && trimmed.first == "\\" && Marker(rawValue: String(trimmed.dropFirst())) != nil
        let bodyLine = (escaped ? line.replacingOccurrences(of: "\\<<<", with: "<<<") : line) + separator

        switch cursor {
        case .start:
            if Self.looksLikeProtocolMetadata(trimmed) || (!isInFence && Marker.isIncomplete(trimmed)) {
                reject()
                cursor = .discard
            } else {
                preamble += bodyLine
            }
        case let .prose(section):
            guard !isMetadata else { reject(section); return }
            content += bodyLine
            emit(bodyLine, section: section, topicID: nil, events: &events)
        case .lessonHeader:
            if !trimmed.isEmpty {
                guard content.isEmpty else { reject(.syntax); cursor = .discard; return }
                content = line
            }
        case .lessonBody:
            guard !isMetadata else { reject(.syntax); return }
            if let topicID = activeLesson?.topicID {
                activeLesson?.body += bodyLine
                emit(bodyLine, section: .syntax, topicID: topicID, events: &events)
            }
        case .topics:
            content += line + separator
        case .syntax, .ended:
            if !trimmed.isEmpty { reject(cursor == .syntax ? .syntax : nil) }
        case .discard:
            break
        }
    }

    private mutating func streamPendingProse(events: inout [TeachingStreamEvent]) {
        guard let first = pending.first(where: { !$0.isWhitespace }) else { return }
        switch first {
        case "<", "\\", "`", "~", "{", "[", "\"": return
        default: break
        }
        let text = pending.last == "\r" ? String(pending.dropLast()) : pending
        switch cursor {
        case let .prose(section):
            emit(text, section: section, topicID: nil, events: &events)
        case .lessonBody:
            if let topicID = activeLesson?.topicID {
                emit(text, section: .syntax, topicID: topicID, events: &events)
            }
        default:
            break
        }
    }

    private mutating func emit(
        _ text: String, section: TeachingSection, topicID: String?, events: inout [TeachingStreamEvent]
    ) {
        let bytes = text.utf8
        guard bytes.count > emittedLineBytes else { return }
        let newText = String(decoding: bytes.dropFirst(emittedLineBytes), as: UTF8.self)
        emittedLineBytes = bytes.count
        events.append(.textDelta(section: section, topicID: topicID, text: newText))
    }

    private mutating func consume(_ marker: Marker, events: inout [TeachingStreamEvent]) {
        if cursor == .ended {
            reject()
            return
        }
        if let section = marker.section {
            closeSection(events: &events)
            begin(section)
            return
        }
        switch marker {
        case .end:
            closeSection(events: &events)
            cursor = .ended
        case .lesson where cursor == .syntax:
            cursor = .lessonHeader
            content = ""
        case .body where cursor == .lessonHeader:
            beginLesson(events: &events)
        case .endLesson where cursor == .lessonBody:
            if var lesson = activeLesson {
                if let body = Self.nonBlank(lesson.body) {
                    lesson.body = body
                    result.lessons.append(lesson)
                } else {
                    reject(.syntax)
                }
            }
            activeLesson = nil
            cursor = .syntax
        default:
            reject(lastSection)
            cursor = .discard
        }
    }

    private mutating func begin(_ section: TeachingSection) {
        let order = TeachingSection.allCases
        let ordered = lastSection.map { previous in
            order.prefix(while: { $0 != section }).contains(previous)
        } ?? true
        guard (requestedSections.contains(section) || section == .warnings), ordered
        else {
            reject()
            cursor = .discard
            return
        }
        lastSection = section
        switch section {
        case .syntax: cursor = .syntax
        case .topics: cursor = .topics
        case .overview, .warnings, .followup: cursor = .prose(section)
        }
    }

    private mutating func closeSection(events: inout [TeachingStreamEvent]) {
        switch cursor {
        case let .prose(section):
            if let text = Self.nonBlank(content) {
                store(text, for: section)
                complete(section, events: &events)
            } else {
                reject(section)
            }
        case .syntax:
            complete(.syntax, events: &events)
        case .lessonHeader, .lessonBody:
            reject(.syntax)
        case .topics:
            closeTopics(events: &events)
        case .start, .discard, .ended:
            break
        }
        content = ""
        activeLesson = nil
        markdownFence = nil
    }

    private mutating func beginLesson(events: inout [TeachingStreamEvent]) {
        cursor = .lessonBody
        defer { content = "" }
        guard let header = try? Self.decoder.decode(LessonHeader.self, from: Data(content.utf8)),
              let depth = depthByTopicID[header.topicID],
              seenLessonIDs.insert(header.topicID).inserted
        else { reject(.syntax); return }

        let forced = forceExplainTopicIDs.contains(header.topicID)
        guard forced || (forceExplainTopicIDs.isEmpty && depth != .skip) else { return }
        let expectedDepth = forced ? .full : depth
        guard header.depth == expectedDepth else { reject(.syntax); return }

        let lesson = Lesson(
            topicID: header.topicID, depth: expectedDepth, sourceReferences: header.sourceReferences,
            spans: resolveSpans(header.sourceReferences), title: header.title
        )
        activeLesson = lesson
        events.append(.lessonStarted(lesson))
    }

    private mutating func closeTopics(events: inout [TeachingStreamEvent]) {
        guard let topics = try? Self.decoder.decode(TopicMatches.self, from: Data(content.utf8)) else {
            reject(.topics)
            return
        }
        let validIDs = topics.matchedIDs.filter { depthByTopicID[$0] != nil }
        var seenIDs: Set<String> = []
        let knownIDs = validIDs.filter { seenIDs.insert($0).inserted }
        if validIDs.count != topics.matchedIDs.count { reject(.topics) }

        var candidateIDs: Set<String> = []
        let candidates = topics.discovered.filter {
            !$0.candidateID.isEmpty && Self.nonBlank($0.track) != nil && Self.nonBlank($0.name) != nil
                && !$0.sourceReferences.isEmpty && $0.sourceReferences.allSatisfy { source.contains($0.quote) }
                && candidateIDs.insert($0.candidateID).inserted
        }
        if topics.discovered.count != candidates.count { reject(.topics) }
        let references = topics.matchedReferences?.filter { seenIDs.contains($0.key) }.mapValues {
            $0.filter { source.contains($0.quote) }
        }
        result.topics = TopicMatches(
            matchedIDs: knownIDs, discovered: candidates, matchedReferences: references
        )
        if let references, result.completedSections.contains(.syntax), !invalidSections.contains(.topics) {
            for index in result.lessons.indices where result.lessons[index].spans.isEmpty {
                let topicID = result.lessons[index].topicID
                guard let topicReferences = references[topicID] else { continue }
                let spans = resolveSpans(topicReferences)
                guard !spans.isEmpty else { continue }
                result.lessons[index].spans = spans
                events.append(.lessonLocated(topicID: topicID, spans: spans))
            }
        }
        complete(.topics, events: &events)
    }

    private func resolveSpans(_ references: [SourceReference]) -> [SourceSpan] {
        var seen: Set<SourceSpan> = []
        return references.compactMap { source.resolve($0) }.filter { seen.insert($0).inserted }
    }

    private mutating func store(_ text: String, for section: TeachingSection) {
        switch section {
        case .overview: result.overview = text
        case .warnings: result.warnings = text
        case .followup: result.followup = text
        case .syntax, .topics: break
        }
    }

    private mutating func complete(_ section: TeachingSection, events: inout [TeachingStreamEvent]) {
        guard !invalidSections.contains(section) else { return }
        result.completedSections.insert(section)
        events.append(.sectionCompleted(section))
    }

    private mutating func reject(_ section: TeachingSection? = nil) {
        hasProtocolError = true
        if let section {
            invalidSections.insert(section)
            result.completedSections.remove(section)
        }
    }

    private mutating func trackMarkdownFence(_ line: String) -> Bool {
        let leadingSpaces = line.prefix(while: { $0 == " " }).count
        if leadingSpaces > 3 { return markdownFence != nil }
        let trimmed = line.dropFirst(leadingSpaces)
        guard let symbol = trimmed.first, symbol == "`" || symbol == "~" else { return markdownFence != nil }
        let length = trimmed.prefix(while: { $0 == symbol }).count
        guard length >= 3 else { return markdownFence != nil }
        let suffix = trimmed.dropFirst(length)
        if let fence = markdownFence {
            if symbol == fence.symbol && length >= fence.length && suffix.allSatisfy(\.isWhitespace) {
                markdownFence = nil
            }
        } else if symbol == "~" || !suffix.contains("`") {
            markdownFence = MarkdownFence(symbol: symbol, length: length)
        }
        return true
    }

    private static func nonBlank(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .newlines)
        return trimmed.contains(where: { !$0.isWhitespace }) ? trimmed : nil
    }

    private static func looksLikeProtocolMetadata(_ line: String) -> Bool {
        guard let first = line.first, first == "{" || first == "[" || first == "\"" else { return false }
        return [
            "\"topic_id\"", "\"source_refs\"", "\"matched_ids\"",
            "\"candidate_id\"", "\"discovered\"", "\"reasoning_content\""
        ]
            .contains { line.contains($0) }
    }

    private struct MarkdownFence: Sendable {
        let symbol: Character
        let length: Int
    }

    private struct LessonHeader: Decodable {
        let topicID: String
        let depth: TeachingDepth
        let sourceReferences: [SourceReference]
        let title: String?

        enum CodingKeys: String, CodingKey {
            case topicID = "topic_id"
            case sourceReferences = "source_refs"
            case depth, title
        }
    }

    private enum Cursor: Equatable, Sendable {
        case start, syntax, lessonHeader, lessonBody, topics, discard, ended
        case prose(TeachingSection)
    }

    private enum Marker: String, CaseIterable {
        case overview = "<<<OVERVIEW>>>"
        case syntax = "<<<SYNTAX>>>"
        case lesson = "<<<LESSON>>>"
        case body = "<<<BODY>>>"
        case endLesson = "<<<END_LESSON>>>"
        case topics = "<<<TOPICS>>>"
        case warnings = "<<<WARNINGS>>>"
        case followup = "<<<FOLLOWUP>>>"
        case end = "<<<END>>>"

        var section: TeachingSection? {
            switch self {
            case .overview: .overview
            case .syntax: .syntax
            case .topics: .topics
            case .warnings: .warnings
            case .followup: .followup
            case .lesson, .body, .endLesson, .end: nil
            }
        }

        static func isIncomplete(_ line: String) -> Bool {
            line.hasPrefix("<<<") && allCases.contains { $0.rawValue.hasPrefix(line) }
        }
    }
}
