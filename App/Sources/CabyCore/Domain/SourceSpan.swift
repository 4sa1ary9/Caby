import Foundation

public struct SourceReference: Codable, Equatable, Sendable {
    public let quote: String
    public let startLine: Int?
    public let endLine: Int?
    public let occurrence: Int?

    public init(quote: String, startLine: Int? = nil, endLine: Int? = nil, occurrence: Int? = nil) {
        self.quote = quote
        self.startLine = startLine
        self.endLine = endLine
        self.occurrence = occurrence
    }

    enum CodingKeys: String, CodingKey {
        case quote, occurrence
        case startLine = "start_line"
        case endLine = "end_line"
    }
}

public struct SourceSpan: Codable, Equatable, Hashable, Sendable {
    public let location: Int
    public let length: Int
    public let startLine: Int
    public let endLine: Int

    public init(location: Int, length: Int, startLine: Int, endLine: Int) {
        self.location = location
        self.length = length
        self.startLine = startLine
        self.endLine = endLine
    }

    public var nsRange: NSRange { NSRange(location: location, length: length) }

    public func range(in source: String) -> Range<String.Index>? {
        let count = source.utf16.count
        guard location >= 0, length >= 0, location <= count, length <= count - location else { return nil }
        return Range(nsRange, in: source)
    }

    public static func resolve(_ reference: SourceReference, in source: String) -> Self? {
        SourceMap(source).resolve(reference)
    }
}

struct SourceMap: Sendable {
    private let source: String
    private let lineStarts: [Int]

    init(_ source: String) {
        self.source = source
        var lineStarts = [0]
        var offset = 0
        for character in source {
            offset += character.utf16.count
            if character.isNewline {
                lineStarts.append(offset)
            }
        }
        self.lineStarts = lineStarts
    }

    func contains(_ quote: String) -> Bool {
        !quote.isEmpty && source.range(of: quote, options: [.literal]) != nil
    }

    func resolve(_ reference: SourceReference) -> SourceSpan? {
        guard !reference.quote.isEmpty,
              reference.occurrence.map({ $0 > 0 }) ?? true
        else { return nil }

        let text = source as NSString
        var searchLocation = 0
        var occurrence = 0
        var matchingSpan: SourceSpan?
        var firstSpan: SourceSpan?
        while searchLocation < text.length {
            let match = text.range(
                of: reference.quote,
                options: .literal,
                range: NSRange(location: searchLocation, length: text.length - searchLocation)
            )
            guard match.location != NSNotFound else { break }
            searchLocation = match.location + 1
            occurrence += 1

            let span = SourceSpan(
                location: match.location,
                length: match.length,
                startLine: lineNumber(at: match.location),
                endLine: lineNumber(at: NSMaxRange(match) - 1)
            )
            let linesMatch = (reference.startLine ?? span.startLine) == span.startLine
                && (reference.endLine ?? span.endLine) == span.endLine
            guard span.range(in: source) != nil else { continue }
            if occurrence == 1 { firstSpan = span }
            guard linesMatch else { continue }
            if let requestedOccurrence = reference.occurrence {
                if requestedOccurrence == occurrence { return span }
            } else {
                guard matchingSpan == nil else { return nil }
                matchingSpan = span
            }
        }
        if let matchingSpan { return matchingSpan }
        return occurrence == 1 && (reference.occurrence ?? 1) == 1 ? firstSpan : nil
    }

    private func lineNumber(at offset: Int) -> Int {
        var low = 0
        var high = lineStarts.count
        while low < high {
            let middle = (low + high) / 2
            if lineStarts[middle] <= offset {
                low = middle + 1
            } else {
                high = middle
            }
        }
        return low
    }
}
