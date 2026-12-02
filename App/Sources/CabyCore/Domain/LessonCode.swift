import Foundation

public enum LessonCode {
    public struct Snippet: Equatable, Sendable {
        public let text: String
        public let highlightedRanges: [NSRange]
    }

    public struct Example: Equatable, Sendable {
        public let body: String
        public let text: String
        public let language: String?
    }

    public static func current(in source: String, spans: [SourceSpan]) -> Snippet? {
        let matches = spans.compactMap { span -> NSRange? in
            guard span.length > 0, span.range(in: source) != nil else { return nil }
            return span.nsRange
        }
        guard !matches.isEmpty else { return nil }

        let lines = source.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        var selected: [(index: Int, line: Substring, offset: Int)] = []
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
            selected.append((index, line, original.location))
        }
        guard !selected.isEmpty else { return nil }

        var commonIndent: Substring?
        for (_, line, _) in selected {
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
        var highlights: [NSRange] = []
        var previousLine: Int?
        for (index, line, offset) in selected {
            if let previousLine { text += index == previousLine + 1 ? "\n" : "\n⋯\n" }
            previousLine = index
            let indent = commonIndent ?? ""
            let removed = zip(line, indent).prefix { $0.0 == $0.1 }.count
            let visible = line.dropFirst(removed)
            let original = NSRange(location: offset + removed, length: visible.utf16.count)
            let displayOffset = text.utf16.count
            for match in matches {
                let overlap = NSIntersectionRange(match, original)
                if overlap.length > 0 {
                    highlights.append(NSRange(location: displayOffset + overlap.location - original.location, length: overlap.length))
                }
            }
            text += visible
        }
        return Snippet(text: text, highlightedRanges: highlights)
    }

    public static func extractExample(from body: String) -> Example? {
        let lines = body.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        guard let last = lines.lastIndex(where: { $0.contains { !$0.isWhitespace } }) else { return nil }
        var opening: (index: Int, symbol: Character, count: Int, indent: Int, language: String?)?
        for index in 0...last {
            let line = lines[index]
            let indent = line.prefix(while: { $0 == " " }).count
            let trimmed = line.dropFirst(indent)
            guard indent <= 3, let symbol = trimmed.first, symbol == "`" || symbol == "~" else { continue }
            let count = trimmed.prefix(while: { $0 == symbol }).count
            guard count >= 3 else { continue }
            let suffix = trimmed.dropFirst(count)

            if let fence = opening {
                guard symbol == fence.symbol, count >= fence.count, suffix.allSatisfy(\.isWhitespace) else { continue }
                opening = nil
                guard index == last else { continue }

                let code = lines[(fence.index + 1)..<index].map { line in
                    line.dropFirst(min(fence.indent, line.prefix(while: { $0 == " " }).count))
                }.joined(separator: "\n")
                guard code.contains(where: { !$0.isWhitespace }) else { return nil }

                var previous = lines[..<fence.index].lastIndex(where: { $0.contains { !$0.isWhitespace } })
                if let title = previous, isExampleTitle(lines[title]) {
                    previous = lines[..<title].lastIndex(where: { $0.contains { !$0.isWhitespace } })
                }
                let prose = previous.map { String(body[..<lines[$0].endIndex]) } ?? ""
                return Example(body: prose, text: code, language: fence.language)
            }

            if symbol == "~" || !suffix.contains("`") {
                let language = suffix.split(whereSeparator: \.isWhitespace).first.map(String.init)
                opening = (index, symbol, count, indent, language)
            }
        }
        return nil
    }

    private static func isExampleTitle(_ line: Substring) -> Bool {
        let indentation = line.prefix(while: { $0 == " " }).count
        guard indentation <= 3, line.dropFirst(indentation).first != "\t" else { return false }
        var title = line.trimmingCharacters(in: .whitespaces)
        if title.hasPrefix("#### ") { title = String(title.dropFirst(5)) }
        if title.hasSuffix(":") || title.hasSuffix("：") { title.removeLast() }
        title = title.trimmingCharacters(in: .whitespaces)
        if title.hasPrefix("**") && title.hasSuffix("**") {
            title = String(title.dropFirst(2).dropLast(2))
        }
        return title == "最小示例" || title == "最小示例：" || title == "最小示例:"
    }
}
