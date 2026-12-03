using System.Text;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.Documents;
using Avalonia.Markup.Xaml.MarkupExtensions;
using Avalonia.Media;
using Avalonia.Styling;
using CabyApp.Styling;
using CabyCore.Domain;

namespace CabyApp.Views;

public sealed class LessonMarkdownView : StackPanel
{
    private sealed record Block(string Text, int Heading = 0, string? Marker = null, string? Language = null);

    private List<Block> _blocks = [];
    private string _markdown = "";

    public LessonMarkdownView() => Spacing = 7;

    public string Markdown
    {
        get => _markdown;
        set
        {
            if (_markdown == value)
                return;

            _markdown = value;
            var next = Parse(value);
            int keep = 0;
            while (keep < _blocks.Count && keep < next.Count && _blocks[keep] == next[keep])
                keep++;

            if (keep == _blocks.Count - 1 && keep == next.Count - 1 &&
                Children[keep] is SelectableTextBlock text &&
                _blocks[keep].Heading == next[keep].Heading && _blocks[keep].Marker == next[keep].Marker &&
                next[keep].Language is null)
            {
                SetProse(text, next[keep]);
            }
            else
            {
                while (Children.Count > keep)
                    Children.RemoveAt(Children.Count - 1);
                for (int i = keep; i < next.Count; i++)
                    Children.Add(CreateBlock(next[i]));
            }
            _blocks = next;
        }
    }

    public static SelectableTextBlock CreateCode(string code, string? language, ThemeVariant theme,
        IReadOnlyList<TextRange>? ranges = null)
    {
        var text = CreateSelectable();
        text.FontSize = 12;
        text.Bind(TextBlock.FontFamilyProperty, new DynamicResourceExtension("CodeFont"));
        Refresh(theme);
        text.ActualThemeVariantChanged += (_, _) => Refresh(text.ActualThemeVariant);
        return text;

        void Refresh(ThemeVariant variant)
        {
            text.Inlines!.Clear();
            text.Inlines.AddRange(CodeHighlighter.Highlight(code, language, variant, highlighted: ranges));
        }
    }

    private Control CreateBlock(Block block)
    {
        if (block.Language is { } language)
        {
            return new Border
            {
                Classes = { "code" },
                Padding = new Thickness(10, 7),
                Child = CreateCode(block.Text, language, ActualThemeVariant)
            };
        }

        var text = CreateSelectable();
        text.FontSize = block.Heading switch { 1 => 16, > 1 => 14, _ => 13 };
        text.FontWeight = block.Heading > 0 ? FontWeight.SemiBold : FontWeight.Normal;
        if (block.Marker is not null)
            text.Margin = new Thickness(8, 0, 0, 0);
        SetProse(text, block);
        return text;
    }

    private static SelectableTextBlock CreateSelectable()
    {
        var text = new SelectableTextBlock { TextWrapping = TextWrapping.Wrap };
        LocalTextMenus.Attach(text);
        return text;
    }

    private static void SetProse(SelectableTextBlock text, Block block)
    {
        var inlines = text.Inlines!;
        inlines.Clear();
        if (block.Marker is { } marker)
            inlines.Add(new Run(marker + "  "));

        var source = block.Text;
        int start = 0;
        while (start < source.Length)
        {
            int markerIndex = source.IndexOfAny(['`', '*', '_'], start);
            if (markerIndex < 0)
            {
                inlines.Add(new Run(source[start..]));
                break;
            }

            if (markerIndex > start)
                inlines.Add(new Run(source[start..markerIndex]));

            char symbol = source[markerIndex];
            int length = symbol == '`' ? 1 : 2;
            while (symbol == '`' && markerIndex + length < source.Length && source[markerIndex + length] == '`')
                length++;
            var delimiter = new string(symbol, length);
            int end = source.AsSpan(markerIndex).StartsWith(delimiter, StringComparison.Ordinal)
                ? source.IndexOf(delimiter, markerIndex + length, StringComparison.Ordinal)
                : -1;
            if (end <= markerIndex + length)
            {
                inlines.Add(new Run(symbol.ToString()));
                start = markerIndex + 1;
                continue;
            }

            var span = new Run(source[(markerIndex + length)..end]);
            if (symbol == '`')
            {
                span.Bind(Inline.FontFamilyProperty, new DynamicResourceExtension("CodeFont"));
                span.Bind(Inline.BackgroundProperty, new DynamicResourceExtension("CodeSurface"));
                span.Bind(Inline.ForegroundProperty, new DynamicResourceExtension("Accent"));
            }
            else
            {
                span.FontWeight = FontWeight.Bold;
            }
            inlines.Add(span);
            start = end + length;
        }
    }

    private static List<Block> Parse(string markdown)
    {
        List<Block> result = [];
        var text = new StringBuilder();
        char fence = '\0';
        int fenceWidth = 0;
        string language = "";

        foreach (var line in markdown.ReplaceLineEndings("\n").Split('\n'))
        {
            var content = line.TrimStart();
            bool canStartFence = line.Length - content.Length <= 3;
            if (canStartFence && content.Length >= 3 && content[0] is '`' or '~')
            {
                char marker = content[0];
                int width = content.Length - content.TrimStart(marker).Length;
                var info = content[width..].Trim();
                if (fence != '\0' && marker == fence && width >= fenceWidth && info.Length == 0)
                {
                    result.Add(new Block(text.ToString(), Language: language));
                    text.Clear();
                    fence = '\0';
                    continue;
                }

                if (fence == '\0' && width >= 3 && (marker == '~' || !info.Contains('`')))
                {
                    FinishParagraph();
                    fence = marker;
                    fenceWidth = width;
                    int languageEnd = info.IndexOfAny([' ', '\t']);
                    language = languageEnd < 0 ? info : info[..languageEnd];
                    continue;
                }
            }

            if (fence != '\0')
            {
                text.AppendLine(line);
                continue;
            }

            if (string.IsNullOrWhiteSpace(content))
            {
                FinishParagraph();
                continue;
            }

            int heading = content.Length - content.TrimStart('#').Length;
            if (heading is >= 1 and <= 6 && heading < content.Length && content[heading] == ' ')
            {
                FinishParagraph();
                result.Add(new Block(content[(heading + 1)..].Trim(), Heading: heading));
                continue;
            }

            if (ListMarker(content) is { } list)
            {
                FinishParagraph();
                result.Add(new Block(content[list.Length..].TrimStart(), Marker: list.Length == 1 ? "•" : list));
                continue;
            }

            if (text.Length > 0)
                text.Append(' ');
            text.Append(content.TrimEnd());
        }

        if (fence == '\0')
            FinishParagraph();
        else
            result.Add(new Block(text.ToString(), Language: language));
        return result;

        void FinishParagraph()
        {
            if (text.Length == 0)
                return;
            result.Add(new Block(text.ToString()));
            text.Clear();
        }
    }

    private static string? ListMarker(string line)
    {
        if (line.Length > 1 && line[0] is '-' or '+' or '*' && char.IsWhiteSpace(line[1]))
            return line[..1];
        int index = 0;
        while (index < line.Length && char.IsAsciiDigit(line[index]))
            index++;
        return index is > 0 and <= 9 && index + 1 < line.Length && line[index] is '.' or ')' &&
            char.IsWhiteSpace(line[index + 1]) ? line[..(index + 1)] : null;
    }
}
