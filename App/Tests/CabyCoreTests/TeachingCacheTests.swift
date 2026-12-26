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
    // v1 未记录输出上限。旧服务曾设上限，恢复默认后仍可沿用同一个 Profile ID。
    var legacy = try #require(JSONSerialization.jsonObject(with: current.data()) as? [String: Any])
    legacy["keyVersion"] = 1
    legacy.removeValue(forKey: "maxOutputTokens")
    try store.store(result, "INSERT INTO explanation_cache VALUES (?, 0, 9999999999, ?)", [
        .blob(try JSONSerialization.data(withJSONObject: legacy, options: .sortedKeys))
    ])
    #expect(try store.cachedResult(for: current, now: now) == nil)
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
    profile.maxOutputTokens = 1024
    #expect(try store.cachedResult(for: key("print(1)")) == nil)
    profile.maxOutputTokens = nil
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
