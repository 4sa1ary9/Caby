using System.Text;
using CabyCore.Domain;
using CabyCore.Models;
using Xunit;

namespace CabyCore.Tests;

public sealed class SourcePresentationTests
{
    [Fact]
    public void ReferencesUseExactTextAndCompatibleGlobalOccurrence()
    {
        const string source = "🐈e\u0301\r\nx\r\nx\r\ntail";
        var map = new SourceMap(source);

        Assert.Null(map.Resolve(new("é")));
        Assert.Null(map.Resolve(new("x")));
        Assert.Null(map.Resolve(new("x", 2, Occurrence: 2)));
        Assert.Null(map.Resolve(new("tail", 1, Occurrence: 2)));
        Assert.Null(new SourceMap("aaa").Resolve(new("aa")));
        Assert.Equal(new SourceSpan(6, 1, 2, 2), map.Resolve(new("x", 2)));
        Assert.Equal(new SourceSpan(9, 1, 3, 3), map.Resolve(new("x", Occurrence: 2)));
        Assert.Equal(new SourceSpan(6, 4, 2, 3), map.Resolve(new("x\r\nx", 1, 2, 1)));
    }

    [Fact]
    public void CurrentCodeDedentsThreeGroupsAndRemapsUtf16Highlights()
    {
        var source = string.Join("\r\n", "if ready:", "    name = '🐈'", "        use(name)", "skip",
            "    print(name)", "skipAgain", "    done(name)", "skipMore", "    last(name)");
        var spans = new[] { "'🐈'\r\n        use", "print", "done", "last" }
            .Select(quote => Resolve(quote, source)).ToArray();

        var snippet = Assert.IsType<LessonCode.Snippet>(LessonCode.Current(source, spans));
        Assert.Equal("name = '🐈'\n    use(name)\n⋯\nprint(name)\n⋯\ndone(name)", snippet.Text);
        Assert.Equal(new[] { "'🐈'", "    use", "print", "done" },
            snippet.HighlightedRanges.Select(range => snippet.Text[range.Location..range.End]));

        var manyLines = string.Join("\n", Enumerable.Range(0, 12).Select(index => $"\tline{index}"));
        var clipped = Assert.IsType<LessonCode.Snippet>(LessonCode.Current(manyLines, [Resolve(manyLines, manyLines)]));
        Assert.Equal(string.Join("\n", Enumerable.Range(0, 8).Select(index => $"line{index}")), clipped.Text);
    }

    [Fact]
    public void ExtractsOnlyCompleteUnambiguousExamplesAndRetainsProse()
    {
        const string earlier = "    原文写法\n```python\nold()\n```";
        const string later = "补充说明\n\n    保留说明缩进";
        var body = earlier + "\n\n**最小示例**：\n\n  ~~~~python\n  new()\n  ~~~~\n\n" + later;

        var example = Assert.IsType<LessonCode.Example>(LessonCode.ExtractExample(body));
        Assert.Equal("python", example.Language);
        Assert.Equal("new()", example.Text);
        Assert.Equal(earlier + "\n\n" + later, example.Body);
        Assert.Null(LessonCode.ExtractExample("正文\n````python\nprint(1)\n```"));
        Assert.Null(LessonCode.ExtractExample(earlier + "\n```python\nnew()\n```"));
        Assert.Null(LessonCode.ExtractExample(earlier + "\n**当前作用**：运行函数。"));
    }

    [Fact]
    public void AnnotationKeepsPythonHeadersAndMapsRangesAcrossUtf8Insertions()
    {
        const string header = "#!/usr/bin/env python3\r\n# coding: utf-8\r\n";
        const string source = header + "name = '猫🙂'\r\nif name:\r\n    print(name)";
        const string crossing = "'猫🙂'\r\nif name:\r\n    print(name)";
        var span = Resolve("print(name)", source);
        var result = Structured(new Lesson { Spans = [span], Body = "#### Syntax\n\n**调用 🐈**。更多正文。" })
            with { Overview = "打印名字。" };

        var output = AnnotationComposer.Compose(source, SnippetLanguage.Python, TeachingMode.LogicAndSyntax, result);

        Assert.StartsWith(header + "# 打印名字。\r\n", output.Text);
        Assert.Contains("    # 调用 🐈。\r\n    print(name)", output.Text);
        Assert.DoesNotContain("更多正文", output.Text);
        Assert.Equal(2, output.Insertions.Count);
        Assert.Equal(Encoding.UTF8.GetByteCount(header), output.Insertions[0].Location);
        Assert.True(output.Restores(source));
        Assert.False(output.Restores(source + " "));
        var offset = output.Text.IndexOf("print(name)", StringComparison.Ordinal);
        Assert.Equal(span.Location, output.SourceOffset(offset));
        Assert.Null(output.SourceOffset(output.Text.IndexOf("调用", StringComparison.Ordinal)));
        Assert.Equal(new[] { "'猫🙂'\r\nif name:\r\n", "    print(name)" },
            output.AnnotatedRanges(Resolve(crossing, source)).Select(range => output.Text[range.Location..range.End]));
    }

    [Theory]
    [InlineData(SnippetLanguage.Python, "body = \"\"\"\nstring content\n\"\"\"\ntotal = 1 + \\\n    42\nprint(total)", "string content", "    42", "print(total)", "# ", "")]
    [InlineData(SnippetLanguage.Cpp, "int main() {\n#define VALUE(x) (x + \\\n        42)\n    /*\n       block comment content\n    */\n    return VALUE(1);\n}", "42)", "block comment content", "return VALUE", "// ", "    ")]
    [InlineData(SnippetLanguage.TypeScript, "function format() {\n    const greeting = `alpha ${`nested`}\n    template text\n    last line`;\n    const values = combine(\n        namedValue,\n    );\n    return greeting;\n}", "template text", "namedValue", "return greeting", "// ", "    ")]
    public void AnnotationMovesNotesOutsideProtectedLexicalState(
        SnippetLanguage language, string source, string firstProtected, string secondProtected,
        string safe, string marker, string indent)
    {
        var result = Structured(
            new Lesson { Spans = [Resolve(firstProtected, source)], Body = "保护一。" },
            new Lesson { Spans = [Resolve(secondProtected, source)], Body = "保护二。" },
            new Lesson { Spans = [Resolve(safe, source)], Body = "按行插入。" });

        var output = AnnotationComposer.Compose(source, language, TeachingMode.SyntaxOnly, result);

        Assert.StartsWith(marker + "保护一。\n" + marker + "保护二。\n", output.Text);
        Assert.Contains("\n" + indent + marker + "按行插入。\n" + indent + safe, output.Text);
        Assert.NotNull(output.Warning);
        Assert.True(output.Restores(source));
    }

    [Fact]
    public void HeredocTracksQueuedQuotedDelimitersAndContinuedLines()
    {
        const string source = "cat <<- 'A' <<B \\\n    ignored_option\n\tliteral\n\tA\njoined\\\nB\nstill in second\nB\necho safe";
        var result = Structured(
            new Lesson { Spans = [Resolve("literal", source)], Body = "第一个文档。" },
            new Lesson { Spans = [Resolve("still in second", source)], Body = "第二个文档。" },
            new Lesson { Spans = [Resolve("echo safe", source)], Body = "文档结束。" });

        var output = AnnotationComposer.Compose(source, SnippetLanguage.Shell, TeachingMode.SyntaxOnly, result);

        Assert.StartsWith("# 第一个文档。\n# 第二个文档。\ncat", output.Text);
        Assert.EndsWith("\nB\n# 文档结束。\necho safe", output.Text);
        Assert.True(output.Restores(source));
    }

    [Theory]
    [InlineData(SnippetLanguage.JavaScript, "const regex = /\u0060/;\nconst text = \u0060alpha\nprotected text\nomega\u0060;", "protected text", "// ")]
    [InlineData(SnippetLanguage.Python, "text = f\"\"\"{\n    \"\"\"alpha\nprotected text\nomega\"\"\"\n}\"\"\"", "protected text", "# ")]
    public void AnnotationFallsBackWhenNestedLiteralsObscureLineBoundaries(
        SnippetLanguage language, string source, string quote, string marker)
    {
        var result = Structured(new Lesson { Spans = [Resolve(quote, source)], Body = "嵌套文本。" });

        var output = AnnotationComposer.Compose(source, language, TeachingMode.SyntaxOnly, result);

        Assert.Equal(marker + "嵌套文本。\n" + source, output.Text);
        Assert.NotNull(output.Warning);
        Assert.True(output.Restores(source));
    }

    [Theory]
    [InlineData(SnippetLanguage.Json)]
    [InlineData(SnippetLanguage.Unknown)]
    public void FormatsWithoutCommentSupportReturnOriginalText(SnippetLanguage language)
    {
        const string source = " { \"x\": 1 }\r\n";
        var result = Structured(new Lesson { Body = "对象。" }) with { Overview = "返回对象。" };
        var output = AnnotationComposer.Compose(source, language, TeachingMode.LogicAndSyntax, result);

        Assert.Equal(source, output.Text);
        Assert.Empty(output.Insertions);
        Assert.True(output.Restores(source));
    }

    private static SourceSpan Resolve(string quote, string source) =>
        Assert.IsType<SourceSpan>(SourceSpan.Resolve(new(quote), source));

    private static TeachingResult Structured(params Lesson[] lessons) =>
        new() { Status = TeachingStatus.Structured, Lessons = lessons };
}
