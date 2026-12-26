@testable import CabyCore
import Foundation
import Testing
@testable import CabyApp

@MainActor
private func waitForTeaching(_ app: CabyModel) async throws {
    while app.isGenerating {
        try Task.checkCancellation()
        await Task.yield()
    }
}

@MainActor
@Test func contextSettingKeepsHostlessSessionsAndOversizedInputStopsBeforeServiceLookup() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let app = try CabyModel(directory: directory, secrets: .debugFile(directory))
    app.page = .result
    for source in [SourceSnapshot(text: "print(1)", origin: .manual), .init(text: "print(2)", origin: .screenshot)] {
        app.session = TeachingSession(source: source)
        _ = app.session?.recordFollowUp("问题", response: .init(followup: "保留追问"))
        try app.updateSettings { $0.readsContext.toggle() }
        #expect(app.session?.followups.first?.answer == "保留追问")
        #expect(!app.isGenerating && app.failure == nil)
    }
    app.start(.init(text: String(repeating: "文", count: PromptBuilder.maximumSourceLength + 1), origin: .manual))
    #expect(app.failure?.message == PromptBuilder.BuildError.sourceTooLong.localizedDescription)
    #expect(app.session?.context == nil && !app.isGenerating)
}

@MainActor
@Test func reviewOnlyRecordsTheLessonActuallyOpened() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let app = try CabyModel(directory: directory, secrets: .debugFile(directory))
    let id = try #require(app.knowledge.catalog.topics.first?.id)
    #expect(try app.reviewHistory(for: id) == nil)
    #expect(app.knowledge.reviews.isEmpty)

    let lesson = Lesson(topicID: id, depth: .full, body: "讲解")
    let entry = TeachingHistoryEntry(id: UUID(), source: "print(1)", language: "Python",
                                     result: TeachingResult(lessons: [lesson]))
    let store = try DataStore(directory: directory)
    try store.saveHistory(entry, limit: 10)
    let opened = try #require(try app.reviewHistory(for: id))
    #expect(opened.0 == entry && opened.1 == lesson)
    #expect(try store.knowledge().reviews.map(\.topicID) == [id])
    #expect(app.knowledge.mastery.isEmpty)
}

@MainActor
@Test(.timeLimit(.minutes(1))) func retryAfterAddingServiceCompletesTheOriginalReviewOnce() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let app = try CabyModel(directory: directory, secrets: .debugFile(directory))
    let topic = try #require(app.knowledge.catalog.topics.first)
    let source = SourceSnapshot(text: topic.aliases.first ?? topic.name, origin: .manual)
    app.start(source, review: topic)
    #expect(app.failure?.needsSettings == true)
    let profile = APIProfile(presetID: "fixture", name: "教学", protocolKind: .openAICompatible,
                             baseURL: "https://fixture.invalid", modelID: "test", requiresKey: true)
    try app.addProfile(profile)
    func retry() async throws {
        app.retry()
        try await waitForTeaching(app)
    }
    try await retry()
    #expect(app.failure?.needsSettings == true && app.knowledge.reviews.isEmpty)
    app.selectMode(.logicOnly)
    #expect(!app.isGenerating)
    app.question = "草稿"
    _ = app.session?.recordFollowUp("问题", response: .init(followup: "回答"))
    let explanation = try #require(app.session?.explanation)
    let question = PromptBuilder.reviewQuestion(for: topic, trackName: app.trackName(topic.trackID))
    let followUp = try #require(app.session?.followUp(question, topicID: nil))
    try DataStore(directory: directory).cacheResult(
        .init(followup: "复习示例", status: .structured, completedSections: [.followup]),
        for: explanation.cacheKey(for: .followup, profile: profile, followUp: followUp)
    )
    try await retry()
    #expect(app.question == "草稿" && app.session?.explanation?.id == explanation.id)
    #expect(app.failure == nil && app.session?.followups.map(\.answer) == ["回答", "复习示例"])
    #expect(app.knowledge.reviews.map(\.topicID) == [topic.id])
    #expect(app.knowledge.mastery.isEmpty && app.historyRevision == 0)
    app.selectMode(.syntaxOnly)
    #expect(!app.isGenerating)
    var other = profile
    other.id = UUID()
    try app.addProfile(other)
    app.selectTeachingService(other)
    #expect(!app.isGenerating && app.showsServiceNotice)
    #expect(app.knowledge.reviews.count == 1 && app.session?.followups.count == 2)
}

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

    try switchWhileAsking(question)
    #expect(app.pendingQuestion == question && app.question.isEmpty)
    try await waitForTeaching(app)
    #expect(app.pendingQuestion == nil && app.question.isEmpty)
    #expect(app.session?.followups.first?.answer == "1")
    #expect(app.session?.overview == "打印数字" && app.session?.missingPartitions(for: .logicAndSyntax) == [])
    #expect(app.failure == nil)

    try switchWhileAsking("未缓存的问题")
    try await waitForTeaching(app)
    #expect(app.failure != nil && app.session?.result.topics == nil)
    #expect(app.pendingQuestion == nil && app.question == "未缓存的问题")
    try switchWhileAsking(question)
    app.question = "下一问"
    app.cancel()
    await Task.yield()
    #expect(!app.isGenerating && app.session?.result.topics == nil)
    #expect(app.pendingQuestion == nil && app.question == "下一问")
    app.ask(app.question, topicID: nil)
    app.cancel()
    #expect(app.pendingQuestion == nil && app.question == "下一问")
}

@MainActor
@Test(.timeLimit(.minutes(1))) func regenerationRestoresOnlyTheOriginalSessionAndLeavesHistoryAlone() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let app = try CabyModel(directory: directory, secrets: .debugFile(directory))
    let result = TeachingResult(overview: "打印数字", topics: .init(matchedIDs: []),
                                status: .structured, completedSections: [.overview, .syntax, .topics])
    let entry = TeachingHistoryEntry(id: UUID(), source: "print(1)", language: "Python", result: result)
    try DataStore(directory: directory).saveHistory(entry, limit: 10)
    app.session = try TeachingSession(history: entry, knowledge: app.knowledge)
    let lesson = Lesson(topicID: "py.print", depth: .full, body: "输出到终端")
    _ = app.session?.recordExpansion(of: lesson.id, from: TeachingResult(lessons: [lesson]))
    _ = app.session?.recordFollowUp("结果是什么？", response: TeachingResult(followup: "1"))
    #expect(app.session?.explanation?.id == entry.id && app.session?.explanation?.detected.language == .python)

    app.retry()
    try await waitForTeaching(app)
    #expect(app.failure?.message == "重新生成失败，已保留上次讲解。请先在服务设置中添加并启用一个服务。")
    #expect(app.failure?.needsSettings == true)
    #expect(app.session?.result == result && app.session?.followups.first?.answer == "1")
    #expect(app.session?.extraLessons[lesson.id] == lesson)
    #expect(try app.history(id: entry.id) == entry)
    #expect(app.historyRevision == 0)

    // 模拟分区已提交，下一分区尚未返回时请求失败。
    app.retry()
    app.session?.merge(TeachingResult(overview: "已完成的新概览", completedSections: [.overview]))
    try await waitForTeaching(app)
    #expect(app.session?.overview == "已完成的新概览")
    #expect(app.session?.retryTitle(in: app.mode) == "继续生成")
    #expect(app.failure?.message.contains("已保留上次讲解") == false)
    #expect(try app.history(id: entry.id) == entry)

    app.session = try TeachingSession(history: entry, knowledge: app.knowledge)
    app.retry()
    app.session?.merge(TeachingResult(overview: "新概览", completedSections: [.overview]))
    try app.updateSettings { $0.defaultMode = .logicOnly }
    #expect(!app.isGenerating && app.session?.result == result)
    #expect(app.failure == nil)
    app.retry()
    try app.deleteHistory(id: entry.id)
    app.cancel()
    #expect(app.session?.result == result && app.session?.historyEntry() == nil)
    #expect(app.failure == nil)
    app.retry()
    app.start(.init(text: "print(2)", origin: .manual))
    await Task.yield()
    #expect(app.session?.overview == nil && app.session?.followups.isEmpty == true)
    #expect(try app.history().isEmpty)

    try DataStore(directory: directory).saveHistory(entry, limit: 10)
    try app.openHistory(#require(try app.history(id: entry.id)))
    app.session?.historyMessage = "保存教学历史失败"
    try app.deleteHistory(id: UUID())
    #expect(app.session?.historyEntry()?.id == entry.id)
    #expect(app.session?.historyMessage != nil)
    try app.clearHistory()
    #expect(try app.history().isEmpty)
    #expect(app.session?.historyMessage == nil)
    #expect(app.session?.result == result && app.session?.historyEntry() == nil)
}

@MainActor
@Test func historyModeUsesCompletedPartitionsAndKeepsLegacyLessonsVisible() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let app = try CabyModel(directory: directory, secrets: .debugFile(directory))
    let preferred = app.settings.defaultMode
    let lesson = Lesson(topicID: "py.print", depth: .full, body: "输出到终端")
    var result = TeachingResult(overview: "中断的概览", lessons: [lesson], topics: .init(matchedIDs: [lesson.id]),
                                status: .structured, completedSections: [.syntax, .topics])
    try app.openHistory(.init(id: UUID(), source: "print(1)", language: "Python", result: result))
    #expect(app.mode == .syntaxOnly && !app.isGenerating)
    #expect(app.session?.followUp("怎么运行？", topicID: nil).relatedExplanation == nil)
    result = TeachingResult(overview: "输出", lessons: [lesson], status: .structured)
    try app.openHistory(.init(id: UUID(), source: "print(1)", language: "Python", result: result))
    #expect(app.mode == .logicAndSyntax && app.session?.visibleLessons == [lesson])
    #expect(!app.isGenerating && app.settings.defaultMode == preferred)
}

@MainActor
@Test(.timeLimit(.minutes(1))) func switchingToSavedModeClearsOnlyFailedTeaching() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let app = try CabyModel(directory: directory, secrets: .debugFile(directory))
    let overview = TeachingResult(overview: "打印数字", status: .structured, completedSections: [.overview])
    try app.openHistory(.init(id: UUID(), source: "print(1)", language: "Python", result: overview))
    #expect(!app.isGenerating && app.mode == .logicOnly)
    app.selectMode(.logicAndSyntax)
    try await waitForTeaching(app)
    #expect(app.failure?.needsSettings == true)
    app.selectMode(.logicOnly)
    #expect(!app.isGenerating && app.failure == nil && app.session?.result == overview)
    app.selectMode(.logicAndSyntax)
    #expect(app.isGeneratingTeaching)
    app.selectMode(.logicOnly)
    try await waitForTeaching(app)
    #expect(app.failure == nil && app.session?.result == overview)
    app.failure = .init("追问失败")
    app.selectMode(.logicOnly)
    #expect(app.failure?.message == "追问失败")
}

@MainActor
@Test func teachingUndoRestoresExplicitRecordsAndClearedTurns() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let app = try CabyModel(directory: directory, secrets: .debugFile(directory))
    let id = try #require(app.knowledge.catalog.topics.first?.id)
    app.page = .result
    app.session = TeachingSession(source: .init(text: "print(1)", origin: .manual))
    app.session?.merge(TeachingResult(lessons: [
        Lesson(topicID: id, depth: .full), Lesson(topicID: "next", depth: .full)
    ], completedSections: [.syntax]))

    let initial = app.knowledge.mastery
    app.selectFamiliarity(.understood, for: id, autoAdvance: true)
    #expect(app.noticeMessage == "已标为已读懂")
    #expect(app.session?.navigation.cardTopicID == nil)
    #expect(app.moveLessonCard(by: 1))
    #expect(app.session?.navigation.cardTopicID == "next")
    app.performNoticeAction()
    try await Task.sleep(for: .milliseconds(300))
    #expect(app.session?.navigation.cardTopicID == id)
    #expect(app.knowledge.mastery == initial)

    try app.updateKnowledge { $0.setMastery(.overrideUnmastered, for: [id]) }
    let overridden = app.knowledge.mastery
    app.selectFamiliarity(.directMastered, for: id)
    #expect(app.knowledge.mastery != overridden)
    app.performNoticeAction()
    #expect(app.knowledge.mastery == overridden)

    _ = app.session?.recordFollowUp("结果是什么？", response: TeachingResult(followup: "1"))
    app.clearFollowUps()
    #expect(app.session?.followups.isEmpty == true)
    app.performNoticeAction()
    #expect(app.session?.followups.first?.answer == "1")
}

@MainActor
@Test func combinedModeKeepsOverviewForCopyAndMapsVisibleSyntaxToSource() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let app = try CabyModel(directory: directory, secrets: .debugFile(directory))
    let call = "print('猫🙂')"
    let source = SourceSnapshot(text: "#!/usr/bin/env python3\n\(call)", origin: .manual)
    let span = try #require(SourceSpan.resolve(.init(quote: call), in: source.text))
    let lesson = Lesson(topicID: "print", depth: .full, spans: [span], body: "调用 print。")
    var session = TeachingSession(source: source)
    session.explanation = try ExplanationSession(source: source, knowledge: app.knowledge, languageHint: "Python")
    session.merge(TeachingResult(overview: "输出一只猫。", lessons: [lesson], topics: .init(matchedIDs: [lesson.id]),
                                 status: .structured, completedSections: [.overview, .syntax, .topics]))
    app.session = session

    let full = try #require(app.fullAnnotation)
    let shown = try #require(app.displayedAnnotation)
    #expect(full.text.contains("输出一只猫") && !shown.text.contains("输出一只猫"))
    #expect(full.text.contains("调用 print") && shown.text.contains("调用 print"))
    #expect(full.restores(source.text) && shown.restores(source.text))
    let range = (shown.text as NSString).range(of: call)
    #expect(session.selectSource(at: range.location, annotation: shown) == lesson.id)
    #expect(session.navigation.highlightedRanges(annotation: shown) == [range])
    #expect(shown.sourceOffset(at: (shown.text as NSString).range(of: "调用 print").location) == nil)
    try app.updateSettings { $0.defaultMode = .logicOnly }
    #expect(app.displayedAnnotation == app.fullAnnotation)
    #expect(app.displayedAnnotation?.text.contains("输出一只猫") == true)
}

@MainActor
@Test(.timeLimit(.minutes(1)), arguments: [true, false])
func cacheEligibilityStartsAtTeachingSubmission(clearAfterSubmission: Bool) async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let app = try CabyModel(directory: directory, secrets: .debugFile(directory))
    let profile = APIProfile(presetID: "fixture", name: "教学", protocolKind: .openAICompatible,
                             baseURL: "https://fixture.invalid", modelID: "test", requiresKey: true)
    try app.addProfile(profile)
    try app.updateSettings {
        $0.defaultMode = .logicOnly
        $0.cacheEnabled = clearAfterSubmission
    }
    let source = SourceSnapshot(text: "print(1)", origin: .manual)
    let explanation = try ExplanationSession(source: source, knowledge: app.knowledge)
    let store = try DataStore(directory: directory)
    app.start(source)
    if clearAfterSubmission { try app.clearCache() }
    else { try app.updateSettings { $0.cacheEnabled = true } }
    try store.cacheResult(
        .init(overview: "新缓存", status: .structured, completedSections: [.overview]),
        for: explanation.cacheKey(for: .overview, profile: profile)
    )
    try await waitForTeaching(app)
    #expect(app.failure?.needsSettings == true)
    #expect(app.session?.overview != "新缓存")
    app.start(source)
    try await waitForTeaching(app)
    #expect(app.failure == nil && app.session?.overview == "新缓存")
}

@MainActor
@Test(.timeLimit(.minutes(1))) func teachingKeepsSubmittedServiceUntilNextRequest() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let app = try CabyModel(directory: directory, secrets: .debugFile(directory))
    try app.updateSettings { $0.defaultMode = .logicOnly }
    let source = SourceSnapshot(text: "print(1)", origin: .manual)
    let explanation = try ExplanationSession(source: source, knowledge: app.knowledge)
    let store = try DataStore(directory: directory)
    for name in ["first", "second"] {
        let profile = APIProfile(presetID: "fixture", name: name, protocolKind: .openAICompatible,
                                 baseURL: "https://fixture.invalid", modelID: name, requiresKey: true)
        try app.addProfile(profile)
        try store.cacheResult(
            .init(overview: name, status: .structured, completedSections: [.overview]),
            for: explanation.cacheKey(for: .overview, profile: profile)
        )
    }
    let second = app.profiles[1]
    try store.cacheResult(
        .init(topics: .init(matchedIDs: []), status: .structured, completedSections: [.syntax, .topics]),
        for: explanation.cacheKey(for: .syntax, profile: second)
    )
    app.start(source)
    app.selectTeachingService(second)
    app.selectMode(.logicAndSyntax)
    try await waitForTeaching(app)
    #expect(app.failure == nil)
    #expect(app.session?.overview == "first")
    #expect(app.session?.missingPartitions(for: .logicAndSyntax) == [])
    app.start(source)
    try await waitForTeaching(app)
    #expect(app.failure == nil)
    #expect(app.session?.overview == "second")

    // 第一个服务只有概览缓存，后续补语法因无凭据失败，已完成的概览仍应进历史。
    app.endSession()
    app.selectMode(.logicOnly)
    app.selectTeachingService(app.profiles[0])
    app.start(source)
    app.selectMode(.logicAndSyntax)
    try await waitForTeaching(app)
    let id = try #require(app.session?.explanation?.id)
    #expect(app.failure?.needsSettings == true && app.session?.overview == "first")
    #expect(try app.history(id: id)?.result.overview == "first")
}

@MainActor
@Test(.timeLimit(.minutes(1)), arguments: [true, false])
func historyWriteFailureDoesNotStopModeCompletion(failBothWrites: Bool) async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let app = try CabyModel(directory: directory, secrets: .debugFile(directory))
    try app.updateSettings { $0.defaultMode = .logicOnly }
    let profile = APIProfile(presetID: "fixture", name: "教学", protocolKind: .openAICompatible,
                             baseURL: "https://fixture.invalid", modelID: "test", requiresKey: true)
    try app.addProfile(profile)
    let source = SourceSnapshot(text: "print(1)", origin: .manual)
    let explanation = try ExplanationSession(source: source, knowledge: app.knowledge)
    let store = try DataStore(directory: directory)
    try store.cacheResult(
        .init(overview: "概览", status: .structured, completedSections: [.overview]),
        for: explanation.cacheKey(for: .overview, profile: profile)
    )
    try store.cacheResult(
        .init(topics: .init(matchedIDs: []), status: .structured, completedSections: [.syntax, .topics]),
        for: explanation.cacheKey(for: .syntax, profile: profile)
    )
    let condition = failBothWrites ? "1" : "json_extract(CAST(NEW.payload AS TEXT), '$.result.topics') IS NULL"
    try store.sqlite.execute("""
        CREATE TRIGGER fail_history BEFORE INSERT ON explanation_history WHEN \(condition)
        BEGIN SELECT RAISE(ABORT, 'history write failed'); END
        """)
    app.start(source)
    app.selectMode(.logicAndSyntax)
    try await waitForTeaching(app)
    #expect(app.failure == nil)
    #expect(app.session?.missingPartitions(for: .logicAndSyntax) == [])
    #expect(app.historyRevision == (failBothWrites ? 0 : 1))
    #expect(try app.history().count == app.historyRevision)
    #expect((app.session?.historyMessage != nil) == failBothWrites)
    try app.updateSettings { $0.historyEnabled = false }
    #expect(app.session?.historyMessage == nil)
}

@MainActor
@Test func teachingServiceSwitchRetriesOnlyWhenNeeded() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let app = try CabyModel(directory: directory, secrets: .debugFile(directory))
    for name in ["a", "b"] {
        try app.addProfile(.init(presetID: "fixture", name: name, protocolKind: .openAICompatible,
                                 baseURL: "https://fixture.invalid", modelID: name, requiresKey: true))
    }
    defer { app.endSession() }
    let source = SourceSnapshot(text: "print(1)", origin: .manual)
    app.session = TeachingSession(source: source)
    app.selectTeachingService(app.profiles[1])
    #expect(app.isGenerating)
    app.selectTeachingService(app.profiles[0])
    #expect(app.isGenerating && app.activeProfile == app.profiles[0])
    app.cancel()

    try app.updateSettings { $0.defaultMode = .logicOnly }
    app.session?.explanation = try ExplanationSession(source: source, knowledge: app.knowledge)
    app.session?.merge(TeachingResult(overview: "打印数字", status: .structured, completedSections: [.overview]))
    app.selectTeachingService(app.profiles[1])
    #expect(!app.isGenerating && app.noticeMessage == "已切换到 b")
    #expect(app.session?.overview == "打印数字")
    app.performNoticeAction()
    #expect(app.isGenerating && app.noticeMessage == nil)
    app.cancel()
    app.failure = .init("追问失败")
    app.selectTeachingService(app.profiles[0])
    #expect(!app.isGenerating && app.session?.overview == "打印数字")
    try app.updateSettings { $0.defaultMode = .logicAndSyntax }
    app.cancel()
    app.selectTeachingService(app.profiles[1])
    #expect(app.isGenerating && app.session?.overview == "打印数字")
}
