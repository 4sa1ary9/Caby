import Foundation

public struct TeachingNavigation: Equatable, Sendable {
    public private(set) var cardTopicID: String?
    public private(set) var showsCompletionCard = false
    public private(set) var selectedTopicIDs: [String] = []
    public private(set) var selectedSpans: [SourceSpan] = []

    public init() {}

    mutating func resetForRegeneration() {
        showsCompletionCard = false
        selectedTopicIDs = []
        selectedSpans = []
    }

    public func cardIndex(in lessons: [Lesson]) -> Int? {
        guard !lessons.isEmpty else { return nil }
        return lessons.firstIndex { $0.id == cardTopicID } ?? 0
    }

    public mutating func moveCard(by offset: Int, in lessons: [Lesson]) -> Bool {
        guard !lessons.isEmpty else { return false }
        if showsCompletionCard {
            if offset < 0 {
                showCard(lessons[lessons.count - 1].id)
            }
            return true
        }
        guard let index = cardIndex(in: lessons) else { return false }
        let (destination, overflow) = index.addingReportingOverflow(offset)
        if !overflow, lessons.indices.contains(destination) {
            showCard(lessons[destination].id)
        }
        return true
    }

    public mutating func advanceAfterFamiliarity(from id: String, in lessons: [Lesson]) {
        guard let index = lessons.firstIndex(where: { $0.id == id }) else { return }
        if index + 1 < lessons.count {
            showCard(lessons[index + 1].id)
        } else {
            cardTopicID = id
            showsCompletionCard = true
        }
    }

    public mutating func showCard(_ id: String) {
        showsCompletionCard = false
        cardTopicID = id
    }

    public mutating func locate(_ id: String, in lessons: [Lesson]) {
        selectedTopicIDs = [id]
        selectedSpans = lessons.first { $0.id == id }?.spans ?? []
        showCard(id)
    }

    public mutating func selectSource(
        at offset: Int, annotation: AnnotationOutput?, in lessons: [Lesson]
    ) -> String? {
        let sourceOffset: Int
        if let annotation {
            guard let original = annotation.sourceOffset(at: offset) else { return nil }
            sourceOffset = original
        } else {
            sourceOffset = offset
        }

        let matches = lessons.filter { lesson in
            lesson.spans.contains { NSLocationInRange(sourceOffset, $0.nsRange) }
        }
        if matches.count == 1, let lesson = matches.first {
            locate(lesson.id, in: lessons)
            return lesson.id
        }
        selectedTopicIDs = matches.map(\.id)
        selectedSpans = []
        return nil
    }

    public func highlightedRanges(annotation: AnnotationOutput?) -> [NSRange] {
        selectedSpans.flatMap { span in
            annotation?.annotatedRanges(for: span.nsRange) ?? [span.nsRange]
        }
    }
}
