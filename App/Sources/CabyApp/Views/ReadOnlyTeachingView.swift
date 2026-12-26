import CabyCore
import SwiftUI

struct ReadOnlyTeachingView: View {
    let model: CabyModel
    let entry: TeachingHistoryEntry
    let review: Lesson?
    @Environment(\.colorScheme) private var colorScheme
    @State private var showsSource: Bool
    @State private var showsOverview = true
    @State private var showsLessons = true

    init(model: CabyModel, entry: TeachingHistoryEntry, review: Lesson? = nil) {
        self.model = model
        self.entry = entry
        self.review = review
        _showsSource = State(initialValue: review == nil)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let review {
                lessonCard(review, number: nil)
                source
            } else {
                let result = entry.displayedResult
                source
                if let overview = result.overview {
                    TeachingSectionHeader(title: "整体逻辑", expanded: $showsOverview) { Spacer() }
                    if showsOverview { prose(overview) }
                }
                if !result.lessons.isEmpty {
                    TeachingSectionHeader(title: "语法教学", expanded: $showsLessons) { Spacer() }
                    if showsLessons {
                        ForEach(Array(result.lessons.enumerated()), id: \.element.id) { index, lesson in
                            lessonCard(lesson, number: index + 1)
                        }
                    }
                }
                if let fallback = result.markdownFallback { prose(fallback) }
                if let warning = result.warnings { prose(warning) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .environment(\.readingSize, model.settings.readingSize)
    }

    @ViewBuilder
    private var source: some View {
        TeachingSectionHeader(title: "原始代码", expanded: $showsSource) {
            Spacer()
            if review != nil { CopyTextButton(text: entry.source, help: "复制原始代码") }
        }
        if showsSource {
            NativeSelectableText.code(entry.source, language: entry.language, scheme: colorScheme,
                                      readingSize: model.settings.readingSize)
                .frame(maxWidth: .infinity, alignment: .leading)
                .codeSurface(for: colorScheme)
        }
    }

    private func prose(_ content: String) -> some View {
        LessonMarkdown(content: content, language: entry.language)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .panelCardSurface()
    }

    private func lessonCard(_ lesson: Lesson, number: Int?) -> some View {
        let language = SnippetLanguage.allCases.first { $0.label == entry.language || $0.rawValue == entry.language }
        return VStack(alignment: .leading, spacing: 10) {
            if let number {
                Text("\(number). \(lesson.title ?? model.topicName(lesson.id))")
                    .font(.system(size: 13.5 + model.settings.readingSize.offset, weight: .semibold))
            }
            LessonDetails(lesson: lesson, source: entry.source, language: language)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 13)
        .panelCardSurface()
    }
}
