using System.Text;
using CabyCore.Models;

namespace CabyCore.Domain;

public static class ContextExtractor
{
    private const int SurroundingLines = 60;
    private const string OmittedLines = "…\n";
    private static readonly string[] FileHeaderKeywords =
    [
        "import", "from", "using", "global using", "#include", "package", "namespace", "module",
        "class", "struct", "enum", "interface", "record", "trait", "typedef", "type", "impl",
        "def", "async def", "function", "func", "fn", "const", "let", "var", "static", "extern",
        "export", "pub", "pub(crate)", "public", "internal", "private", "protected",
        "void", "bool", "char", "short", "int", "long", "float", "double", "signed", "unsigned", "auto"
    ];

    public static (PromptContext? Context, string Summary) Extract(
        string documentText, string selectedText, string? fileOrWindowName)
    {
        const int maximum = PromptBuilder.MaximumContextLength;
        var sourceName = string.IsNullOrWhiteSpace(fileOrWindowName) ? null : fileOrWindowName;
        (PromptContext?, string) TitleOnly() => sourceName is null
            ? (null, "无额外上下文")
            : (new PromptContext("", Prefix(sourceName, maximum)), "仅窗口标题");

        if (string.IsNullOrWhiteSpace(selectedText) || documentText.Length == 0)
            return TitleOnly();

        var source = new SourceMap(documentText);
        if (source.Resolve(new SourceReference(selectedText)) is not { } selection)
            return TitleOnly();

        var lines = source.Lines;
        var minimum = lines[Math.Max(0, selection.StartLine - 1 - SurroundingLines)].Start;
        var maximumEnd = lines[Math.Min(lines.Length - 1, selection.EndLine - 1 + SurroundingLines)].End;
        var titleBudget = Math.Max(maximum / 4, maximum - (maximumEnd - minimum));
        var name = sourceName is null ? null : Prefix(sourceName, titleBudget);
        var selectionEnd = selection.Location + selection.Length;
        var beforeAvailable = selection.Location - minimum;
        var afterAvailable = maximumEnd - selectionEnd;
        var budget = maximum - (name?.Length ?? 0);
        // 原始选区已单独进入 Prompt，过长时给周围代码留出预算。
        var keepSelection = selection.Length <= budget &&
            (selection.Length <= budget / 2 || beforeAvailable + afterAvailable <= budget - selection.Length);
        if (!keepSelection && beforeAvailable + afterAvailable == 0)
            return TitleOnly();
        var middle = keepSelection ? selectedText : "…";
        budget -= middle.Length;

        (int Start, int End) Bounds(int available)
        {
            var before = Math.Min(beforeAvailable, (available + 1) / 2);
            var after = Math.Min(afterAvailable, available - before);
            before = Math.Min(beforeAvailable, available - after);
            var start = selection.Location - before;
            var end = selectionEnd + after;
            return (SplitsSurrogate(documentText, start) ? start + 1 : start,
                SplitsSurrogate(documentText, end) ? end - 1 : end);
        }

        var (start, end) = Bounds(budget);
        var header = ExtractHeader(documentText, lines, start, budget / 4);
        if (header.Length > 0)
            (start, end) = Bounds(budget - header.Length);

        var text = string.Concat(header, documentText.AsSpan(start, selection.Location - start), middle,
            documentText.AsSpan(selectionEnd, end - selectionEnd));
        return (new PromptContext(text, name), $"文档上下文（第 {source.LineAt(start)}–{source.LineAt(end - 1)} 行）");
    }

    private static string ExtractHeader(string text, SourceLine[] lines, int until, int budget)
    {
        if (budget <= OmittedLines.Length || until == 0)
            return "";

        var header = new StringBuilder();
        var previousEnd = 0;
        for (var index = 0; index < lines.Length; index++)
        {
            var line = lines[index];
            if (line.End > until)
                break;
            var content = line.Content(text).TrimStart('\uFEFF').TrimEnd();
            if (!IsHeaderLine(content))
                continue;

            var end = line.End;
            if (content[^1] is '(' or '{' &&
                (StartsWithKeyword(content, "import") || StartsWithKeyword(content, "from") ||
                 content.SequenceEqual("export {")))
            {
                var closing = content[^1] == '(' ? ')' : '}';
                var groupEnd = index + 1;
                for (; groupEnd < lines.Length && lines[groupEnd].End <= until &&
                       lines[groupEnd].End - line.Start <= budget; groupEnd++)
                {
                    var last = lines[groupEnd].Content(text).TrimStart();
                    if (!last.IsEmpty && last[0] == closing)
                    {
                        end = lines[groupEnd].End;
                        index = groupEnd;
                        break;
                    }
                }
                if (end == line.End)
                    continue;
            }

            var gap = header.Length > 0 && previousEnd != line.Start ? OmittedLines : "";
            if (header.Length + gap.Length + end - line.Start + OmittedLines.Length > budget)
                continue;
            header.Append(gap).Append(text.AsSpan(line.Start, end - line.Start));
            previousEnd = end;
        }

        return header.Length == 0 ? "" : header.Append(OmittedLines).ToString();
    }

    private static bool IsHeaderLine(ReadOnlySpan<char> line)
    {
        // shortcut: 以零缩进关键词识别文件头，跨语言精确识别声明时再按语言解析。
        if (line.IsEmpty || char.IsWhiteSpace(line[0]))
            return false;

        foreach (var keyword in FileHeaderKeywords)
        {
            if (StartsWithKeyword(line, keyword))
                return true;
        }
        return false;
    }

    private static bool StartsWithKeyword(ReadOnlySpan<char> line, string keyword) =>
        line.Length > keyword.Length && line.StartsWith(keyword, StringComparison.Ordinal) &&
        (char.IsWhiteSpace(line[keyword.Length]) || (keyword == "#include" && line[keyword.Length] is '<' or '"'));

    private static string Prefix(string text, int maximum) => text.Length <= maximum
        ? text : text[..(SplitsSurrogate(text, maximum) ? maximum - 1 : maximum)];

    private static bool SplitsSurrogate(string text, int offset) =>
        offset > 0 && offset < text.Length && char.IsSurrogatePair(text[offset - 1], text[offset]);
}
