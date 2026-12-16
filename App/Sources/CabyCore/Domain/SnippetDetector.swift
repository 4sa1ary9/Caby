import Foundation

public enum SnippetLanguage: String, Codable, CaseIterable, Sendable {
    case python, c, cpp, java, go, rust, typescript, javascript, shell, git
    case json, swift, kotlin, sql, lua, unknown

    public var label: String? {
        switch self {
        case .python: "Python"
        case .c: "C"
        case .cpp: "C++"
        case .java: "Java"
        case .go: "Go"
        case .rust: "Rust"
        case .typescript: "TypeScript"
        case .javascript: "JavaScript"
        case .shell: "Shell"
        case .git: "Git"
        case .json: "JSON"
        case .swift: "Swift"
        case .kotlin: "Kotlin"
        case .sql: "SQL"
        case .lua: "Lua"
        case .unknown: nil
        }
    }

    fileprivate var builtInTrackID: String? {
        switch self {
        case .c, .cpp: "c-cpp"
        case .python, .java, .go, .rust, .typescript, .javascript, .shell, .git: rawValue
        case .json, .swift, .kotlin, .sql, .lua, .unknown: nil
        }
    }
}

public struct DetectedSnippet: Codable, Equatable, Sendable {
    public enum Confidence: String, Codable, Sendable {
        case low, medium, high
    }

    public let language: SnippetLanguage
    public let languageLabel: String?
    public let trackID: String
    public let frameworkTrackIDs: [String]
    public let confidence: Confidence
}

public enum SnippetDetector {
    public static func detect(
        _ source: String,
        fileExtension: String? = nil,
        languageHint: String? = nil,
        curriculum: Curriculum? = nil,
        enabledFrameworkIDs: [String] = []
    ) -> DetectedSnippet {
        let hintLanguage = languageHint.flatMap(language(for:))
        let extensionLanguage = fileExtension.flatMap(language(for:))
        let hintTrack = [languageHint, fileExtension].compactMap { hint in
            hint.flatMap { curriculum?.track(named: normalizedHint($0)) }
        }.first { $0.kind == .language }
        let (language, confidence) = identify(source, hint: hintLanguage, byExtension: extensionLanguage)
        let namedTrack = language.label.flatMap { curriculum?.track(named: $0) }
        let customTrack = namedTrack?.kind == .language ? namedTrack : (language == .unknown ? hintTrack : nil)
        return DetectedSnippet(
            language: language,
            languageLabel: language.label ?? customTrack?.name,
            trackID: language.builtInTrackID ?? customTrack?.id ?? "general",
            frameworkTrackIDs: frameworks(in: source, language: language, curriculum: curriculum, enabled: enabledFrameworkIDs),
            confidence: language == .unknown && customTrack != nil ? .medium : confidence
        )
    }

    private static func identify(
        _ source: String, hint: SnippetLanguage?, byExtension: SnippetLanguage?
    ) -> (SnippetLanguage, DetectedSnippet.Confidence) {
        if source.hasPrefix("#!") {
            let firstLine = String(source.prefix { !$0.isNewline })
            let range = NSRange(location: 0, length: firstLine.utf16.count)
            if let shebang = shebangPatterns.first(where: { $0.pattern.firstMatch(in: firstLine, range: range) != nil }) {
                return (shebang.label, .high)
            }
        }
        let firstCharacter = source.first { !$0.isWhitespace }
        if firstCharacter == "{", (try? JSONSerialization.jsonObject(with: Data(source.utf8))) != nil {
            if (hint ?? byExtension) == .python { return (.python, .medium) }
            return (.json, .high)
        }
        if let commands = commandLanguage(in: source) { return (commands, .medium) }
        if let hint { return (hint, .high) }
        if byExtension == .json { return (.json, .high) }
        let range = NSRange(location: 0, length: source.utf16.count)
        if let signal = syntax.first(where: { $0.pattern.firstMatch(in: source, range: range) != nil })?.label {
            switch (signal, byExtension) {
            case (.javascript, .typescript): return (.typescript, .medium)
            case (.c, .cpp): return (.cpp, .medium)
            case (.go, .swift): return (.swift, .medium)
            default: return (signal, .medium)
            }
        }
        if let byExtension { return (byExtension, .medium) }
        if firstCharacter == "[", (try? JSONSerialization.jsonObject(with: Data(source.utf8))) != nil {
            return (.json, .low)
        }
        return (.unknown, .low)
    }

    private static func commandLanguage(in text: String) -> SnippetLanguage? {
        var language: SnippetLanguage?
        for line in text.split(whereSeparator: \.isNewline) {
            var tokens = line.split(maxSplits: 4, whereSeparator: \.isWhitespace).makeIterator()
            var token = tokens.next()
            if token == "$" || token == "%" || token == "❯" { token = tokens.next() }
            if token == "sudo" || token == "command" { token = tokens.next() }
            guard let command = token, !command.hasPrefix("#") else { continue }
            if command == "git", let subcommand = tokens.next(),
               gitCommands.contains(subcommand) || subcommand.hasPrefix("-") {
                if language == nil { language = .git }
            } else if shellCommands.contains(command) {
                language = .shell
            } else {
                return nil
            }
        }
        return language
    }

    private static func frameworks(
        in source: String, language: SnippetLanguage, curriculum: Curriculum?, enabled: [String]
    ) -> [String] {
        var ids: [String] = []
        switch language {
        case .python, .unknown, .javascript, .typescript:
            let range = NSRange(location: 0, length: source.utf16.count)
            ids = frameworkPatterns.compactMap { $0.pattern.firstMatch(in: source, range: range) != nil ? $0.label : nil }
        case .json: return []
        default: break
        }
        for track in curriculum?.tracks ?? [] where track.kind == .framework {
            guard (track.origin == .user || enabled.contains(track.id)), !ids.contains(track.id) else { continue }
            let names = ([track.name] + track.aliases).filter { !$0.isEmpty }
            guard !names.isEmpty else { continue }
            let name = "(?:" + names.map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|") + ")"
            let pattern = #"(?<![\w$])(?:(?:import|from)\h+\#(name)(?![\w$-])|(?:require\h*\(\h*|from\h+)['"]\#(name)['"]|\#(name)\.\w)"#
            if source.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil {
                ids.append(track.id)
            }
        }
        return ids
    }

    private static func normalizedHint(_ hint: String) -> String {
        hint.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
    }

    static func language(for hint: String) -> SnippetLanguage? {
        languages[normalizedHint(hint)]
    }

    private static let languages: [String: SnippetLanguage] = [
        "py": .python, "pyw": .python, "python": .python, "python3": .python,
        "c": .c, "h": .c, "c++": .cpp, "cpp": .cpp, "cc": .cpp, "cxx": .cpp,
        "hpp": .cpp, "hh": .cpp, "hxx": .cpp, "c-cpp": .cpp, "c / c++": .cpp,
        "java": .java, "go": .go, "golang": .go, "rust": .rust, "rs": .rust,
        "typescript": .typescript, "ts": .typescript, "tsx": .typescript, "mts": .typescript, "cts": .typescript,
        "javascript": .javascript, "js": .javascript, "jsx": .javascript, "mjs": .javascript, "cjs": .javascript,
        "shell": .shell, "sh": .shell, "bash": .shell, "zsh": .shell, "fish": .shell, "shellscript": .shell,
        "git": .git, "json": .json, "swift": .swift, "kotlin": .kotlin, "kt": .kotlin, "kts": .kotlin,
        "sql": .sql, "lua": .lua,
    ]

    private static let shebangPatterns = compiledPatterns([
        (SnippetLanguage.python, #"\bpython(?:[23](?:\.\d+)?)?\b"#),
        (.shell, #"\b(?:sh|bash|zsh|dash|ksh|fish)\b"#),
    ])

    private static let syntax = compiledPatterns([
        (SnippetLanguage.python, #"(?m)^\h*(?:(?:async\h+)?def\h+\w+\h*\(|from\h+[\w.]+\h+import\h+|import\h+(?:torch|transformers|peft|langchain|langgraph)\b|(?:if|for|while|class)\h+[^;{}\n]+:\h*(?:#.*)?$)|\[[^\n\[\]]+\h+for\h+\w+\h+in\h+"#),
        (.rust, #"(?m)^\h*(?:(?:pub(?:\([^)]*\))?\h+)?(?:async\h+)?fn\h+\w+\h*\(|(?:use\h+(?:std|crate|super)::|let\h+mut\h+))|\bprintln!\h*\("#),
        (.cpp, #"\bstd::(?:vector|string|cout|cerr|unique_ptr|shared_ptr|move|unordered_map|map|set|optional|array|size_t|ranges|sort)\b|(?m)^\s*(?:template\s*<|namespace\s+\w+\s*\{|#\s*include\s*<(?:iostream|vector|string|memory|algorithm)>)"#),
        (.java, #"\bSystem\.out\.|(?m)^\s*(?:import\s+java\.|public\s+(?:(?:abstract|final)\s+)?class\s+\w+|(?:public|private)\s+static\s+void\s+\w+\s*\()"#),
        (.c, #"(?m)^\s*(?:#\s*include\s*<\w+\.h>|(?:int|void|char|long|double)\s+\w+\s*\([^;\n]*\)\s*\{)"#),
        (.swift, #"(?m)^\h*(?:import\h+(?:SwiftUI|AppKit|Foundation|Combine)\b|@MainActor\b|func\h+\w+\h*\([^)]*(?::\h*[A-Z]\w+|\)\h*(?:async\h*)?(?:throws\h*)?->))"#),
        (.go, #"(?m)^\h*(?:package\h+\w+\h*$|func\h+\w+\h*\([^():]*\)\h*(?:\w+\h*)?\{|import\h+\x22(?:fmt|net/http|os|context)\x22)|\bfmt\.(?:Print|Errorf)"#),
        (.typescript, #"(?m)^\s*(?:export\s+)?(?:interface\s+\w+\s*(?:<[^>]+>\s*)?\{|type\s+\w+\s*(?:<[^>]+>\s*)?=|(?:const|let|var)\s+\w+\s*:\s*[\w\[\] |<>]+\s*=)"#),
        (.kotlin, #"(?m)^\s*(?:fun\s+\w+\s*\(|data\s+class\s+\w+\s*\()"#),
        (.lua, #"(?m)^\s*local\s+(?:function\b|\w+\s*=)"#),
        (.sql, #"(?im)^\s*(?:SELECT\s+.+\s+FROM\s+|INSERT\s+INTO\s+|CREATE\s+TABLE\s+)"#),
        (.javascript, #"(?m)^\s*(?:export\s+)?(?:const\s+\w+\s*=|function\s+\w+\s*\(|import\s+[^;\n]+\s+from\s+['"])|\bconsole\.(?:log|error)\s*\(|(?:\)|\w)\s*=>"#),
        (.shell, #"(?m)^\s*(?:export\s+[A-Za-z_]\w*=|if\s+\[|for\s+\w+\s+in\s+[^\n]*;\s*do\b)"#),
    ])

    private static let frameworkPatterns = compiledPatterns([
        ("pytorch", #"\b(?:import\s+torch\b|from\s+torch(?:\.|\s)|torch\.[A-Za-z_]\w*|nn\.Module\b)"#),
        ("transformers", #"\b(?:import\s+(?:transformers|peft)\b|from\s+(?:transformers|peft)(?:\.|\s)|(?:AutoModel\w*|AutoTokenizer)\.from_pretrained\b|(?:TrainingArguments|LoraConfig|get_peft_model)\s*\()"#),
        ("langchain", #"\b(?:import\s+(?:langchain|langgraph)\b|from\s+(?:langchain(?:_\w+)?|langgraph)(?:\.|\s)|(?:langchain|langgraph)[/'"]|(?:RunnableLambda|RunnableSequence|RunnablePassthrough|StateGraph|ChatPromptTemplate)\s*\()"#),
    ])

    private static func compiledPatterns<Label>(_ patterns: [(Label, String)]) -> [(label: Label, pattern: NSRegularExpression)] {
        patterns.map { (label: $0.0, pattern: try! NSRegularExpression(pattern: $0.1)) }
    }

    private static let gitCommands: Set<Substring> = [
        "add", "am", "bisect", "blame", "branch", "checkout", "cherry-pick", "clone", "commit", "config",
        "diff", "fetch", "grep", "init", "log", "merge", "mv", "pull", "push", "rebase", "reflog",
        "remote", "reset", "restore", "revert", "rm", "show", "stash", "status", "submodule", "switch",
        "tag", "worktree",
    ]

    private static let shellCommands: Set<Substring> = [
        "awk", "cat", "cd", "chmod", "chown", "cp", "curl", "cut", "df", "docker", "du", "echo", "find",
        "grep", "head", "kill", "lsof", "ls", "mkdir", "mv", "nc", "netstat", "nohup", "npm", "open",
        "pgrep", "pkill", "ps", "pwd", "rg", "rm", "scp", "sed", "sort", "ss", "ssh", "tail", "tar",
        "tee", "touch", "tr", "uniq", "unzip", "wc", "which", "xargs", "zip",
    ]
}
