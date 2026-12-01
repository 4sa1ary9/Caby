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
        var notes: [Int: [String]] = [:]
        var movedToHeader = false
        if mode.sections.contains(.overview), let overview = result.overview {
            notes[header, default: []].append(contentsOf: plainLines(overview, limit: 3))
        }
        if mode.sections.contains(.syntax) {
            for lesson in result.lessons where !excludedTopicIDs.contains(lesson.topicID) {
                let content = plainLines(lesson.body, limit: 2)
                guard !content.isEmpty else { continue }
                let proposed = lesson.spans.first.flatMap { span -> Int? in
                    guard !hasOtherLineBreaks, span.range(in: source) != nil, span.startLine > 0, span.startLine <= lines.count
                    else { return nil }
                    return span.startLine - 1
                }
                let line = proposed.flatMap { candidate in
                    canInsert(before: candidate, header: header, lines: lines, source: source, language: language)
                        ? candidate : nil
                }
                if line == nil { movedToHeader = true }
                if let title = lesson.title, let label = plainLines(title, limit: 1).first {
                    notes[line ?? header, default: []].append(label + "： " + content.joined(separator: " "))
                } else {
                    notes[line ?? header, default: []].append(contentsOf: content)
                }
            }
        }

        var bytes = Array(source.utf8)
        var ranges: [Range<Int>] = []
        var insertedCount = 0
        for index in notes.keys.sorted() {
            guard let content = notes[index], !content.isEmpty else { continue }
            let offset: Int
            if index < offsets.count {
                offset = index == 0 && source.hasPrefix("\u{FEFF}") ? 3 : offsets[index]
            } else {
                offset = source.utf8.count
            }
            let indent = index > header && index < lines.count ? lines[index].prefix { $0 == " " || $0 == "\t" } : ""
            let comment = content.map { "\(indent)\(marker) \(commentText($0, language: language))" }
                .joined(separator: newline)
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
        if language == .python && (first.isEmpty || first.hasPrefix("#")) {
            for index in lines.indices.prefix(2) {
                let line = lines[index].trimmingCharacters(in: .whitespaces)
                if line.hasPrefix("#") && (line.contains("coding:") || line.contains("coding=")) {
                    header = index + 1
                }
            }
        }
        return header
    }

    private static func canInsert(
        before line: Int, header: Int, lines: [Substring], source: String, language: SnippetLanguage
    ) -> Bool {
        guard line >= header else { return false }
        if line == header { return true }
        if lines[header..<line].allSatisfy({ $0.allSatisfy(\.isWhitespace) }) { return true }
        // shortcut: complex strings and continuations use leading comments until a language parser can verify their lines.
        guard language == .python, !source.contains("\\"), !source.contains("'''"), !source.contains("\"\"\"") else { return false }
        return !lines[header..<line].contains { $0.contains(where: "()[]{}".contains) }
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
