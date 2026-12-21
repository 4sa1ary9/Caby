import CabyCore
import Foundation
import Testing
@testable import CabyApp

@MainActor
@Test(.timeLimit(.minutes(1))) func modeChangeDuringFollowUpFillsOnlyMissingTeachingAfterSuccess() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let app = try CabyModel(directory: directory, secrets: .debugFile(directory))
    let profile = APIProfile(presetID: "fixture", name: "教学", protocolKind: .openAICompatible,
                             baseURL: "https://fixture.invalid", modelID: "test", requiresKey: true)
    try app.addProfile(profile)
    let source = SourceSnapshot(text: "print(1)", origin: .manual)
    let explanation = try ExplanationSession(source: source, knowledge: app.knowledge)
    var session = TeachingSession(source: source)
    session.explanation = explanation
    session.merge(TeachingResult(overview: "打印数字", status: .structured, completedSections: [.overview]))
    let question = "结果是什么？"
    let cache = try DataStore(directory: directory)
    try cache.cacheResult(
        TeachingResult(followup: "1", status: .structured, completedSections: [.followup]),
        for: explanation.cacheKey(for: .followup, profile: profile, followUp: session.followUp(question, topicID: nil))
    )
    try cache.cacheResult(
        TeachingResult(topics: .init(matchedIDs: []), status: .structured, completedSections: [.syntax, .topics]),
        for: explanation.cacheKey(for: .syntax, profile: profile)
    )

    func switchWhileAsking(_ text: String) throws {
        try app.updateSettings { $0.defaultMode = .logicOnly }
        app.session = session
        app.ask(text, topicID: nil)
        try app.updateSettings { $0.defaultMode = .logicAndSyntax }
    }
    func waitForCompletion() async throws {
        while app.isGenerating {
            try Task.checkCancellation()
            await Task.yield()
        }
    }

    try switchWhileAsking(question)
    try await waitForCompletion()
    #expect(app.session?.followups.first?.answer == "1")
    #expect(app.session?.overview == "打印数字" && app.session?.missingPartitions(for: .logicAndSyntax) == [])
    #expect(app.errorMessage == nil)

    try switchWhileAsking("未缓存的问题")
    try await waitForCompletion()
    #expect(app.errorMessage != nil && app.session?.result.topics == nil)
    try switchWhileAsking(question)
    app.cancel()
    await Task.yield()
    #expect(!app.isGenerating && app.session?.result.topics == nil)
}
