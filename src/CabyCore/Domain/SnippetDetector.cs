using System.Text.Json;
using System.Text.RegularExpressions;

namespace CabyCore.Domain;

public enum SnippetLanguage
{
    Unknown, Python, C, Cpp, Java, Go, Rust, TypeScript, JavaScript, Shell, Git, Json, Swift, Kotlin, Sql, Lua
}

public enum SnippetConfidence { Low, Medium, High }

public sealed record DetectedSnippet(
    SnippetLanguage Language,
    string? LanguageLabel,
    string TrackId,
    string[] FrameworkTrackIds,
    SnippetConfidence Confidence);

public static class SnippetDetector
{
    public static DetectedSnippet Detect(
        string source, string? fileExtension = null, string? languageHint = null, Curriculum? curriculum = null)
    {
        string hint = NormalizeHint(languageHint);
        string extension = NormalizeHint(fileExtension);
        var (language, confidence) = Identify(
            source, LanguageHints.GetValueOrDefault(hint), LanguageHints.GetValueOrDefault(extension));
        string? label = language switch
        {
            SnippetLanguage.Unknown => null,
            SnippetLanguage.Cpp => "C++",
            SnippetLanguage.Json => "JSON",
            SnippetLanguage.Sql => "SQL",
            _ => language.ToString()
        };

        string? builtInTrack = language switch
        {
            SnippetLanguage.C or SnippetLanguage.Cpp => "c-cpp",
            SnippetLanguage.Python or SnippetLanguage.Java or SnippetLanguage.Go or SnippetLanguage.Rust
                or SnippetLanguage.TypeScript or SnippetLanguage.JavaScript or SnippetLanguage.Shell or SnippetLanguage.Git
                => language.ToString().ToLowerInvariant(),
            _ => null
        };
        Track? namedTrack = builtInTrack is null && curriculum is not null
            ? curriculum.FindTrack(hint, TrackKind.Language) ?? curriculum.FindTrack(label ?? "", TrackKind.Language)
                ?? curriculum.FindTrack(extension, TrackKind.Language)
            : null;
        string[] frameworks = language is SnippetLanguage.Python or SnippetLanguage.JavaScript
            or SnippetLanguage.TypeScript or SnippetLanguage.Unknown
            ? FrameworkPatterns.Where(pattern => pattern.Signal.IsMatch(source)).Select(pattern => pattern.TrackId).ToArray()
            : [];

        return new(language, label ?? namedTrack?.Name, builtInTrack ?? namedTrack?.Id ?? "general", frameworks,
            language == SnippetLanguage.Unknown && namedTrack is not null ? SnippetConfidence.Medium : confidence);
    }

    private static (SnippetLanguage Language, SnippetConfidence Confidence) Identify(
        string source, SnippetLanguage hint, SnippetLanguage extension)
    {
        ReadOnlySpan<char> trimmed = source.AsSpan().TrimStart();
        if (trimmed.StartsWith("#!", StringComparison.Ordinal))
        {
            int end = trimmed.IndexOfAny('\r', '\n');
            string line = (end < 0 ? trimmed : trimmed[..end]).ToString();
            string interpreter = ShebangInterpreter.Match(line).Groups[1].Value;
            var language = interpreter switch
            {
                "node" or "nodejs" or "deno" => SnippetLanguage.JavaScript,
                "sh" or "bash" or "zsh" or "dash" or "ksh" or "fish" or "pwsh" => SnippetLanguage.Shell,
                "swift" => SnippetLanguage.Swift,
                _ when PythonInterpreter.IsMatch(interpreter) => SnippetLanguage.Python,
                _ when LuaInterpreter.IsMatch(interpreter) => SnippetLanguage.Lua,
                _ => SnippetLanguage.Unknown
            };
            if (language != SnippetLanguage.Unknown)
                return (language, SnippetConfidence.High);
        }

        char first = trimmed.IsEmpty ? '\0' : trimmed[0];
        if (first == '{' && IsJson(source))
        {
            var metadata = hint != SnippetLanguage.Unknown ? hint : extension;
            return metadata == SnippetLanguage.Python
                ? (SnippetLanguage.Python, SnippetConfidence.Medium)
                : (SnippetLanguage.Json, SnippetConfidence.High);
        }

        if (CommandLanguage(source) is { } command)
            return (command, SnippetConfidence.Medium);
        if (hint != SnippetLanguage.Unknown)
            return (hint, SnippetConfidence.High);
        if (extension == SnippetLanguage.Json)
            return (extension, SnippetConfidence.High);

        foreach (var rule in SyntaxPatterns)
        {
            if (!rule.Signal.IsMatch(source))
                continue;
            var language = (rule.Language, extension) switch
            {
                (SnippetLanguage.JavaScript, SnippetLanguage.TypeScript) => SnippetLanguage.TypeScript,
                (SnippetLanguage.C, SnippetLanguage.Cpp) => SnippetLanguage.Cpp,
                (SnippetLanguage.Go, SnippetLanguage.Swift) => SnippetLanguage.Swift,
                _ => rule.Language
            };
            return (language, SnippetConfidence.Medium);
        }

        if (extension != SnippetLanguage.Unknown)
            return (extension, SnippetConfidence.Medium);
        if (first == '[' && IsJson(source))
            return (SnippetLanguage.Json, SnippetConfidence.Low);
        return (SnippetLanguage.Unknown, SnippetConfidence.Low);
    }

    private static SnippetLanguage? CommandLanguage(string source)
    {
        using var reader = new StringReader(source);
        bool hasGit = false;
        bool hasShell = false;
        while (reader.ReadLine() is { } line)
        {
            string[] words = line.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries);
            int index = 0;
            if (index < words.Length && words[index] is "$" or "%" or "❯")
                index++;
            while (index < words.Length && words[index] is "sudo" or "command" or "env")
                index++;
            if (index == words.Length || words[index].StartsWith('#'))
                continue;

            string name = words[index];
            if ((name is "git" or "git.exe") && (index + 1 == words.Length ||
                words[index + 1].StartsWith('-') || GitCommands.Contains(words[index + 1])))
                hasGit = true;
            else if (ShellCommands.Contains(name))
                hasShell = true;
            else
                return null;
        }
        return hasShell ? SnippetLanguage.Shell : hasGit ? SnippetLanguage.Git : null;
    }

    private static bool IsJson(string source)
    {
        try
        {
            using var document = JsonDocument.Parse(source);
            return true;
        }
        catch (JsonException)
        {
            return false;
        }
    }

    private static string NormalizeHint(string? hint) => hint?.Trim().TrimStart('.').ToLowerInvariant() ?? "";
    private static Regex Signal(string pattern) => new(pattern, RegexOptions.CultureInvariant | RegexOptions.NonBacktracking);

    private static readonly Dictionary<string, SnippetLanguage> LanguageHints = new()
    {
        ["py"] = SnippetLanguage.Python, ["pyw"] = SnippetLanguage.Python, ["python"] = SnippetLanguage.Python,
        ["python3"] = SnippetLanguage.Python, ["c"] = SnippetLanguage.C, ["h"] = SnippetLanguage.C,
        ["c++"] = SnippetLanguage.Cpp, ["cpp"] = SnippetLanguage.Cpp, ["cc"] = SnippetLanguage.Cpp,
        ["cxx"] = SnippetLanguage.Cpp, ["hpp"] = SnippetLanguage.Cpp, ["hh"] = SnippetLanguage.Cpp,
        ["hxx"] = SnippetLanguage.Cpp, ["c-cpp"] = SnippetLanguage.Cpp, ["c / c++"] = SnippetLanguage.Cpp,
        ["java"] = SnippetLanguage.Java, ["go"] = SnippetLanguage.Go, ["golang"] = SnippetLanguage.Go,
        ["rust"] = SnippetLanguage.Rust, ["rs"] = SnippetLanguage.Rust, ["typescript"] = SnippetLanguage.TypeScript,
        ["ts"] = SnippetLanguage.TypeScript, ["tsx"] = SnippetLanguage.TypeScript, ["mts"] = SnippetLanguage.TypeScript,
        ["cts"] = SnippetLanguage.TypeScript, ["javascript"] = SnippetLanguage.JavaScript, ["js"] = SnippetLanguage.JavaScript,
        ["jsx"] = SnippetLanguage.JavaScript, ["mjs"] = SnippetLanguage.JavaScript, ["cjs"] = SnippetLanguage.JavaScript,
        ["shell"] = SnippetLanguage.Shell, ["sh"] = SnippetLanguage.Shell, ["bash"] = SnippetLanguage.Shell,
        ["zsh"] = SnippetLanguage.Shell, ["fish"] = SnippetLanguage.Shell, ["shellscript"] = SnippetLanguage.Shell,
        ["powershell"] = SnippetLanguage.Shell, ["pwsh"] = SnippetLanguage.Shell, ["ps1"] = SnippetLanguage.Shell,
        ["git"] = SnippetLanguage.Git, ["json"] = SnippetLanguage.Json, ["swift"] = SnippetLanguage.Swift,
        ["kotlin"] = SnippetLanguage.Kotlin, ["kt"] = SnippetLanguage.Kotlin, ["kts"] = SnippetLanguage.Kotlin,
        ["sql"] = SnippetLanguage.Sql, ["lua"] = SnippetLanguage.Lua
    };

    private static readonly Regex ShebangInterpreter = Signal(
        @"^#![ \t]*(?:[^ \t]+[/\\])?(?:env(?:[ \t]+(?:-\S+|\w+=\S+))*[ \t]+(?:[^ \t]+[/\\])?)?([\w.-]+)(?:[ \t]|$)");
    private static readonly Regex PythonInterpreter = Signal(@"^python(?:[23](?:\.\d+)?)?$");
    private static readonly Regex LuaInterpreter = Signal(@"^lua(?:5\.\d)?$");

    // Earlier signals distinguish syntax shared by multiple languages.
    private static readonly (SnippetLanguage Language, Regex Signal)[] SyntaxPatterns =
    [
        (SnippetLanguage.Python, Signal(@"(?m)^\s*(?:(?:async[ \t]+)?def[ \t]+\w+[ \t]*\(|from[ \t]+[\w.]+[ \t]+import\b|import[ \t]+(?:torch|transformers|peft|langchain\w*|langgraph)\b|(?:if|for|while|class)[ \t]+[^;{}\r\n]+:[ \t]*(?:#[^\r\n]*)?\r?$)|\[[^\r\n\[\]]+[ \t]+for[ \t]+\w+[ \t]+in\b")),
        (SnippetLanguage.Rust, Signal(@"(?m)^\s*(?:(?:pub(?:\([^)]*\))?[ \t]+)?(?:async[ \t]+)?fn[ \t]+\w+[ \t]*\(|use[ \t]+(?:std|crate|super)::|let[ \t]+mut[ \t]+)|\bprintln![ \t]*\(")),
        (SnippetLanguage.Cpp, Signal(@"\bstd::\w+|(?m)^\s*(?:template[ \t]*<|namespace[ \t]+\w+[ \t]*\{|#[ \t]*include[ \t]*<(?:iostream|vector|string|memory|algorithm)>)")),
        (SnippetLanguage.Java, Signal(@"\bSystem\.out\.|(?m)^\s*(?:import[ \t]+java\.|public[ \t]+(?:(?:abstract|final)[ \t]+)?class[ \t]+\w+|(?:public|private)[ \t]+static[ \t]+void[ \t]+\w+[ \t]*\()")),
        (SnippetLanguage.C, Signal(@"(?m)^\s*(?:#[ \t]*include[ \t]*<\w+\.h>|(?:int|void|char|long|double)[ \t]+\w+[ \t]*\([^;\r\n]*\)[ \t]*\{)")),
        (SnippetLanguage.Swift, Signal(@"(?m)^\s*(?:import[ \t]+(?:SwiftUI|AppKit|Foundation|Combine)\b|@MainActor\b|func[ \t]+\w+[ \t]*\([^\r\n)]*(?::[ \t]*[A-Z]\w+|\)[ \t]*(?:async[ \t]+)?(?:throws[ \t]+)?->))")),
        (SnippetLanguage.Go, Signal("""(?m)^\s*(?:package[ \t]+\w+[ \t]*\r?$|func[ \t]+\w+[ \t]*\([^():]*\)[ \t]*(?:\w+[ \t]*)?\{|import[ \t]+"(?:fmt|net/http|os|context)")|\bfmt\.(?:Print|Errorf)""")),
        (SnippetLanguage.TypeScript, Signal(@"(?m)^\s*(?:export[ \t]+)?(?:interface[ \t]+\w+[ \t]*(?:<[^>]+>[ \t]*)?\{|type[ \t]+\w+[ \t]*(?:<[^>]+>[ \t]*)?=|(?:const|let|var)[ \t]+\w+[ \t]*:[ \t]*[\w\[\] |<>]+[ \t]*=)")),
        (SnippetLanguage.Kotlin, Signal(@"(?m)^\s*(?:(?:suspend[ \t]+)?fun[ \t]+\w+[ \t]*\(|data[ \t]+class[ \t]+\w+[ \t]*\()")),
        (SnippetLanguage.Lua, Signal(@"(?m)^\s*local[ \t]+(?:function\b|\w+[ \t]*=)")),
        (SnippetLanguage.Sql, Signal(@"(?im)^\s*(?:SELECT\s+(?:[\s\S]+?\s+FROM\s+|[^\r\n;]+;)|INSERT\s+INTO\s+|CREATE\s+TABLE\s+|UPDATE\s+\S+\s+SET\s+|DELETE\s+FROM\s+)")),
        (SnippetLanguage.JavaScript, Signal("""(?m)^\s*(?:export[ \t]+)?(?:const[ \t]+\w+[ \t]*=|function[ \t]+\w+[ \t]*\(|import[ \t]+[^;\r\n]+[ \t]+from[ \t]+['"])|\bconsole\.(?:log|error)[ \t]*\(|(?:\)|\w)[ \t]*=>""")),
        (SnippetLanguage.Shell, Signal(@"(?m)^\s*(?:export[ \t]+[A-Za-z_]\w*=|if[ \t]+\[|for[ \t]+\w+[ \t]+in[^\r\n]*;[ \t]*do\b|[A-Za-z_]\w*-[A-Za-z]\w+[ \t]+-[A-Za-z]\w*\b|\w+[ \t]+<<-?[ \t]*\S)"))
    ];

    private static readonly (string TrackId, Regex Signal)[] FrameworkPatterns =
    [
        ("pytorch", Signal(@"\b(?:import[ \t]+torch\b|from[ \t]+torch(?:\.|[ \t])|torch\.[A-Za-z_]\w*|nn\.Module\b)")),
        ("transformers", Signal(@"\b(?:import[ \t]+(?:transformers|peft)\b|from[ \t]+(?:transformers|peft)(?:\.|[ \t])|(?:AutoModel\w*|AutoTokenizer)\.from_pretrained\b|(?:TrainingArguments|LoraConfig|get_peft_model)[ \t]*\()")),
        ("langchain", Signal("""\b(?:import[ \t]+(?:langchain\w*|langgraph)\b|from[ \t]+(?:langchain\w*|langgraph)(?:\.|[ \t])|(?:langchain|langgraph)[/'"]|(?:RunnableLambda|RunnableSequence|RunnablePassthrough|StateGraph|ChatPromptTemplate)[ \t]*\()"""))
    ];

    private static readonly HashSet<string> GitCommands =
    [
        "add", "am", "bisect", "blame", "branch", "checkout", "cherry-pick", "clean", "clone", "commit",
        "config", "diff", "fetch", "grep", "init", "log", "merge", "mv", "pull", "push", "rebase", "reflog",
        "remote", "reset", "restore", "revert", "rm", "show", "stash", "status", "submodule", "switch", "tag", "worktree"
    ];

    private static readonly HashSet<string> ShellCommands =
    [
        "awk", "cat", "cd", "chmod", "chown", "cp", "curl", "cut", "df", "docker", "du", "echo", "find",
        "grep", "head", "kill", "lsof", "ls", "mkdir", "mv", "nc", "netstat", "nohup", "npm", "open", "pgrep",
        "pkill", "printf", "ps", "pwd", "rg", "rm", "scp", "sed", "sort", "ss", "ssh", "tail", "tar", "tee", "touch",
        "tr", "uniq", "unzip", "wc", "which", "xargs", "zip"
    ];
}
