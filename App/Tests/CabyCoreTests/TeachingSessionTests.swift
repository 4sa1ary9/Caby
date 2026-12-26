import Foundation
import Testing
@testable import CabyCore

private let source = SourceSnapshot(text: "x = [i for i in items]", origin: .manual)

@Test func replacingSessionDropsAllPreviousState() {
    var session = TeachingSession(source: source)
    session.context = CapturedContext(origin: .disabled, prompt: nil, lines: nil)
    session.merge(TeachingResult(lessons: [Lesson(topicID: "py.comp", depth: .full)], completedSections: [.syntax]))
    session.live = TeachingResult(overview: "流式")
    session.locate("py.comp")
    _ = session.recordFollowUp("为什么？", response: TeachingResult(followup: "因为。"))
    _ = session.recordExpansion(of: "py.loop", from: TeachingResult(lessons: [Lesson(topicID: "py.loop", depth: .full)]))
    session.cacheMessage = "读取教学缓存失败"

    session = TeachingSession(source: SourceSnapshot(text: "print(1)", origin: .manual))
    #expect(session.source.text == "print(1)")
    #expect(session.context == nil && session.explanation == nil && session.cacheMessage == nil)
    #expect(session.result == TeachingResult() && session.live == TeachingResult())
    #expect(session.navigation == TeachingNavigation())
    #expect(session.extraLessons.isEmpty && session.followups.isEmpty)
}

@Test func missingPartitionsDecideContinueOrRegenerate() {
    var session = TeachingSession(source: source)
    #expect(session.retryTitle(in: .logicAndSyntax) == "重试")
    #expect(session.missingPartitions(for: .logicAndSyntax) == [.overview, .syntax])
    #expect(!session.regenerates(in: .logicAndSyntax))

    session.merge(TeachingResult(overview: "构造列表。", status: .structured, completedSections: [.overview]))
    #expect(session.missingPartitions(for: .logicAndSyntax) == [.syntax])
    #expect(session.missingPartitions(for: .logicOnly).isEmpty)
    #expect(session.retryTitle(in: .logicOnly) == "重新生成")
    #expect(session.retryTitle(in: .logicAndSyntax) == "继续生成")
    #expect(session.retryTitle(in: .syntaxOnly) == "重试")
    #expect(!session.regenerates(in: .logicAndSyntax))
    #expect(session.regenerates(in: .logicOnly))

    _ = session.recordExpansion(of: "py.loop", from: TeachingResult(lessons: [Lesson(topicID: "py.loop", depth: .full)]))
    session.discardResult()
    #expect(session.missingPartitions(for: .logicOnly) == [.overview])
    #expect(session.extraLessons.isEmpty)

    session.merge(TeachingResult(markdownFallback: "纯文本", status: .unstructured))
    #expect(session.retryTitle(in: .logicOnly) == "重试")
    #expect(session.missingPartitions(for: .logicOnly) == [.overview])
    #expect(session.regenerates(in: .logicOnly))
}

@Test func retriesNeverJoinSyntaxAndTopicsFromDifferentResponses() {
    var session = TeachingSession(source: source)
    let lesson = Lesson(topicID: "py.comp", depth: .full, body: "列表推导式")
    let topics = TopicMatches(matchedIDs: [lesson.id])
    session.merge(TeachingResult(overview: "构造列表。", status: .structured, completedSections: [.overview]))
    session.merge(TeachingResult(lessons: [lesson], completedSections: [.syntax]))
    #expect(session.retryTitle(in: .syntaxOnly) == "重试")
    #expect(session.missingPartitions(for: .logicAndSyntax) == [.syntax])
    session.merge(TeachingResult(topics: topics, completedSections: [.topics]))
    #expect(!session.regenerates(in: .logicAndSyntax))
    #expect(session.result.partition(.syntax) == nil)
    #expect(session.missingPartitions(for: .logicAndSyntax) == [.syntax])
    #expect(session.overview == "构造列表。")
    session.merge(TeachingResult(lessons: [lesson], topics: topics, status: .structured, completedSections: [.syntax, .topics]))
    #expect(session.missingPartitions(for: .logicAndSyntax).isEmpty)
    #expect(session.visibleLessons == [lesson] && session.overview == "构造列表。")
}

@Test func regeneratingTeachingResetsCollectedCandidatesWithoutEditingHistory() {
    var session = TeachingSession(source: source)
    let candidate = DiscoveredTopic(candidateID: "1", track: "python", name: "生成器",
                                    aliases: [], sourceReferences: [.init(quote: "for")])
    let topics = TopicMatches(matchedIDs: [], discovered: [candidate])
    let lesson = Lesson(topicID: "py.loop", depth: .full, spans: [.init(location: 7, length: 3, startLine: 1, endLine: 1)])
    let answer = TeachingResult(lessons: [lesson], topics: topics, status: .structured, completedSections: [.syntax, .topics])
    session.merge(answer)
    session.recordCollection(candidate)
    session.merge(answer)
    #expect(session.pendingDiscoveries.isEmpty && session.result.topics == topics)
    session.locate(lesson.id)
    session.advanceAfterFamiliarity(from: lesson.id, isGenerating: false)
    #expect(session.navigation.showsCompletionCard && !session.navigation.selectedSpans.isEmpty)
    session.discardResult()
    #expect(session.navigation.cardTopicID == lesson.id && !session.navigation.showsCompletionCard)
    #expect(session.navigation.selectedTopicIDs.isEmpty && session.navigation.selectedSpans.isEmpty)
    session.merge(answer)
    #expect(session.pendingDiscoveries == [candidate])
}

@Test func visibleLessonsPreferStreamUntilSyntaxCommits() {
    var session = TeachingSession(source: source)
    let streamed = [Lesson(topicID: "a", depth: .full), Lesson(topicID: "b", depth: .full)]
    session.live = TeachingResult(overview: "流式概览", lessons: streamed)
    #expect(session.visibleLessons.map(\.id) == ["a", "b"])
    #expect(session.overview == "流式概览")
    let moved = session.moveCard(by: 1)
    #expect(moved)
    #expect(session.navigation.cardTopicID == "b")
    session.advanceAfterFamiliarity(from: "b", isGenerating: true)
    #expect(session.navigation.cardTopicID == "b" && !session.navigation.showsCompletionCard)

    session.merge(TeachingResult(overview: "概览", lessons: [Lesson(topicID: "c", depth: .full)], completedSections: [.overview, .syntax]))
    #expect(session.visibleLessons.map(\.id) == ["c"])
    session.live = TeachingResult()
    #expect(session.overview == "概览")
    session.advanceAfterFamiliarity(from: "c", isGenerating: true)
    #expect(!session.navigation.showsCompletionCard)
    session.advanceAfterFamiliarity(from: "c", isGenerating: false)
    #expect(session.navigation.showsCompletionCard)
}

@Test func followUpCarriesRelatedExplanationAndRecentTurns() {
    var session = TeachingSession(source: source)
    session.merge(TeachingResult(
        overview: "整体逻辑", lessons: [Lesson(topicID: "py.comp", depth: .full, body: "推导式讲解")],
        completedSections: [.overview, .syntax]
    ))
    _ = session.recordExpansion(
        of: "py.loop", from: TeachingResult(lessons: [Lesson(topicID: "py.loop", depth: .full, body: "循环讲解")])
    )

    #expect(session.followUp("q", topicID: "py.comp").relatedExplanation == "推导式讲解")
    #expect(session.followUp("q", topicID: "py.loop").relatedExplanation == "循环讲解")
    #expect(session.followUp("q", topicID: nil).relatedExplanation == "整体逻辑")
    #expect(session.followUp("q", topicID: "unknown").relatedExplanation == "整体逻辑")

    let emptyRecorded = session.recordFollowUp("空", response: TeachingResult(followup: ""))
    let fallbackRecorded = session.recordFollowUp("纯文本？", response: TeachingResult(markdownFallback: "纯文本回答"))
    #expect(!emptyRecorded && fallbackRecorded)
    #expect(session.followUp("下一问", topicID: nil).recentTurns == [.init(question: "纯文本？", answer: "纯文本回答")])
    session.clearFollowUps()
    #expect(session.followups.isEmpty)
}

@Test func failedSyntaxKeepsVerifiedOverviewAnnotation() throws {
    let knowledge = KnowledgeData(catalog: Curriculum(tracks: [], topics: []))
    var session = TeachingSession(source: source)
    session.explanation = try ExplanationSession(source: source, knowledge: knowledge, languageHint: "Python")
    let overview = TeachingResult(overview: "构造列表。", status: .structured, completedSections: [.overview])
    session.merge(overview)
    let code = try #require(session.annotation(in: .logicOnly))
    #expect(code.text.contains("构造列表"))
    session.merge(.init(status: .invalid))
    #expect(session.result == overview && session.annotation(in: .logicOnly) == code)
    let lesson = Lesson(topicID: "py.comp", depth: .full, body: "推导式")
    session.merge(.init(lessons: [lesson], completedSections: [.syntax]))
    #expect(session.annotation(in: .logicOnly) == code)
    #expect(session.annotation(in: .logicAndSyntax) == nil)
    #expect(session.visibleLessons == [lesson])
    session.merge(.init(markdownFallback: "语法说明", status: .unstructured))
    #expect(session.markdownFallback(in: .logicOnly) == nil)
    #expect(session.markdownFallback(in: .logicAndSyntax) == "语法说明")
    let previous = session
    session.discardResult()
    #expect(session.annotation(in: .logicOnly) == nil)
    let restored = session.restorePreviousResult(from: previous)
    #expect(restored)
    #expect(session.annotation(in: .logicOnly) == code)
    session.merge(.init(lessons: [lesson], topics: .init(matchedIDs: [lesson.id]),
                        status: .structured, completedSections: [.syntax, .topics]))
    #expect(session.annotation(in: .logicAndSyntax) != nil && session.markdownFallback(in: .logicAndSyntax) == nil)
}

@Test func historyKeepsOnlyCompleteTeachingPartitionsAfterModeChanges() throws {
    let knowledge = KnowledgeData(catalog: Curriculum(tracks: [], topics: []))
    var session = TeachingSession(source: source)
    session.explanation = try ExplanationSession(source: source, knowledge: knowledge)
    let lesson = Lesson(topicID: "py.comp", depth: .full, body: "推导式")
    let overview = TeachingResult(overview: "构造列表。", status: .structured, completedSections: [.overview])
    session.merge(TeachingResult(lessons: [lesson], completedSections: [.syntax]))
    session.merge(overview)
    #expect(session.historyEntry()?.result == overview)
    #expect(session.visibleLessons == [lesson])

    session.discardResult()
    let syntax = TeachingResult(lessons: [lesson], topics: TopicMatches(matchedIDs: [lesson.id]),
                                status: .structured, completedSections: [.syntax, .topics])
    session.merge(TeachingResult(overview: "未收到结尾"))
    session.merge(syntax)
    #expect(session.historyEntry()?.result == syntax)
    #expect(session.overview == "未收到结尾")
}

@Test func unexpandedTopicsAndHistoryFollowExplanation() throws {
    let ids = ["py.new", "py.understood", "py.familiar", "py.mastered"]
    var knowledge = KnowledgeData(catalog: Curriculum(
        version: 1, tracks: [.init(id: "python", name: "Python")],
        topics: ids.map { .init(id: $0, trackID: "python", name: $0) }, concepts: [], defaultSyncConceptIDs: []
    ))
    knowledge.mastery = [
        .init(topicID: "py.understood", state: .understood),
        .init(topicID: "py.familiar", state: .familiar),
        .init(topicID: "py.mastered", state: .directMastered),
    ]
    let topics = TopicMatches(matchedIDs: ids)
    var session = TeachingSession(source: source)
    #expect(session.unexpandedTopicIDs(in: topics).isEmpty)

    session.explanation = try ExplanationSession(source: source, knowledge: knowledge)
    session.merge(TeachingResult(
        lessons: [Lesson(topicID: "py.new", depth: .full), Lesson(topicID: "py.familiar", depth: .brief)],
        topics: topics, completedSections: [.syntax, .topics]
    ))
    #expect(session.unexpandedTopicIDs(in: topics) == ["py.understood"])
    let groups = session.topicGroups(in: topics)
    #expect(groups.actionable == ["py.new", "py.familiar"])
    #expect(groups.unexpanded == ["py.understood"] && groups.skipped == ["py.mastered"])
    #expect(session.historyEntry() == nil)

    session.merge(TeachingResult(overview: "构造列表。", status: .structured, completedSections: [.overview]))
    let entry = try #require(session.historyEntry())
    #expect(entry.id == session.explanation?.id)
    #expect(entry.source == source.text)
    #expect(entry.result == session.result)
    knowledge.setMastery(.directMastered, for: ["py.new"])
    let reopened = try TeachingSession(history: entry, knowledge: knowledge)
    let reopenedGroups = reopened.topicGroups(in: topics)
    #expect(reopenedGroups.skipped == ["py.mastered"])
    #expect(reopenedGroups.actionable.contains("py.new"))
}
