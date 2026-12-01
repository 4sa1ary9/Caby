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
