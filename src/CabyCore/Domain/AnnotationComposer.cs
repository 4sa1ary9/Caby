using System.Text;
using CabyCore.Models;

namespace CabyCore.Domain;

public sealed class AnnotationOutput
{
    private readonly TextRange[] _utf16Insertions;
    private readonly int _sourceLength;

    internal AnnotationOutput(string text, TextRange[] insertions, TextRange[] utf16Insertions, string? warning)
    {
        Text = text;
        Insertions = Array.AsReadOnly(insertions);
        _utf16Insertions = utf16Insertions;
        _sourceLength = text.Length - utf16Insertions.Sum(range => range.Length);
        Warning = warning;
    }

    public string Text { get; }
    public IReadOnlyList<TextRange> Insertions { get; }
    public string? Warning { get; }

    public IReadOnlyList<TextRange> AnnotatedRanges(SourceSpan span) =>
        AnnotatedRanges(span.Location, span.Length);

    public IReadOnlyList<TextRange> AnnotatedRanges(int location, int length)
    {
        if (location < 0 || length <= 0 || location > _sourceLength - length)
            return [];

        var end = location + length;
        var start = location;
        var shift = 0;
        var mapped = new List<TextRange>();
        foreach (var insertion in _utf16Insertions)
        {
            var boundary = insertion.Location - shift;
            if (boundary >= end)
                break;
            if (boundary > start)
            {
                mapped.Add(new(start + shift, boundary - start));
                start = boundary;
            }
            shift += insertion.Length;
        }
        mapped.Add(new(start + shift, end - start));
        return mapped;
    }

    public int? SourceOffset(int annotatedOffset)
    {
        if (annotatedOffset < 0 || annotatedOffset >= Text.Length)
            return null;

        var shift = 0;
        foreach (var insertion in _utf16Insertions)
        {
            if (annotatedOffset < insertion.Location)
                break;
            if (annotatedOffset < insertion.End)
                return null;
            shift += insertion.Length;
        }
        return annotatedOffset - shift;
    }

    public bool Restores(string source)
    {
        var annotated = Encoding.UTF8.GetBytes(Text);
        var original = Encoding.UTF8.GetBytes(source);
        var start = 0;
        var sourceStart = 0;
        foreach (var insertion in Insertions)
        {
            var length = insertion.Location - start;
            if (length > original.Length - sourceStart ||
                !annotated.AsSpan(start, length).SequenceEqual(original.AsSpan(sourceStart, length)))
                return false;
            start = insertion.End;
            sourceStart += length;
        }
        return annotated.AsSpan(start).SequenceEqual(original.AsSpan(sourceStart));
    }
}

public static class AnnotationComposer
{
    public static AnnotationOutput Compose(string source, SnippetLanguage language, TeachingMode mode, TeachingResult result)
    {
        var marker = language switch
        {
            SnippetLanguage.Python or SnippetLanguage.Shell or SnippetLanguage.Git => "#",
            SnippetLanguage.C or SnippetLanguage.Cpp or SnippetLanguage.Java or SnippetLanguage.Go or
                SnippetLanguage.Rust or SnippetLanguage.JavaScript or SnippetLanguage.TypeScript => "//",
            _ => null
        };
        if (marker == null || source.Length == 0)
            return new(source, [], [], null);
        if (result.Status != TeachingStatus.Structured)
            return new(source, [], [], "教学内容完成后可生成注释。");

        var map = new SourceMap(source);
        var lines = map.Lines;
        var newline = lines[0].ContentEnd < lines[0].End ? source[lines[0].ContentEnd..lines[0].End] : "\n";
        var header = HeaderLine(source, lines, language);
        var sections = mode.Sections();
        List<string> leading = !sections.Contains(TeachingSection.Overview)
            ? []
            : PlainLines(result.Overview).Take(3).Select(line => Clip(RemoveBold(line), 240)).ToList();
        var inline = new SortedDictionary<int, List<string>>();
        var movedToHeader = false;
        if (sections.Contains(TeachingSection.Syntax) && result.Lessons.Length > 0)
        {
            var safeLines = SafeLines(source, lines, header, language);
            foreach (var lesson in result.Lessons)
            {
                if (LessonSummary(lesson) is not { } content)
                    continue;

                var target = -1;
                foreach (var span in lesson.Spans)
                {
                    if (!span.IsWithin(source))
                        continue;
                    var line = map.LineAt(span.Location) - 1;
                    if (safeLines[line] && line + 1 == span.StartLine)
                    {
                        target = line;
                        break;
                    }
                }
                if (target < 0)
                {
                    leading.Add(content);
                    movedToHeader = true;
                    continue;
                }
                if (!inline.TryGetValue(target, out var notes))
                    inline[target] = notes = [];
                var lineText = lines[target].Content(source).TrimStart('\uFEFF');
                var indent = 0;
                while (indent < lineText.Length && lineText[indent] is ' ' or '\t')
                    indent++;
                notes.Add(lineText[..indent].ToString() + marker + " " + CommentText(content, language));
            }
        }

        if (leading.Count > 0)
        {
            if (!inline.TryGetValue(header, out var notes))
                inline[header] = notes = [];
            notes.InsertRange(0, leading.Select(line => marker + " " + CommentText(line, language)));
        }
        if (inline.Count == 0)
            return new(source, [], [], null);

        var annotated = new StringBuilder(source.Length);
        var insertions = new List<TextRange>();
        var utf16 = new List<TextRange>();
        var previous = 0;
        var byteOffset = 0;
        foreach (var (line, notes) in inline)
        {
            var offset = line >= lines.Length ? source.Length : lines[line].Start;
            if (offset == 0 && source[0] == '\uFEFF')
                offset = 1;
            var original = source.AsSpan(previous, offset - previous);
            annotated.Append(original);
            byteOffset += Encoding.UTF8.GetByteCount(original);

            var needsBreak = line >= lines.Length && source[^1] is not ('\r' or '\n');
            var insertion = (needsBreak ? newline : "") + string.Join(newline, notes) + newline;
            var byteCount = Encoding.UTF8.GetByteCount(insertion);
            insertions.Add(new(byteOffset, byteCount));
            utf16.Add(new(annotated.Length, insertion.Length));
            annotated.Append(insertion);
            byteOffset += byteCount;
            previous = offset;
        }
        annotated.Append(source.AsSpan(previous));

        var output = new AnnotationOutput(annotated.ToString(), [.. insertions], [.. utf16],
            movedToHeader ? "部分语法注释放在开头，以保留原表达式。" : null);
        return output.Restores(source) ? output : new(source, [], [], "无法保持原文，已取消注释插入。");
    }

    private static int HeaderLine(string source, SourceLine[] lines, SnippetLanguage language)
    {
        var first = lines[0].Content(source).TrimStart('\uFEFF');
        var header = first.StartsWith("#!") ? 1 : 0;
        if (language != SnippetLanguage.Python)
            return header;

        var firstContent = first.TrimStart();
        if (firstContent.IsEmpty || firstContent.StartsWith("#"))
        {
            for (var index = 0; index < Math.Min(2, lines.Length); index++)
            {
                var line = lines[index].Content(source).TrimStart('\uFEFF').TrimStart();
                if (line.StartsWith("#") && (line.Contains("coding:", StringComparison.Ordinal) ||
                    line.Contains("coding=", StringComparison.Ordinal)))
                    header = index + 1;
            }
        }
        return header;
    }

    private static bool[] SafeLines(string source, SourceLine[] lines, int header, SnippetLanguage language)
    {
        var safe = new bool[lines.Length];
        if (source.AsSpan().IndexOfAny('\u0085', '\u2028', '\u2029') >= 0)
            return safe;

        var lexer = new LineLexer(language);
        var splice = language is SnippetLanguage.C or SnippetLanguage.Cpp;
        var combined = new StringBuilder();
        var joining = false;
        for (var index = header; index < lines.Length; index++)
        {
            var text = lines[index].Content(source).TrimStart('\uFEFF');
            var end = text.TrimEnd();
            safe[index] = !joining && lexer.AtBoundary && (!splice || !text.TrimStart().StartsWith("#"));
            if (splice && ((end.Length != text.Length && end.EndsWith("\\")) || end.EndsWith("??/")))
                // shortcut: Splicing these endings depends on compiler mode, so use the header beyond this line.
                break;

            var inRawLiteral = lexer.InRawLiteral;
            if (splice && text.EndsWith("\\") && !inRawLiteral)
            {
                combined.Append(text[..^1]);
                joining = true;
                continue;
            }
            if (joining)
            {
                combined.Append(text);
                var logicalLine = combined.ToString();
                if (language == SnippetLanguage.Cpp && logicalLine.Contains("R\"", StringComparison.Ordinal))
                    break;
                lexer.Scan(logicalLine);
                combined.Clear();
                joining = false;
            }
            else
            {
                lexer.Scan(text);
                if (splice && inRawLiteral && !lexer.InRawLiteral && text.EndsWith("\\"))
                    break;
            }
            if (lexer.Uncertain)
                break;
        }
        return safe;
    }

    private static string? LessonSummary(Lesson lesson)
    {
        var body = PlainLines(lesson.Body).FirstOrDefault();
        if (body == null)
            return null;
        var sentence = FirstSentence(body);
        if (sentence.Length == 0)
            return null;
        var title = lesson.Title?.Split(['\r', '\n'])[0] ?? "";
        title = Clip(FirstSentence(title), 24);
        var summary = title.Length == 0 ? sentence : title + "：" + sentence;
        return summary.Length <= 70 ? summary : Clip(summary, 69) + "…";
    }

    private static IEnumerable<string> PlainLines(string? text)
    {
        foreach (var raw in (text ?? "").Split(['\r', '\n']))
        {
            var line = raw.Trim();
            if (line.StartsWith("```", StringComparison.Ordinal) || line.StartsWith("~~~", StringComparison.Ordinal))
                yield break;
            var unmarked = line.TrimStart('#');
            if (unmarked.Length < line.Length && unmarked.Length > 0 && char.IsWhiteSpace(unmarked[0]))
                continue;
            if (line.StartsWith("**", StringComparison.Ordinal))
            {
                var close = line.IndexOf("**", 2, StringComparison.Ordinal);
                if (close >= 0)
                {
                    var label = line[2..close];
                    var tail = line[(close + 2)..].TrimStart();
                    if (tail.StartsWith(':') || tail.StartsWith('：'))
                        line = tail[1..].TrimStart();
                    else if (label.EndsWith(':') || label.EndsWith('：') ||
                        (tail.Length == 0 && label is "语法讲解" or "当前作用" or "最小示例" or "Syntax" or "In this code" or "Minimal example"))
                        line = tail;
                }
            }
            if (line.Length > 0)
                yield return line;
        }
    }

    private static string FirstSentence(string text)
    {
        var plain = RemoveBold(text).Trim();
        var code = false;
        for (var index = 0; index < plain.Length; index++)
        {
            var character = plain[index];
            if (character == '`')
                code = !code;
            if (!code && ("。！？".Contains(character) ||
                (".!?".Contains(character) && (index + 1 == plain.Length || char.IsWhiteSpace(plain[index + 1])))))
                return plain[..(index + 1)];
        }
        return plain;
    }

    private static string RemoveBold(string text)
    {
        var plain = new StringBuilder(text.Length);
        var code = false;
        for (var index = 0; index < text.Length; index++)
        {
            if (text[index] == '`')
                code = !code;
            if (!code && text[index] == '*' && index + 1 < text.Length && text[index + 1] == '*')
            {
                index++;
                continue;
            }
            plain.Append(text[index]);
        }
        return plain.ToString();
    }

    private static string Clip(string text, int limit)
    {
        if (text.Length <= limit)
            return text;
        var end = char.IsSurrogatePair(text[limit - 1], text[limit]) ? limit - 1 : limit;
        return text[..end];
    }

    private static string CommentText(string text, SnippetLanguage language)
    {
        var value = text.Replace('\u0085', ' ').Replace('\u2028', ' ').Replace('\u2029', ' ').Replace('\0', ' ');
        if (language == SnippetLanguage.Python)
            value = value.Replace("coding:", "coding：", StringComparison.Ordinal)
                .Replace("coding=", "coding＝", StringComparison.Ordinal);
        if (language == SnippetLanguage.Java)
            value = value.Replace("\\u", "＼u", StringComparison.Ordinal);

        value = value.TrimEnd();
        return value.EndsWith('\\') || value.EndsWith("??/", StringComparison.Ordinal) ? value + "。" : value;
    }

    private sealed class LineLexer(SnippetLanguage language)
    {
        private readonly record struct Literal(string End, bool Escapes = true);
        private readonly record struct Heredoc(string Delimiter, bool StripsTabs, bool Quoted);

        private readonly Stack<char> _brackets = new();
        private readonly List<int> _templates = [];
        private readonly Queue<Heredoc> _heredocs = new();
        private StringBuilder? _heredocLine;
        private Literal? _literal;
        private int _blockDepth;
        private bool _continued;
        private bool _shellWordStart;

        private bool IsShell => language is SnippetLanguage.Shell or SnippetLanguage.Git;
        private bool IsScript => language is SnippetLanguage.JavaScript or SnippetLanguage.TypeScript;
        public bool Uncertain { get; private set; }
        public bool InRawLiteral => _literal is { Escapes: false };
        public bool AtBoundary => _literal == null && _blockDepth == 0 && _brackets.Count == 0 &&
            _templates.Count == 0 && _heredocs.Count == 0 && !_continued && !Uncertain;

        public void Scan(ReadOnlySpan<char> line)
        {
            if (language == SnippetLanguage.Java && line.Contains("\\u", StringComparison.Ordinal))
            {
                // shortcut: Java expands Unicode escapes before tokenization, so use the header beyond this line.
                Uncertain = true;
                return;
            }
            if (!_continued && _heredocs.TryPeek(out var heredoc))
            {
                var text = heredoc.StripsTabs ? line.TrimStart('\t') : line;
                if (!heredoc.Quoted && HasLineContinuation(text))
                {
                    (_heredocLine ??= new()).Append(text[..^1]);
                    return;
                }
                if (_heredocLine != null)
                {
                    text = _heredocLine.Append(text).ToString();
                    _heredocLine = null;
                }
                if (text.SequenceEqual(heredoc.Delimiter))
                    _heredocs.Dequeue();
                return;
            }

            var startsWord = !_continued || _shellWordStart;
            _continued = false;
            var rest = line;
            char? previousCode = null;
            while (!rest.IsEmpty)
            {
                var character = rest[0];
                if (_literal is { } literal)
                {
                    if (rest.StartsWith(literal.End, StringComparison.Ordinal))
                    {
                        rest = rest[literal.End.Length..];
                        _literal = null;
                    }
                    else if (literal.Escapes && character == '\\')
                    {
                        _continued = rest.Length == 1;
                        rest = rest[Math.Min(2, rest.Length)..];
                    }
                    else if (IsShell && literal.End == "\"" && (rest.StartsWith("$(") || character == '`'))
                    {
                        // shortcut: 展开嵌套命令替换需要 Shell 解析器，遇到这一结构时改用文件头。
                        Uncertain = true;
                        return;
                    }
                    else
                    {
                        rest = rest[1..];
                    }
                    continue;
                }
                if (_blockDepth > 0)
                {
                    if (rest.StartsWith("*/"))
                    {
                        _blockDepth--;
                        rest = rest[2..];
                    }
                    else if (language == SnippetLanguage.Rust && rest.StartsWith("/*"))
                    {
                        _blockDepth++;
                        rest = rest[2..];
                    }
                    else
                    {
                        rest = rest[1..];
                    }
                    continue;
                }
                if (_templates.Count > 0 && _templates[^1] == 0)
                {
                    if (rest.StartsWith("`"))
                        _templates.RemoveAt(_templates.Count - 1);
                    else if (rest.StartsWith("${"))
                    {
                        _templates[^1] = 1;
                        rest = rest[2..];
                        continue;
                    }
                    rest = rest[(character == '\\' && rest.Length > 1 ? 2 : 1)..];
                    continue;
                }

                if ((language == SnippetLanguage.Python && character == '#') ||
                    (IsShell && startsWord && character == '#') ||
                    (!IsShell && language != SnippetLanguage.Python && rest.StartsWith("//")))
                    return;
                if (!IsShell && language != SnippetLanguage.Python && rest.StartsWith("/*"))
                {
                    _blockDepth = 1;
                    rest = rest[2..];
                    continue;
                }
                if (IsShell && rest.StartsWith("<<"))
                {
                    if (rest.StartsWith("<<<"))
                        rest = rest[3..];
                    else
                    {
                        rest = rest[2..];
                        if (ReadHeredoc(ref rest) is not { } document)
                        {
                            Uncertain = true;
                            return;
                        }
                        _heredocs.Enqueue(document);
                    }
                    startsWord = false;
                    continue;
                }
                if (IsScript && character is '<' or '/' &&
                    LooksLikeScriptLiteral(rest, line[..(line.Length - rest.Length)], previousCode))
                {
                    // shortcut: 正则和 JSX 需要 JavaScript 语法上下文，遇到疑似字面量时改用文件头。
                    Uncertain = true;
                    return;
                }
                if (language == SnippetLanguage.Python && character is 'f' or 'F' &&
                    StartsTripleFormattedString(rest[1..]))
                {
                    // shortcut: 三引号 f-string 可在表达式内嵌套，引号边界有歧义时改用文件头。
                    Uncertain = true;
                    return;
                }
                if (language == SnippetLanguage.Cpp && rest.StartsWith("R\""))
                {
                    var end = rest[2..].IndexOf('(');
                    if (end is >= 0 and <= 16 && IsCppRawDelimiter(rest.Slice(2, end)))
                    {
                        _literal = new(")" + rest.Slice(2, end).ToString() + "\"", false);
                        rest = rest[(end + 3)..];
                        continue;
                    }
                }
                if (language == SnippetLanguage.Rust && character == 'r')
                {
                    var end = 1;
                    while (end < rest.Length && rest[end] == '#')
                        end++;
                    if (end < rest.Length && rest[end] == '"')
                    {
                        _literal = new("\"" + rest[1..end].ToString(), false);
                        rest = rest[(end + 1)..];
                        continue;
                    }
                }

                if (!char.IsWhiteSpace(character))
                    previousCode = character;
                rest = rest[1..];
                if (character == '\\')
                {
                    if (rest.Trim().IsEmpty)
                    {
                        _continued = true;
                        _shellWordStart = startsWord;
                        return;
                    }
                    startsWord = false;
                    rest = rest[1..];
                    continue;
                }
                startsWord = char.IsWhiteSpace(character) || ";|&()<>".Contains(character);
                switch (character)
                {
                    case '"' or '\'':
                        var triple = language == SnippetLanguage.Python ||
                            (language == SnippetLanguage.Java && character == '"');
                        if (triple && rest.Length >= 2 && rest[0] == character && rest[1] == character)
                        {
                            _literal = new(new string(character, 3));
                            rest = rest[2..];
                        }
                        else if (language != SnippetLanguage.Rust || character != '\'' || !IsLifetime(rest))
                            _literal = new(character.ToString(), !IsShell || character != '\'');
                        break;
                    case '`' when IsScript:
                        _templates.Add(0);
                        break;
                    case '`' when language == SnippetLanguage.Go || IsShell:
                        _literal = new("`", IsShell);
                        break;
                    case '(' or '[':
                        _brackets.Push(character == '(' ? ')' : ']');
                        break;
                    case '{':
                        if (language == SnippetLanguage.Python)
                            _brackets.Push('}');
                        if (_templates.Count > 0)
                            _templates[^1]++;
                        break;
                    case '}':
                        if (_templates.Count > 0)
                            _templates[^1]--;
                        if (language == SnippetLanguage.Python)
                            CloseBracket(character);
                        break;
                    case ')' or ']':
                        CloseBracket(character);
                        break;
                }
            }
        }

        private void CloseBracket(char closer)
        {
            if (_brackets.TryPeek(out var expected) && closer == expected)
                _brackets.Pop();
        }

        private bool LooksLikeScriptLiteral(ReadOnlySpan<char> remaining, ReadOnlySpan<char> prefix, char? previous)
        {
            if (remaining.Length < 2)
                return false;
            prefix = prefix.TrimEnd();
            var expressionStart = previous == null || "=([]{},:;!&|><)?~".Contains(previous.Value) ||
                prefix.EndsWith("return", StringComparison.Ordinal) || prefix.EndsWith("yield", StringComparison.Ordinal) ||
                prefix.EndsWith("await", StringComparison.Ordinal) || prefix.EndsWith("throw", StringComparison.Ordinal) ||
                prefix.EndsWith("case", StringComparison.Ordinal);
            return remaining[0] == '<'
                ? expressionStart && (char.IsLetter(remaining[1]) || remaining[1] is '/' or '>')
                : (expressionStart || _templates.Count > 0) && remaining[1..].Contains('/');
        }

        private static bool StartsTripleFormattedString(ReadOnlySpan<char> tail)
        {
            if (!tail.IsEmpty && tail[0] is 'r' or 'R')
                tail = tail[1..];
            return tail.StartsWith("\"\"\"") || tail.StartsWith("'''");
        }

        private static bool IsLifetime(ReadOnlySpan<char> tail)
        {
            if (tail.IsEmpty || !(char.IsLetter(tail[0]) || tail[0] == '_'))
                return false;
            var index = 1;
            while (index < tail.Length && (char.IsLetterOrDigit(tail[index]) || tail[index] == '_'))
                index++;
            return index == tail.Length || tail[index] != '\'';
        }

        private static bool IsCppRawDelimiter(ReadOnlySpan<char> value)
        {
            foreach (var character in value)
                if (char.IsWhiteSpace(character) || ")\\\"".Contains(character))
                    return false;
            return true;
        }

        private static bool HasLineContinuation(ReadOnlySpan<char> value)
        {
            var count = 0;
            while (count < value.Length && value[^(count + 1)] == '\\')
                count++;
            return count % 2 == 1;
        }

        private static Heredoc? ReadHeredoc(ref ReadOnlySpan<char> rest)
        {
            var stripsTabs = rest.StartsWith("-");
            rest = (stripsTabs ? rest[1..] : rest).TrimStart();
            var originalLength = rest.Length;
            var delimiter = new StringBuilder();
            char? quote = null;
            var quoted = false;
            while (!rest.IsEmpty)
            {
                var character = rest[0];
                if (!quote.HasValue && (char.IsWhiteSpace(character) || "|&;()<>&".Contains(character)))
                    break;
                if (!quote.HasValue && (rest.StartsWith("$(") || character == '`'))
                    return null;
                rest = rest[1..];
                if (quote == character)
                {
                    quote = null;
                }
                else if (character is '\'' or '"' && !quote.HasValue)
                {
                    quote = character;
                    quoted = true;
                }
                else if (character == '\\' && (quote == null ||
                    (quote == '"' && !rest.IsEmpty && "\\\"$\x60".Contains(rest[0]))))
                {
                    if (rest.IsEmpty)
                        return null;
                    quoted = true;
                    delimiter.Append(rest[0]);
                    rest = rest[1..];
                }
                else
                {
                    delimiter.Append(character);
                }
            }
            return !quote.HasValue && originalLength > rest.Length ? new(delimiter.ToString(), stripsTabs, quoted) : null;
        }
    }
}
