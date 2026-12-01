import AppKit
import CabyCore
import SwiftUI

struct TeachingView: View {
    private enum CopyTarget { case code, overview }

    let model: CabyModel
    let close: () -> Void
    let pin: (Bool) -> Void
    let focus: () -> Void
    let serviceSettings: () -> Void
    let preferredHeight: (CGFloat) -> Void
    let panelLayoutChanged: (_ enteringResult: Bool) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var followsStream = true
    @State private var viewportHeight: CGFloat = 0
    @State private var showsSource = true
    @State private var showsOverview = true
    @State private var showsSyntaxLessons = true
    @State private var showsTopics = true
    @State private var topicToReveal: String?
    @State private var codeLocationRequest = 0
    @State private var showsContext = false
    @State private var showsLearned = false
    @State private var collapsedLessonIDs: Set<String> = []
    @State private var draggedSidebarWidth: CGFloat?
    @State private var keepsResultHeight = false
    @State private var followUpTopic: String?
    @State private var isAsking = false
    @State private var question = ""
    @State private var copied: CopyTarget?
    @State private var collected: Set<String> = []
    @State private var hoveredFamiliarity: (topicID: String, mark: MasteryRecord.State, inCard: Bool)?
    @FocusState private var questionFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            if model.page == .result {
                results
            } else {
                entry
            }
        }
        .background(.background.opacity(0.74))
        .onChange(of: model.mode) { _, _ in copied = nil }
        .onChange(of: model.settings.showsTopicsInSidebar) { _, _ in
            draggedSidebarWidth = nil
            panelLayoutChanged(false)
        }
        .onChange(of: model.page == .result) { _, isResult in
            draggedSidebarWidth = nil
            panelLayoutChanged(isResult)
        }
        .onChange(of: model.session?.id) { _, _ in
            followsStream = true
            collected = []
            isAsking = false
            question = ""
            followUpTopic = nil
            showsLearned = false
            showsOverview = true
            showsSyntaxLessons = true
            showsTopics = true
            topicToReveal = nil
            collapsedLessonIDs.removeAll()
            keepsResultHeight = false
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
            VStack(alignment: .leading, spacing: 5) {
                toolbarTitle
                HStack {
                    Spacer(minLength: 0)
                    toolbarActions.fixedSize()
                }
            }
        }
        .controlSize(.small)
        .padding(.horizontal, 15)
        .padding(.vertical, 11)
    }

    private var toolbarTitle: some View {
        let pinned = model.settings.panelPinned
        return HStack(spacing: 8) {
            Button {
                pin(!pinned)
            } label: {
                Image(systemName: pinned ? "pin.fill" : "pin")
            }
            .buttonStyle(.plain)
            .help(pinned ? "取消钉住" : "钉住窗口")
            .accessibilityLabel(pinned ? "取消钉住" : "钉住窗口")
            .accessibilityAddTraits(pinned ? .isSelected : [])
            .keyboardShortcut("p", modifiers: .command)
            Image(systemName: "chevron.left.forwardslash.chevron.right")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(.tint)
                .accessibilityHidden(true)
            Text(model.page == .screenshot ? "截图教学" : model.page == .input ? "手动输入" : "Caby")
                .font(.headline)
                .fixedSize()
            if let language = model.session?.detected.languageLabel {
                Text(language).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
        }
    }

    private var toolbarActions: some View {
        HStack(spacing: 8) {
            if model.page == .result {
                Button {
                    showsContext.toggle()
                } label: {
                    Label(
                        model.settings.readsContext ? "上下文已开启" : "上下文关闭",
                        systemImage: model.settings.readsContext ? "doc.text" : "doc"
                    )
                }
                .buttonStyle(.borderless)
                .font(.caption)
                .help(model.settings.readsContext ? "上下文已开启" : "上下文关闭")
                .accessibilityLabel(model.settings.readsContext ? "上下文已开启" : "上下文关闭")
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
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help(model.activeProfile?.name ?? "设置活动服务")
                .accessibilityLabel(model.activeProfile?.name ?? "设置活动服务")
                Button {
                    model.updateSettings { $0.showsTopicsInSidebar.toggle() }
                } label: {
                    Image(systemName: "sidebar.right")
                }
                .buttonStyle(.plain)
                .foregroundStyle(model.settings.showsTopicsInSidebar ? Color.accentColor : Color.primary)
                .help(model.settings.showsTopicsInSidebar ? "收起知识点侧边栏" : "在侧边栏展开本次涉及知识点")
                .accessibilityLabel(model.settings.showsTopicsInSidebar ? "收起知识点侧边栏" : "展开知识点侧边栏")
                .accessibilityAddTraits(model.settings.showsTopicsInSidebar ? .isSelected : [])
            }
            Button(action: close) { Image(systemName: "xmark") }
                .buttonStyle(.plain)
                .help("关闭浮窗")
                .accessibilityLabel("关闭浮窗")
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
        VStack(alignment: .leading, spacing: 10) {
            if model.page == .screenshot {
                Label(
                    model.screenshotUncertain ? "部分字符识别置信度较低，请检查缩进和符号。" : "核对识别文字后开始教学。",
                    systemImage: model.screenshotUncertain ? "exclamationmark.circle" : "text.viewfinder"
                )
                .font(.callout).foregroundStyle(.secondary)
            }
            if let error = model.errorMessage { feedback(error) }
            CodeEntry(text: Bindable(model).input, onSubmit: submitEntry)
                .frame(minHeight: 138)
                .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 7))
            HStack {
                Spacer()
                Button("开始教学", action: submitEntry)
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
                .help("开始教学（⌘⏎ / ⌃⏎）")
                .disabled(!model.input.contains { !$0.isWhitespace })
            }
        }
        .padding(14)
        .onAppear { preferredHeight(340) }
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
                    Picker("教学模式", selection: Binding(get: { model.mode }, set: model.setMode)) {
                        ForEach(TeachingMode.allCases, id: \.self) { Text($0.displayName).tag($0) }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .controlSize(.small)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    Divider()
                    teachingScroll(mastery: mastery)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                if model.settings.showsTopicsInSidebar {
                    let savedWidth = TeachingPanelLayout.sidebarWidth(CGFloat(model.settings.sidebarWidth), in: geometry.size.width)
                    Divider()
                        .frame(width: TeachingPanelLayout.sidebarHandleWidth)
                        .overlay {
                            SidebarResizeHandle { translation, ended in
                                let width = TeachingPanelLayout.sidebarWidth(savedWidth - translation, in: geometry.size.width)
                                if ended {
                                    draggedSidebarWidth = nil
                                    if width != savedWidth { model.updateSettings { $0.sidebarWidth = Double(width) } }
                                } else {
                                    draggedSidebarWidth = width
                                }
                            }
                        }
                    topicsSidebar(showsSyntax: showsSyntax, mastery: mastery)
                        .frame(width: draggedSidebarWidth ?? savedWidth)
                }
            }
        }
    }

    private func topicsSidebar(showsSyntax: Bool, mastery: [String: ResolvedMastery]) -> some View {
        VStack(spacing: 0) {
            Text("本次涉及知识点")
                .font(.headline)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(nsColor: .windowBackgroundColor))
                .overlay(alignment: .bottom) { Divider() }
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if showsSyntax, let topics = model.result.topics {
                        topicsContent(topics, mastery: mastery, inSidebar: true)
                    } else {
                        Text(showsSyntax ? "语法教学返回知识点后将在这里显示。" : "切换到包含语法教学的模式即可查看知识点。")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(.quaternary.opacity(0.16))
    }

    private func teachingScroll(mastery: [String: ResolvedMastery]) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14, pinnedViews: [.sectionHeaders]) {
                    if let source = model.source {
                        sourceSection(source.text, proxy: proxy)
                    }
                    if let error = model.errorMessage {
                        feedback(error)
                        if model.session == nil, !model.isGenerating {
                            HStack {
                                if model.activeProfile == nil { Button("打开服务设置", action: serviceSettings) }
                                Button("重试") { model.retry() }
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                    if let message = model.cacheMessage { feedback(message) }
                    if let markdown = model.result.markdownFallback {
                        Label("服务返回了纯文本", systemImage: "text.alignleft").font(.caption).foregroundStyle(.secondary)
                        lessonMarkdown(markdown)
                    }
                    if model.mode.sections.contains(.overview), let overview = model.live.overview ?? model.result.overview {
                        overviewSection(overview)
                    }
                    if model.mode.sections.contains(.syntax) {
                        syntaxSection(proxy, mastery: mastery)
                        if !model.settings.showsTopicsInSidebar, let topics = model.result.topics {
                            topicsSection(topics, mastery: mastery)
                        }
                    }
                    if let warning = model.live.warnings ?? model.result.warnings {
                        Label { lessonMarkdown(warning) } icon: { Image(systemName: "exclamationmark.circle") }
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    followUpSection.id("followup")
                    if model.isGenerating {
                        HStack {
                            ProgressView().controlSize(.small)
                            Text("正在生成……").font(.callout).foregroundStyle(.secondary)
                            Spacer()
                            Button("取消") { model.cancel() }
                        }
                    }
                    Color.clear.frame(height: 0).id("stream-end")
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .reportBodyHeight()
                .background {
                    GeometryReader { geometry in
                        Color.clear.preference(key: ContentBottom.self, value: geometry.frame(in: .named("teaching")).maxY)
                    }
                }
            }
            .coordinateSpace(name: "teaching")
            .background {
                GeometryReader { geometry in
                    Color.clear.preference(key: ViewportHeight.self, value: geometry.size.height)
                }
            }
            .onPreferenceChange(BodyHeight.self) { height in
                if !keepsResultHeight, draggedSidebarWidth == nil { preferredHeight(height + 82) }
            }
            .onPreferenceChange(ViewportHeight.self) { viewportHeight = $0 }
            .onPreferenceChange(ContentBottom.self) { followsStream = $0 <= viewportHeight + 50 }
            .onChange(of: model.live) { _, _ in
                if followsStream && (model.settings.lessonLayout == .overview || model.live.followup != nil) {
                    proxy.scrollTo("stream-end", anchor: .bottom)
                }
            }
            .onChange(of: isAsking) { _, asking in
                if asking { proxy.scrollTo("followup", anchor: .bottom) }
            }
            .onChange(of: showsSyntaxLessons) { _, expanded in
                guard expanded, let topic = topicToReveal else { return }
                topicToReveal = nil
                scrollToLesson(topic, proxy: proxy)
            }
        }
    }

    private func sourceSection(_ source: String, proxy: ScrollViewProxy) -> some View {
        let annotation = displayedAnnotation(for: source)
        let shownCode = annotation?.text ?? source
        let showsSyntax = model.mode.sections.contains(.syntax)
        let ranges = showsSyntax ? model.selectedSpans.flatMap { span in
            annotation?.annotatedRanges(for: span.nsRange) ?? [span.nsRange]
        } : []
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)

        return Section {
            if showsSource || copied == .code {
                VStack(alignment: .leading, spacing: 7) {
                    if showsSource, source.count <= PromptBuilder.maximumSourceLength {
                        NativeCodeText(
                            text: shownCode, language: model.session?.detected.language, ranges: ranges,
                            scrollRequest: codeLocationRequest, selection: { offset in
                                guard showsSyntax else { return }
                                if let annotation {
                                    guard let original = annotation.sourceOffset(at: offset) else { return }
                                    selectTopic(at: original, proxy: proxy)
                                } else {
                                    selectTopic(at: offset, proxy: proxy)
                                }
                            }
                        )
                        .background(.black.opacity(colorScheme == .dark ? 0.26 : 0.055), in: shape)
                        .clipShape(shape)
                        .overlay {
                            shape.strokeBorder(.primary.opacity(0.09), lineWidth: 0.5)
                                .allowsHitTesting(false)
                        }
                        if showsSyntax, model.selectedTopicIDs.count > 1 {
                            ForEach(model.selectedTopicIDs, id: \.self) { id in
                                Button(topicName(id)) { revealTopic(id, proxy: proxy) }.buttonStyle(.link)
                            }
                        }
                    }
                    if showsSource, let warning = annotation?.warning { feedback(warning) }
                    if copied == .code {
                        Text("已复制，请在编辑器中自行粘贴").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        } header: {
            pinnedHeader {
                sectionDisclosure(annotation?.insertions.isEmpty == false ? "注释代码" : "代码", expanded: $showsSource)
                Spacer()
                copyButton(shownCode, target: .code, help: "复制代码")
            }
            .id("source")
        }
    }

    private func overviewSection(_ overview: String) -> some View {
        Section {
            if showsOverview {
                lessonMarkdown(overview)
                    .padding(10)
                    .teachingCardSurface()
            }
        } header: {
            pinnedHeader {
                sectionDisclosure("代码在做什么", expanded: $showsOverview)
                Spacer()
                copyButton(overview, target: .overview, help: "复制概览说明")
            }
        }
    }

    private func topicsSection(_ topics: TopicMatches, mastery: [String: ResolvedMastery]) -> some View {
        Section {
            if showsTopics {
                VStack(alignment: .leading, spacing: 8) {
                    topicsContent(topics, mastery: mastery)
                }
                .padding(10)
                .teachingCardSurface()
            }
        } header: {
            pinnedHeader {
                sectionDisclosure("本次涉及知识点", expanded: $showsTopics)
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

    private func selectTopic(at offset: Int, proxy: ScrollViewProxy) {
        let matches = model.visibleLessons.filter { lesson in
            lesson.spans.contains { NSLocationInRange(offset, $0.nsRange) }
        }
        if matches.count == 1, let lesson = matches.first {
            revealTopic(lesson.id, proxy: proxy)
        } else {
            model.selectedTopicIDs = matches.map(\.id)
            model.selectedSpans = []
        }
    }

    private func revealTopic(_ id: String, proxy: ScrollViewProxy) {
        model.selectedTopicIDs = [id]
        model.selectedSpans = model.visibleLessons.first(where: { $0.id == id })?.spans ?? []
        model.cardTopicID = id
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
    private func syntaxSection(_ proxy: ScrollViewProxy, mastery: [String: ResolvedMastery]) -> some View {
        let lessons = model.visibleLessons
        if !lessons.isEmpty {
            let cardIndex = model.settings.lessonLayout == .cards
                ? lessons.firstIndex { $0.id == model.cardTopicID } ?? 0 : nil
            Section {
                if showsSyntaxLessons {
                    if let index = cardIndex {
                        let lesson = lessons[index]
                        lessonCard(lesson, index: index, proxy: proxy, mastery: mastery[lesson.id], deck: lessons)
                    } else {
                        ForEach(Array(lessons.enumerated()), id: \.element.id) { index, lesson in
                            lessonCard(lesson, index: index, proxy: proxy, mastery: mastery[lesson.id]).id(lesson.id)
                        }
                    }
                }
            } header: {
                pinnedHeader {
                    sectionDisclosure("语法教学", expanded: $showsSyntaxLessons)
                    Spacer(minLength: 6)
                    if cardIndex == nil {
                        let allCollapsed = lessons.allSatisfy { collapsedLessonIDs.contains($0.id) }
                        Button {
                            if allCollapsed { collapsedLessonIDs.removeAll() }
                            else { collapsedLessonIDs.formUnion(lessons.map(\.id)) }
                        } label: {
                            Image(systemName: allCollapsed ? "rectangle.expand.vertical" : "rectangle.compress.vertical")
                        }
                        .buttonStyle(.plain)
                        .disabled(!showsSyntaxLessons)
                        .help(allCollapsed ? "展开所有知识点" : "折叠所有知识点")
                        .accessibilityLabel(allCollapsed ? "展开所有知识点" : "折叠所有知识点")
                    }
                    Picker("知识点布局", selection: Binding(
                        get: { model.settings.lessonLayout },
                        set: { layout in
                            guard layout != model.settings.lessonLayout else { return }
                            model.updateSettings { $0.lessonLayout = layout }
                            if model.settings.lessonLayout == layout { keepsResultHeight = true }
                        }
                    )) {
                        Label("通览", systemImage: "list.bullet")
                            .tag(DeviceSettings.LessonLayout.overview)
                            .help("按顺序查看全部知识点")
                        Label("逐卡", systemImage: "rectangle.on.rectangle")
                            .tag(DeviceSettings.LessonLayout.cards)
                            .help("逐张查看知识点，使用左右方向键翻页")
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .controlSize(.small)
                    .fixedSize()
                    .help("切换通览或逐卡，仅调整本地显示")
                }
                .id("lesson-deck")
            }
        }
    }

    @ViewBuilder
    private func topicsContent(_ topics: TopicMatches, mastery: [String: ResolvedMastery], inSidebar: Bool = false) -> some View {
        let learned = topics.matchedIDs.filter { model.session?.teachingDepth(for: $0) == .skip }
        let actionable = topics.matchedIDs.filter { !learned.contains($0) }
        let skippedStillMastered = learned.allSatisfy {
            mastery[$0]?.selectedFamiliarity(policy: model.knowledge.inheritancePolicy) == .directMastered
        }
        Text("按进度选择「已读懂 → 已熟悉 → 已掌握」。再次点击已选项会退回上一档。")
            .font(.caption)
            .foregroundStyle(.secondary)
        if actionable.isEmpty && topics.discovered.isEmpty && skippedStillMastered {
            Text(learned.isEmpty ? "本次未识别到清单中的知识点。" : "本次涉及的知识点均已掌握。")
                .foregroundStyle(.secondary)
        }
        ForEach(actionable, id: \.self) { id in
            familiarityRow(id, mastery: mastery[id], inSidebar: inSidebar)
        }
        ForEach(topics.discovered) { candidate in
            if !collected.contains(candidate.id) {
                HStack {
                    Text(candidate.name).lineLimit(inSidebar ? 1 : 2).truncationMode(.tail).help(candidate.name)
                    Spacer(minLength: 4)
                    Menu("收录") {
                        Button("收录知识点") { collect(candidate, learned: false) }
                        Button("收录并标为已掌握") { collect(candidate, learned: true) }
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }
            }
        }
        if !learned.isEmpty {
            let title = skippedStillMastered ? "已掌握的知识点" : "本次跳过的知识点"
            DisclosureGroup("\(title)（\(learned.count)）", isExpanded: $showsLearned) {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(learned, id: \.self) { id in
                        VStack(alignment: .leading, spacing: 6) {
                            familiarityRow(id, mastery: mastery[id], inSidebar: inSidebar)
                            HStack {
                                if let source = mastery[id]?.sources.first(where: { $0.kind != .direct })?.topicIDs.first {
                                    Text("来自 \(topicName(source))").foregroundStyle(.secondary).lineLimit(2)
                                }
                                Spacer(minLength: 4)
                                if model.extraLessons[id] == nil {
                                    Button("展开讲解") { model.expand(id) }
                                        .buttonStyle(.link).disabled(model.isGenerating).fixedSize()
                                }
                            }
                            if let lesson = model.extraLessons[id] { lessonMarkdown(lesson.body) }
                        }
                    }
                }
            }
        }
    }

    private func lessonCard(
        _ lesson: Lesson, index: Int, proxy: ScrollViewProxy, mastery: ResolvedMastery?, deck: [Lesson]? = nil
    ) -> some View {
        let selected = model.selectedTopicIDs == [lesson.id]
        let canCollapse = deck == nil
        let collapsed = canCollapse && collapsedLessonIDs.contains(lesson.id)
        let content = VStack(alignment: .leading, spacing: 9) {
            responsiveRow {
                if canCollapse {
                    Button {
                        if collapsed { collapsedLessonIDs.remove(lesson.id) }
                        else { collapsedLessonIDs.insert(lesson.id) }
                    } label: {
                        lessonTitle(lesson, index: index, collapsed: collapsed)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(collapsed ? "展开讲解" : "折叠讲解")
                    .accessibilityValue(collapsed ? "已折叠" : "已展开")
                } else {
                    lessonTitle(lesson, index: index, collapsed: nil)
                }
            } controls: {
                HStack(spacing: 7) {
                    if let mastery {
                        familiarityControls(lesson.id, mastery: mastery, inCard: true)
                    }
                    if !lesson.spans.isEmpty {
                        Button {
                            showsSource = true
                            model.selectedTopicIDs = [lesson.id]
                            model.selectedSpans = lesson.spans
                            model.cardTopicID = lesson.id
                            codeLocationRequest += 1
                            proxy.scrollTo("source", anchor: .top)
                        } label: {
                            Image(systemName: "text.magnifyingglass").frame(width: 20, height: 22).contentShape(Rectangle())
                        }
                        .help("定位代码")
                        .accessibilityLabel("定位代码")
                    }
                    Button { openQuestion(for: lesson.id) } label: {
                        Image(systemName: "bubble.left").frame(width: 20, height: 22).contentShape(Rectangle())
                    }
                    .help("追问此知识点")
                    .accessibilityLabel("追问此知识点")
                    .disabled(model.isGenerating)
                }
                .buttonStyle(.plain)
            }
            if !collapsed, !lesson.body.isEmpty { lessonMarkdown(lesson.body) }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        return VStack(spacing: 0) {
            if let deck {
                let readingHeight: CGFloat = 290
                ScrollView {
                    VStack(spacing: 0) {
                        content
                        Spacer(minLength: 0)
                            .overlay {
                                GeometryReader { space in
                                    if space.size.height >= 50 {
                                        Image(systemName: "waveform")
                                            .font(.system(size: 23, weight: .ultraLight))
                                            .foregroundStyle(.quaternary)
                                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                                    }
                                }
                            }
                            .accessibilityHidden(true)
                            .allowsHitTesting(false)
                    }
                    .frame(minHeight: readingHeight)
                }
                .scrollBounceBehavior(.basedOnSize)
                .id(lesson.id)
                .frame(height: readingHeight)
                if deck.count > 1 {
                    Divider().opacity(0.65).padding(.horizontal, 10)
                    lessonPager(deck, index: index)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                }
            } else {
                content
            }
        }
        .teachingCardSurface(selected: selected)
    }

    private func lessonTitle(_ lesson: Lesson, index: Int, collapsed: Bool?) -> some View {
        HStack(spacing: 6) {
            if let collapsed {
                Image(systemName: collapsed ? "chevron.right" : "chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 10)
                    .accessibilityHidden(true)
            }
            Text(String(format: "%02d", index + 1))
                .font(.system(.caption, design: .monospaced).weight(.semibold))
                .foregroundStyle(Color.accentColor)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 5))
                .fixedSize()
            Text(lesson.title ?? topicName(lesson.id))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            if lesson.depth == .brief {
                Text("速览").font(.caption2).foregroundStyle(.secondary).fixedSize()
            }
        }
    }

    private func lessonPager(_ lessons: [Lesson], index: Int) -> some View {
        HStack(spacing: 8) {
            LessonPageButton(back: true) { _ = model.moveLessonCard(by: -1) }
                .disabled(index == 0)
                .frame(maxWidth: .infinity, alignment: .leading)
            Menu {
                ForEach(Array(lessons.enumerated()), id: \.element.id) { position, lesson in
                    let title = "\(position + 1). \(lesson.title ?? topicName(lesson.id))"
                    Button { model.cardTopicID = lesson.id } label: {
                        if position == index { Label(title, systemImage: "checkmark") }
                        else { Text(title) }
                    }
                }
            } label: {
                Text("\(index + 1) / \(lessons.count)")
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
            .accessibilityLabel("第 \(index + 1) 张，共 \(lessons.count) 张")
            LessonPageButton(back: false) { _ = model.moveLessonCard(by: 1) }
                .disabled(index == lessons.count - 1)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    @ViewBuilder
    private func familiarityRow(_ id: String, mastery: ResolvedMastery?, inSidebar: Bool) -> some View {
        let name = topicName(id)
        let controls = familiarityControls(id, mastery: mastery, inCard: false)
        if inSidebar {
            HStack(spacing: 6) {
                Text(name).lineLimit(1).truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .help(name)
                controls.fixedSize()
            }
        } else {
            responsiveRow { Text(name).lineLimit(2) } controls: { controls }
        }
    }

    private func familiarityControls(_ id: String, mastery: ResolvedMastery?, inCard: Bool) -> some View {
        let current = mastery?.selectedFamiliarity(policy: model.knowledge.inheritancePolicy)
        return HStack(spacing: 4) {
            familiarityButton(
                "已读懂", mark: .understood, current: current, for: id, inCard: inCard,
                color: Color(red: 0.12, green: 0.36, blue: 0.72),
                actionHelp: "标记为「已读懂」。看懂当前代码里的用法，下次仍保留完整讲解。",
                selectedHelp: "当前为「已读懂」。再次点击退回初始未学状态。"
            )
            familiarityButton(
                "已熟悉", mark: .familiar, current: current, for: id, inCard: inCard,
                color: Color(red: 0.61, green: 0.27, blue: 0.02),
                actionHelp: "标记为「已熟悉」。已有印象，下次遇到只做精简提示。",
                selectedHelp: "当前为「已熟悉」。再次点击退回「已读懂」，下次恢复完整讲解。"
            )
            familiarityButton(
                "已掌握", mark: .directMastered, current: current, for: id, inCard: inCard,
                color: Color(red: 0.11, green: 0.42, blue: 0.23),
                actionHelp: "标记为「已掌握」。已完全掌握，以后跳过该知识点的语法教学。",
                selectedHelp: "当前为「已掌握」。再次点击退回「已熟悉」，下次恢复精简提示。"
            )
        }
    }

    private func familiarityButton(
        _ title: String, mark: MasteryRecord.State, current: MasteryRecord.State?, for id: String, inCard: Bool,
        color: Color, actionHelp: String, selectedHelp: String
    ) -> some View {
        let selected = current == mark
        let hovered = hoveredFamiliarity?.topicID == id && hoveredFamiliarity?.mark == mark
            && hoveredFamiliarity?.inCard == inCard
        return Button { model.selectFamiliarity(mark, for: id) } label: {
            Text(title)
                .font(.caption.weight(selected ? .semibold : .regular))
                .foregroundStyle(selected ? Color.white : Color.secondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .background(selected ? color : Color.secondary.opacity(hovered ? 0.16 : 0.09), in: Capsule())
                .overlay {
                    if selected && hovered {
                        Capsule().strokeBorder(.white.opacity(0.55), lineWidth: 1)
                            .allowsHitTesting(false)
                    }
                }
        }
        .buttonStyle(.plain)
        .fixedSize()
        .onHover { entered in
            if entered { hoveredFamiliarity = (id, mark, inCard) }
            else if hovered { hoveredFamiliarity = nil }
        }
        .help(selected ? selectedHelp : actionHelp)
        .accessibilityLabel("\(topicName(id))，\(title)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func lessonMarkdown(_ content: String) -> some View {
        LessonMarkdown(content: content, language: model.session?.detected.language)
    }

    @ViewBuilder private var followUpSection: some View {
        if model.session != nil {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(model.followups.enumerated()), id: \.offset) { _, turn in
                    Text(turn.question).font(.subheadline.weight(.medium))
                    lessonMarkdown(turn.answer)
                }
                if let live = model.live.followup { lessonMarkdown(live) }
                if isAsking {
                    if let id = followUpTopic { Text(topicName(id)).font(.caption).foregroundStyle(.secondary) }
                    HStack {
                        TextField("输入本次代码的问题", text: $question)
                            .focused($questionFocused)
                            .onSubmit(submitQuestion)
                        Button("发送", action: submitQuestion)
                            .disabled(question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.isGenerating)
                    }
                }
                HStack {
                    Button(isAsking ? "收起追问" : "继续追问") {
                        if isAsking { isAsking = false } else { openQuestion(for: nil) }
                    }
                    let regenerate = model.result.status == .unstructured
                        || model.mode.sections.isSubset(of: model.result.completedSections)
                    Button(regenerate ? "重新生成" : "继续生成") { model.retry(regenerate: regenerate) }
                    Spacer()
                    if !model.followups.isEmpty {
                        Button("清空追问") { model.clearFollowUps() }
                    }
                }
                .buttonStyle(.link)
                .disabled(model.isGenerating)
            }
        }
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
        return Button {
            NSPasteboard.general.clearContents()
            if NSPasteboard.general.setString(value, forType: .string) { copied = target }
        } label: {
            Label(showsConfirmation ? "已复制" : "复制", systemImage: showsConfirmation ? "checkmark" : "doc.on.doc")
        }
        .buttonStyle(.borderless)
        .help(help)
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
            HStack(spacing: 6) {
                title().fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 6)
                controls().fixedSize()
            }
            VStack(alignment: .leading, spacing: 5) {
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
            Label(title, systemImage: expanded.wrappedValue ? "chevron.down" : "chevron.right")
        }
        .buttonStyle(.plain)
        .help((expanded.wrappedValue ? "折叠" : "展开") + title)
        .accessibilityValue(expanded.wrappedValue ? "已展开" : "已折叠")
    }

    private func pinnedHeader<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return HStack(spacing: 8, content: content)
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 11)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                shape.fill(.regularMaterial)
                    .shadow(color: .black.opacity(0.06), radius: 3, y: 1)
            }
            .overlay {
                shape.strokeBorder(.primary.opacity(0.08), lineWidth: 0.5)
                    .allowsHitTesting(false)
            }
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

private struct BodyHeight: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

private struct ContentBottom: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

private struct ViewportHeight: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

private extension View {
    func teachingCardSurface(selected: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return frame(maxWidth: .infinity, alignment: .leading)
            .background {
                shape.fill(Color(nsColor: .controlBackgroundColor))
                    .shadow(color: .black.opacity(0.06), radius: 3, y: 1)
            }
            .overlay {
                shape.strokeBorder(selected ? Color.accentColor.opacity(0.65) : Color.primary.opacity(0.10), lineWidth: 0.5)
                    .allowsHitTesting(false)
            }
    }

    func reportBodyHeight() -> some View {
        background { GeometryReader { proxy in Color.clear.preference(key: BodyHeight.self, value: proxy.size.height) } }
    }
}

private struct NativeCodeText: NSViewRepresentable {
    @Environment(\.colorScheme) private var colorScheme
    let text: String
    let language: SnippetLanguage?
    let ranges: [NSRange]
    let scrollRequest: Int
    let selection: (Int) -> Void

    func makeNSView(context: Context) -> CodeScrollView {
        let scroll = CodeScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay

        let view = CodeTextView()
        view.drawsBackground = false
        view.isEditable = false
        view.isSelectable = true
        view.isRichText = true
        view.isHorizontallyResizable = false
        view.isVerticallyResizable = false
        view.textContainerInset = NSSize(width: 11, height: 9)
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.textContainer?.heightTracksTextView = false
        view.textContainer?.lineBreakMode = .byWordWrapping
        scroll.documentView = view
        return scroll
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView scroll: CodeScrollView, context: Context) -> CGSize? {
        guard let width = proposal.width, width > 0,
              let view = scroll.documentView as? CodeTextView else { return nil }
        return CGSize(width: width, height: min(232, view.height(for: width)))
    }

    func updateNSView(_ scroll: CodeScrollView, context: Context) {
        guard let view = scroll.documentView as? CodeTextView else { return }
        view.selection = selection
        if !view.string.utf8.elementsEqual(text.utf8) || view.language != language || view.theme != colorScheme {
            view.language = language
            view.theme = colorScheme
            let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
            let rendered = CodeHighlighting.highlight(text, language: language?.rawValue, colorScheme: colorScheme)
            let attributes: [NSAttributedString.Key: Any] = [.foregroundColor: NSColor.labelColor, .font: font]
            let styled = NSMutableAttributedString(
                attributedString: rendered ?? NSAttributedString(string: text, attributes: attributes)
            )
            styled.addAttribute(.font, value: font, range: NSRange(location: 0, length: styled.length))
            view.highlightedRanges = []
            view.textStorage?.setAttributedString(styled)
            scroll.needsLayout = true
            scroll.invalidateIntrinsicContentSize()
            scroll.contentView.scroll(to: .zero)
            scroll.reflectScrolledClipView(scroll.contentView)
        }
        if view.highlightedRanges != ranges, let storage = view.textStorage {
            let highlight = NSColor.selectedTextBackgroundColor
            storage.beginEditing()
            for range in view.highlightedRanges { storage.removeAttribute(.backgroundColor, range: range) }
            view.highlightedRanges = ranges.filter { NSMaxRange($0) <= storage.length }
            for range in view.highlightedRanges { storage.addAttribute(.backgroundColor, value: highlight, range: range) }
            storage.endEditing()
        }
        if view.scrollRequest != scrollRequest {
            view.scrollRequest = scrollRequest
            if let range = ranges.first {
                DispatchQueue.main.async { [weak scroll, weak view] in
                    scroll?.layoutSubtreeIfNeeded()
                    view?.scrollRangeToVisible(NSRange(location: range.location, length: 0))
                }
            }
        }
    }

    final class CodeScrollView: NSScrollView {
        override func layout() {
            super.layout()
            guard let view = documentView as? CodeTextView else { return }
            let width = contentSize.width
            guard width > 0 else { return }
            let size = NSSize(width: width, height: max(contentSize.height, view.height(for: width)))
            if view.frame.size != size { view.setFrameSize(size) }
        }

        override func scrollWheel(with event: NSEvent) {
            if (documentView?.frame.height ?? 0) <= contentView.bounds.height {
                nextResponder?.scrollWheel(with: event)
            } else {
                super.scrollWheel(with: event)
            }
        }
    }

    final class CodeTextView: NSTextView {
        var selection: ((Int) -> Void)?
        var language: SnippetLanguage?
        var theme: ColorScheme?
        var highlightedRanges: [NSRange] = []
        var scrollRequest = 0

        func height(for width: CGFloat) -> CGFloat {
            guard let layoutManager, let textContainer else { return 28 }
            let inset = textContainerInset
            let size = NSSize(width: max(1, width - 2 * inset.width), height: .greatestFiniteMagnitude)
            if textContainer.containerSize != size { textContainer.containerSize = size }
            layoutManager.ensureLayout(for: textContainer)
            let height = max(layoutManager.usedRect(for: textContainer).maxY, layoutManager.extraLineFragmentUsedRect.maxY)
            return max(28, ceil(height + 2 * inset.height))
        }

        override func mouseDown(with event: NSEvent) {
            super.mouseDown(with: event)
            guard event.clickCount == 1, selectedRange().length == 0,
                  let layout = layoutManager, let container = textContainer
            else { return }
            let point = convert(event.locationInWindow, from: nil)
            let location = NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
            let index = layout.glyphIndex(for: location, in: container, fractionOfDistanceThroughGlyph: nil)
            guard index < layout.numberOfGlyphs,
                  layout.boundingRect(forGlyphRange: NSRange(location: index, length: 1), in: container).contains(location)
            else { return }
            selection?(layout.characterIndexForGlyph(at: index))
        }
    }
}
