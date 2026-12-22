import Foundation
import Testing
@testable import CabyCore

@Test func partitionsReuseOnlyIdenticalTeachingInputs() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try DataStore(directory: directory)
    var knowledge = try store.knowledge()
    var profile = APIProfile(
        presetID: "local", name: "本地", protocolKind: .openAICompatible,
        baseURL: "http://localhost:1234/v1", modelID: "sample", requiresKey: false
    )
    func key(_ text: String, _ partition: TeachingPartition = .overview, context: PromptContext? = nil) throws -> TeachingCacheKey {
        try ExplanationSession(
            source: .init(text: text, origin: .manual), knowledge: knowledge, context: context
        ).cacheKey(for: partition, profile: profile)
    }
    let session = try ExplanationSession(source: .init(text: "print(1)", origin: .manual), knowledge: knowledge)
    let current = try session.cacheKey(for: .overview, profile: profile)
    let result = TeachingResult(overview: "调用 print", status: .structured, completedSections: [.overview])
    let now = Date()
    try store.cacheResult(result, for: current, now: now)
    #expect(try store.cachedResult(for: current, now: now) == result)
    var anotherProfile = profile
    anotherProfile.id = UUID()
    #expect(try store.cachedResult(for: session.cacheKey(for: .overview, profile: anotherProfile), now: now) == nil)
    let base = profile.baseURL
    profile.baseURL = base + "///#local"
    #expect(try store.cachedResult(for: key("print(1)")) == result)
    profile.baseURL = base + "/?route=a/"
    let routed = try key("print(1)")
    try store.cacheResult(result, for: routed)
    let request = try ProviderRequest.stream(system: "", user: "print(1)").make(profile: profile, apiKey: nil)
    #expect(request.url?.absoluteString == base + "/chat/completions?route=a/")
    profile.baseURL = base + "?route=a/"
    #expect(try store.cachedResult(for: key("print(1)")) == result)
    profile.baseURL = base + "/?route=a"
    #expect(try store.cachedResult(for: key("print(1)")) == nil)
    profile.baseURL = base
    let language = knowledge.teachingLanguage
    knowledge.teachingLanguage = " \n "
    #expect(try store.cachedResult(for: key("print(1)")) == result)
    knowledge.teachingLanguage = language
    #expect(try store.cachedResult(for: key("print(1) ")) == nil)
    #expect(try store.cachedResult(for: key("print(1)", .syntax)) == nil)
    #expect(try store.cachedResult(for: key("print(1)", context: .init(text: "import os"))) == nil)
    #expect(try store.cachedResult(for: current, now: now.addingTimeInterval(31 * 86_400)) == nil)
    #expect(TeachingMode.logicAndSyntax.partitions == [.overview, .syntax])
    knowledge.teachingLanguage = "English"
    #expect(try store.cachedResult(for: key("print(1)")) == nil)
    knowledge = try store.knowledge()
    profile.thinkingEffort = .medium
    #expect(try store.cachedResult(for: key("print(1)")) == nil)
    profile.thinkingEffort = .low
    profile.modelID = "another-model"
    #expect(try store.cachedResult(for: key("print(1)")) == nil)
    try store.clearCache()
    #expect(try store.cachedResult(for: current) == nil)
}

@Test func cacheIsolatesTheKeyPartitionAndRejectsIncompletePayloads() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try DataStore(directory: directory)
    let session = try ExplanationSession(source: .init(text: "print(1)", origin: .manual), knowledge: store.knowledge())
    let profile = APIProfile(presetID: "local", name: "本地", protocolKind: .openAICompatible,
                             baseURL: "http://localhost:1234/v1", modelID: "sample", requiresKey: false)
    let key = try session.cacheKey(for: .syntax, profile: profile)
    var result = TeachingResult(overview: "概览", status: .structured, completedSections: [.overview])
    try store.cacheResult(result, for: key)
    #expect(try store.cachedResult(for: key) == nil)
    result.topics = TopicMatches(matchedIDs: [])
    result.warnings = "提醒"
    result.completedSections.formUnion([.syntax, .topics, .warnings])
    try store.cacheResult(result, for: key)
    let stored = try #require(try store.cachedResult(for: key))
    #expect(stored.overview == nil && stored.warnings == "提醒")
    #expect(stored.completedSections == [.syntax, .topics])
    result.topics = nil
    try store.sqlite.execute("UPDATE explanation_cache SET payload = ?", [.blob(try JSONEncoder().encode(result))])
    #expect(try store.cachedResult(for: key) == nil)
}

@Test func onlyCompletedTeachingPartitionsCanBeReusedBeforeProviderEnds() {
    var parser = StructuredStreamParser(
        source: "print(1)", requestedSections: TeachingMode.logicAndSyntax.sections, depthByTopicID: [:]
    )
    _ = parser.append("<<<OVERVIEW>>>\n调用 print。\n<<<SYNTAX>>>\n<<<TOPICS>>>\n")

    #expect(parser.result.partition(.overview)?.overview == "调用 print。")
    #expect(parser.result.partition(.overview)?.status == .partial)
    #expect(parser.result.partition(.syntax) == nil)
}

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
                status: .structured, completedSections: [.syntax, .topics]
            )
        )
    }
    try store.saveHistory(entry("older", topics: ["python.loop"], at: 1), limit: 10)
    try store.saveHistory(entry("newer", topics: ["python.loop", "python.list"], at: 2), limit: 10)
    try store.saveHistory(entry("unrelated", topics: ["python.dict"], at: 3), limit: 10)

    #expect(try store.latestHistory(teaching: "python.loop")?.source == "newer")
    #expect(try store.latestHistory(teaching: "python.dict")?.source == "unrelated")
    #expect(try store.latestHistory(teaching: "python.set") == nil)
}
