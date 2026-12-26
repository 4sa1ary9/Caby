import Foundation

public struct TeachingHistorySummary: Decodable, Identifiable, Sendable {
    public let id: UUID
    public let savedAt: Date
    public let language: String?
    private let source: String
    private let names: [String]?
    private let topicIDs: [String]?

    public var preview: String {
        String(source.drop(while: \.isWhitespace).prefix(100).prefix { !$0.isNewline })
    }

    public enum Period: CaseIterable, Sendable {
        case today, yesterday, lastWeek, earlier
    }

    public func period(relativeTo now: Date, calendar: Calendar = .current) -> Period {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: savedAt),
                                           to: calendar.startOfDay(for: now)).day ?? 0
        switch days {
        case ...0: return .today
        case 1: return .yesterday
        case 2...6: return .lastWeek
        default: return .earlier
        }
    }

    public func matches(_ query: String, topics: [String: Topic]) -> Bool {
        func contains(_ value: String) -> Bool { value.range(of: query, options: .caseInsensitive) != nil }
        return query.isEmpty || contains(source) || language.map(contains) == true
            || names?.contains(where: contains) == true
            || topicIDs?.contains { id in topics[id].map { contains($0.name) } == true } == true
    }
}

public struct TeachingHistoryEntry: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let savedAt: Date
    public let source: String
    public let language: String?
    public let result: TeachingResult

    /// 只读详情、复习和重新打开使用相同正文。没有完整分区标记的旧记录保留原文。
    package var displayedResult: TeachingResult { result.completedTeaching ?? result }

    package func lesson(for topicID: String) -> Lesson? {
        displayedResult.lessons.first { $0.topicID == topicID }
    }

    public init(id: UUID, savedAt: Date = .now, source: String, language: String?, result: TeachingResult) {
        self.id = id
        self.savedAt = savedAt
        self.source = source
        self.language = language
        self.result = result
    }
}
