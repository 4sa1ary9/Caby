import Foundation
import Testing
@testable import CabyCore

@Test func currentCodeMergesAdjacentLinesAndRemapsHighlightsAfterDedenting() throws {
    let source = [
        "if ready:", "    name = '🐈'", "        use(name)", "skip",
        "    print(name)", "skipAgain", "    done(name)", "skipMore", "    last(name)",
    ].joined(separator: "\r\n")
    let quotes = ["'🐈'\r\n        use", "print", "done", "last"]
    let spans = try quotes.map { try #require(SourceSpan.resolve(.init(quote: $0), in: source)) }
    let snippet = try #require(LessonCode.current(in: source, spans: spans))

    #expect(snippet.text == "name = '🐈'\n    use(name)\n⋯\nprint(name)\n⋯\ndone(name)")
    let displayed = snippet.text as NSString
    #expect(snippet.highlightedRanges.map { displayed.substring(with: $0) } == ["'🐈'", "    use", "print", "done"])
}

@Test func currentCodeKeepsOnlyEightLines() throws {
    let source = (0..<12).map { "\tline\($0)" }.joined(separator: "\n")
    let span = try #require(SourceSpan.resolve(.init(quote: source), in: source))
    let snippet = try #require(LessonCode.current(in: source, spans: [span]))

    #expect(snippet.text == (0..<8).map { "line\($0)" }.joined(separator: "\n"))
}

@Test func extractsClosedTrailingExamplesWithOrWithoutHeading() throws {
    for heading in ["最小示例：\n", "**最小示例**：\n", "#### 最小示例\n", ""] {
        let body = "    保留正文缩进\n\n\(heading)\n```python\nprint(1)\n```\n"
        let example = try #require(LessonCode.extractExample(from: body))
        #expect(example.body == "    保留正文缩进")
        #expect(example.text == "print(1)")
        #expect(example.language == "python")
    }
    let unlabeled = try #require(LessonCode.extractExample(from: "正文\n~~~\nprint(1)\n~~~"))
    #expect(unlabeled.language == nil)
}

@Test func extractsTitledExampleBeforeNotesAndKeepsOtherFences() throws {
    let before = "原文写法\n```python\nold()\n```"
    let after = "缩进与作用域提示：保持当前缩进。\n\n    保留说明缩进"
    let body = "\(before)\n\n**最小示例**：\n\n```python\nnew()\n```\n\n\n\(after)\n"
    let example = try #require(LessonCode.extractExample(from: body))

    #expect(example.text == "new()")
    #expect(example.body == "\(before)\n\n\(after)")
}

@Test func extractsSingleUntitledExampleBeforeNotes() throws {
    let body = "正文\n```python\nprint(1)\n```\n\n补充说明"
    let example = try #require(LessonCode.extractExample(from: body))

    #expect(example.text == "print(1)")
    #expect(example.body == "正文\n\n补充说明")
}

@Test func leavesIncompleteOrAmbiguousExamplesInLessonMarkdown() {
    #expect(LessonCode.extractExample(from: "正文\n最小示例：\n```python\nprint(1)") == nil)
    #expect(LessonCode.extractExample(from: "正文\n````python\nprint(1)\n```") == nil)
    let single = "正文\n```python\nprint(1)\n```"
    #expect(LessonCode.extractExample(from: single + "\n**当前作用**：运行函数。") == nil)
    #expect(LessonCode.extractExample(from: single + "\n```python\nprint(2)\n```") == nil)
}
