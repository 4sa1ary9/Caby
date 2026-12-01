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
            source: .init(text: text, origin: .manual), knowledge: knowledge, profile: profile, context: context
        ).cacheKey(for: partition)
    }
    let current = try key("print(1)")
    let result = TeachingResult(overview: "调用 print", status: .structured, completedSections: [.overview])
    let now = Date()
    try store.cacheResult(result, for: current, now: now)
    #expect(try store.cachedResult(for: current, now: now) == result)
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
