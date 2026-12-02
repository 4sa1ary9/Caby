using System.Text.Json.Serialization;

namespace CabyCore.Domain;

public sealed record SourceReference(
    [property: JsonPropertyName("quote")] string Quote,
    [property: JsonPropertyName("start_line")] int? StartLine = null,
    [property: JsonPropertyName("end_line")] int? EndLine = null,
    [property: JsonPropertyName("occurrence")] int? Occurrence = null);

public readonly record struct TextRange(int Location, int Length)
{
    public int End => Location + Length;
}

public readonly record struct SourceSpan(int Location, int Length, int StartLine, int EndLine)
{
    public static SourceSpan? Resolve(SourceReference reference, string source) =>
        new SourceMap(source).Resolve(reference);

    internal bool IsWithin(string source) =>
        Location >= 0 && Length > 0 && Location <= source.Length - Length
        && IsScalarBoundary(source, Location) && IsScalarBoundary(source, Location + Length);

    private static bool IsScalarBoundary(string text, int offset) =>
        offset == 0 || offset == text.Length || !char.IsSurrogatePair(text[offset - 1], text[offset]);
}

public sealed class SourceMap(string source)
{
    internal SourceLine[] Lines { get; } = SourceLine.Split(source);

    public bool Contains(string quote) =>
        !string.IsNullOrEmpty(quote) && source.Contains(quote, StringComparison.Ordinal);

    public SourceSpan? Resolve(SourceReference reference)
    {
        if (string.IsNullOrEmpty(reference.Quote) || reference.Occurrence is <= 0)
            return null;

        SourceSpan? first = null;
        SourceSpan? matching = null;
        var occurrence = 0;
        for (var from = 0; from < source.Length;)
        {
            var location = source.IndexOf(reference.Quote, from, StringComparison.Ordinal);
            if (location < 0)
                break;

            from = location + 1;
            occurrence++;
            var length = reference.Quote.Length;
            var span = new SourceSpan(location, length, LineAt(location), LineAt(location + length - 1));
            if (!span.IsWithin(source))
                continue;
            first ??= span;

            if ((reference.StartLine ?? span.StartLine) != span.StartLine ||
                (reference.EndLine ?? span.EndLine) != span.EndLine)
                continue;

            if (reference.Occurrence is int requested)
            {
                if (requested == occurrence)
                    return span;
            }
            else
            {
                if (matching.HasValue)
                    return null;
                matching = span;
            }
        }

        return matching ?? (occurrence == 1 && (reference.Occurrence ?? 1) == 1 ? first : null);
    }

    internal int LineAt(int offset)
    {
        var start = 0;
        var end = Lines.Length;
        while (start < end)
        {
            var middle = start + (end - start) / 2;
            if (Lines[middle].Start <= offset)
                start = middle + 1;
            else
                end = middle;
        }
        return start;
    }
}

internal readonly record struct SourceLine(int Start, int ContentEnd, int End)
{
    internal ReadOnlySpan<char> Content(string source) => source.AsSpan(Start, ContentEnd - Start);

    internal static SourceLine[] Split(string source)
    {
        var lines = new List<SourceLine>();
        var start = 0;
        for (var index = 0; index < source.Length; index++)
        {
            if (source[index] is not ('\r' or '\n'))
                continue;

            var contentEnd = index;
            if (source[index] == '\r' && index + 1 < source.Length && source[index + 1] == '\n')
                index++;
            lines.Add(new(start, contentEnd, index + 1));
            start = index + 1;
        }
        lines.Add(new(start, source.Length, source.Length));
        return [.. lines];
    }
}
