import Foundation

struct MarkdownFence: Sendable {
    let indent: Int
    private let symbol: Character
    private let length: Int
    let suffix: Substring

    init?(_ line: Substring) {
        indent = line.prefix { $0 == " " }.count
        let trimmed = line.dropFirst(indent)
        guard indent <= 3, let first = trimmed.first, first == "`" || first == "~" else { return nil }
        symbol = first
        length = trimmed.prefix { $0 == first }.count
        guard length >= 3 else { return nil }
        suffix = trimmed.dropFirst(length)
    }

    var canOpen: Bool { symbol == "~" || !suffix.contains("`") }

    func closes(_ opening: Self) -> Bool {
        symbol == opening.symbol && length >= opening.length && suffix.allSatisfy(\.isWhitespace)
    }
}

public enum LessonCode {
    public struct Example: Equatable, Sendable {
        public let body: String
        public let text: String
        public let language: String?
    }

    public static func current(in source: String, spans: [SourceSpan]) -> String? {
        let matches = spans.compactMap { span -> NSRange? in
            guard span.length > 0, span.range(in: source) != nil else { return nil }
            return span.nsRange
        }
        guard !matches.isEmpty else { return nil }

        let lines = source.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        var selected: [(index: Int, line: Substring)] = []
        var offset = 0
        var groups = 0
        var displayLines = 0
        for (index, line) in lines.enumerated() {
            let length = line.utf16.count
            let newlineLength = line.endIndex < source.endIndex ? source[line.endIndex].utf16.count : 0
            let original = NSRange(location: offset, length: length + newlineLength)
            offset += original.length
            guard matches.contains(where: { NSIntersectionRange($0, original).length > 0 }) else { continue }

            let separated = selected.last.map { index > $0.index + 1 } ?? false
            if selected.isEmpty || separated { groups += 1 }
            displayLines += separated ? 2 : 1
            guard groups <= 3, displayLines <= 8 else { break }
            selected.append((index, line))
        }
        guard !selected.isEmpty else { return nil }

        var commonIndent: Substring?
        for (_, line) in selected {
            let indent = line.prefix { $0 == " " || $0 == "\t" }
            guard indent.count < line.count else { continue }
            if let common = commonIndent {
                let shared = zip(common, indent).prefix { $0.0 == $0.1 }.count
                commonIndent = common.prefix(shared)
            } else {
                commonIndent = indent
            }
        }

        var text = ""
        var previousLine: Int?
        for (index, line) in selected {
            if let previousLine { text += index == previousLine + 1 ? "\n" : "\n⋯\n" }
            previousLine = index
            let indent = commonIndent ?? ""
            let removed = zip(line, indent).prefix { $0.0 == $0.1 }.count
            text += line.dropFirst(removed)
        }
        return text
    }

    public static func extractExample(from body: String) -> Example? {
        let lines = body.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        var opening: (index: Int, fence: MarkdownFence)?
        var fences: [(start: Int, end: Int, title: Int?, marker: MarkdownFence)] = []
        for index in lines.indices {
            guard let marker = MarkdownFence(lines[index]) else { continue }
            if let (start, fence) = opening {
                guard marker.closes(fence) else { continue }
                opening = nil
                let previous = lines[..<start].lastIndex { !$0.allSatisfy(\.isWhitespace) }
                let title = previous.flatMap { isExampleTitle(lines[$0]) ? $0 : nil }
                fences.append((start, index, title, fence))
            } else if marker.canOpen {
                opening = (index, marker)
            }
        }
        guard opening == nil,
              let fence = fences.first(where: { $0.title != nil }) ?? (fences.count == 1 ? fences.first : nil)
        else { return nil }
        let tail = lines[(fence.end + 1)...]
        guard fence.title != nil || !tail.contains(where: isTeachingHeading) else { return nil }

        let code = lines[(fence.start + 1)..<fence.end].map { line in
            line.dropFirst(min(fence.marker.indent, line.prefix(while: { $0 == " " }).count))
        }.joined(separator: "\n")
        guard code.contains(where: { !$0.isWhitespace }) else { return nil }

        let before = lines[..<(fence.title ?? fence.start)].lastIndex { !$0.allSatisfy(\.isWhitespace) }
            .map { body[..<lines[$0].endIndex] }
        let after = tail.firstIndex { !$0.allSatisfy(\.isWhitespace) }.flatMap { first in
            tail.lastIndex { !$0.allSatisfy(\.isWhitespace) }.map { body[lines[first].startIndex..<lines[$0].endIndex] }
        }
        let prose = [before, after].compactMap { $0 }.joined(separator: "\n\n")
        let language = fence.marker.suffix.split(whereSeparator: \.isWhitespace).first.map(String.init)
        return Example(body: prose, text: code, language: language)
    }

    private static func isExampleTitle(_ line: Substring) -> Bool {
        guard var title = headingText(line) else { return false }
        if title.hasSuffix(":") || title.hasSuffix("：") { title.removeLast() }
        title = title.trimmingCharacters(in: .whitespaces)
        if title.hasPrefix("**") && title.hasSuffix("**") {
            title = String(title.dropFirst(2).dropLast(2))
        }
        return title == "最小示例" || title == "最小示例：" || title == "最小示例:"
    }

    private static func isTeachingHeading(_ line: Substring) -> Bool {
        guard let heading = headingText(line) else { return false }
        return ["语法讲解", "当前作用", "最小示例"].contains { section in
            heading == section || heading.hasPrefix(section + ":") || heading.hasPrefix(section + "：")
                || heading.hasPrefix("**" + section + "**") || heading.hasPrefix("**" + section + "：**")
                || heading.hasPrefix("**" + section + ":**")
        }
    }

    private static func headingText(_ line: Substring) -> String? {
        let indentation = line.prefix(while: { $0 == " " }).count
        guard indentation <= 3, line.dropFirst(indentation).first != "\t" else { return nil }
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        let hashes = trimmed.prefix(while: { $0 == "#" })
        let text = trimmed.dropFirst(hashes.count)
        if (1...6).contains(hashes.count), text.first?.isWhitespace == true {
            return text.trimmingCharacters(in: .whitespaces)
        }
        return trimmed
    }
}
