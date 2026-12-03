import CabyCore
import Foundation
import Testing

struct CodeSyntaxHighlighterTests {
    private typealias Kind = CodeSyntaxHighlighter.Token.Kind

    @Test func keepsExactUTF16OffsetsAcrossUnicodeAndLineEndings() {
        let source = "\t# 中😀\r\n名字 = \"你🙂\"\t# 尾\r\n"
        let tokens = CodeSyntaxHighlighter.tokenize(source, language: "py")
        #expect(tokens.map(\.range) == [
            NSRange(location: 1, length: 5),
            NSRange(location: 8, length: 2),
            NSRange(location: 13, length: 5),
            NSRange(location: 19, length: 3)
        ])
        #expect(tokens.map(\.kind) == [.comment, .plain, .string, .comment])
        #expect(tokens.map { (source as NSString).substring(with: $0.range) } == [
            "# 中😀", "名字", "\"你🙂\"", "# 尾"
        ])
    }

    @Test func recognizesCommonTokensInCoreLanguagesAndAliases() {
        let examples: [(String, String, [(String, Kind)])] = [
            ("PY caption", "def foo():\n\treturn f\"{8 // 2}\" # note",
                [("def", .keyword), ("foo", .typeOrFunction), ("f\"{8 // 2}\"", .string), ("# note", .comment)]),
            ("python", "x = 8 // 2", [("8", .number), ("2", .number)]),
            ("c", "#include <stdio.h>\nint main(void) { return 0; }",
                [("#include", .keyword), ("main", .typeOrFunction), ("0", .number)]),
            ("C++", "template <class T> T make() { return 0x2A + 1'000; } // note",
                [("template", .keyword), ("T", .typeOrFunction), ("make", .typeOrFunction),
                 ("0x2A", .number), ("1'000", .number), ("// note", .comment)]),
            ("java", "public record Pair(int n) {}", [("record", .keyword), ("Pair", .typeOrFunction)]),
            ("go", "func read() { return `a\nb` }", [("func", .keyword), ("`a\nb`", .string)]),
            ("rs", "/* a /* nested */ b */ fn f<'a>() { let x = r#\"😀\"#; let c = 'x'; let y = 42_u32; }",
                [("/* a /* nested */ b */", .comment), ("fn", .keyword), ("f", .typeOrFunction),
                 ("'a", .property), ("r#\"😀\"#", .string), ("'x'", .string), ("42_u32", .number)]),
            ("tsx", "interface Props { name: string }\nconst x = obj.title ?? `🙂`;",
                [("interface", .keyword), ("Props", .typeOrFunction), ("name", .property), ("string", .keyword),
                 ("title", .property), ("`🙂`", .string)]),
            ("jsx", "const view = () => <Widget />;", [("const", .keyword), ("Widget", .typeOrFunction)]),
            ("zsh", "#!/bin/zsh\nif test -n \"$PATH\"; then echo $PATH https://caby.dev; fi",
                [("#!/bin/zsh", .comment), ("if", .keyword), ("test", .typeOrFunction),
                 ("\"$PATH\"", .string), ("$PATH", .property), ("fi", .keyword)]),
            ("git", "git status --short # note", [("git", .typeOrFunction), ("# note", .comment)]),
            ("json", "{\r\n\"键\"\r\n:\t\"值😀\", \"num\": -1.25e+2, \"flag\": true}",
                [("\"键\"", .property), ("\"值😀\"", .string), ("\"num\"", .property), ("-1.25e+2", .number),
                 ("true", .keyword)]),
            ("swift", "let result = value.count", [("let", .keyword), ("count", .property)]),
            ("kotlin", "fun 寒() = \"\"\"C:\\\"\"\"\nval n = 42",
                [("fun", .keyword), ("寒", .typeOrFunction), ("\"\"\"C:\\\"\"\"", .string),
                 ("val", .keyword), ("42", .number)]),
            ("sql", "SeLeCt 'it''s' FROM users -- done",
                [("SeLeCt", .keyword), ("'it''s'", .string), ("FROM", .keyword), ("-- done", .comment)]),
            ("lua", "--[=[one\ntwo]=]\nlocal message = [[hi]]",
                [("--[=[one\ntwo]=]", .comment), ("local", .keyword), ("[[hi]]", .string)])
        ]

        for (language, source, expected) in examples {
            let tokens = CodeSyntaxHighlighter.tokenize(source, language: language)
            for (lexeme, kind) in expected {
                #expect(tokens.contains { token in
                    token.kind == kind && (source as NSString).substring(with: token.range) == lexeme
                }, "\(language) 的 \(lexeme)")
            }
        }
    }

    @Test func fallsBackToGenericLexingForUnknownAndMissingLabels() {
        let source = "\tlet total = 0.5; emit(\"你好🧑‍💻\") // 尾\r\n# 下一行\r\n/* 未结束"
        let tokens = CodeSyntaxHighlighter.tokenize(source, language: nil)
        #expect(CodeSyntaxHighlighter.tokenize(source, language: "custom") == tokens)
        #expect(tokens.map { (source as NSString).substring(with: $0.range) } == [
            "let", "total", "0.5", "emit", "\"你好🧑‍💻\"", "// 尾", "# 下一行", "/* 未结束"
        ])
        #expect(tokens.map(\.kind) == [
            .keyword, .plain, .number, .typeOrFunction, .string, .comment, .comment, .comment
        ])
        var end = 0
        for token in tokens {
            #expect(token.range.location >= end)
            #expect(token.range.length > 0)
            end = NSMaxRange(token.range)
            #expect(end <= source.utf16.count)
        }
    }
}
