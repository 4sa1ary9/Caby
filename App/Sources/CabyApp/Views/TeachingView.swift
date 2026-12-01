import AppKit
import CabyCore
import SwiftUI

struct TeachingView: View {
    let model: CabyModel
    let close: () -> Void
    let pin: (Bool) -> Void
    let focus: () -> Void
    let serviceSettings: () -> Void
    let preferredHeight: (CGFloat) -> Void

    @State private var pinned = false
    @State private var followsStream = true
    @State private var viewportHeight: CGFloat = 0
    @State private var showsSource = true
    @State private var codeLocationRequest = 0
    @State private var showsContext = false
    @State private var showsLearned = false
    @State private var followUpTopic: String?
    @State private var isAsking = false
    @State private var question = ""
    @State private var copied: String?
    @State private var collected: Set<String> = []
    @State private var hoveredFamiliarity: (topicID: String, mark: MasteryRecord.State)?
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
        .onChange(of: model.session?.id) { _, _ in
            followsStream = true
            collected = []
            isAsking = false
            question = ""
            followUpTopic = nil
            showsLearned = false
            copied = nil
        }
    }

    private var toolbar: some View {
        HStack(spacing: 8) {
            Button {
                pinned.toggle()
                pin(pinned)
            } label: {
                Image(systemName: pinned ? "pin.fill" : "pin")
            }
            .buttonStyle(.plain)
            .help(pinned ? "取消钉住" : "钉住窗口")
            .accessibilityLabel(pinned ? "取消钉住" : "钉住窗口")
            .keyboardShortcut("p", modifiers: .command)
            Image(systemName: "chevron.left.forwardslash.chevron.right")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(.tint)
                .accessibilityHidden(true)
            Text(model.page == .screenshot ? "截图教学" : model.page == .input ? "手动输入" : "Caby")
                .font(.headline)
            if let language = model.session?.detected.languageLabel {
                Text(language).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            if model.page == .result {
                Button {
                    showsContext.toggle()
                } label: {
                    Label(
                        model.settings.readsContext ? "上下文已开启" : "上下文关闭",
                        systemImage: model.settings.readsContext ? "doc.text" : "doc"
                    )
                    .labelStyle(.titleAndIcon)
                }
                .buttonStyle(.borderless)
                .font(.caption)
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
            }
            Button(action: close) { Image(systemName: "xmark") }
                .buttonStyle(.plain)
                .help("关闭浮窗")
                .accessibilityLabel("关闭浮窗")
                .keyboardShortcut(.cancelAction)
        }
        .controlSize(.small)
        .padding(.horizontal, 15)
        .padding(.vertical, 11)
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
            CodeEntry(text: Bindable(model).input)
                .frame(minHeight: 138)
                .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 7))
            HStack {
                Spacer()
                Button("开始教学") {
                    model.start(.init(text: model.input, origin: model.page == .screenshot ? .screenshot : .manual))
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!model.input.contains { !$0.isWhitespace })
            }
        }
        .padding(14)
        .onAppear { preferredHeight(340) }
    }

    private var results: some View {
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
            teachingScroll
        }
    }

    private var teachingScroll: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let source = model.source {
                        sourceCard(source.text, proxy: proxy).id("source")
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
                    if let markdown = model.result.markdownFallback {
                        Label("服务返回了纯文本", systemImage: "text.alignleft").font(.caption).foregroundStyle(.secondary)
                        lessonMarkdown(markdown)
                    }
                    if model.mode.sections.contains(.overview), let overview = model.live.overview ?? model.result.overview {
                        section("代码在做什么") { lessonMarkdown(overview) }
                    }
                    if model.mode.sections.contains(.syntax) {
                        syntaxSection(proxy)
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
            .onPreferenceChange(BodyHeight.self) { preferredHeight($0 + 82) }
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
        }
    }

    private func sourceCard(_ source: String, proxy: ScrollViewProxy) -> some View {
        let annotation = displayedAnnotation(for: source)
        let shownCode = annotation?.text ?? source
        let showsSyntax = model.mode.sections.contains(.syntax)
        let ranges = showsSyntax ? model.selectedSpans.flatMap { span in
            annotation?.annotatedRanges(for: span.nsRange) ?? [span.nsRange]
        } : []

        return VStack(alignment: .leading, spacing: 7) {
            HStack {
                Button {
                    showsSource.toggle()
                } label: {
                    Label(
                        annotation?.insertions.isEmpty == false ? "注释代码" : "代码",
                        systemImage: showsSource ? "chevron.down" : "chevron.right"
                    )
                    .font(.subheadline.weight(.medium))
                }
                .buttonStyle(.plain)
                Spacer()
                Button {
                    copy(shownCode)
                } label: { Image(systemName: "doc.on.doc") }
                    .buttonStyle(.plain)
                    .help("复制代码")
                    .accessibilityLabel("复制代码")
            }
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
                if showsSyntax, model.selectedTopicIDs.count > 1 {
                    ForEach(model.selectedTopicIDs, id: \.self) { id in
                        Button(topicName(id)) { revealTopic(id, proxy: proxy) }.buttonStyle(.link)
                    }
                }
            }
            if showsSource, let warning = annotation?.warning { feedback(warning) }
            if let copied { Text(copied).font(.caption).foregroundStyle(.secondary) }
        }
        .padding(9)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 7))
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
        proxy.scrollTo(model.settings.lessonLayout == .cards ? "lesson-deck" : id, anchor: .top)
    }

    @ViewBuilder
    private func syntaxSection(_ proxy: ScrollViewProxy) -> some View {
        let lessons = model.visibleLessons
        if !lessons.isEmpty {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Text("语法教学").font(.headline)
                    Spacer()
                    Picker("知识点布局", selection: Binding(
                        get: { model.settings.lessonLayout },
                        set: { value in model.updateSettings { $0.lessonLayout = value } }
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
                if model.settings.lessonLayout == .cards {
                    let index = lessons.firstIndex { $0.id == model.cardTopicID } ?? 0
                    lessonCard(lessons[index], index: index, proxy: proxy)
                    lessonPager(lessons, index: index)
                } else {
                    ForEach(Array(lessons.enumerated()), id: \.element.id) { index, lesson in
                        lessonCard(lesson, index: index, proxy: proxy).id(lesson.id)
                    }
                }
            }
            .id("lesson-deck")
        }

        if let topics = model.result.topics {
            let learned = topics.matchedIDs.filter { model.session?.teachingDepth(for: $0) == .skip }
            let actionable = topics.matchedIDs.filter { !learned.contains($0) }
            let mastery = (try? model.knowledge.resolver().resolve()) ?? [:]
            let skippedStillMastered = learned.allSatisfy {
                mastery[$0]?.selectedFamiliarity(policy: model.knowledge.inheritancePolicy) == .directMastered
            }
            section("本次涉及知识点") {
                Text("按进度选择「已读懂 → 已熟悉 → 已掌握」。再次点击已选项会退回上一档。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if actionable.isEmpty && topics.discovered.isEmpty && skippedStillMastered {
                    Text(learned.isEmpty ? "本次未识别到清单中的知识点。" : "本次涉及的知识点均已掌握。")
                        .foregroundStyle(.secondary)
                }
                ForEach(actionable, id: \.self) { id in
                    familiarityRow(id, mastery: mastery[id])
                }
                ForEach(topics.discovered) { candidate in
                    if !collected.contains(candidate.id) {
                        HStack {
                            Text(candidate.name)
                            Spacer()
                            Menu("收录") {
                                Button("收录知识点") { collect(candidate, learned: false) }
                                Button("收录并标为已掌握") { collect(candidate, learned: true) }
                            }
                            .menuStyle(.borderlessButton)
                        }
                    }
                }
                if !learned.isEmpty {
                    let title = skippedStillMastered ? "已掌握的知识点" : "本次跳过的知识点"
                    DisclosureGroup("\(title)（\(learned.count)）", isExpanded: $showsLearned) {
                        ForEach(learned, id: \.self) { id in
                            VStack(alignment: .leading, spacing: 6) {
                                familiarityRow(id, mastery: mastery[id])
                                HStack {
                                    if let source = mastery[id]?.sources.first(where: { $0.kind != .direct })?.topicIDs.first {
                                        Text("来自 \(topicName(source))").foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if model.extraLessons[id] == nil {
                                        Button("展开讲解") { model.expand(id) }.buttonStyle(.link).disabled(model.isGenerating)
                                    }
                                }
                                if let lesson = model.extraLessons[id] { lessonMarkdown(lesson.body) }
                            }
                        }
                    }
                }
            }
        }
    }

    private func lessonCard(_ lesson: Lesson, index: Int, proxy: ScrollViewProxy) -> some View {
        let selected = model.selectedTopicIDs == [lesson.id]
        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 7) {
                Text(String(format: "%02d", index + 1))
                    .font(.system(.caption, design: .monospaced).weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 5))
                Text(lesson.title ?? topicName(lesson.id))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                if lesson.depth == .brief {
                    Text("速览").font(.caption2).foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                if !lesson.spans.isEmpty {
                    Button {
                        showsSource = true
                        model.selectedTopicIDs = [lesson.id]
                        model.selectedSpans = lesson.spans
                        model.cardTopicID = lesson.id
                        codeLocationRequest += 1
                        proxy.scrollTo("source", anchor: .top)
                    } label: { Image(systemName: "text.magnifyingglass") }
                    .help("定位代码")
                    .accessibilityLabel("定位代码")
                }
                Button { openQuestion(for: lesson.id) } label: { Image(systemName: "bubble.left") }
                    .help("追问此知识点")
                    .accessibilityLabel("追问此知识点")
                    .disabled(model.isGenerating)
            }
            .buttonStyle(.plain)
            if !lesson.body.isEmpty { lessonMarkdown(lesson.body) }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.28), in: RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(selected ? Color.accentColor.opacity(0.65) : Color.secondary.opacity(0.3), lineWidth: 0.5)
                .allowsHitTesting(false)
        }
    }

    private func lessonPager(_ lessons: [Lesson], index: Int) -> some View {
        VStack(spacing: 4) {
            HStack {
                Button { _ = model.moveLessonCard(by: -1) } label: {
                    Label("上一张", systemImage: "chevron.left")
                }
                .disabled(index == 0)
                Spacer()
                Text("\(index + 1) / \(lessons.count)").monospacedDigit().foregroundStyle(.secondary)
                Spacer()
                Button { _ = model.moveLessonCard(by: 1) } label: {
                    Label("下一张", systemImage: "chevron.right")
                }
                .disabled(index == lessons.count - 1)
            }
            if lessons.count > 1 {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 20, maximum: 20), spacing: 2)], spacing: 2) {
                    ForEach(Array(lessons.enumerated()), id: \.element.id) { position, lesson in
                        Button { model.cardTopicID = lesson.id } label: {
                            Circle()
                                .fill(position == index ? Color.accentColor : Color.secondary.opacity(0.4))
                                .frame(width: 6, height: 6)
                                .frame(width: 20, height: 20)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("第 \(position + 1) 张")
                        .accessibilityLabel("第 \(position + 1) 张")
                        .accessibilityAddTraits(position == index ? .isSelected : [])
                    }
                }
            }
        }
        .font(.caption)
        .controlSize(.small)
    }

    private func familiarityRow(_ id: String, mastery: ResolvedMastery?) -> some View {
        let current = mastery?.selectedFamiliarity(policy: model.knowledge.inheritancePolicy)
        return HStack(spacing: 4) {
            Text(topicName(id)).frame(maxWidth: .infinity, alignment: .leading)
            familiarityButton(
                "已读懂", mark: .understood, current: current, for: id,
                color: Color(red: 0.12, green: 0.36, blue: 0.72),
                actionHelp: "标记为「已读懂」。看懂当前代码里的用法，下次仍保留完整讲解。",
                selectedHelp: "当前为「已读懂」。再次点击退回初始未学状态。"
            )
            familiarityButton(
                "已熟悉", mark: .familiar, current: current, for: id,
                color: Color(red: 0.61, green: 0.27, blue: 0.02),
                actionHelp: "标记为「已熟悉」。已有印象，下次遇到只做精简提示。",
                selectedHelp: "当前为「已熟悉」。再次点击退回「已读懂」，下次恢复完整讲解。"
            )
            familiarityButton(
                "已掌握", mark: .directMastered, current: current, for: id,
                color: Color(red: 0.11, green: 0.42, blue: 0.23),
                actionHelp: "标记为「已掌握」。已完全掌握，以后跳过该知识点的语法教学。",
                selectedHelp: "当前为「已掌握」。再次点击退回「已熟悉」，下次恢复精简提示。"
            )
        }
    }

    private func familiarityButton(
        _ title: String, mark: MasteryRecord.State, current: MasteryRecord.State?, for id: String,
        color: Color, actionHelp: String, selectedHelp: String
    ) -> some View {
        let selected = current == mark
        let hovered = hoveredFamiliarity?.topicID == id && hoveredFamiliarity?.mark == mark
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
            if entered { hoveredFamiliarity = (id, mark) }
            else if hoveredFamiliarity?.topicID == id && hoveredFamiliarity?.mark == mark { hoveredFamiliarity = nil }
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

    private func copy(_ value: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
        copied = "已复制，请在编辑器中自行粘贴"
    }

    private func collect(_ candidate: DiscoveredTopic, learned: Bool) {
        model.collect(candidate, learned: learned)
        if model.errorMessage == nil { collected.insert(candidate.id) }
    }

    private func feedback(_ message: String) -> some View {
        Label(message, systemImage: "info.circle")
            .font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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

    func makeNSView(context: Context) -> CodeTextView {
        let view = CodeTextView()
        view.drawsBackground = false
        view.isEditable = false
        view.isSelectable = true
        view.isRichText = true
        view.isHorizontallyResizable = false
        view.isVerticallyResizable = false
        view.textContainerInset = NSSize(width: 4, height: 4)
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.textContainer?.heightTracksTextView = false
        view.textContainer?.lineBreakMode = .byWordWrapping
        return view
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView view: CodeTextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width > 0, let layout = view.layoutManager,
              let container = view.textContainer else { return nil }
        let inset = view.textContainerInset
        let containerSize = NSSize(width: max(1, width - 2 * inset.width), height: .greatestFiniteMagnitude)
        if container.containerSize != containerSize { container.containerSize = containerSize }
        layout.ensureLayout(for: container)
        let height = max(layout.usedRect(for: container).maxY, layout.extraLineFragmentUsedRect.maxY)
        return CGSize(width: width, height: max(28, ceil(height + 2 * inset.height)))
    }

    func updateNSView(_ view: CodeTextView, context: Context) {
        view.selection = selection
        if !view.string.utf8.elementsEqual(text.utf8) || view.language != language || view.theme != colorScheme {
            view.language = language
            view.theme = colorScheme
            let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
            let rendered = CodeHighlighting.highlight(text, language: language?.rawValue, colorScheme: colorScheme)
            let attributes: [NSAttributedString.Key: Any] = [.foregroundColor: NSColor.labelColor, .font: font]
            let styled = NSMutableAttributedString(attributedString: rendered.flatMap {
                $0.string.utf8.elementsEqual(text.utf8) ? $0 : nil
            } ?? NSAttributedString(string: text, attributes: attributes))
            styled.addAttribute(.font, value: font, range: NSRange(location: 0, length: styled.length))
            view.highlightedRanges = []
            view.textStorage?.setAttributedString(styled)
            view.invalidateIntrinsicContentSize()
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
                DispatchQueue.main.async { [weak view] in
                    view?.scrollRangeToVisible(NSRange(location: range.location, length: 0))
                }
            }
        }
    }

    final class CodeTextView: NSTextView {
        var selection: ((Int) -> Void)?
        var language: SnippetLanguage?
        var theme: ColorScheme?
        var highlightedRanges: [NSRange] = []
        var scrollRequest = 0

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
