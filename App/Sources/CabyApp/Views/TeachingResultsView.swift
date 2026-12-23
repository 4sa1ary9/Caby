import AppKit
import CabyCore
import SwiftUI

struct TeachingResultsView: View {
    static let verticalInset: CGFloat = 8
    private enum CopyTarget { case code, overview }

    let model: CabyModel
    let panelEvent: (TeachingPanelEvent) -> Void
    let openQuestion: (String?) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var followsStream = true
    @State private var showsSource = true
    @State private var showsOverview = true
    @State private var showsSyntaxLessons = true
    @State private var topicToReveal: String?
    @State private var codeLocationRequest = 0
    @State private var collapsedLessonIDs: Set<String> = []
    @State private var copied: CopyTarget?

    var body: some View {
        GeometryReader { scrollArea in
            let viewportHeight = floor(scrollArea.size.height)
            ScrollViewReader { proxy in
                let turns = visibleFollowUps
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        LazyVStack(alignment: .leading, spacing: 12) {
                            if let source = model.session?.source {
                                sourceSection(source.text, proxy: proxy)
                            }
                            if let failure = model.failure, let session = model.session {
                                failureCard(failure, session: session)
                            }
                            if let message = model.session?.cacheMessage { TeachingFeedback(message: message) }
                            if let markdown = model.session?.result.markdownFallback {
                                VStack(alignment: .leading, spacing: 8) {
                                    Label("服务返回了纯文本", systemImage: "text.alignleft")
                                        .font(.caption).foregroundStyle(.secondary)
                                    LessonMarkdown(content: markdown, language: model.session?.explanation?.detected.language.rawValue)
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 12)
                                .panelCardSurface()
                            }
                            if model.mode.sections.contains(.overview), let overview = model.session?.overview {
                                overviewSection(overview)
                            }
                            if let waiting = model.waiting {
                                waitingCard(waiting.message, since: waiting.since)
                                    .transition(.opacity.animation(reduceMotion ? nil : .easeInOut(duration: 0.18)))
                            }
                            if model.mode.sections.contains(.syntax) {
                                TeachingLessonsView(
                                    model: model, viewportHeight: viewportHeight, showsSyntaxLessons: $showsSyntaxLessons,
                                    collapsedLessonIDs: $collapsedLessonIDs, openQuestion: openQuestion
                                ) { id in
                                    showsSource = true
                                    model.session?.locate(id)
                                    codeLocationRequest += 1
                                    proxy.scrollTo("source", anchor: .top)
                                }
                                .id("lesson-deck")
                            }
                            if let warning = model.session?.warnings {
                                HStack(alignment: .top, spacing: 8) {
                                    Image(systemName: "exclamationmark.circle")
                                        .foregroundStyle(.secondary)
                                        .padding(.top, 2)
                                    LessonMarkdown(content: warning, language: model.session?.explanation?.detected.language.rawValue)
                                }
                                .font(.callout)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    Color.primary.opacity(colorScheme == .dark ? 0.05 : 0.035),
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                )
                            }
                            if !turns.isEmpty {
                                TeachingFollowUpHistory(turns: turns, language: model.session?.explanation?.detected.language.rawValue)
                                    .id("followup")
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, Self.verticalInset)
                        .frame(maxWidth: .infinity, alignment: .leading)

                        Color.clear.frame(height: 0).id("stream-end")
                    }
                    .reportBodyHeight()
                    .background {
                        GeometryReader { geometry in
                            Color.clear.preference(key: ContentBottom.self, value: geometry.frame(in: .named("teaching")).maxY)
                        }
                    }
                }
                .coordinateSpace(name: "teaching")
                .onPreferenceChange(BodyHeight.self) { height in
                    panelEvent(.resultMeasured(bodyHeight: height, showsActionBar: model.session?.explanation != nil))
                }
                .onPreferenceChange(ContentBottom.self) { followsStream = $0 <= viewportHeight + 50 }
                .onChange(of: model.lessonScrollRequest) { _, _ in
                    guard model.settings.lessonLayout == .cards, model.mode.sections.contains(.syntax) else { return }
                    proxy.scrollTo("lesson-deck", anchor: .top)
                }
                .onChange(of: model.session?.live) { _, live in
                    if followsStream && (model.settings.lessonLayout == .overview || live?.followup != nil) {
                        proxy.scrollTo("stream-end", anchor: .bottom)
                    }
                }
                .onChange(of: turns.count) { old, new in
                    if new > old {
                        followsStream = true
                        proxy.scrollTo("stream-end", anchor: .bottom)
                    }
                }
                .onChange(of: model.pendingQuestion) { _, question in
                    if question == nil, followsStream {
                        proxy.scrollTo("stream-end", anchor: .bottom)
                    }
                }
                .onChange(of: model.isAsking) { _, asking in
                    if asking, !turns.isEmpty {
                        proxy.scrollTo("followup", anchor: .bottom)
                    }
                }
                .onChange(of: showsSyntaxLessons) { _, expanded in
                    guard expanded, let topic = topicToReveal else { return }
                    topicToReveal = nil
                    scrollToLesson(topic, proxy: proxy)
                }
            }
        }
        .onChange(of: model.mode) { _, _ in copied = nil }
        .task(id: copied) {
            guard copied != nil, (try? await Task.sleep(for: .seconds(2))) != nil else { return }
            copied = nil
        }
        .onChange(of: model.session?.explanation?.id) { _, _ in
            followsStream = true
            showsOverview = true
            showsSyntaxLessons = true
            topicToReveal = nil
            collapsedLessonIDs.removeAll()
            copied = nil
        }
    }

    private func waitingCard(_ message: String, since: Date) -> some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.mini)
            VStack(alignment: .leading, spacing: 0) {
                Text(message)
                    .font(.system(size: 12.5, weight: .medium))
                    .contentTransition(.opacity)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: message)
                SlowResponseHint(since: since)
            }
            if model.session?.explanation == nil {
                Spacer()
                FooterTextButton(title: "取消", symbol: nil, disabled: false, action: model.cancel)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .panelCardSurface()
    }

    private func failureCard(_ failure: RequestFailure, session: TeachingSession) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            TeachingFeedback(message: failure.message)
            HStack(spacing: 8) {
                Button(session.retryTitle(in: model.mode)) { model.retry() }
                    .disabled(model.isGenerating)
                if failure.needsSettings { Button("服务设置…") { panelEvent(.serviceSettings) } }
            }
            .controlSize(.small)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .panelCardSurface()
    }

    private func sourceSection(_ source: String, proxy: ScrollViewProxy) -> some View {
        let annotation = showsOverview ? model.displayedAnnotation : model.fullAnnotation
        let shownCode = annotation?.text ?? source
        let showsSyntax = model.mode.sections.contains(.syntax)
        let ranges = showsSyntax ? model.session?.navigation.highlightedRanges(annotation: annotation) ?? [] : []
        return CollapsiblePanelCard(expanded: showsSource) {
            TeachingSectionHeader(title: model.fullAnnotation?.insertions.isEmpty == false ? "注释代码" : "代码", expanded: $showsSource) {
                Spacer()
                if copied == .code {
                    Text("请在编辑器中自行粘贴")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else if let language = model.session?.explanation?.detected.languageLabel {
                    Text(language)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.055), in: Capsule())
                        .lineLimit(1)
                }
                copyButton(model.fullAnnotation?.text ?? source, target: .code, help: "复制代码")
            }
        } content: {
            VStack(alignment: .leading, spacing: 7) {
                if source.count <= PromptBuilder.maximumSourceLength {
                    NativeCodeText(
                        text: shownCode, language: model.session?.explanation?.detected.language, ranges: ranges,
                        scrollRequest: codeLocationRequest, selection: { offset in
                            guard showsSyntax,
                                  let id = model.session?.selectSource(at: offset, annotation: annotation)
                            else { return }
                            openLesson(id, proxy: proxy)
                        }
                    )
                    .background(colorScheme == .dark ? Color.black.opacity(0.24) : Color.primary.opacity(0.035))
                    if showsSyntax, let selected = model.session?.navigation.selectedTopicIDs, selected.count > 1 {
                        HStack(spacing: 6) {
                            ForEach(selected, id: \.self) { id in
                                Button(model.topicName(id)) { revealTopic(id, proxy: proxy) }
                                    .buttonStyle(.link)
                                    .font(.caption)
                            }
                        }
                        .padding([.horizontal, .bottom], 10)
                    }
                }
                if let warning = annotation?.warning {
                    TeachingFeedback(message: warning).padding([.horizontal, .bottom], 10)
                }
            }
            .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 12, bottomTrailingRadius: 12))
        }
        .id("source")
    }

    private func overviewSection(_ overview: String) -> some View {
        CollapsiblePanelCard(expanded: showsOverview) {
            TeachingSectionHeader(title: "整体逻辑", expanded: $showsOverview) {
                Spacer()
                copyButton(overview, target: .overview, help: "复制整体逻辑")
            }
        } content: {
            LessonOverview(
                overview: overview,
                language: model.session?.explanation?.detected.language.rawValue,
                limitsHeight: model.mode == .logicAndSyntax
            )
        }
    }

    private func revealTopic(_ id: String, proxy: ScrollViewProxy) {
        model.session?.locate(id)
        openLesson(id, proxy: proxy)
    }

    private func openLesson(_ id: String, proxy: ScrollViewProxy) {
        collapsedLessonIDs.remove(id)
        if !showsSyntaxLessons {
            topicToReveal = id
            showsSyntaxLessons = true
        } else {
            scrollToLesson(id, proxy: proxy)
        }
    }

    private func scrollToLesson(_ id: String, proxy: ScrollViewProxy) {
        if model.settings.lessonLayout == .cards {
            proxy.scrollTo("lesson-deck", anchor: .top)
        } else {
            proxy.scrollTo(id, anchor: .center)
        }
    }

    private var visibleFollowUps: [TeachingFollowUp.Turn] {
        var turns = model.session?.followups ?? []
        if let question = model.pendingQuestion {
            turns.append(.init(question: question, answer: model.session?.live.followup ?? ""))
        }
        return turns
    }

    private func copyButton(_ value: String, target: CopyTarget, help: String) -> some View {
        let showsConfirmation = copied == target
        return FooterTextButton(
            title: showsConfirmation ? "已复制" : "复制",
            symbol: showsConfirmation ? "checkmark" : "doc.on.doc",
            tint: showsConfirmation ? Color.accentColor : nil,
            disabled: false,
            help: help
        ) {
            NSPasteboard.general.clearContents()
            if NSPasteboard.general.setString(value, forType: .string) { copied = target }
        }
    }
}

private struct LessonOverview: View {
    let overview: String
    let language: String?
    let limitsHeight: Bool

    @State private var needsScrolling = false
    private nonisolated static let maximumHeight: CGFloat = 200

    var body: some View {
        if limitsHeight && needsScrolling {
            ScrollView { content }
                .frame(height: Self.maximumHeight)
        } else {
            content
                .frame(maxHeight: limitsHeight ? Self.maximumHeight : nil, alignment: .topLeading)
                .clipped()
        }
    }

    private var content: some View {
        LessonMarkdown(content: overview, language: language)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: Bool.self) { geometry in
                geometry.size.height > Self.maximumHeight
            } action: {
                needsScrolling = $0
            }
    }
}

private struct BodyHeight: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

private struct ContentBottom: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

private extension View {
    func reportBodyHeight() -> some View {
        background { GeometryReader { proxy in Color.clear.preference(key: BodyHeight.self, value: proxy.size.height) } }
    }
}
