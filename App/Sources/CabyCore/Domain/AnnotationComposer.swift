import Foundation

public struct AnnotationOutput: Equatable, Sendable {
    public let text: String
    public let insertions: [Range<Int>]
    public let warning: String?

    private let utf16Insertions: [NSRange]

    init(text: String, insertions: [Range<Int>], warning: String?) {
        self.text = text
        self.insertions = insertions
        self.warning = warning
        utf16Insertions = insertions.map { range in
            let start = text.utf8.index(text.utf8.startIndex, offsetBy: range.lowerBound)
            let end = text.utf8.index(start, offsetBy: range.count)
            return NSRange(start..<end, in: text)
        }
    }

    /// 将原文 UTF-16 范围映射到显示文本，跨越新增注释时拆分。
    public func annotatedRanges(for sourceRange: NSRange) -> [NSRange] {
        let sourceLength = text.utf16.count - utf16Insertions.reduce(0) { $0 + $1.length }
        guard sourceRange.location >= 0, sourceRange.length > 0,
              sourceRange.location <= sourceLength - sourceRange.length
        else { return [] }

        let end = NSMaxRange(sourceRange)
        var start = sourceRange.location
        var shift = 0
        var mapped: [NSRange] = []
        for insertion in utf16Insertions {
            let boundary = insertion.location - shift
            guard boundary < end else { break }
            if boundary > start {
                mapped.append(NSRange(location: start + shift, length: boundary - start))
                start = boundary
            }
            shift += insertion.length
        }
        mapped.append(NSRange(location: start + shift, length: end - start))
        return mapped
    }

    /// 返回显示文本偏移对应的原文 UTF-16 偏移，新增注释没有原文坐标。
    public func sourceOffset(at annotatedOffset: Int) -> Int? {
        guard annotatedOffset >= 0, annotatedOffset < text.utf16.count else { return nil }
        var shift = 0
        for insertion in utf16Insertions {
            if annotatedOffset < insertion.location { break }
            if annotatedOffset < NSMaxRange(insertion) { return nil }
            shift += insertion.length
        }
        return annotatedOffset - shift
    }

    public func restores(_ source: String) -> Bool {
        var bytes = Array(text.utf8)
        for range in insertions.reversed() {
            guard range.lowerBound >= 0, range.upperBound <= bytes.count else { return false }
            bytes.removeSubrange(range)
        }
        return bytes.elementsEqual(source.utf8)
    }
}

public enum AnnotationComposer {
    public static func compose(
        source: String, language: SnippetLanguage, mode: TeachingMode, result: TeachingResult,
        excludedTopicIDs: Set<String> = []
    ) -> AnnotationOutput {
        guard result.status == .structured else {
            return AnnotationOutput(text: source, insertions: [], warning: "教学内容完成后可生成注释。")
        }
        let marker: String
        switch language {
        case .python, .shell, .git: marker = "#"
        case .c, .cpp, .java, .go, .rust, .javascript, .typescript: marker = "//"
        default:
            return AnnotationOutput(text: source, insertions: [], warning: "该语言的注释位置无法确认，已保留原文。")
        }
        guard !source.isEmpty else { return AnnotationOutput(text: source, insertions: [], warning: nil) }

        let lines = source.split(omittingEmptySubsequences: false, whereSeparator: isSourceLineBreak)
        let newline = source.first(where: isSourceLineBreak).map(String.init) ?? "\n"
        var offsets = [0]
        for line in lines.dropLast() {
            offsets.append(offsets.last! + line.utf8.count + newlineAtEnd(of: line, in: source, fallback: newline).utf8.count)
        }
        let header = headerLine(lines: lines, language: language)
        let hasOtherLineBreaks = source.contains { $0.isNewline && !isSourceLineBreak($0) }
        var leadingNotes: [String] = []
        var notes: [Int: [String]] = [:]
        var movedToHeader = false
        if mode.sections.contains(.overview), let overview = result.overview {
            leadingNotes = plainLines(overview, limit: 3)
        }
        if mode.sections.contains(.syntax) {
            let insertionLines = hasOtherLineBreaks ? [] : safeLines(lines, header: header, language: language)
            for lesson in result.lessons where !excludedTopicIDs.contains(lesson.topicID) {
                guard let content = lessonSummary(lesson) else { continue }
                if let span = lesson.spans.first(where: {
                    $0.startLine > 0 && insertionLines.contains($0.startLine - 1) && $0.range(in: source) != nil
                }) {
                    notes[span.startLine - 1, default: []].append(content)
                } else {
                    leadingNotes.append(content)
                    movedToHeader = true
                }
            }
        }

        var bytes = Array(source.utf8)
        var ranges: [Range<Int>] = []
        var insertedCount = 0
        let positions = leadingNotes.isEmpty ? Set(notes.keys) : Set(notes.keys).union([header])
        for index in positions.sorted() {
            let offset: Int
            if index < offsets.count {
                offset = index == 0 && source.hasPrefix("\u{FEFF}") ? 3 : offsets[index]
            } else {
                offset = source.utf8.count
            }
            let line = index < lines.count ? lines[index].drop(while: { $0 == "\u{FEFF}" }) : ""
            let indent = line.prefix { $0 == " " || $0 == "\t" }
            let leading = index == header ? leadingNotes.map { "\(marker) \(commentText($0, language: language))" } : []
            let inline = (notes[index] ?? []).map { "\(indent)\(marker) \(commentText($0, language: language))" }
            let comment = (leading + inline).joined(separator: newline)
            let needsLeadingBreak = index >= offsets.count && source.last.map { !isSourceLineBreak($0) } == true
            let insertion = (needsLeadingBreak ? newline : "") + comment + newline
            let start = offset + insertedCount
            let inserted = Array(insertion.utf8)
            bytes.insert(contentsOf: inserted, at: start)
            ranges.append(start..<(start + inserted.count))
            insertedCount += inserted.count
        }

        let output = AnnotationOutput(
            text: String(decoding: bytes, as: UTF8.self), insertions: ranges,
            warning: movedToHeader ? "部分语法注释放在开头，以保留原表达式。" : nil
        )
        if output.restores(source) { return output }
        return AnnotationOutput(text: source, insertions: [], warning: "无法保持原文，已取消注释插入。")
    }

    private static func isSourceLineBreak(_ character: Character) -> Bool {
        character == "\n" || character == "\r\n" || character == "\r"
    }

    private static func newlineAtEnd(of line: Substring, in source: String, fallback: String) -> String {
        line.endIndex < source.endIndex ? String(source[line.endIndex]) : fallback
    }

    private static func headerLine(lines: [Substring], language: SnippetLanguage) -> Int {
        let first = lines.first?.drop(while: { $0 == "\u{FEFF}" }) ?? ""
        var header = first.hasPrefix("#!") ? 1 : 0
        let firstContent = first.drop(while: { $0.isWhitespace })
        if language == .python && (firstContent.isEmpty || firstContent.hasPrefix("#")) {
            for index in lines.indices.prefix(2) {
                let line = lines[index].trimmingCharacters(in: .whitespaces)
                if line.hasPrefix("#") && (line.contains("coding:") || line.contains("coding=")) {
                    header = index + 1
                }
            }
        }
        return header
    }

    private static func safeLines(_ lines: [Substring], header: Int, language: SnippetLanguage) -> Set<Int> {
        var lexer = LineLexer(language: language)
        var safe: Set<Int> = []
        var logicalLine = ""
        var splicing = false
        let splicesLines = language == .c || language == .cpp
        for index in lines.indices.dropFirst(header) {
            if !splicing && lexer.isAtBoundary { safe.insert(index) }
            let line = lines[index]
            if splicesLines, let last = line.lastIndex(where: { !$0.isWhitespace }), line[last] == "\\" {
                logicalLine.append(contentsOf: line[..<last])
                splicing = true
                continue
            }
            if splicing {
                logicalLine.append(contentsOf: line)
                lexer.scan(logicalLine[...])
                logicalLine.removeAll(keepingCapacity: true)
                splicing = false
            } else {
                lexer.scan(line)
            }
            if lexer.isUncertain { break }
        }
        return safe
    }

    private static func lessonSummary(_ lesson: Lesson) -> String? {
        guard let body = plainLines(lesson.body, limit: 1).first else { return nil }
        let sentence = firstSentence(body)
        guard !sentence.isEmpty else { return nil }
        let title = lesson.title?.split(whereSeparator: \.isNewline).first
            .map { firstSentence(String($0)) } ?? ""
        let label = title.isEmpty ? "" : String(title.prefix(24)) + "："
        let text = label + sentence
        return text.count > 70 ? String(text.prefix(69)) + "…" : text
    }

    private static func firstSentence(_ text: String) -> String {
        var rest = text[...]
        var isCode = false
        var result = ""
        while let character = rest.popFirst() {
            if character == "`" { isCode.toggle() }
            if !isCode && character == "*" && rest.first == "*" {
                rest.removeFirst()
                continue
            }
            result.append(character)
            if !isCode && ("。！？".contains(character)
                || (".!?".contains(character) && (rest.first?.isWhitespace ?? true))) {
                break
            }
        }
        return result.trimmingCharacters(in: .whitespaces)
    }

    private static func plainLines(_ text: String, limit: Int) -> [String] {
        var lines: [String] = []
        for raw in text.split(whereSeparator: \.isNewline) {
            var line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") || line.hasPrefix("~~~") { break }
            if line.hasPrefix("#### ") { continue }
            if line.hasPrefix("**"), let end = line.dropFirst(2).range(of: "**") {
                let tail = line[end.upperBound...].drop(while: \.isWhitespace)
                if tail.isEmpty { continue }
                if tail.first == "：" || tail.first == ":" {
                    line = tail.dropFirst().trimmingCharacters(in: .whitespaces)
                }
            }
            guard !line.isEmpty else { continue }
            lines.append(String(line.prefix(240)))
            if lines.count == limit { break }
        }
        return lines
    }

    private static func commentText(_ text: String, language: SnippetLanguage) -> String {
        let value = language == .python
            ? text.replacingOccurrences(of: "coding:", with: "coding：").replacingOccurrences(of: "coding=", with: "coding =")
            : text
        return value.hasSuffix("\\") || value.hasSuffix("??/") ? value + "。" : value
    }
}

private struct LineLexer {
    private struct Literal {
        let end: String
        var escapes = true
    }

    private struct Heredoc {
        let delimiter: String
        let stripsTabs: Bool
    }

    let language: SnippetLanguage
    private var literal: Literal?
    private var blockDepth = 0
    private var brackets: [Character] = []
    private var templates: [Int] = []
    private var heredocs: [Heredoc] = []
    private var continued = false
    private(set) var isUncertain = false

    init(language: SnippetLanguage) {
        self.language = language
    }

    private var isShell: Bool { language == .shell || language == .git }
    private var isScript: Bool { language == .javascript || language == .typescript }

    var isAtBoundary: Bool {
        literal == nil && blockDepth == 0 && brackets.isEmpty && templates.isEmpty
            && heredocs.isEmpty && !continued && !isUncertain
    }

    mutating func scan(_ line: Substring) {
        if let document = heredocs.first, !continued {
            let content = document.stripsTabs ? line.drop(while: { $0 == "\t" }) : line
            if content == document.delimiter { heredocs.removeFirst() }
            return
        }

        continued = false
        var rest = line
        var startsShellWord = true
        var previousCode: Character?
        while let character = rest.first {
            if let literal {
                if rest.hasPrefix(literal.end) {
                    rest.removeFirst(literal.end.count)
                    self.literal = nil
                } else if literal.escapes && character == "\\" {
                    rest.removeFirst()
                    if rest.popFirst() == nil { continued = true }
                } else {
                    rest.removeFirst()
                }
                continue
            }

            if blockDepth > 0 {
                if rest.hasPrefix("*/") {
                    blockDepth -= 1
                    rest.removeFirst(2)
                } else if language == .rust && rest.hasPrefix("/*") {
                    blockDepth += 1
                    rest.removeFirst(2)
                } else {
                    rest.removeFirst()
                }
                continue
            }

            if templates.last == 0 {
                if character == "`" {
                    templates.removeLast()
                    rest.removeFirst()
                } else if rest.hasPrefix("${") {
                    templates[templates.count - 1] = 1
                    rest.removeFirst(2)
                } else {
                    rest.removeFirst()
                    if character == "\\" { _ = rest.popFirst() }
                }
                continue
            }

            if (language == .python && character == "#") || (isShell && startsShellWord && character == "#")
                || (!isShell && language != .python && rest.hasPrefix("//")) {
                return
            }
            if !isShell && language != .python && rest.hasPrefix("/*") {
                blockDepth = 1
                rest.removeFirst(2)
                continue
            }

            if isShell && rest.hasPrefix("<<") {
                if rest.hasPrefix("<<<") {
                    rest.removeFirst(3)
                } else {
                    rest.removeFirst(2)
                    guard let document = Self.readHeredoc(&rest) else {
                        isUncertain = true
                        return
                    }
                    heredocs.append(document)
                }
                startsShellWord = false
                continue
            }

            if isScript && character == "<",
               let next = rest.dropFirst().first, next.isLetter || next == ">",
               (previousCode.map({ "=([{,:>?".contains($0) }) ?? true)
                   || line[..<rest.startIndex].trimmingCharacters(in: .whitespaces).hasSuffix("return") {
                // shortcut: JSX text needs a parser before line comments can be inserted into it.
                isUncertain = true
                return
            }

            if language == .cpp && rest.hasPrefix("R\""),
               let openingEnd = rest.dropFirst(2).firstIndex(of: "(") {
                let delimiter = rest[rest.index(rest.startIndex, offsetBy: 2)..<openingEnd]
                if delimiter.count <= 16 && !delimiter.contains(where: { $0.isWhitespace || ")\\\"".contains($0) }) {
                    literal = Literal(end: ")" + delimiter + "\"", escapes: false)
                    rest = rest[rest.index(after: openingEnd)...]
                    continue
                }
            }
            if language == .rust && character == "r" {
                let marks = rest.dropFirst().prefix(while: { $0 == "#" })
                if rest[marks.endIndex...].first == "\"" {
                    literal = Literal(end: "\"" + marks, escapes: false)
                    rest = rest[rest.index(after: marks.endIndex)...]
                    continue
                }
            }

            previousCode = character.isWhitespace ? previousCode : character
            startsShellWord = character.isWhitespace || ";|&()<>".contains(character)
            rest.removeFirst()
            switch character {
            case "\\":
                if rest.allSatisfy(\.isWhitespace) { continued = true; return }
                _ = rest.popFirst()
            case "\"", "'":
                let isTriple = (language == .python || (language == .java && character == "\""))
                    && rest.hasPrefix(String(repeating: character, count: 2))
                if isTriple {
                    literal = Literal(end: String(repeating: character, count: 3))
                    rest.removeFirst(2)
                } else if language != .rust || character != "'" || !Self.isLifetime(rest) {
                    literal = Literal(end: String(character), escapes: !isShell || character != "'")
                }
            case "`" where isScript:
                templates.append(0)
            case "`" where language == .go || isShell:
                literal = Literal(end: "`", escapes: isShell)
            case "(", "[":
                brackets.append(character == "(" ? ")" : "]")
            case "{":
                if language == .python { brackets.append("}") }
                if !templates.isEmpty { templates[templates.count - 1] += 1 }
            case "}":
                if !templates.isEmpty { templates[templates.count - 1] -= 1 }
                if language == .python { removeBracket(character) }
            case ")", "]":
                removeBracket(character)
            default:
                break
            }
        }
    }

    private mutating func removeBracket(_ closer: Character) {
        if brackets.last == closer { brackets.removeLast() }
    }

    private static func isLifetime(_ tail: Substring) -> Bool {
        guard let first = tail.first, first.isLetter || first == "_" else { return false }
        return tail.drop(while: { $0.isLetter || $0.isNumber || $0 == "_" }).first != "'"
    }

    private static func readHeredoc(_ rest: inout Substring) -> Heredoc? {
        let stripsTabs = rest.first == "-"
        if stripsTabs { rest.removeFirst() }
        rest = rest.drop(while: \.isWhitespace)
        var delimiter = ""
        var quote: Character?
        let startsQuoted = rest.first == "'" || rest.first == "\""
        while let character = rest.first {
            if quote == nil && (character.isWhitespace || "|&;()<>&".contains(character)) { break }
            rest.removeFirst()
            if let current = quote {
                if character == current {
                    quote = nil
                } else if character == "\\" && current == "\"" && rest.first == "\"" {
                    delimiter.append(rest.removeFirst())
                } else {
                    delimiter.append(character)
                }
            } else if character == "'" || character == "\"" {
                quote = character
            } else if character == "\\" {
                guard let escaped = rest.popFirst() else { return nil }
                delimiter.append(escaped)
            } else {
                delimiter.append(character)
            }
        }
        guard quote == nil, startsQuoted || !delimiter.isEmpty else { return nil }
        return Heredoc(delimiter: delimiter, stripsTabs: stripsTabs)
    }
}
