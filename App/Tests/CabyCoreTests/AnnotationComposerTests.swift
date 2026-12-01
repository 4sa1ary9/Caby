import Foundation
import Testing
@testable import CabyCore

@Test func annotationsPreserveSourceAndSensitiveHeaders() {
    let source = "#!/usr/bin/env python3\r\n# coding: utf-8\r\nname = '猫'\r\nprint(name)\n"
    let span = SourceSpan.resolve(.init(quote: "print(name)"), in: source)!
    let result = TeachingResult(
        overview: "打印名字。", lessons: [.init(topicID: "call", depth: .full, spans: [span], body: "调用 print。")],
        status: .structured
    )
    let output = AnnotationComposer.compose(source: source, language: .python, mode: .logicAndSyntax, result: result)
    #expect(output.text.hasPrefix("#!/usr/bin/env python3\r\n# coding: utf-8\r\n# 打印名字。\r\n"))
    #expect(output.text.contains("# 调用 print。\r\nprint(name)"))
    #expect(output.restores(source))
}

@Test func heredocAndUnknownFormatsAvoidInvalidInlineComments() {
    let shell = "cat <<'END'\nlet answer = 42\nEND"
    let lesson = Lesson(
        topicID: "here", depth: .full,
        spans: [SourceSpan.resolve(.init(quote: "let answer"), in: shell)!], body: "传入普通文字。"
    )
    let result = TeachingResult(lessons: [lesson], status: .structured)
    let output = AnnotationComposer.compose(source: shell, language: .shell, mode: .syntaxOnly, result: result)
    #expect(output.text == "# 传入普通文字。\n" + shell)
    #expect(output.restores(shell))
    let json = AnnotationComposer.compose(source: "{\"x\": 1}", language: .json, mode: .syntaxOnly, result: result)
    #expect(json.warning != nil)
    #expect(json.insertions.isEmpty)
}


@Test func mapsUTF16CodeRangesAcrossInsertedUnicodeComments() throws {
    let source = "#!/usr/bin/env python3\r\nname = '猫🙂'\r\nprint(name)"
    let printCall = try #require(SourceSpan.resolve(.init(quote: "print(name)"), in: source))
    let crossing = (source as NSString).range(of: "'猫🙂'\r\nprint(name)")
    let lesson = Lesson(topicID: "call", depth: .full, spans: [printCall], body: "调用 🐈 print。")
    let result = TeachingResult(overview: "打印名字。", lessons: [lesson], status: .structured)
    let output = AnnotationComposer.compose(source: source, language: .python, mode: .logicAndSyntax, result: result)
    let annotated = output.text as NSString
    let animal = annotated.range(of: "'猫🙂'\r\n")
    let call = annotated.range(of: "print(name)")
    let comment = annotated.range(of: "调用 🐈 print。")

    #expect(output.insertions.count == 2)
    #expect(output.restores(source))
    #expect(output.annotatedRanges(for: printCall.nsRange) == [call])
    #expect(output.annotatedRanges(for: crossing) == [animal, call])
    #expect(output.sourceOffset(at: animal.location + 2) == crossing.location + 2)
    #expect(output.sourceOffset(at: call.location) == printCall.location)
    #expect(output.sourceOffset(at: comment.location) == nil)
    #expect(output.sourceOffset(at: annotated.length) == nil)
}

@Test func structuredLessonHeadingsDoNotReplaceCodeAnnotations() {
    let body = """
        #### Syntax
        Use a list comprehension.

        **In this code**: It doubles each value.

        ```python
        [x * 2 for x in values]
        ```
        """
    let source = "result = [x * 2 for x in values]"
    let lesson = Lesson(topicID: "example", depth: .full, body: body)
    let result = TeachingResult(lessons: [lesson], status: .structured)
    let output = AnnotationComposer.compose(source: source, language: .python, mode: .syntaxOnly, result: result)
    #expect(output.text.hasPrefix("# Use a list comprehension.\n# It doubles each value.\n"))
    #expect(output.restores(source))
}
