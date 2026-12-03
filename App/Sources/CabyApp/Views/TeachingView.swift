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
    let panelEvent: (TeachingPanelEvent) -> Void

    @Environment(\.colorScheme) private var colorScheme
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
    @State private var hoveredFamiliarity: (topicID: String, mark: MasteryRecord.State, inCard: Bool)?
    @State private var hoveredTopicRowID: String?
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
        .background(
            (colorScheme == .dark ? Color(white: 0.12) : Color(white: 0.955))
                .opacity(colorScheme == .dark ? 0.84 : 0.86)
        )
        .onChange(of: model.mode) { _, _ in copied = nil }
        .onChange(of: model.settings.showsTopicsInSidebar) { _, _ in
            panelEvent(.reflow(enteringResult: false))
        }
        .onChange(of: model.page == .result) { _, isResult in
            panelEvent(.reflow(enteringResult: isResult))
        }
        .onChange(of: model.session?.id) { _, _ in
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
                help: pinned ? "取消钉住" : "钉住窗口"
            ) {
                pin(!pinned)
            }
            .accessibilityAddTraits(pinned ? .isSelected : [])
            .keyboardShortcut("p", modifiers: .command)

            AppCapsuleButton(action: collapseToCapsule)

            Text(model.page == .screenshot ? "截图教学" : model.page == .input ? "手动输入" : "Caby")
                .font(.system(size: 13.5, weight: .semibold))
                .fixedSize()
            if let language = model.session?.detected.languageLabel {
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
                .help(readsContext ? "上下文已开启" : "上下文关闭")
                .accessibilityLabel(readsContext ? "上下文已开启" : "上下文关闭")
                .popover(isPresented: $showsContext, arrowEdge: .bottom) { contextPanel }

                Menu {
                    ForEach(model.profiles) { profile in
                        Button {
                            model.updateSettings { $0.activeProfileID = profile.id }
                        } label: {
                            if profile.id == model.activeProfile?.id { Label(profile.name, systemImage: "checkmark") }
                            else { Text(profile.name) }
                        }
                    }
                    Button("服务设置…", action: serviceSettings)
                } label: {
                    Image(systemName: "server.rack")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help(model.activeProfile?.name ?? "设置活动服务")
                .accessibilityLabel(model.activeProfile?.name ?? "设置活动服务")

                ToolbarIconButton(
                    symbol: "sidebar.right",
                    active: model.settings.showsTopicsInSidebar,
                    help: model.settings.showsTopicsInSidebar ? "收起本次涉及知识点" : "整理本次涉及知识点"
                ) {
                    model.updateSettings { $0.showsTopicsInSidebar.toggle() }
                }
                .accessibilityLabel(model.settings.showsTopicsInSidebar ? "收起本次涉及知识点" : "整理本次涉及知识点")
                .accessibilityAddTraits(model.settings.showsTopicsInSidebar ? .isSelected : [])
            }
            ToolbarIconButton(symbol: "xmark", active: false, help: "关闭浮窗", action: close)
                .keyboardShortcut(.cancelAction)
        }
    }

    private var contextPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle("读取完整上下文", isOn: Binding(get: { model.settings.readsContext }, set: model.setContext))
            Text(model.context?.label ?? (model.settings.readsContext ? "正在读取" : "关闭"))
                .font(.caption).foregroundStyle(.secondary)
            if let context = model.context?.prompt {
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
        let mastery = showsSyntax ? ((try? model.knowledge.resolver().resolve()) ?? [:]) : [:]
        return GeometryReader { geometry in
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    SegmentedPillControl(
                        items: TeachingMode.allCases.map { .init($0.displayName, value: $0) },
                        selection: model.mode,
                        fillsWidth: true,
                        onSelect: model.setMode
                    )
                    .padding(.horizontal, 14)
                    .frame(height: 40)
                    Divider().opacity(colorScheme == .dark ? 0.4 : 0.6)
                    teachingScroll(mastery: mastery)
                    if model.session != nil {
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
            .frame(height: 40)
            .overlay(alignment: .bottom) {
                Divider().opacity(colorScheme == .dark ? 0.4 : 0.6)
            }
            GeometryReader { sidebarArea in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        VStack(alignment: .leading, spacing: 6) {
                            if showsSyntax, let topics = model.result.topics {
                                topicsContent(topics, mastery: mastery, inSidebar: true)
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

                        whitespaceWaveSpacer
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
                            if let source = model.source {
                                sourceSection(source.text, proxy: proxy)
                            }
                            if let error = model.errorMessage {
                                VStack(alignment: .leading, spacing: 8) {
                                    feedback(error)
                                    if model.session == nil, !model.isGenerating {
                                        HStack(spacing: 8) {
                                            if model.activeProfile == nil { Button("打开服务设置", action: serviceSettings) }
                                            Button("重试") { model.retry() }
                                        }
                                        .buttonStyle(.bordered)
                                    }
                                }
                            }
                            if let message = model.cacheMessage { feedback(message) }
                            if let markdown = model.result.markdownFallback {
                                VStack(alignment: .leading, spacing: 8) {
                                    Label("服务返回了纯文本", systemImage: "text.alignleft")
                                        .font(.caption).foregroundStyle(.secondary)
                                    lessonMarkdown(markdown)
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 12)
                                .teachingCardSurface()
                            }
                            if model.mode.sections.contains(.overview), let overview = model.live.overview ?? model.result.overview {
                                overviewSection(overview)
                            }
                            if model.mode.sections.contains(.syntax) {
                                syntaxSection(proxy, mastery: mastery, viewportHeight: viewportHeight)
                            }
                            if let warning = model.live.warnings ?? model.result.warnings {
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
                    panelEvent(.resultMeasured(height + (model.session == nil ? 0 : 40)))
                }
                .onPreferenceChange(ContentBottom.self) { followsStream = $0 <= viewportHeight + 50 }
                .onChange(of: model.live) { _, _ in
                    if followsStream && (model.settings.lessonLayout == .overview || model.live.followup != nil) {
                        proxy.scrollTo("stream-end", anchor: .bottom)
                    }
                }
                .onChange(of: isAsking) { _, asking in
                    if asking, !model.followups.isEmpty || model.live.followup != nil {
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
        let annotation = displayedAnnotation(for: source)
        let shownCode = annotation?.text ?? source
        let showsSyntax = model.mode.sections.contains(.syntax)
        let ranges = showsSyntax ? model.navigation.highlightedRanges(annotation: annotation) : []
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)

        return VStack(alignment: .leading, spacing: 8) {
            sectionHeader {
                sectionDisclosure(annotation?.insertions.isEmpty == false ? "注释代码" : "代码", expanded: $showsSource)
                Spacer()
                copyButton(shownCode, target: .code, help: "复制代码")
            }
            .id("source")

            if showsSource || copied == .code {
                VStack(alignment: .leading, spacing: 7) {
                    if showsSource, source.count <= PromptBuilder.maximumSourceLength {
                        NativeCodeText(
                            text: shownCode, language: model.session?.detected.language, ranges: ranges,
                            scrollRequest: codeLocationRequest, selection: { offset in
                                guard showsSyntax,
                                      let id = model.navigation.selectSource(
                                          at: offset, annotation: annotation, in: model.visibleLessons
                                      )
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
                        if showsSyntax, model.navigation.selectedTopicIDs.count > 1 {
                            HStack(spacing: 6) {
                                ForEach(model.navigation.selectedTopicIDs, id: \.self) { id in
                                    Button(topicName(id)) { revealTopic(id, proxy: proxy) }
                                        .buttonStyle(.link)
                                        .font(.caption)
                                }
                            }
                        }
                    }
                    if showsSource, let warning = annotation?.warning { feedback(warning) }
                    if copied == .code {
                        Text("已复制，请在编辑器中自行粘贴").font(.caption).foregroundStyle(.secondary)
                    }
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
                let content = lessonMarkdown(overview)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                Group {
                    if model.mode == .logicAndSyntax {
                        OverviewHeightLimit(height: 200) {
                            ViewThatFits(in: .vertical) {
                                content.fixedSize(horizontal: false, vertical: true)
                                ScrollView { content }
                            }
                        }
                    } else {
                        content
                    }
                }
                .teachingCardSurface()
            }
        }
    }

    private func displayedAnnotation(for source: String) -> AnnotationOutput? {
        guard !model.isGeneratingTeaching, model.result.status == .structured,
              model.mode.sections.isSubset(of: model.result.completedSections),
              source.count <= PromptBuilder.maximumSourceLength,
              let language = model.session?.detected.language
        else { return nil }
        return AnnotationComposer.compose(source: source, language: language, mode: model.mode, result: model.result)
    }

    private func revealTopic(_ id: String, proxy: ScrollViewProxy) {
        model.navigation.locate(id, in: model.visibleLessons)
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
        let lessons = model.visibleLessons
        if !lessons.isEmpty {
            let isCards = model.settings.lessonLayout == .cards
            let cardIndex = isCards ? model.navigation.cardIndex(in: lessons) : nil
            VStack(alignment: .leading, spacing: 8) {
                sectionHeader {
                    sectionDisclosure("语法教学", expanded: $showsSyntaxLessons)
                    Spacer(minLength: 6)
                    if !isCards {
                        let allCollapsed = lessons.allSatisfy { collapsedLessonIDs.contains($0.id) }
                        ToolbarIconButton(
                            symbol: allCollapsed ? "rectangle.expand.vertical" : "rectangle.compress.vertical",
                            active: false,
                            help: allCollapsed ? "展开所有知识点" : "折叠所有知识点"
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
                        model.updateSettings { $0.lessonLayout = layout }
                    }
                    .fixedSize()
                }
                .id("lesson-deck")

                if showsSyntaxLessons {
                    if isCards, model.navigation.showsCompletionCard {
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

    private func lessonCompletionCard(deck: [Lesson], viewportHeight: CGFloat) -> some View {
        let deckCardHeight: CGFloat = viewportHeight > 0 ? min(480, max(240, viewportHeight - 67)) : 330
        let greenTint = colorScheme == .dark ? Color(red: 0.24, green: 0.82, blue: 0.44) : Color(red: 0.17, green: 0.72, blue: 0.35)
        let greenInk = colorScheme == .dark ? Color(red: 0.48, green: 0.90, blue: 0.60) : Color(red: 0.10, green: 0.47, blue: 0.23)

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
                            model.updateSettings { $0.showsTopicsInSidebar = true }
                        } label: {
                            Label("整理本次知识点", systemImage: "sidebar.right")
                                .font(.system(size: 12, weight: .medium))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.regular)
                    }
                    if let first = deck.first {
                        Button {
                            model.navigation.showCard(first.id)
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
    private func topicsContent(_ topics: TopicMatches, mastery: [String: ResolvedMastery], inSidebar: Bool = false) -> some View {
        let learned = topics.matchedIDs.filter { model.session?.teachingDepth(for: $0) == .skip }
        let unexpanded = model.unexpandedTopicIDs(in: topics)
        let grouped = Set(learned).union(unexpanded)
        let actionable = topics.matchedIDs.filter { !grouped.contains($0) }
        let skippedStillMastered = learned.allSatisfy {
            mastery[$0]?.selectedFamiliarity(policy: model.knowledge.inheritancePolicy) == .directMastered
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
                familiarityRow(id, mastery: mastery[id], inSidebar: inSidebar)
            }
        }
        ForEach(topics.discovered) { candidate in
            if !collected.contains(candidate.id) {
                HStack(spacing: 6) {
                    Text(candidate.name)
                        .font(.system(size: 12.5))
                        .lineLimit(inSidebar ? 1 : 2)
                        .truncationMode(.tail)
                        .help(candidate.name)
                    Spacer(minLength: 4)
                    Menu("收录") {
                        Button("收录知识点") { collect(candidate, learned: false) }
                        Button("收录并标为已掌握") { collect(candidate, learned: true) }
                    }
                    .menuStyle(.borderlessButton)
                    .font(.caption)
                    .fixedSize()
                }
                .padding(.horizontal, inSidebar ? 6 : 0)
                .padding(.vertical, 3)
            }
        }
        expandableTopics(unexpanded, title: "本次未展开的知识点", expanded: $showsUnexpanded, mastery: mastery, inSidebar: inSidebar)
        expandableTopics(
            learned, title: skippedStillMastered ? "已掌握的知识点" : "本次跳过的知识点",
            expanded: $showsLearned, mastery: mastery, inSidebar: inSidebar
        )
    }

    @ViewBuilder
    private func expandableTopics(
        _ ids: [String], title: String, expanded: Binding<Bool>, mastery: [String: ResolvedMastery], inSidebar: Bool
    ) -> some View {
        if !ids.isEmpty {
            DisclosureGroup(isExpanded: expanded) {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(ids, id: \.self) { id in
                        VStack(alignment: .leading, spacing: 5) {
                            familiarityRow(id, mastery: mastery[id], inSidebar: inSidebar)
                            HStack {
                                if let source = mastery[id]?.sources.first(where: { $0.kind != .direct })?.topicIDs.first {
                                    Text("来自 \(topicName(source))")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                }
                                Spacer(minLength: 4)
                                if model.extraLessons[id] == nil {
                                    Button("展开讲解") { model.expand(id) }
                                        .buttonStyle(.link)
                                        .font(.caption)
                                        .disabled(model.isGenerating)
                                        .fixedSize()
                                }
                            }
                            .padding(.horizontal, inSidebar ? 6 : 0)
                            if let lesson = model.extraLessons[id] { lessonMarkdown(lesson.body) }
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
        let selected = model.navigation.selectedTopicIDs == [lesson.id]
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
                .help(collapsed ? "展开讲解" : "折叠讲解")
                .accessibilityValue(collapsed ? "已折叠" : "已展开")
            } else {
                lessonTitle(lesson, index: index, collapsed: nil, selected: selected)
            }
        } controls: {
            HStack(spacing: 5) {
                if let mastery {
                    familiarityControls(lesson.id, mastery: mastery, inCard: true)
                }
                LessonActionButton(
                    symbol: "text.magnifyingglass", title: "定位代码",
                    hint: lesson.spans.isEmpty ? "未在原文中唯一匹配到该位置" : "定位代码",
                    unavailable: lesson.spans.isEmpty
                ) {
                    showsSource = true
                    model.navigation.locate(lesson.id, in: model.visibleLessons)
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

        // 滚到底部时：「语法教学」表头（39）+ 间距（8）+ 卡片 + 上下呼吸边距（10 + 10）恰好占满视口，不重叠、不留多余空白。
        let deckCardHeight: CGFloat? = deck == nil
            ? nil
            : (viewportHeight > 0 ? min(480, max(240, viewportHeight - 67)) : 330)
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

                            whitespaceWaveSpacer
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
        let example = !model.isGeneratingTeaching || model.result.completedSections.contains(.syntax)
            ? LessonCode.extractExample(from: lesson.body) : nil
        let body = example?.body ?? lesson.body
        if !body.isEmpty { lessonMarkdown(body) }
        let current = model.source.flatMap { LessonCode.current(in: $0.text, spans: lesson.spans) }
        if current != nil || example != nil {
            LessonCodeView(current: current, example: example, language: model.session?.detected.language)
                .id(lesson.id)
        }
    }

    private func lessonTitle(_ lesson: Lesson, index: Int, collapsed: Bool?, selected: Bool) -> some View {
        HStack(spacing: 7) {
            if let collapsed {
                Image(systemName: collapsed ? "chevron.right" : "chevron.down")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.tertiary)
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
            Text(lesson.title ?? topicName(lesson.id))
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
                    let title = "\(position + 1). \(lesson.title ?? topicName(lesson.id))"
                    Button { model.navigation.showCard(lesson.id) } label: {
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
            .help("跳转到指定卡片")
            .accessibilityLabel(isCompleted ? "已完成全部 \(lessons.count) 张卡片" : "第 \((index ?? 0) + 1) 张，共 \(lessons.count) 张")
            LessonPageButton(back: false) { _ = model.moveLessonCard(by: 1) }
                .disabled(isCompleted || index == lessons.count - 1)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    @ViewBuilder
    private func familiarityRow(_ id: String, mastery: ResolvedMastery?, inSidebar: Bool) -> some View {
        let name = topicName(id)
        let controls = familiarityControls(id, mastery: mastery, inCard: false)
        let isHovered = inSidebar && hoveredTopicRowID == id
        if inSidebar {
            HStack(spacing: 8) {
                Text(name)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .help(name)
                controls.fixedSize()
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(
                Color.primary.opacity(isHovered ? (colorScheme == .dark ? 0.06 : 0.04) : 0),
                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )
            .onHover { entered in
                if entered { hoveredTopicRowID = id }
                else if hoveredTopicRowID == id { hoveredTopicRowID = nil }
            }
        } else {
            responsiveRow {
                Text(name).font(.system(size: 13)).lineLimit(2)
            } controls: {
                controls
            }
            .padding(.vertical, 2)
        }
    }

    private func familiarityControls(_ id: String, mastery: ResolvedMastery?, inCard: Bool) -> some View {
        let current = mastery?.selectedFamiliarity(policy: model.knowledge.inheritancePolicy)
        return HStack(spacing: 4) {
            familiarityButton(
                "已读懂", mark: .understood, current: current, for: id, inCard: inCard,
                tint: colorScheme == .dark ? Color(red: 0.28, green: 0.63, blue: 1.0) : Color(red: 0.0, green: 0.48, blue: 1.0),
                ink: colorScheme == .dark ? Color(red: 0.56, green: 0.79, blue: 1.0) : Color(red: 0.0, green: 0.37, blue: 0.80),
                actionHelp: "标记为「已读懂」。看懂当前代码里的用法，下次仍保留完整讲解。",
                selectedHelp: "当前为「已读懂」。再次点击退回初始未学状态。"
            )
            familiarityButton(
                "已熟悉", mark: .familiar, current: current, for: id, inCard: inCard,
                tint: colorScheme == .dark ? Color(red: 1.0, green: 0.65, blue: 0.16) : Color(red: 0.94, green: 0.54, blue: 0.02),
                ink: colorScheme == .dark ? Color(red: 1.0, green: 0.77, blue: 0.38) : Color(red: 0.66, green: 0.35, blue: 0.0),
                actionHelp: "标记为「已熟悉」。已有印象，下次遇到只做精简提示。",
                selectedHelp: "当前为「已熟悉」。再次点击退回「已读懂」，下次恢复完整讲解。"
            )
            familiarityButton(
                "已掌握", mark: .directMastered, current: current, for: id, inCard: inCard,
                tint: colorScheme == .dark ? Color(red: 0.24, green: 0.82, blue: 0.44) : Color(red: 0.17, green: 0.72, blue: 0.35),
                ink: colorScheme == .dark ? Color(red: 0.48, green: 0.90, blue: 0.60) : Color(red: 0.10, green: 0.47, blue: 0.23),
                actionHelp: "标记为「已掌握」。已完全掌握，以后跳过该知识点的语法教学。",
                selectedHelp: "当前为「已掌握」。再次点击退回「已熟悉」，下次恢复精简提示。"
            )
        }
    }

    private func familiarityButton(
        _ title: String, mark: MasteryRecord.State, current: MasteryRecord.State?, for id: String, inCard: Bool,
        tint: Color, ink: Color, actionHelp: String, selectedHelp: String
    ) -> some View {
        let selected = current == mark
        let hovered = hoveredFamiliarity?.topicID == id && hoveredFamiliarity?.mark == mark
            && hoveredFamiliarity?.inCard == inCard
        let fillOpacity: Double = colorScheme == .dark ? (hovered ? 0.28 : 0.20) : (hovered ? 0.19 : 0.13)
        let strokeOpacity: Double = colorScheme == .dark ? (hovered ? 0.46 : 0.34) : (hovered ? 0.36 : 0.26)
        return Button {
            model.selectFamiliarity(mark, for: id, autoAdvance: inCard && model.settings.lessonLayout == .cards)
        } label: {
            Text(title)
                .font(.system(size: 11, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? ink : (hovered ? Color.primary.opacity(0.85) : Color.secondary))
                .padding(.horizontal, 7.5)
                .padding(.vertical, 3.5)
                .background(
                    selected
                        ? tint.opacity(fillOpacity)
                        : Color.primary.opacity(hovered ? (colorScheme == .dark ? 0.12 : 0.085) : (colorScheme == .dark ? 0.07 : 0.045)),
                    in: Capsule()
                )
                .overlay {
                    if selected {
                        Capsule().strokeBorder(tint.opacity(strokeOpacity), lineWidth: 0.5)
                            .allowsHitTesting(false)
                    }
                }
        }
        .buttonStyle(.plain)
        .fixedSize()
        .panelTooltip(selected ? selectedHelp : actionHelp) { entered in
            if entered { hoveredFamiliarity = (id, mark, inCard) }
            else if hoveredFamiliarity?.topicID == id, hoveredFamiliarity?.mark == mark,
                    hoveredFamiliarity?.inCard == inCard { hoveredFamiliarity = nil }
        }
        .accessibilityLabel("\(topicName(id))，\(title)")
        .accessibilityHint(selected ? selectedHelp : actionHelp)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var whitespaceWaveSpacer: some View {
        Spacer(minLength: 0)
            .frame(maxWidth: .infinity)
            .overlay {
                GeometryReader { space in
                    if space.size.height >= 48 {
                        let tint = Color.primary.opacity(colorScheme == .dark ? 0.18 : 0.13)
                        LessonWhitespaceWave()
                            .stroke(
                                LinearGradient(
                                    stops: [.init(color: .clear, location: 0), .init(color: tint, location: 0.2),
                                            .init(color: tint, location: 0.8), .init(color: .clear, location: 1)],
                                    startPoint: .top, endPoint: .bottom
                                ),
                                style: StrokeStyle(lineWidth: 1.25, lineCap: .round)
                            )
                            .frame(width: 22)
                            .padding(.vertical, 10)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
            .accessibilityHidden(true)
            .allowsHitTesting(false)
    }

    private func lessonMarkdown(_ content: String) -> some View {
        LessonMarkdown(content: content, language: model.session?.detected.language.rawValue)
    }

    @ViewBuilder private var followUpHistory: some View {
        if !model.followups.isEmpty || model.live.followup != nil {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(model.followups.enumerated()), id: \.offset) { _, turn in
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
                if let live = model.live.followup {
                    lessonMarkdown(live)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .teachingCardSurface()
                }
            }
        }
    }

    private var bottomActionBar: some View {
        let regenerate = model.result.status == .unstructured
            || model.mode.sections.isSubset(of: model.result.completedSections)
        return VStack(alignment: .leading, spacing: 8) {
            if isAsking {
                if let id = followUpTopic {
                    HStack(spacing: 4) {
                        Image(systemName: "tag")
                            .font(.system(size: 10, weight: .medium))
                        Text(topicName(id))
                            .font(.system(size: 11, weight: .medium))
                        Button { followUpTopic = nil } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 9, weight: .semibold))
                        }
                        .buttonStyle(.plain)
                        .help("切换为针对整段代码追问")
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
                                .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.10), lineWidth: 0.5)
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
                    model.retry(regenerate: regenerate)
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
                } else if !model.followups.isEmpty {
                    FooterTextButton(title: "清空追问", symbol: nil, disabled: false) {
                        model.clearFollowUps()
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color.primary.opacity(colorScheme == .dark ? 0.025 : 0.018))
    }

    private func topicName(_ id: String) -> String {
        model.knowledge.catalog.topics.first { $0.id == id }?.name ?? id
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
        let showsConfirmation = target == .overview && copied == .overview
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
                Image(systemName: expanded.wrappedValue ? "chevron.down" : "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 10)
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.primary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help((expanded.wrappedValue ? "折叠" : "展开") + title)
        .accessibilityValue(expanded.wrappedValue ? "已展开" : "已折叠")
    }

    private func sectionHeader<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        return HStack(spacing: 8, content: content)
            .padding(.horizontal, 12)
            .padding(.vertical, 6.5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                shape.fill(
                    colorScheme == .dark
                        ? Color(white: 0.195).opacity(0.94)
                        : Color(white: 0.985).opacity(0.94)
                )
                .shadow(color: .black.opacity(colorScheme == .dark ? 0.20 : 0.03), radius: 2, y: 1)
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

private struct ToolbarIconButton: View {
    let symbol: String
    let active: Bool
    let help: String
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        let activeInk = colorScheme == .dark ? Color(red: 0.45, green: 0.76, blue: 1.0) : Color.accentColor
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(
                    !isEnabled
                        ? Color.secondary.opacity(0.4)
                        : (active ? activeInk : (isHovered ? Color.primary : Color.secondary))
                )
                .frame(width: 24, height: 24)
                .background(
                    active
                        ? Color.accentColor.opacity(colorScheme == .dark ? 0.24 : 0.11)
                        : Color.primary.opacity(isEnabled && isHovered ? (colorScheme == .dark ? 0.09 : 0.06) : 0),
                    in: shape
                )
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .panelTooltip(help) { isHovered = $0 }
        .accessibilityLabel(help)
    }
}

private struct AppCapsuleButton: View {
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button {
            isHovered = false
            action()
        } label: {
            Image(systemName: "chevron.left.forwardslash.chevron.right")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.accentColor.opacity(isHovered ? 0.62 : 1.0))
                .padding(.vertical, 3)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .panelTooltip("点击收起为悬浮胶囊") { isHovered = $0 }
        .accessibilityLabel("点击收起为悬浮胶囊")
    }
}

@MainActor
struct FloatingCapsuleView: View {
    let expand: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var iconHovered = false
    @State private var iconPressed = false

    var body: some View {
        let pill = Capsule()
        HStack(spacing: 7) {
            Image(systemName: "chevron.left.forwardslash.chevron.right")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.accentColor.opacity(iconPressed ? 0.45 : (iconHovered ? 0.62 : 1.0)))
                .padding(.vertical, 4)
                .padding(.horizontal, 2)
                .contentShape(Rectangle())
                .panelTooltip("点击展开教学窗口") { iconHovered = $0 }
                .overlay {
                    CapsuleDragArea(
                        onPressChange: { iconPressed = $0 },
                        onClick: {
                            iconHovered = false
                            expand()
                        }
                    )
                }
                .accessibilityLabel("点击展开教学窗口")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction(named: "展开") { expand() }

            Text("Caby")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(.primary)
                .fixedSize()
                .allowsHitTesting(false)
        }
        .padding(.leading, 11)
        .padding(.trailing, 13)
        .frame(height: 34)
        .fixedSize(horizontal: true, vertical: false)
        .background {
            ZStack {
                pill.fill(colorScheme == .dark ? Color(white: 0.16).opacity(0.92) : Color.white.opacity(0.94))
                    .allowsHitTesting(false)
                pill.fill(.ultraThinMaterial).opacity(0.45)
                    .allowsHitTesting(false)
                CapsuleDragArea()
            }
        }
        .overlay {
            pill.strokeBorder(
                colorScheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.10),
                lineWidth: 0.5
            )
            .allowsHitTesting(false)
        }
        .clipShape(pill)
    }
}

private struct CapsuleDragArea: NSViewRepresentable {
    var onPressChange: ((Bool) -> Void)? = nil
    var onClick: (() -> Void)? = nil

    func makeNSView(context: Context) -> DragView {
        let view = DragView()
        view.onPressChange = onPressChange
        view.onClick = onClick
        return view
    }

    func updateNSView(_ view: DragView, context: Context) {
        view.onPressChange = onPressChange
        view.onClick = onClick
    }

    final class DragView: NSView {
        var onPressChange: ((Bool) -> Void)?
        var onClick: (() -> Void)?

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }

        override func mouseDown(with event: NSEvent) {
            guard let window else { return }
            let startMouse = NSEvent.mouseLocation
            let startOrigin = window.frame.origin
            var dragged = false
            var lastEvent = event
            onPressChange?(true)
            defer { onPressChange?(false) }

            while let next = NSApp.nextEvent(
                matching: [.leftMouseDragged, .leftMouseUp],
                until: .distantFuture,
                inMode: .eventTracking,
                dequeue: true
            ) {
                lastEvent = next
                if next.type == .leftMouseDragged {
                    let current = NSEvent.mouseLocation
                    let dx = current.x - startMouse.x
                    let dy = current.y - startMouse.y
                    if !dragged, onClick == nil || hypot(dx, dy) > 3 {
                        dragged = true
                        onPressChange?(false)
                        PanelTooltipPresenter.shared.dismiss()
                    }
                    if dragged {
                        window.setFrameOrigin(NSPoint(x: startOrigin.x + dx, y: startOrigin.y + dy))
                    }
                } else {
                    break
                }
            }

            if !dragged, let onClick {
                let point = convert(lastEvent.locationInWindow, from: nil)
                if bounds.insetBy(dx: -4, dy: -4).contains(point) {
                    onClick()
                }
            }
        }
    }
}

private struct FooterTextButton: View {
    let title: String
    let symbol: String?
    var tint: Color? = nil
    let disabled: Bool
    var help: String? = nil
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        Button(action: action) {
            HStack(spacing: 4) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 11, weight: .medium))
                }
                Text(title)
                    .font(.system(size: 12, weight: .medium))
            }
            .foregroundStyle(
                disabled
                    ? Color.secondary.opacity(0.4)
                    : (tint ?? (isHovered ? Color.primary : Color.secondary))
            )
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(
                Color.primary.opacity(!disabled && isHovered ? (colorScheme == .dark ? 0.09 : 0.06) : 0),
                in: shape
            )
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .onHover { isHovered = $0 }
        .help(help ?? title)
    }
}

private struct SidebarResizeHandle: NSViewRepresentable {
    let onDrag: (_ translation: CGFloat, _ ended: Bool) -> Void

    func makeNSView(context: Context) -> ResizeView { ResizeView() }

    func updateNSView(_ view: ResizeView, context: Context) { view.onDrag = onDrag }

    final class ResizeView: NSView {
        var onDrag: ((CGFloat, Bool) -> Void)?
        private var startX: CGFloat = 0

        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }

        override func mouseDown(with event: NSEvent) { startX = event.locationInWindow.x }

        override func mouseDragged(with event: NSEvent) { onDrag?(event.locationInWindow.x - startX, false) }

        override func mouseUp(with event: NSEvent) { onDrag?(event.locationInWindow.x - startX, true) }
    }
}

private struct LessonActionButton: View {
    let symbol: String
    let title: String
    let hint: String
    let unavailable: Bool
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        ZStack {
            Button(action: action) {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(
                        unavailable
                            ? Color.secondary.opacity(0.38)
                            : (isHovered ? Color.primary : Color.secondary)
                    )
                    .frame(width: 24, height: 22)
                    .background(
                        Color.primary.opacity(!unavailable && isHovered ? (colorScheme == .dark ? 0.09 : 0.06) : 0),
                        in: shape
                    )
                    .contentShape(shape)
            }
            .buttonStyle(.plain)
            .disabled(unavailable)
            .accessibilityLabel(title)
            .accessibilityHint(hint == title ? "" : hint)
        }
        .contentShape(Rectangle())
        .panelTooltip(hint) { isHovered = $0 }
    }
}

private struct LessonWhitespaceWave: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let center = rect.midX
        let count = max(1, Int((rect.height / 28).rounded()))
        let step = rect.height / CGFloat(count)
        path.move(to: CGPoint(x: center, y: rect.minY))
        for index in 0..<count {
            let y = rect.minY + CGFloat(index) * step
            path.addCurve(
                to: CGPoint(x: center, y: y + step),
                control1: CGPoint(x: center + 9, y: y + step / 3),
                control2: CGPoint(x: center - 9, y: y + step * 2 / 3)
            )
        }
        return path
    }
}

private struct LessonPageButton: View {
    let back: Bool
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if back { Image(systemName: "chevron.left").accessibilityHidden(true) }
                Text(back ? "上一张" : "下一张")
                if !back { Image(systemName: "chevron.right").accessibilityHidden(true) }
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(isEnabled ? Color.primary : Color.secondary.opacity(0.6))
            .padding(.horizontal, 11)
            .frame(minHeight: 28)
            .background(.primary.opacity(isEnabled && isHovered ? 0.08 : 0), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(back ? "上一张（←）" : "下一张（→）")
        .fixedSize()
    }
}

private struct OverviewHeightLimit: Layout {
    let height: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        // 外层滚动区不限制高度，为 ViewThatFits 提供明确的上限。
        subviews[0].sizeThatFits(.init(width: proposal.width, height: height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews[0].place(at: bounds.origin, anchor: .topLeading, proposal: .init(width: bounds.width, height: height))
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

private extension View {
    func teachingCardSurface(selected: Bool = false) -> some View {
        modifier(TeachingCardSurface(selected: selected))
    }

    func reportBodyHeight() -> some View {
        background { GeometryReader { proxy in Color.clear.preference(key: BodyHeight.self, value: proxy.size.height) } }
    }
}
