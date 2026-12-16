import AppKit
import CabyCore
import SwiftUI

struct TeachingView: View {
    private enum CopyTarget { case code, overview }

    let model: CabyModel
    let close: () -> Void
    let pin: (Bool) -> Void
    var collapseToCapsule: () -> Void = {}
    let focus: () -> Void
    let serviceSettings: () -> Void
    let translateSource: () -> Void
    let panelEvent: (TeachingPanelEvent) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var followsStream = true
    @State private var showsSource = true
    @State private var showsOverview = true
    @State private var showsSyntaxLessons = true
    @State private var topicToReveal: String?
    @State private var codeLocationRequest = 0
    @State private var showsContext = false
    @State private var showsLearned = false
    @State private var showsUnexpanded = false
    @State private var collapsedLessonIDs: Set<String> = []
    @State private var followUpTopic: String?
    @State private var isAsking = false
    @State private var question = ""
    @State private var copied: CopyTarget?
    @State private var collected: Set<String> = []
    @FocusState private var questionFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider().opacity(colorScheme == .dark ? 0.45 : 0.65)
            if model.page == .result {
                results
            } else {
                entry
            }
        }
        .background(AppPalette.panel(for: colorScheme))
        .onChange(of: model.mode) { _, _ in copied = nil }
        .task(id: copied) {
            guard copied != nil, (try? await Task.sleep(for: .seconds(2))) != nil else { return }
            copied = nil
        }
        .onChange(of: model.settings.showsTopicsInSidebar) { _, _ in
            panelEvent(.reflow(enteringResult: false))
        }
        .onChange(of: model.page == .result) { _, isResult in
            panelEvent(.reflow(enteringResult: isResult))
        }
        .onChange(of: model.session?.explanation?.id) { _, _ in
            followsStream = true
            collected = []
            isAsking = false
            question = ""
            followUpTopic = nil
            showsLearned = false
            showsUnexpanded = false
            showsOverview = true
            showsSyntaxLessons = true
            topicToReveal = nil
            collapsedLessonIDs.removeAll()
            copied = nil
        }
    }

    private var toolbar: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                toolbarTitle.fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 4)
                toolbarActions.fixedSize()
            }
            VStack(alignment: .leading, spacing: 6) {
                toolbarTitle
                HStack {
                    Spacer(minLength: 0)
                    toolbarActions.fixedSize()
                }
            }
        }
        .controlSize(.small)
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }

    private var toolbarTitle: some View {
        let pinned = model.settings.panelPinned
        return HStack(spacing: 7) {
            ToolbarIconButton(
                symbol: pinned ? "pin.fill" : "pin",
                active: pinned,
                help: pinned ? "取消钉住" : "钉住窗口",
                inPanel: true
            ) {
                pin(!pinned)
            }
            .accessibilityAddTraits(pinned ? .isSelected : [])
            .keyboardShortcut("p", modifiers: .command)

            AppCapsuleButton(action: collapseToCapsule)

            Text(model.page == .screenshot ? "截图教学" : model.page == .input ? "手动输入" : "Caby")
                .font(.system(size: 13.5, weight: .semibold))
                .fixedSize()
            if let language = model.session?.explanation?.detected.languageLabel {
                Text(language)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.055), in: Capsule())
                    .lineLimit(1)
            }
        }
    }

    private var toolbarActions: some View {
        HStack(spacing: 4) {
            if model.page == .result {
                let readsContext = model.settings.readsContext
                Button {
                    showsContext.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: readsContext ? "doc.text.fill" : "doc.text")
                            .font(.system(size: 11, weight: .medium))
                        Text(readsContext ? "上下文已开启" : "上下文关闭")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .foregroundStyle(readsContext ? Color.accentColor : Color.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        readsContext
                            ? Color.accentColor.opacity(colorScheme == .dark ? 0.18 : 0.11)
                            : Color.primary.opacity(colorScheme == .dark ? 0.07 : 0.045),
                        in: Capsule()
                    )
                }
                .buttonStyle(.plain)
                .panelTooltip(readsContext ? "上下文已开启" : "上下文关闭")
                .accessibilityLabel(readsContext ? "上下文已开启" : "上下文关闭")
                .popover(isPresented: $showsContext, arrowEdge: .bottom) { contextPanel }

                ToolbarIconButton(symbol: "translate", help: "翻译原文", inPanel: true, action: translateSource)

                ToolbarMenuButton(symbol: "server.rack", help: model.activeProfile?.name ?? "设置活动服务") {
                    ForEach(model.profiles) { profile in
                        Button {
                            model.updateSettingsFromPanel { $0.activeProfileID = profile.id }
                        } label: {
                            if profile.id == model.activeProfile?.id { Label(profile.name, systemImage: "checkmark") }
                            else { Text(profile.name) }
                        }
                    }
                    Button("服务设置…", action: serviceSettings)
                }

                ToolbarIconButton(
                    symbol: "sidebar.right",
                    active: model.settings.showsTopicsInSidebar,
                    help: model.settings.showsTopicsInSidebar ? "收起本次涉及知识点" : "整理本次涉及知识点",
                    inPanel: true
                ) {
                    model.updateSettingsFromPanel { $0.showsTopicsInSidebar.toggle() }
                }
                .accessibilityLabel(model.settings.showsTopicsInSidebar ? "收起本次涉及知识点" : "整理本次涉及知识点")
                .accessibilityAddTraits(model.settings.showsTopicsInSidebar ? .isSelected : [])
            }
            ToolbarIconButton(symbol: "xmark", help: "关闭浮窗", inPanel: true, action: close)
                .keyboardShortcut(.cancelAction)
        }
    }

    private var contextPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle("读取完整上下文", isOn: Binding(get: { model.settings.readsContext }, set: { enabled in
                model.updateSettingsFromPanel { $0.readsContext = enabled }
            }))
            Text(model.session?.context?.label ?? (model.settings.readsContext ? "正在读取" : "关闭"))
                .font(.caption).foregroundStyle(.secondary)
            if let context = model.session?.context?.prompt {
                if let title = context.fileOrWindowName {
                    Text(title).font(.caption.weight(.medium)).textSelection(.enabled)
                }
                if !context.text.isEmpty {
                    ScrollView {
                        Text(context.text).font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: 190)
                }
            }
        }
        .padding(14)
        .frame(width: 300)
    }

    private var entry: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return VStack(alignment: .leading, spacing: 11) {
            if model.page == .screenshot {
                Label(
                    model.screenshotUncertain ? "部分字符识别置信度较低，请检查缩进和符号。" : "核对识别文字后开始教学。",
                    systemImage: model.screenshotUncertain ? "exclamationmark.circle" : "text.viewfinder"
                )
                .font(.callout).foregroundStyle(.secondary)
            }
            if let error = model.errorMessage { feedback(error) }
            CodeEntry(text: Bindable(model).input, onSubmit: submitEntry)
                .frame(minHeight: 142)
                .background(
                    colorScheme == .dark ? Color.black.opacity(0.24) : Color.white.opacity(0.9),
                    in: shape
                )
                .overlay {
                    shape.strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.11 : 0.09), lineWidth: 0.5)
                        .allowsHitTesting(false)
                }
            HStack {
                Text("⌘⏎ 或 ⌃⏎ 开始教学")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                Spacer()
                Button("开始教学", action: submitEntry)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.regular)
                    .keyboardShortcut(.return, modifiers: .command)
                    .help("开始教学（⌘⏎ / ⌃⏎）")
                    .disabled(!model.input.contains { !$0.isWhitespace })
            }
        }
        .padding(14)
        .onAppear { panelEvent(.inputAppeared) }
    }

    private func submitEntry() {
        guard model.page != .result, model.input.contains(where: { !$0.isWhitespace }) else { return }
        model.start(.init(text: model.input, origin: model.page == .screenshot ? .screenshot : .manual))
    }

    private var results: some View {
        let showsSyntax = model.mode.sections.contains(.syntax)
        let mastery = showsSyntax ? model.resolvedMastery : [:]
        return GeometryReader { geometry in
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    SegmentedPillControl(
                        items: TeachingMode.allCases.map { .init($0.displayName, value: $0) },
                        selection: model.mode,
                        fillsWidth: true,
                        onSelect: { mode in model.updateSettingsFromPanel { $0.defaultMode = mode } }
                    )
                    .padding(.horizontal, 14)
                    .frame(height: TeachingPanelLayout.barHeight)
                    Divider().opacity(colorScheme == .dark ? 0.4 : 0.6)
                    teachingScroll(mastery: mastery)
                    if model.session?.explanation != nil {
                        Divider().opacity(colorScheme == .dark ? 0.4 : 0.6)
                        bottomActionBar
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                if model.settings.showsTopicsInSidebar {
                    let sidebarWidth = model.panelLayout.displayedSidebarWidth(
                        preferredWidth: CGFloat(model.settings.sidebarWidth), in: geometry.size.width
                    )
                    Divider()
                        .opacity(colorScheme == .dark ? 0.4 : 0.65)
                        .frame(width: TeachingPanelLayout.sidebarHandleWidth)
                        .overlay {
                            SidebarResizeHandle { translation, ended in
                                panelEvent(.sidebarDragged(translation: translation, ended: ended, windowWidth: geometry.size.width))
                            }
                        }
                    topicsSidebar(showsSyntax: showsSyntax, mastery: mastery)
                        .frame(width: sidebarWidth)
                }
            }
        }
    }

    private func topicsSidebar(showsSyntax: Bool, mastery: [String: ResolvedMastery]) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text("本次涉及知识点")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .frame(height: TeachingPanelLayout.barHeight)
            .overlay(alignment: .bottom) {
                Divider().opacity(colorScheme == .dark ? 0.4 : 0.6)
            }
            GeometryReader { sidebarArea in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        VStack(alignment: .leading, spacing: 6) {
                            if showsSyntax, let topics = model.session?.result.topics {
                                topicsContent(topics, mastery: mastery)
                            } else {
                                Text(showsSyntax ? "语法教学返回知识点后将在这里显示。" : "切换到包含语法教学的模式即可查看知识点。")
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(.secondary)
                                    .padding(.top, 4)
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 12)
                        .frame(maxWidth: .infinity, alignment: .leading)

                        LessonWhitespaceSpacer()
                    }
                    .frame(minHeight: sidebarArea.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .background(Color.primary.opacity(colorScheme == .dark ? 0.025 : 0.022))
    }

    private func teachingScroll(mastery: [String: ResolvedMastery]) -> some View {
        GeometryReader { scrollArea in
            let viewportHeight = floor(scrollArea.size.height)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        LazyVStack(alignment: .leading, spacing: 16) {
                            if let source = model.session?.source {
                                sourceSection(source.text, proxy: proxy)
                            }
                            if let error = model.errorMessage {
                                VStack(alignment: .leading, spacing: 8) {
                                    feedback(error)
                                    if model.session?.explanation == nil, !model.isGenerating {
                                        HStack(spacing: 8) {
                                            if model.activeProfile == nil { Button("打开服务设置", action: serviceSettings) }
                                            Button("重试") { model.retry() }
                                        }
                                        .buttonStyle(.bordered)
                                    }
                                }
                            }
                            if let message = model.session?.cacheMessage { feedback(message) }
                            if let markdown = model.session?.result.markdownFallback {
                                VStack(alignment: .leading, spacing: 8) {
                                    Label("服务返回了纯文本", systemImage: "text.alignleft")
                                        .font(.caption).foregroundStyle(.secondary)
                                    lessonMarkdown(markdown)
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 12)
                                .teachingCardSurface()
                            }
                            if model.mode.sections.contains(.overview), let overview = model.session?.overview {
                                overviewSection(overview)
                            }
                            if model.mode.sections.contains(.syntax) {
                                syntaxSection(proxy, mastery: mastery, viewportHeight: viewportHeight)
                            }
                            if let warning = model.session?.warnings {
                                HStack(alignment: .top, spacing: 8) {
                                    Image(systemName: "exclamationmark.circle")
                                        .foregroundStyle(.secondary)
                                        .padding(.top, 2)
                                    lessonMarkdown(warning)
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
                            followUpHistory.id("followup")
                        }
                        .padding(.horizontal, 14)
                        .padding(.top, 12)
                        .padding(.bottom, 10)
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
                .onChange(of: model.session?.live) { _, live in
                    if followsStream && (model.settings.lessonLayout == .overview || live?.followup != nil) {
                        proxy.scrollTo("stream-end", anchor: .bottom)
                    }
                }
                .onChange(of: isAsking) { _, asking in
                    if asking, let session = model.session, !session.followups.isEmpty || session.live.followup != nil {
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
    }

    private func sourceSection(_ source: String, proxy: ScrollViewProxy) -> some View {
        let annotation = model.displayedAnnotation
        let shownCode = annotation?.text ?? source
        let showsSyntax = model.mode.sections.contains(.syntax)
        let ranges = showsSyntax ? model.session?.navigation.highlightedRanges(annotation: annotation) ?? [] : []
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)

        return VStack(alignment: .leading, spacing: 8) {
            sectionHeader {
                sectionDisclosure(annotation?.insertions.isEmpty == false ? "注释代码" : "代码", expanded: $showsSource)
                Spacer()
                if copied == .code {
                    Text("请在编辑器中自行粘贴")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                copyButton(shownCode, target: .code, help: "复制代码")
            }
            .id("source")

            if showsSource {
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
                        .background(
                            colorScheme == .dark ? Color.black.opacity(0.24) : Color.primary.opacity(0.035),
                            in: shape
                        )
                        .clipShape(shape)
                        .overlay {
                            shape.strokeBorder(
                                Color.primary.opacity(colorScheme == .dark ? 0.095 : 0.075), lineWidth: 0.5
                            )
                            .allowsHitTesting(false)
                        }
                        if showsSyntax, let selected = model.session?.navigation.selectedTopicIDs, selected.count > 1 {
                            HStack(spacing: 6) {
                                ForEach(selected, id: \.self) { id in
                                    Button(model.topicName(id)) { revealTopic(id, proxy: proxy) }
                                        .buttonStyle(.link)
                                        .font(.caption)
                                }
                            }
                        }
                    }
                    if let warning = annotation?.warning { feedback(warning) }
                }
            }
        }
    }

    private func overviewSection(_ overview: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeader {
                sectionDisclosure("整体逻辑", expanded: $showsOverview)
                Spacer()
                copyButton(overview, target: .overview, help: "复制整体逻辑")
            }
            if showsOverview {
                LessonOverview(
                    overview: overview,
                    language: model.session?.explanation?.detected.language.rawValue,
                    limitsHeight: model.mode == .logicAndSyntax
                )
                .teachingCardSurface()
            }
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

    @ViewBuilder
    private func syntaxSection(
        _ proxy: ScrollViewProxy, mastery: [String: ResolvedMastery], viewportHeight: CGFloat
    ) -> some View {
        let lessons = model.session?.visibleLessons ?? []
        if !lessons.isEmpty {
            let isCards = model.settings.lessonLayout == .cards
            let cardIndex = isCards ? model.session?.navigation.cardIndex(in: lessons) : nil
            VStack(alignment: .leading, spacing: 8) {
                sectionHeader {
                    sectionDisclosure("语法教学", expanded: $showsSyntaxLessons)
                    Spacer(minLength: 6)
                    if !isCards {
                        let allCollapsed = lessons.allSatisfy { collapsedLessonIDs.contains($0.id) }
                        ToolbarIconButton(
                            symbol: allCollapsed ? "rectangle.expand.vertical" : "rectangle.compress.vertical",
                            help: allCollapsed ? "展开所有知识点" : "折叠所有知识点",
                            inPanel: true
                        ) {
                            if allCollapsed { collapsedLessonIDs.removeAll() }
                            else { collapsedLessonIDs.formUnion(lessons.map(\.id)) }
                        }
                        .disabled(!showsSyntaxLessons)
                    }
                    SegmentedPillControl(
                        items: [
                            .init("逐卡", value: DeviceSettings.LessonLayout.cards, help: "逐张查看知识点，使用左右方向键翻页"),
                            .init("通览", value: DeviceSettings.LessonLayout.overview, help: "按顺序查看全部知识点")
                        ],
                        selection: model.settings.lessonLayout,
                        compact: true
                    ) { layout in
                        guard layout != model.settings.lessonLayout else { return }
                        model.updateSettingsFromPanel { $0.lessonLayout = layout }
                    }
                    .fixedSize()
                }
                .id("lesson-deck")

                if showsSyntaxLessons {
                    if isCards, model.session?.navigation.showsCompletionCard == true {
                        lessonCompletionCard(deck: lessons, viewportHeight: viewportHeight)
                    } else if let index = cardIndex {
                        let lesson = lessons[index]
                        lessonCard(
                            lesson, index: index, proxy: proxy, mastery: mastery[lesson.id],
                            deck: lessons, viewportHeight: viewportHeight
                        )
                    } else {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(Array(lessons.enumerated()), id: \.element.id) { index, lesson in
                                lessonCard(lesson, index: index, proxy: proxy, mastery: mastery[lesson.id]).id(lesson.id)
                            }
                        }
                    }
                }
            }
        }
    }

    /// 滚到底部时：「语法教学」表头（39）+ 间距（8）+ 卡片 + 上下呼吸边距（10 + 10）恰好占满视口，不重叠、不留多余空白。
    private static func deckCardHeight(viewportHeight: CGFloat) -> CGFloat {
        viewportHeight > 0 ? min(480, max(240, viewportHeight - 67)) : 330
    }

    private func lessonCompletionCard(deck: [Lesson], viewportHeight: CGFloat) -> some View {
        let deckCardHeight = Self.deckCardHeight(viewportHeight: viewportHeight)
        let greenTint = AppPalette.greenTint(for: colorScheme)
        let greenInk = AppPalette.greenInk(for: colorScheme)

        return VStack(spacing: 0) {
            VStack(spacing: 12) {
                Spacer(minLength: 0)
                ZStack {
                    Circle()
                        .fill(greenTint.opacity(colorScheme == .dark ? 0.20 : 0.13))
                        .overlay {
                            Circle().strokeBorder(greenTint.opacity(colorScheme == .dark ? 0.36 : 0.25), lineWidth: 0.5)
                        }
                    Image(systemName: "checkmark")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(greenInk)
                }
                .frame(width: 42, height: 42)
                .accessibilityHidden(true)

                VStack(spacing: 5) {
                    Text("已学完本次知识点")
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text(
                        model.settings.showsTopicsInSidebar
                            ? "可在右侧侧边栏整理和调整本次涉及的知识点。"
                            : "点击右上角侧边栏，可整理本次涉及的知识点。"
                    )
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 340)
                }

                HStack(spacing: 8) {
                    if !model.settings.showsTopicsInSidebar {
                        Button {
                            model.updateSettingsFromPanel { $0.showsTopicsInSidebar = true }
                        } label: {
                            Label("整理本次知识点", systemImage: "sidebar.right")
                                .font(.system(size: 12, weight: .medium))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.regular)
                    }
                    if let first = deck.first {
                        Button {
                            model.session?.navigation.showCard(first.id)
                        } label: {
                            Label("回到第一张", systemImage: "arrow.counterclockwise")
                                .font(.system(size: 12, weight: .medium))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.regular)
                    }
                }
                .padding(.top, 2)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20)
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider().opacity(colorScheme == .dark ? 0.32 : 0.45)
            lessonPager(deck, index: nil)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
        }
        .frame(height: deckCardHeight)
        .teachingCardSurface()
    }

    @ViewBuilder
    private func topicsContent(_ topics: TopicMatches, mastery: [String: ResolvedMastery]) -> some View {
        let learned = topics.matchedIDs.filter { model.session?.explanation?.teachingDepth(for: $0) == .skip }
        let unexpanded = model.session?.unexpandedTopicIDs(in: topics) ?? []
        let grouped = Set(learned).union(unexpanded)
        let actionable = topics.matchedIDs.filter { !grouped.contains($0) }
        let skippedStillMastered = learned.allSatisfy {
            model.knowledge.selectedFamiliarity(mastery[$0]) == .directMastered
        }
        Text("点击标记进度，再次点击退回上一档")
            .font(.system(size: 11.5))
            .foregroundStyle(.tertiary)
            .padding(.bottom, 2)
        if actionable.isEmpty && unexpanded.isEmpty && topics.discovered.isEmpty && skippedStillMastered {
            Text(learned.isEmpty ? "本次未识别到清单中的知识点。" : "本次涉及的知识点均已掌握。")
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
        }
        VStack(alignment: .leading, spacing: 2) {
            ForEach(actionable, id: \.self) { id in
                sidebarTopicRow(id, mastery: mastery[id])
            }
        }
        ForEach(topics.discovered) { candidate in
            if !collected.contains(candidate.id) {
                HStack(spacing: 6) {
                    Text(candidate.name)
                        .font(.system(size: 12.5))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .panelTooltip(candidate.name)
                    Spacer(minLength: 4)
                    Menu("收录") {
                        Button("收录知识点") { collect(candidate, learned: false) }
                        Button("收录并标为已掌握") { collect(candidate, learned: true) }
                    }
                    .menuStyle(.borderlessButton)
                    .font(.caption)
                    .fixedSize()
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
            }
        }
        expandableTopics(unexpanded, title: "本次未展开的知识点", expanded: $showsUnexpanded, mastery: mastery)
        expandableTopics(
            learned, title: skippedStillMastered ? "已掌握的知识点" : "本次跳过的知识点",
            expanded: $showsLearned, mastery: mastery
        )
    }

    @ViewBuilder
    private func expandableTopics(
        _ ids: [String], title: String, expanded: Binding<Bool>, mastery: [String: ResolvedMastery]
    ) -> some View {
        if !ids.isEmpty {
            DisclosureGroup(isExpanded: expanded) {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(ids, id: \.self) { id in
                        VStack(alignment: .leading, spacing: 5) {
                            sidebarTopicRow(id, mastery: mastery[id])
                            HStack {
                                if let source = mastery[id]?.sources.first(where: { $0.kind != .direct })?.topicIDs.first {
                                    Text("来自 \(model.topicName(source))")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                }
                                Spacer(minLength: 4)
                                if model.session?.extraLessons[id] == nil {
                                    Button("展开讲解") { model.expand(id) }
                                        .buttonStyle(.link)
                                        .font(.caption)
                                        .disabled(model.isGenerating)
                                        .fixedSize()
                                }
                            }
                            .padding(.horizontal, 6)
                            if let lesson = model.session?.extraLessons[id] { lessonMarkdown(lesson.body) }
                        }
                    }
                }
                .padding(.top, 4)
            } label: {
                Text("\(title)（\(ids.count)）")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .padding(.top, 4)
        }
    }

    private func lessonCard(
        _ lesson: Lesson, index: Int, proxy: ScrollViewProxy, mastery: ResolvedMastery?,
        deck: [Lesson]? = nil, viewportHeight: CGFloat = 0
    ) -> some View {
        let selected = model.session?.navigation.selectedTopicIDs == [lesson.id]
        let canCollapse = deck == nil
        let collapsed = canCollapse && collapsedLessonIDs.contains(lesson.id)

        let header = responsiveRow {
            if canCollapse {
                Button {
                    if collapsed { collapsedLessonIDs.remove(lesson.id) }
                    else { collapsedLessonIDs.insert(lesson.id) }
                } label: {
                    lessonTitle(lesson, index: index, collapsed: collapsed, selected: selected)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .panelTooltip(collapsed ? "展开讲解" : "折叠讲解")
                .accessibilityValue(collapsed ? "已折叠" : "已展开")
            } else {
                lessonTitle(lesson, index: index, collapsed: nil, selected: selected)
            }
        } controls: {
            HStack(spacing: 5) {
                if let mastery {
                    FamiliarityControls(
                        topicName: model.topicName(lesson.id),
                        selection: model.knowledge.selectedFamiliarity(mastery)
                    ) { mark in
                        model.selectFamiliarity(mark, for: lesson.id, autoAdvance: model.settings.lessonLayout == .cards)
                    }
                }
                LessonActionButton(
                    symbol: "text.magnifyingglass", title: "定位代码",
                    hint: lesson.spans.isEmpty ? "未在原文中唯一匹配到该位置" : "定位代码",
                    unavailable: lesson.spans.isEmpty
                ) {
                    showsSource = true
                    model.session?.locate(lesson.id)
                    codeLocationRequest += 1
                    proxy.scrollTo("source", anchor: .top)
                }
                LessonActionButton(
                    symbol: "bubble.left", title: "追问此知识点",
                    hint: "追问此知识点", unavailable: model.isGenerating
                ) {
                    openQuestion(for: lesson.id)
                }
            }
        }
        .zIndex(2)

        let deckCardHeight = deck == nil ? nil : Self.deckCardHeight(viewportHeight: viewportHeight)
        return VStack(spacing: 0) {
            if let deck {
                header
                    .padding(.horizontal, 14)
                    .padding(.top, 12)
                    .padding(.bottom, 10)
                Divider().opacity(colorScheme == .dark ? 0.32 : 0.45)
                GeometryReader { bodyArea in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            VStack(alignment: .leading, spacing: 10) {
                                lessonDetails(lesson)
                            }
                            .padding(.horizontal, 14)
                            .padding(.top, 11)
                            .padding(.bottom, 12)
                            .frame(maxWidth: .infinity, alignment: .leading)

                            LessonWhitespaceSpacer()
                        }
                        .frame(minHeight: bodyArea.size.height)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .id(lesson.id)
                }
                .frame(maxHeight: .infinity)
                if deck.count > 1 {
                    Divider().opacity(colorScheme == .dark ? 0.32 : 0.45)
                    lessonPager(deck, index: index)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    header
                    if !collapsed { lessonDetails(lesson) }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 13)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(height: deckCardHeight)
        .teachingCardSurface(selected: selected)
    }

    @ViewBuilder
    private func lessonDetails(_ lesson: Lesson) -> some View {
        let example = !model.isGeneratingTeaching || model.session?.result.completedSections.contains(.syntax) == true
            ? LessonCode.extractExample(from: lesson.body) : nil
        let body = example?.body ?? lesson.body
        if !body.isEmpty { lessonMarkdown(body) }
        let current = model.session.flatMap { LessonCode.current(in: $0.source.text, spans: lesson.spans) }
        if current != nil || example != nil {
            LessonCodeView(current: current, example: example, language: model.session?.explanation?.detected.language)
                .id(lesson.id)
        }
    }

    private func lessonTitle(_ lesson: Lesson, index: Int, collapsed: Bool?, selected: Bool) -> some View {
        HStack(spacing: 7) {
            if let collapsed {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(collapsed ? 0 : 90))
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: collapsed)
                    .frame(width: 10)
                    .accessibilityHidden(true)
            }
            Text(String(format: "%02d", index + 1))
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2.5)
                .background(
                    selected
                        ? Color.accentColor.opacity(colorScheme == .dark ? 0.18 : 0.11)
                        : Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.055),
                    in: RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                )
                .fixedSize()
            Text(lesson.title ?? model.topicName(lesson.id))
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            if lesson.depth == .brief {
                Text("速览")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05), in: Capsule())
                    .fixedSize()
            }
        }
    }

    private func lessonPager(_ lessons: [Lesson], index: Int?) -> some View {
        let isCompleted = index == nil
        return HStack(spacing: 8) {
            LessonPageButton(back: true) { _ = model.moveLessonCard(by: -1) }
                .disabled(!isCompleted && index == 0)
                .frame(maxWidth: .infinity, alignment: .leading)
            Menu {
                ForEach(Array(lessons.enumerated()), id: \.element.id) { position, lesson in
                    let title = "\(position + 1). \(lesson.title ?? model.topicName(lesson.id))"
                    Button { model.session?.navigation.showCard(lesson.id) } label: {
                        if position == index { Label(title, systemImage: "checkmark") }
                        else { Text(title) }
                    }
                }
            } label: {
                Text(isCompleted ? "已完成" : "\((index ?? 0) + 1) / \(lessons.count)")
                    .font(.caption.monospacedDigit().weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(.primary.opacity(0.05), in: Capsule())
                    .overlay { Capsule().strokeBorder(.primary.opacity(0.09), lineWidth: 0.5) }
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .panelTooltip("跳转到指定卡片")
            .accessibilityLabel(isCompleted ? "已完成全部 \(lessons.count) 张卡片" : "第 \((index ?? 0) + 1) 张，共 \(lessons.count) 张")
            LessonPageButton(back: false) { _ = model.moveLessonCard(by: 1) }
                .disabled(isCompleted || index == lessons.count - 1)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    private func sidebarTopicRow(_ id: String, mastery: ResolvedMastery?) -> some View {
        SidebarTopicRow(
            name: model.topicName(id),
            selection: model.knowledge.selectedFamiliarity(mastery)
        ) { mark in
            model.selectFamiliarity(mark, for: id, autoAdvance: false)
        }
    }

    private func lessonMarkdown(_ content: String) -> some View {
        LessonMarkdown(content: content, language: model.session?.explanation?.detected.language.rawValue)
    }

    @ViewBuilder private var followUpHistory: some View {
        if let session = model.session, !session.followups.isEmpty || session.live.followup != nil {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(session.followups.enumerated()), id: \.offset) { _, turn in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(turn.question)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(.primary)
                        lessonMarkdown(turn.answer)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .teachingCardSurface()
                }
                if let live = session.live.followup {
                    lessonMarkdown(live)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .teachingCardSurface()
                }
            }
        }
    }

    private var bottomActionBar: some View {
        let regenerate = model.session?.regenerates(in: model.mode) == true
        return VStack(alignment: .leading, spacing: 8) {
            if isAsking {
                if let id = followUpTopic {
                    HStack(spacing: 4) {
                        Image(systemName: "tag")
                            .font(.system(size: 10, weight: .medium))
                        Text(model.topicName(id))
                            .font(.system(size: 11, weight: .medium))
                        Button { followUpTopic = nil } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 9, weight: .semibold))
                        }
                        .buttonStyle(.plain)
                        .panelTooltip("切换为针对整段代码追问")
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.055), in: Capsule())
                }
                HStack(spacing: 8) {
                    TextField("输入本次代码的问题", text: $question)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(
                            colorScheme == .dark ? Color.black.opacity(0.24) : Color.white.opacity(0.92),
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(
                                    questionFocused
                                        ? Color.accentColor.opacity(0.6)
                                        : Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.10),
                                    lineWidth: questionFocused ? 1 : 0.5
                                )
                                .allowsHitTesting(false)
                        }
                        .focused($questionFocused)
                        .onSubmit(submitQuestion)
                    Button("发送", action: submitQuestion)
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.isGenerating)
                }
            }
            HStack(spacing: 6) {
                FooterTextButton(
                    title: isAsking ? "收起追问" : "继续追问",
                    symbol: isAsking ? "chevron.down" : "bubble.left",
                    disabled: model.isGenerating
                ) {
                    if isAsking { isAsking = false } else { openQuestion(for: nil) }
                }
                FooterTextButton(
                    title: regenerate ? "重新生成" : "继续生成",
                    symbol: "arrow.clockwise",
                    disabled: model.isGenerating
                ) {
                    model.retry()
                }
                Spacer(minLength: 8)
                if model.isGenerating {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.mini)
                        Text("正在生成")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                        FooterTextButton(title: "取消", symbol: nil, disabled: false) {
                            model.cancel()
                        }
                    }
                } else if model.session?.followups.isEmpty == false {
                    FooterTextButton(title: "清空追问", symbol: nil, disabled: false) {
                        model.session?.clearFollowUps()
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color.primary.opacity(colorScheme == .dark ? 0.025 : 0.018))
    }

    private func openQuestion(for id: String?) {
        followUpTopic = id
        isAsking = true
        focus()
        questionFocused = true
    }

    private func submitQuestion() {
        guard !model.isGenerating, question.contains(where: { !$0.isWhitespace }) else { return }
        let value = question
        question = ""
        model.ask(value, topicID: followUpTopic)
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

    private func collect(_ candidate: DiscoveredTopic, learned: Bool) {
        model.collect(candidate, learned: learned)
        if model.errorMessage == nil { collected.insert(candidate.id) }
    }

    private func feedback(_ message: String) -> some View {
        Label(message, systemImage: "info.circle")
            .font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
    }

    private func responsiveRow<Title: View, Controls: View>(
        @ViewBuilder title: () -> Title, @ViewBuilder controls: () -> Controls
    ) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                title().fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 6)
                controls().fixedSize()
            }
            VStack(alignment: .leading, spacing: 6) {
                title().fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer(minLength: 0)
                    controls().fixedSize()
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func sectionDisclosure(_ title: String, expanded: Binding<Bool>) -> some View {
        Button {
            expanded.wrappedValue.toggle()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(expanded.wrappedValue ? 90 : 0))
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: expanded.wrappedValue)
                    .frame(width: 10)
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.primary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .panelTooltip((expanded.wrappedValue ? "折叠" : "展开") + title)
        .accessibilityValue(expanded.wrappedValue ? "已展开" : "已折叠")
    }

    private func sectionHeader<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        return HStack(spacing: 8, content: content)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 39, alignment: .leading)
            .background {
                shape.fill(
                    colorScheme == .dark
                        ? Color(white: 0.195).opacity(0.94)
                        : Color(white: 0.985).opacity(0.94)
                )
            }
            .overlay {
                shape.strokeBorder(
                    colorScheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.065),
                    lineWidth: 0.5
                )
                .allowsHitTesting(false)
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

private struct TeachingCardSurface: ViewModifier {
    let selected: Bool
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                shape
                    .fill(colorScheme == .dark ? Color(white: 0.195) : Color.white)
                    .shadow(
                        color: .black.opacity(colorScheme == .dark ? 0.24 : 0.045),
                        radius: colorScheme == .dark ? 4 : 5,
                        y: 1.5
                    )
            }
            .overlay {
                shape.strokeBorder(
                    selected
                        ? Color.accentColor.opacity(0.6)
                        : (colorScheme == .dark ? Color.white.opacity(0.095) : Color.black.opacity(0.075)),
                    lineWidth: selected ? 1 : 0.5
                )
                .allowsHitTesting(false)
            }
    }
}

extension View {
    func teachingCardSurface(selected: Bool = false) -> some View {
        modifier(TeachingCardSurface(selected: selected))
    }

    fileprivate func reportBodyHeight() -> some View {
        background { GeometryReader { proxy in Color.clear.preference(key: BodyHeight.self, value: proxy.size.height) } }
    }
}
