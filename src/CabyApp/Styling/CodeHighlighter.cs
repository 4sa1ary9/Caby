using System.Text;
using Avalonia.Controls.Documents;
using Avalonia.Media;
using Avalonia.Styling;
using CabyCore.Domain;

namespace CabyApp.Styling;

public static class CodeHighlighter
{
    private enum Tone { Plain, Keyword, String, Number, Comment, Call, Inserted, Selection }

    private static readonly IBrush?[] Light = Palette(
        "#8C2B83", "#9B3A22", "#1A6188", "#506B59", "#194F94", "#596C7D", "#BAD6FA");
    private static readonly IBrush?[] Dark = Palette(
        "#D7A2EF", "#AED49B", "#F0BF86", "#8DAA9B", "#9BC5FC", "#A0B0C5", "#3D567B");

    private static readonly HashSet<string> Common = Words(
        "if else for while do switch case default break continue return true false null new try catch throw class import public private static");
    private static readonly Dictionary<string, HashSet<string>> Keywords = new()
    {
        ["python"] = Words("and as assert async await class def del elif except False finally from global in is lambda None nonlocal not or pass raise True with yield match self"),
        ["cpp"] = Words("alignas asm auto bool char const constexpr double enum extern float friend inline int long namespace noexcept nullptr operator override protected short signed sizeof struct template this typedef typename union unsigned using virtual void volatile"),
        ["java"] = Words("abstract assert boolean byte char double enum extends final finally float implements instanceof int interface long native package protected short super synchronized this throws void"),
        ["go"] = Words("chan const defer fallthrough func go goto interface map nil package range select struct type var"),
        ["rust"] = Words("as async await const crate dyn enum extern fn impl let loop match mod move mut pub ref self Self struct super trait type unsafe use where None Some Ok Err"),
        ["typescript"] = Words("abstract any as async await boolean const declare delete export extends from function implements infer interface keyof let module namespace never number of readonly string super this type typeof undefined unknown var void yield"),
        ["shell"] = Words("alias begin coproc done elif esac export fi function in local readonly set then time trap unset until"),
        ["powershell"] = Words("begin class data dynamicparam end enum exit filter foreach from function param process return throw trap until using var where write-host get-childitem select-object"),
        ["git"] = Words("git add bisect branch checkout cherry-pick clone commit diff fetch grep init log merge mv pull push rebase reflog remote reset restore revert rm show stash status switch tag"),
        ["sql"] = Words("alter and as asc between by create cross delete desc distinct drop exists from full group having in inner insert into is join left limit not offset on or order outer right select set table union update values view where with"),
        ["swift"] = Words("actor as async await case catch defer deinit enum extension fileprivate func guard init inout internal let mutating nil open protocol self struct super throws typealias var"),
        ["kotlin"] = Words("actual as by companion constructor data enum fun in infix init inline interface internal is lateinit object open override package sealed suspend typealias val var when"),
        ["lua"] = Words("and elseif end function goto in local nil not or repeat then until")
    };

    public static IReadOnlyList<Inline> Highlight(string text, string? language, ThemeVariant theme,
        AnnotationOutput? annotation = null, IReadOnlyList<TextRange>? highlighted = null)
    {
        var mode = Normalize(language);
        var palette = theme == ThemeVariant.Dark ? Dark : Light;
        var marks = new SortedDictionary<int, (int Inserted, int Selected)>();
        if (annotation is { Insertions.Count: > 0 })
        {
            // The composer publishes UTF-8 ranges, while Avalonia text and source hit testing use UTF-16.
            var bytes = Encoding.UTF8.GetBytes(text);
            int byteOffset = 0, textOffset = 0;
            foreach (var insertion in annotation.Insertions)
            {
                textOffset += Encoding.UTF8.GetCharCount(bytes.AsSpan(byteOffset, insertion.Location - byteOffset));
                int length = Encoding.UTF8.GetCharCount(bytes.AsSpan(insertion.Location, insertion.Length));
                Mark(new TextRange(textOffset, length), inserted: true);
                textOffset += length;
                byteOffset = insertion.End;
            }
        }
        if (highlighted is not null)
            foreach (var range in highlighted)
                Mark(range, inserted: false);

        var boundaries = marks.ToArray();
        int boundary = 0, insertedCount = 0, selectedCount = 0;
        var inlines = new List<Inline>();
        var tokens = Tokenize(text, mode);
        int runStart = 0;
        Tone previousTone = Tone.Plain;
        bool previousSelected = false;

        foreach (var token in tokens)
        {
            for (int start = token.Start; start < token.End;)
            {
                while (boundary < boundaries.Length && boundaries[boundary].Key <= start)
                {
                    var change = boundaries[boundary++].Value;
                    insertedCount += change.Inserted;
                    selectedCount += change.Selected;
                }
                int end = boundary < boundaries.Length ? Math.Min(token.End, boundaries[boundary].Key) : token.End;
                Tone tone = insertedCount > 0 ? Tone.Inserted : token.Tone;
                bool selected = selectedCount > 0;
                if (tone != previousTone || selected != previousSelected)
                {
                    AppendRun(start);
                    runStart = start;
                    previousTone = tone;
                    previousSelected = selected;
                }
                start = end;
            }
        }

        AppendRun(text.Length);
        return inlines;

        void AppendRun(int end)
        {
            if (end <= runStart)
                return;
            var run = new Run(text[runStart..end]);
            if (palette[(int)previousTone] is { } color)
                run.Foreground = color;
            if (previousSelected)
                run.Background = palette[(int)Tone.Selection];
            inlines.Add(run);
        }

        void Mark(TextRange range, bool inserted)
        {
            int start = Math.Clamp(range.Location, 0, text.Length);
            int end = (int)Math.Clamp((long)range.Location + range.Length, start, text.Length);
            if (start == end)
                return;
            var first = marks.GetValueOrDefault(start);
            var last = marks.GetValueOrDefault(end);
            marks[start] = inserted ? (first.Inserted + 1, first.Selected) : (first.Inserted, first.Selected + 1);
            marks[end] = inserted ? (last.Inserted - 1, last.Selected) : (last.Inserted, last.Selected - 1);
        }
    }

    private static IEnumerable<(int Start, int End, Tone Tone)> Tokenize(string text, string language)
    {
        var keywords = Keywords.GetValueOrDefault(language);
        bool insensitive = language is "sql" or "powershell";
        bool slashComments = language is "cpp" or "java" or "go" or "rust" or "typescript" or "swift" or "kotlin" or "";
        bool hashComments = language is "python" or "shell" or "powershell" or "git" or "";
        for (int start = 0; start < text.Length;)
        {
            int end = start + 1;
            char current = text[start];
            char next = end < text.Length ? text[end] : '\0';
            Tone tone = Tone.Plain;
            string? closing = (current, next) switch
            {
                ('/', '*') when slashComments || language == "sql" => "*/",
                ('<', '#') when language == "powershell" => "#>",
                ('-', '-') when language == "lua" && text.AsSpan(start).StartsWith("--[[") => "]]",
                _ => null
            };
            if (closing is not null)
            {
                int finish = text.IndexOf(closing, start + 2, StringComparison.Ordinal);
                end = finish < 0 ? text.Length : finish + closing.Length;
                tone = Tone.Comment;
            }
            else if ((current == '/' && next == '/' && slashComments) ||
                (current == '#' && hashComments) || (current == '-' && next == '-' && language is "sql" or "lua"))
            {
                while (end < text.Length && text[end] is not ('\r' or '\n'))
                    end++;
                tone = Tone.Comment;
            }
            else if (current == '⋯')
            {
                tone = Tone.Comment;
            }
            else if (current is '\'' or '"' || (current == '`' && language is "typescript" or "go" or "shell"))
            {
                bool multiline = current == '`' || (language is "python" or "java" or "kotlin" or "swift" &&
                    start + 2 < text.Length && next == current && text[start + 2] == current);
                int quotes = multiline && current != '`' ? 3 : 1;
                end = StringEnd(text, start, current, quotes, multiline, language);
                tone = Tone.String;
            }
            else if (char.IsDigit(current))
            {
                while (end < text.Length && (char.IsLetterOrDigit(text[end]) || text[end] == '_' ||
                    (text[end] == '.' && end + 1 < text.Length && char.IsDigit(text[end + 1])) ||
                    (text[end] is '+' or '-' && text[end - 1] is 'e' or 'E')))
                    end++;
                tone = Tone.Number;
            }
            else if (char.IsLetter(current) || current is '_' or '$')
            {
                while (end < text.Length && (char.IsLetterOrDigit(text[end]) || text[end] is '_' or '$' ||
                    (language == "powershell" && text[end] == '-' && end + 1 < text.Length && char.IsLetter(text[end + 1]))))
                    end++;
                var word = text[start..end];
                if (insensitive)
                    word = word.ToLowerInvariant();
                if ((language != "json" && Common.Contains(word)) || keywords?.Contains(word) == true ||
                    (language == "json" && word is "true" or "false" or "null"))
                    tone = Tone.Keyword;
                else if (FollowedByCall(text, end))
                    tone = Tone.Call;
            }

            yield return (start, end, tone);
            start = end;
        }
    }

    private static int StringEnd(string text, int start, char quote, int quotes, bool multiline, string language)
    {
        int end = start + quotes;
        while (end < text.Length)
        {
            char current = text[end++];
            if (!multiline && current is '\r' or '\n')
                return end - 1;
            if ((current == '\\' && language != "sql" && !(language == "go" && quote == '`')) ||
                (current == '`' && language == "powershell" && quote == '"'))
            {
                if (end < text.Length)
                    end++;
                continue;
            }
            if (current != quote)
                continue;
            if (end < text.Length && text[end] == quote && (language == "sql" || (language == "powershell" && quote == '\'')))
                end++;
            else if (quotes == 1)
                return end;
            else if (end + 1 < text.Length && text[end] == quote && text[end + 1] == quote)
                return end + 2;
        }
        return end;
    }

    private static bool FollowedByCall(string text, int index)
    {
        while (index < text.Length && text[index] is ' ' or '\t')
            index++;
        return index < text.Length && text[index] == '(';
    }

    private static string Normalize(string? language) => language?.Trim().TrimStart('.').ToLowerInvariant() switch
    {
        "python" or "py" or "python3" => "python",
        "c" or "cpp" or "c++" or "c-cpp" or "c / c++" or "cc" or "h" or "hpp" => "cpp",
        "java" => "java",
        "go" or "golang" => "go",
        "rust" or "rs" => "rust",
        "javascript" or "js" or "jsx" or "typescript" or "ts" or "tsx" => "typescript",
        "shell" or "sh" or "bash" or "zsh" or "fish" => "shell",
        "powershell" or "pwsh" or "ps1" => "powershell",
        "git" => "git",
        "sql" or "sqlite" or "mysql" or "postgresql" => "sql",
        "json" or "jsonc" => "json",
        "swift" => "swift",
        "kt" or "kts" or "kotlin" => "kotlin",
        "lua" => "lua",
        _ => ""
    };

    private static HashSet<string> Words(string words) => new(words.Split(' '), StringComparer.Ordinal);
    private static IBrush?[] Palette(params string[] colors) =>
        [null, .. colors.Select(color => new SolidColorBrush(Color.Parse(color)))];
}
