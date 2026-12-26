import Foundation
import Testing
@testable import CabyCore

@Test func historyLoadsPreviewThenReadsSelectedEntryByID() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try DataStore(directory: directory)
    let entry = TeachingHistoryEntry(
        id: UUID(), savedAt: Date(timeIntervalSince1970: 123), source: "\n  " + String(repeating: "字", count: 120),
        language: "Python", result: TeachingResult(overview: "完整讲解")
    )
    try store.saveHistory(entry, limit: 10)
    let summary = try #require(store.history().first)
    #expect(summary.preview == String(repeating: "字", count: 100))
    #expect(summary.savedAt == entry.savedAt && summary.id == entry.id)
    #expect(try store.history(id: summary.id) == entry)
    let updated = TeachingHistoryEntry(id: entry.id, source: "更新", language: nil, result: TeachingResult())
    try store.saveHistory(updated, limit: 10)
    #expect(try store.history().map(\.preview) == ["更新"])
    #expect(try store.history(id: summary.id)?.source == "更新")
    try store.deleteHistory(id: summary.id)
    #expect(try store.history().isEmpty)
    #expect(try store.history(id: entry.id) == nil)
}

@Test func historyGroupsByCalendarDayAndSearchesBeyondThePreview() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try DataStore(directory: directory)
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(secondsFromGMT: 8 * 3600))
    let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 22, minute: 15)))
    let topic = Topic(id: "py.call", trackID: "python", name: "函数 Call")
    let lesson = Lesson(topicID: "py.str", depth: .full, title: "字符串 Format", body: "仅在正文出现")
    for minutes in [0, 20, 6 * 1440, 7 * 1440] {
        let date = try #require(calendar.date(byAdding: .minute, value: -minutes, to: now))
        let entry = TeachingHistoryEntry(
            id: UUID(), savedAt: date, source: "first\n" + String(repeating: " ", count: 120) + "Print(42)",
            language: "Python", result: TeachingResult(lessons: [lesson], topics: .init(matchedIDs: [topic.id]))
        )
        try store.saveHistory(entry, limit: 10)
    }
    let rows = try store.history(searchable: true)
    #expect(rows.map { $0.period(relativeTo: now, calendar: calendar) } == [.today, .yesterday, .lastWeek, .earlier])
    let first = try #require(rows.first)
    #expect(first.preview == "first")
    for term in ["print(4", "YTH", "函数 c", "FORMAT"] {
        #expect(first.matches(term, topics: [topic.id: topic]))
    }
    #expect(!first.matches("仅在正文", topics: [:]))
    #expect(!first.matches("%", topics: [:]))
}

@Test func reviewReadsNewestHistoryTeachingTheTopic() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try DataStore(directory: directory)
    func entry(_ source: String, topics: [String], at seconds: TimeInterval) -> TeachingHistoryEntry {
        TeachingHistoryEntry(
            id: UUID(), savedAt: Date(timeIntervalSince1970: seconds), source: source, language: "Python",
            result: TeachingResult(
                lessons: topics.map { Lesson(topicID: $0, depth: .full, body: "讲解 \($0)") },
                topics: .init(matchedIDs: topics),
                status: .structured, completedSections: [.syntax, .topics]
            )
        )
    }
    try store.saveHistory(entry("older", topics: ["python.loop"], at: 1), limit: 10)
    try store.saveHistory(entry("newer", topics: ["python.loop", "python.list"], at: 2), limit: 10)
    try store.saveHistory(entry("unrelated", topics: ["python.dict"], at: 3), limit: 10)
    let interrupted = TeachingHistoryEntry(
        id: UUID(), savedAt: Date(timeIntervalSince1970: 4), source: "interrupted", language: "Python",
        result: TeachingResult(overview: "概览", lessons: [Lesson(topicID: "python.loop", depth: .full, body: "未完")],
                               completedSections: [.overview])
    )
    try store.saveHistory(interrupted, limit: 10)
    #expect(interrupted.displayedResult.lessons.isEmpty)

    #expect(try store.latestHistory(teaching: "python.loop")?.source == "newer")
    #expect(try store.latestHistory(teaching: "python.dict")?.source == "unrelated")
    #expect(try store.latestHistory(teaching: "python.set") == nil)
    let legacy = TeachingHistoryEntry(
        id: UUID(), savedAt: Date(timeIntervalSince1970: 5), source: "legacy", language: "Python",
        result: TeachingResult(lessons: [Lesson(topicID: "python.loop", depth: .full, body: "旧版正文")])
    )
    try store.saveHistory(legacy, limit: 10)
    #expect(try store.latestHistory(teaching: "python.loop") == legacy)
}
