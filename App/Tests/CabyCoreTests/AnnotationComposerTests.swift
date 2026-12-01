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
    let source = "{\"x\": 1}"
    for language in [SnippetLanguage.json, .unknown] {
        let output = AnnotationComposer.compose(source: source, language: language, mode: .syntaxOnly, result: result)
        #expect(output.warning == nil)
        #expect(output.insertions.isEmpty)
        #expect(output.restores(source))
    }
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
    #expect(output.text.hasPrefix("# Use a list comprehension.\nresult ="))
    #expect(output.restores(source))
}

@Test func placesConciseAnnotationsAfterBalancedExpressions() throws {
    let fixtures: [(SnippetLanguage, String, String, String)] = [
        (.python, """
            def example():
                values = [step(1), step(2)]
                folded = (
                    combine(values)
                )
                print(folded)
            """, "print(folded)", "    # 展示结果。\n    print(folded)"),
        (.cpp, """
            int main() {
                auto value = sum(
                    one, two
                );
                /* 这里的 ) 和 [ 不改变括号状态。 */
                auto square = pow(value, 2);
            }
            """, "auto square", "    // 展示结果。\n    auto square"),
        (.typescript, """
            function format(names: string[]) {
                const values = names.map(
                    name => ({ label: name })
                );
                return values.filter(Boolean);
            }
            """, "return values", "    // 展示结果。\n    return values")
    ]

    for (language, source, quote, expected) in fixtures {
        let span = try #require(SourceSpan.resolve(.init(quote: quote), in: source))
        let lesson = Lesson(topicID: "summary", depth: .full, spans: [span], body: "**展示结果**。详细教学保留在卡片中。")
        let result = TeachingResult(lessons: [lesson], status: .structured)
        let output = AnnotationComposer.compose(source: source, language: language, mode: .syntaxOnly, result: result)
        #expect(output.text.contains(expected))
        #expect(!output.text.contains("详细教学"))
        #expect(output.warning == nil)
        #expect(output.restores(source))
    }

    let source = "print(value)"
    let span = try #require(SourceSpan.resolve(.init(quote: source), in: source))
    let lesson = Lesson(topicID: "long", depth: .full, spans: [span], title: "**标题**", body: String(repeating: "长", count: 120))
    let output = AnnotationComposer.compose(
        source: source, language: .python, mode: .syntaxOnly,
        result: TeachingResult(lessons: [lesson], status: .structured)
    )
    let comment = try #require(output.text.split(separator: "\n").first)
    #expect(comment.dropFirst(2).count == 70)
    #expect(comment.hasPrefix("# 标题："))
    #expect(comment.hasSuffix("…"))
    #expect(output.restores(source))
}

@Test func protectsMultilineLiteralsAndContinuations() throws {
    let tripleQuote = "\"\"\""
    let fixtures: [(SnippetLanguage, String, String, String, String)] = [
        (.python, [
            "body = " + tripleQuote,
            "triple string content",
            tripleQuote,
            #"total = 1 + \"#,
            "    42",
            "print(total)"
        ].joined(separator: "\n"), "triple string content", "    42", "print(total)"),
        (.cpp, [
            "int main() {",
            #"#define VALUE(x) (x + \"#,
            "        42)",
            "    /*",
            "       block comment content",
            "    */",
            "    return VALUE(1);",
            "}"
        ].joined(separator: "\n"), "42)", "block comment content", "return VALUE"),
        (.typescript, """
            function format() {
                const greeting = `alpha ${`nested`}
                template text
                last line`;
                const values = combine(
                    namedValue,
                );
                return greeting;
            }
            """, "template text", "namedValue", "return greeting")
    ]

    for (language, source, firstProtected, secondProtected, safe) in fixtures {
        let spans = try [firstProtected, secondProtected, safe].map {
            try #require(SourceSpan.resolve(.init(quote: $0), in: source))
        }
        let lessons = zip(spans, ["保护一。", "保护二。", "按行插入。"]).enumerated().map { index, pair in
            Lesson(topicID: String(index), depth: .full, spans: [pair.0], body: pair.1)
        }
        let output = AnnotationComposer.compose(
            source: source, language: language, mode: .syntaxOnly,
            result: TeachingResult(lessons: lessons, status: .structured)
        )
        let marker = language == .python ? "#" : "//"
        let indent = language == .python ? "" : "    "
        #expect(output.text.hasPrefix("\(marker) 保护一。\n\(marker) 保护二。\n"))
        #expect(output.text.contains("\n\(indent)\(marker) 按行插入。\n\(indent)\(safe)"))
        #expect(output.warning != nil)
        #expect(output.restores(source))
    }
}
