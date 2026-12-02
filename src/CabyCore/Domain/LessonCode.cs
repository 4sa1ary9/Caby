using System.Text;

namespace CabyCore.Domain;

public static class LessonCode
{
    public sealed record Snippet(string Text, IReadOnlyList<TextRange> HighlightedRanges);
    public sealed record Example(string Body, string Text, string? Language);

    public static Snippet? Current(string source, IEnumerable<SourceSpan> spans)
    {
        var matches = spans.Where(span => span.IsWithin(source)).OrderBy(span => span.Location).ToArray();
        if (matches.Length == 0)
            return null;

        var lines = SourceLine.Split(source);
        var selected = new List<int>();
        var groups = 0;
        var displayLines = 0;
        var previous = -2;
        for (var index = 0; index < lines.Length; index++)
        {
            var line = lines[index];
            if (!matches.Any(match => match.Location < line.End && match.Location + match.Length > line.Start))
                continue;

            var separated = index > previous + 1;
            if (separated)
                groups++;
            displayLines += separated && selected.Count > 0 ? 2 : 1;
            if (groups > 3 || displayLines > 8)
                break;

            selected.Add(index);
            previous = index;
        }

        var commonIndent = ReadOnlySpan<char>.Empty;
        var hasIndent = false;
        foreach (var index in selected)
        {
            var line = lines[index].Content(source);
            var indent = IndentLength(line);
            if (indent == line.Length)
                continue;

            commonIndent = hasIndent ? commonIndent[..SharedPrefix(commonIndent, line[..indent])] : line[..indent];
            hasIndent = true;
        }

        var text = new StringBuilder();
        var highlights = new List<TextRange>();
        previous = -1;
        foreach (var index in selected)
        {
            if (previous >= 0)
                text.Append(index == previous + 1 ? "\n" : "\n⋯\n");
            previous = index;

            var line = lines[index];
            var removed = SharedPrefix(commonIndent, line.Content(source));
            var sourceStart = line.Start + removed;
            foreach (var match in matches)
            {
                var start = Math.Max(match.Location, sourceStart);
                var end = Math.Min(match.Location + match.Length, line.ContentEnd);
                if (start < end)
                    highlights.Add(new(text.Length + start - sourceStart, end - start));
            }
            text.Append(source.AsSpan(sourceStart, line.ContentEnd - sourceStart));
        }
        return new Snippet(text.ToString(), highlights);
    }

    public static Example? ExtractExample(string body)
    {
        var lines = SourceLine.Split(body);
        Fence? openFence = null;
        var complete = new List<Fence>();
        var previousContent = -1;
        for (var index = 0; index < lines.Length; index++)
        {
            var line = lines[index].Content(body);
            var indent = line.Length - line.TrimStart(' ').Length;
            var fence = line[indent..];
            if (indent <= 3 && fence.Length > 0 && fence[0] is '`' or '~')
            {
                var symbol = fence[0];
                var width = fence.Length - fence.TrimStart(symbol).Length;
                var suffix = fence[width..].Trim();
                if (width >= 3 && openFence is { } opening)
                {
                    if (symbol == opening.Symbol && width >= opening.Width && suffix.IsEmpty)
                    {
                        complete.Add(opening with { End = index });
                        openFence = null;
                    }
                }
                else if (width >= 3 && (symbol == '~' || !suffix.Contains('`')))
                {
                    var languageLength = 0;
                    while (languageLength < suffix.Length && !char.IsWhiteSpace(suffix[languageLength]))
                        languageLength++;
                    var title = previousContent >= 0 && IsExampleTitle(lines[previousContent].Content(body))
                        ? previousContent : (int?)null;
                    openFence = new(index, index, symbol, width, indent, title,
                        languageLength == 0 ? null : suffix[..languageLength].ToString());
                }
            }
            if (!line.Trim().IsEmpty)
                previousContent = index;
        }

        var example = complete.FirstOrDefault(fence => fence.Title.HasValue) ??
            (complete.Count == 1 ? complete[0] : null);
        if (openFence != null || example == null)
            return null;

        var tail = example.End + 1;
        if (!example.Title.HasValue && lines[tail..].Any(line => IsTeachingHeading(line.Content(body))))
            return null;

        var code = new StringBuilder();
        for (var index = example.Start + 1; index < example.End; index++)
        {
            if (index > example.Start + 1)
                code.Append('\n');
            var line = lines[index].Content(body);
            var removed = Math.Min(example.Indent, line.Length - line.TrimStart(' ').Length);
            code.Append(line[removed..]);
        }
        var exampleCode = code.ToString();
        if (string.IsNullOrWhiteSpace(exampleCode))
            return null;

        var before = TrimBlankLines(body, lines, 0, example.Title ?? example.Start);
        var after = TrimBlankLines(body, lines, tail, lines.Length);
        var prose = before.Length > 0 && after.Length > 0 ? before + "\n\n" + after : before + after;
        return new(prose, exampleCode, example.Language);
    }

    private sealed record Fence(int Start, int End, char Symbol, int Width, int Indent, int? Title, string? Language);

    private static string TrimBlankLines(string text, SourceLine[] lines, int start, int end)
    {
        while (start < end && lines[start].Content(text).Trim().IsEmpty)
            start++;
        while (start < end && lines[end - 1].Content(text).Trim().IsEmpty)
            end--;
        return start == end ? "" : text[lines[start].Start..lines[end - 1].ContentEnd];
    }

    private static bool IsExampleTitle(ReadOnlySpan<char> line)
    {
        var title = HeadingText(line).TrimEnd(':').TrimEnd('：').TrimEnd();
        return title.SequenceEqual("最小示例") || title.Equals("Minimal example", StringComparison.OrdinalIgnoreCase);
    }

    private static bool IsTeachingHeading(ReadOnlySpan<char> line)
    {
        var heading = HeadingText(line);
        var colon = heading.IndexOfAny(':', '：');
        if (colon >= 0)
            heading = heading[..colon].TrimEnd();
        return heading.SequenceEqual("语法讲解") || heading.SequenceEqual("当前作用") ||
            heading.SequenceEqual("最小示例") || heading.Equals("Syntax", StringComparison.OrdinalIgnoreCase) ||
            heading.Equals("In this code", StringComparison.OrdinalIgnoreCase) ||
            heading.Equals("Minimal example", StringComparison.OrdinalIgnoreCase);
    }

    private static ReadOnlySpan<char> HeadingText(ReadOnlySpan<char> line)
    {
        var trimmed = line.TrimStart(' ');
        if (line.Length - trimmed.Length > 3 || trimmed.StartsWith("\t"))
            return [];

        var withoutHashes = trimmed.TrimStart('#');
        if (trimmed.Length - withoutHashes.Length is >= 1 and <= 6 &&
            !withoutHashes.IsEmpty && char.IsWhiteSpace(withoutHashes[0]))
            trimmed = withoutHashes.TrimStart();

        if (trimmed.StartsWith("**"))
        {
            var end = trimmed[2..].IndexOf("**", StringComparison.Ordinal);
            if (end >= 0 && (trimmed[(end + 4)..].Trim().IsEmpty ||
                trimmed[(end + 4)..].TrimStart()[0] is ':' or '：'))
                trimmed = trimmed.Slice(2, end);
        }
        return trimmed.Trim();
    }

    private static int IndentLength(ReadOnlySpan<char> line)
    {
        var count = 0;
        while (count < line.Length && line[count] is ' ' or '\t')
            count++;
        return count;
    }

    private static int SharedPrefix(ReadOnlySpan<char> left, ReadOnlySpan<char> right)
    {
        var count = 0;
        while (count < left.Length && count < right.Length && left[count] == right[count])
            count++;
        return count;
    }
}
