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

@Test func onlyCompletedTeachingPartitionsCanBeReusedBeforeProviderEnds() {
    var parser = StructuredStreamParser(
        source: "print(1)", requestedSections: TeachingMode.logicAndSyntax.sections, depthByTopicID: [:]
    )
    _ = parser.append("<<<OVERVIEW>>>\n调用 print。\n<<<SYNTAX>>>\n<<<TOPICS>>>\n")

    #expect(parser.result.partition(.overview)?.overview == "调用 print。")
    #expect(parser.result.partition(.overview)?.status == .partial)
    #expect(parser.result.partition(.syntax) == nil)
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
