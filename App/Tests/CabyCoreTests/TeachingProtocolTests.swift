import Foundation
import Testing
@testable import CabyCore

@Test func streamPreservesFencedMarkersAndHidesMetadataAcrossChunks() throws {
    let source = "🌱 \r\nlet a = 1\r\nlet a = 1"
    let response = ##"""
    <<<OVERVIEW>>>
    定义变量。
    <<<SYNTAX>>>
    <<<LESSON>>>
    {"topic_id":"binding","depth":"full","source_refs":[{"quote":"let a","start_line":3}]}
    <<<BODY>>>
    常量绑定。

    ```text
    <<<TOPICS>>>
    <<<END_LESSON>>>
    ```
    \<<<END>>>
    <<<END_LESSON>>>
    <<<TOPICS>>>
    {"matched_ids":["binding","literal"],"source_refs":{"literal":[{"quote":"= 1","start_line":3}],"invented":[{"quote":"= 1"}]},"discovered":[{"candidate_id":"new","track":"general","name":"数值字面量","aliases":[],"source_refs":[{"quote":"= 1"}]}]}
    <<<END>>>
    """##.replacingOccurrences(of: "\n", with: "\r\n")

    var parser = StructuredStreamParser(
        source: source, requestedSections: TeachingMode.logicAndSyntax.sections,
        depthByTopicID: ["binding": .full, "literal": .skip]
    )
    let events = response.unicodeScalars.flatMap { parser.append(String($0)) }
    let result = parser.finish(providerCompleted: true)

    #expect(result.status == .structured)
    #expect(result.completedSections == TeachingMode.logicAndSyntax.sections)
    #expect(result.overview == "定义变量。")
    let lesson = try #require(result.lessons.first)
    let span = try #require(lesson.spans.first)
    #expect(span.startLine == 3)
    #expect(span.location == "🌱 \r\nlet a = 1\r\n".utf16.count)
    #expect(lesson.body.contains("<<<END_LESSON>>>"))
    #expect(lesson.body.hasSuffix("<<<END>>>"))
    #expect(result.topics?.matchedIDs == ["binding", "literal"])
    #expect(result.topics?.matchedReferences == ["literal": [.init(quote: "= 1", startLine: 3)]])
    #expect(result.topics?.discovered.map(\.name) == ["数值字面量"])
    #expect(events.contains(.sectionCompleted(.overview)))
    #expect(events.contains { event in
        if case let .lessonStarted(lesson) = event { return lesson.topicID == "binding" }
        return false
    })
    #expect(!events.contains { event in
        if case let .textDelta(_, _, text) = event {
            return text.contains("topic_id") || text.contains("matched_ids")
        }
        return false
    })
}

@Test func knownTopicsAndDepthAreValidatedBeforeStreaming() {
    let response = #"""
    <<<SYNTAX>>>
    <<<LESSON>>>
    {"topic_id":"learned","depth":"full","source_refs":[{"quote":"let"}]}
    <<<BODY>>>
    掌握的内容。
    <<<END_LESSON>>>
    <<<LESSON>>>
    {"topic_id":"derived","depth":"full","source_refs":[{"quote":"let"}]}
    <<<BODY>>>
    深度错误。
    <<<END_LESSON>>>
    <<<LESSON>>>
    {"topic_id":"unknown","depth":"full","source_refs":[{"quote":"let"}]}
    <<<BODY>>>
    未知目录 ID。
    <<<END_LESSON>>>
    <<<TOPICS>>>
    {"matched_ids":["learned","derived","unknown"],"discovered":[]}
    <<<END>>>
    """#
    var parser = StructuredStreamParser(
        source: "let x = 1", requestedSections: TeachingMode.syntaxOnly.sections,
        depthByTopicID: ["learned": .skip, "derived": .brief]
    )
    let events = parser.append(response)
    let result = parser.finish(providerCompleted: true)

    #expect(events.isEmpty)
    #expect(result.status == .partial)
    #expect(result.lessons.isEmpty)
    #expect(result.topics?.matchedIDs == ["learned", "derived"])
    #expect(result.completedSections.isEmpty)
}

@Test func validatedTopicReferencesFillOnlyMissingLessonSpans() throws {
    let source = "let x = 1\nlet y = x + 1"
    let response = #"""
    <<<SYNTAX>>>
    <<<LESSON>>>
    {"topic_id":"fallback","depth":"full","source_refs":[{"quote":"let"}]}
    <<<BODY>>>
    使用常量。
    <<<END_LESSON>>>
    <<<LESSON>>>
    {"topic_id":"direct","depth":"full","source_refs":[{"quote":"let x"}]}
    <<<BODY>>>
    定义常量。
    <<<END_LESSON>>>
    <<<TOPICS>>>
    {"matched_ids":["fallback","direct"],"discovered":[],"source_refs":{"fallback":[{"quote":"x + 1","start_line":1}],"direct":[{"quote":"let y"}]}}
    <<<END>>>

    """#
    var parser = StructuredStreamParser(
        source: source, requestedSections: TeachingMode.syntaxOnly.sections,
        depthByTopicID: ["fallback": .full, "direct": .full]
    )
    var preview = TeachingResult()
    parser.append(response).forEach { preview.apply($0) }
    let result = parser.finish(providerCompleted: true)
    let fallback = try #require(SourceSpan.resolve(.init(quote: "x + 1"), in: source))
    let direct = try #require(SourceSpan.resolve(.init(quote: "let x"), in: source))

    #expect(result.status == .structured)
    #expect(result.lessons.map(\.spans) == [[fallback], [direct]])
    #expect(preview.lessons.map(\.spans) == [[fallback], [direct]])
}

@Test func forcedLessonAllowsTemporaryFullExplanation() {
    let response = #"""
    <<<SYNTAX>>>
    <<<LESSON>>>
    {"topic_id":"learned","depth":"full","source_refs":[{"quote":"let"}]}
    <<<BODY>>>
    临时解释。
    <<<END_LESSON>>>
    <<<TOPICS>>>
    {"matched_ids":["learned"],"discovered":[]}
    <<<END>>>
    """#
    var parser = StructuredStreamParser(
        source: "let x = 1", requestedSections: TeachingMode.syntaxOnly.sections,
        depthByTopicID: ["learned": .skip], forceExplainTopicIDs: ["learned"]
    )
    _ = parser.append(response)
    let result = parser.finish(providerCompleted: true)

    #expect(result.status == .structured)
    #expect(result.lessons.map(\.depth) == [.full])
}

@Test func protocolAndProviderMustBothFinishAndPlainMarkdownCanFallback() {
    var cutoff = StructuredStreamParser(source: "x", requestedSections: [.overview], depthByTopicID: [:])
    _ = cutoff.append("<<<OVERVIEW>>>\n定义变量。\n<<<END>>>")
    let partial = cutoff.finish(providerCompleted: false)
    #expect(partial.status == .partial)
    #expect(partial.overview == "定义变量。")

    var missingEnd = StructuredStreamParser(source: "x", requestedSections: [.overview], depthByTopicID: [:])
    _ = missingEnd.append("<<<OVERVIEW>>>\n定义变量。")
    let truncated = missingEnd.finish(providerCompleted: true)
    #expect(truncated.status == .partial)
    #expect(truncated.completedSections.isEmpty)

    var fallback = StructuredStreamParser(source: "x", requestedSections: [.overview], depthByTopicID: [:])
    _ = fallback.append("**定义变量。**")
    let unstructured = fallback.finish(providerCompleted: true)
    #expect(unstructured.status == .unstructured)
    #expect(unstructured.markdownFallback == "**定义变量。**")

    var invalid = StructuredStreamParser(source: "x", requestedSections: [.overview], depthByTopicID: [:])
    _ = invalid.append(#"{"matched_ids":["test"],"discovered":[]}"#)
    #expect(invalid.finish(providerCompleted: true).status == .invalid)
    #expect(invalid.result.markdownFallback == nil)
}

@Test func repeatedSectionsAreQuarantined() {
    var parser = StructuredStreamParser(source: "x", requestedSections: [.overview], depthByTopicID: [:])
    let events = parser.append("<<<OVERVIEW>>>\n第一次\n<<<OVERVIEW>>>\n第二次\n<<<END>>>")
    let result = parser.finish(providerCompleted: true)
    #expect(result.status == .partial)
    #expect(result.overview == "第一次")
    #expect(!events.contains(.textDelta(section: .overview, topicID: nil, text: "第二次\n")))
}

@Test func normalProseStreamsBeforeItsNextNewline() {
    var parser = StructuredStreamParser(source: "x", requestedSections: [.overview], depthByTopicID: [:])
    #expect(parser.append("<<<OVERVIEW>>>\n变") == [.textDelta(section: .overview, topicID: nil, text: "变")])
    #expect(parser.append("量\n<<<EN") == [.textDelta(section: .overview, topicID: nil, text: "量\n")])
    #expect(parser.append("D>>>").isEmpty)
    #expect(parser.finish(providerCompleted: true).overview == "变量")

    var carriage = StructuredStreamParser(source: "x", requestedSections: [.overview], depthByTopicID: [:])
    #expect(carriage.append("<<<OVERVIEW>>>\r").isEmpty)
    #expect(carriage.append("正文") == [.textDelta(section: .overview, topicID: nil, text: "正文")])
    _ = carriage.append("\r<<<END>>>")
    #expect(carriage.finish(providerCompleted: true).status == .structured)
}

@Test func sourceQuotesRequireExactTextAndDisambiguation() throws {
    let source = "👨‍👩‍👧\r\nx\r\nx\n\u{0065}\u{0301}"
    #expect(SourceSpan.resolve(.init(quote: "x"), in: source) == nil)
    #expect(SourceSpan.resolve(.init(quote: "x", startLine: 2, occurrence: 2), in: source) == nil)
    #expect(SourceSpan.resolve(.init(quote: "x", occurrence: 2), in: source)?.startLine == 3)
    #expect(SourceSpan.resolve(.init(quote: "é"), in: source) == nil)
    #expect(SourceSpan.resolve(.init(quote: "aa"), in: "aaa") == nil)
    let span = try #require(SourceSpan.resolve(.init(quote: "x\r\nx", startLine: 2, endLine: 3), in: source))
    let range = try #require(span.range(in: source))
    #expect(source[range] == "x\r\nx")
    #expect(SourceSpan.resolve(.init(quote: "x\r\nx", startLine: 0, endLine: 2, occurrence: 1), in: source) == span)
    #expect(SourceSpan.resolve(.init(quote: "x\r\nx", startLine: 1, occurrence: 2), in: source) == nil)
    #expect(SourceSpan.resolve(.init(quote: "x", startLine: 1), in: source) == nil)
}

@Test func promptCarriesExactSourceAndRequestedSectionsWithoutDisabledContext() throws {
    let source = "  \r\n</lesson_input>\n<<<TOPICS>>>  "
    let learner = PromptLearner(role: "后端开发", tags: ["并发"], primaryLanguages: ["Go"])
    let prompt = try PromptBuilder.build(.init(
        source: source, requestedSections: TeachingMode.logicOnly.sections, language: "Python",
        learner: learner, teachingLanguage: "English"
    ))
    #expect(prompt.system.contains("不要列举、汇总或解释语言语法特性与 catalog 知识点"))
    let data = Data(prompt.user.split(separator: "\n")[4].utf8)
    let payload = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    #expect(payload["source"] as? String == source)
    #expect(payload["teachingLanguage"] as? String == "English")
    #expect(payload["requestedSections"] as? [String] == ["OVERVIEW"])
    #expect(payload["context"] == nil)
    #expect(prompt.user.components(separatedBy: "</lesson_input>").count == 2)
    #expect(prompt.user.contains("后端开发"))
}

@Test func promptScopesForcedTopicsAndBoundsFollowUpHistory() throws {
    let forced = PromptTopic(id: "python.slice", trackID: "python", name: "切片", familiarity: .mastered)
    let brief = PromptTopic(id: "python.loop", trackID: "python", name: "循环", familiarity: .familiar)
    let prompt = try PromptBuilder.build(.init(
        source: "items[1:]", requestedSections: TeachingMode.syntaxOnly.sections,
        topics: [forced, brief], forceExplainTopicIDs: [forced.id],
        authorizedContext: .init(text: "items = []", fileOrWindowName: "demo.py")
    ))
    #expect(prompt.depthByTopicID == [forced.id: .skip])
    #expect(prompt.forceExplainTopicIDs == [forced.id])
    #expect(prompt.user.contains("demo.py"))
    #expect(!prompt.user.contains(brief.id))

    let followUp = try PromptBuilder.build(.init(
        source: "items[1:]", requestedSections: [.followup],
        followUp: .init(question: "从哪里开始？", topicID: forced.id, recentTurns: [
            .init(question: "过旧的问题", answer: "过旧的答案"),
            .init(question: "上一个问题", answer: "上一个答案"),
            .init(question: "最近的问题", answer: "最近的答案")
        ])
    ))
    #expect(followUp.user.contains("最近的问题"))
    #expect(!followUp.user.contains("过旧的问题"))
    #expect(throws: PromptBuilder.BuildError.invalidSections) {
        try PromptBuilder.build(.init(source: "items[1:]", requestedSections: [.syntax]))
    }
}
