import AppKit
import CabyCore
import SwiftUI

/// 设置窗口的「知识库」页：中栏是语言与框架清单，右侧管理知识点与熟悉度。
@MainActor
struct KnowledgeLibrary: View {
    let model: CabyModel
    let onGenerateReview: ((Topic) -> Void)?
    @State private var selectedPage: Page?
    @State private var dialect: Dialect = .both
    @State private var query = ""
    @State private var sheet: Sheet?
    @State private var deletingTrack: Track?
    @State private var deletingTopic: Topic?
    @State private var errorMessage: String?
    @Environment(\.colorScheme) private var colorScheme

    private var library: KnowledgeData { model.knowledge }
    private var mastery: [String: ResolvedMastery] { model.resolvedMastery }

    var body: some View {
        HStack(spacing: 0) {
            trackColumn
            Rectangle()
                .fill(AppPalette.chromeDivider(for: colorScheme))
                .frame(width: 0.5)
            Group {
                if selectedPage == .review {
                    reviewPage
                } else if let track = selectedTrack {
                    topicPage(track)
                } else {
                    ContentUnavailableView("选择知识清单", systemImage: "books.vertical")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear {
            if selectedPage == nil { selectedPage = library.catalog.tracks.first.map { .track($0.id) } }
        }
        .onChange(of: model.trackNamesByID) { _, tracks in
            if case let .track(id) = selectedPage, tracks[id] == nil {
                selectedPage = library.catalog.tracks.first.map { .track($0.id) }
            }
        }
        .onChange(of: selectedPage) { _, _ in query = "" }
        .sheet(item: $sheet) { item in
            switch item {
            case let .addTrack(kind):
                EditTrack(kind: kind) { name, aliases, useTemplate in
                    try addTrack(name: name, aliases: aliases, kind: kind, useTemplate: useTemplate)
                }
            case let .editTopic(topic, isNew):
                EditTopic(topic: topic, isNew: isNew) { edited in
                    try model.updateKnowledge { try $0.upsertTopic(edited) }
                }
            case let .batch(change):
                MasteryBatchSheet(change: change) {
                    try model.updateKnowledge { $0.setMastery(change.state, for: change.topics.map(\.id)) }
                }
            case let .review(review):
                TopicReviewSheet(info: review, onGenerate: onGenerateReview.map { generate in
                    { sheet = nil; generate(review.topic) }
                })
            }
        }
        .alert("无法更新知识库", isPresented: Binding(
            get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
        )) {
            Button("好", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
        .confirmationDialog(
            "删除「\(deletingTrack?.name ?? "")」？",
            isPresented: Binding(get: { deletingTrack != nil }, set: { if !$0 { deletingTrack = nil } }),
            titleVisibility: .visible, presenting: deletingTrack
        ) { track in
            Button("删除清单", role: .destructive) { perform { try model.updateKnowledge { $0.removeTrack(track.id) } } }
            Button("取消", role: .cancel) {}
        } message: { track in
            let topicIDs = Set(library.catalog.topics.filter { $0.trackID == track.id }.map(\.id))
            let rules = library.catalog.inheritanceRules.filter { $0.sourceTrackID == track.id || $0.targetTrackID == track.id }
            Text("将删除 \(topicIDs.count) 个知识点、关联掌握与复习记录，以及 \(rules.count) 条继承规则。")
        }
        .confirmationDialog(
            "删除知识点「\(deletingTopic?.name ?? "")」？",
            isPresented: Binding(get: { deletingTopic != nil }, set: { if !$0 { deletingTopic = nil } }),
            titleVisibility: .visible, presenting: deletingTopic
        ) { topic in
            Button("删除知识点", role: .destructive) { perform { try model.updateKnowledge { $0.removeTopic(topic.id) } } }
            Button("取消", role: .cancel) {}
        } message: { topic in
            let children = library.catalog.topicsForBatch(topicID: topic.id).count - 1
            Text(children > 0 ? "将同时删除 \(children) 个子项，以及相关的掌握与复习记录。" : "将同时删除相关的掌握与复习记录。")
        }
    }

    private var selectedTrack: Track? {
        guard case let .track(id) = selectedPage else { return nil }
        return library.catalog.tracks.first { $0.id == id }
    }

    // MARK: 清单栏

    private var trackColumn: some View {
        let progress = trackProgress
        return VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    columnHeading("语言与工具")
                    ForEach(library.catalog.tracks.filter { $0.kind != .framework }) { track in
                        trackRow(track, progress: progress[track.id])
                    }
                    columnHeading("框架")
                        .padding(.top, 8)
                    ForEach(library.catalog.tracks.filter { $0.kind == .framework }) { track in
                        trackRow(track, progress: progress[track.id])
                    }
                    Rectangle()
                        .fill(AppPalette.chromeDivider(for: colorScheme))
                        .frame(height: 0.5)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 6)
                    KnowledgeColumnRow(
                        title: "复习", subtitle: "\(progress.values.reduce(0) { $0 + $1.learned }) 个已掌握",
                        isSelected: selectedPage == .review
                    ) { selectedPage = .review }
                }
                .padding(10)
            }

            Rectangle()
                .fill(AppPalette.chromeDivider(for: colorScheme))
                .frame(height: 0.5)

            HStack(spacing: 6) {
                Menu {
                    Button("添加语言清单…") { sheet = .addTrack(.language) }
                    Button("添加框架清单…") { sheet = .addTrack(.framework) }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "plus")
                            .font(.system(size: 11, weight: .semibold))
                        Text("添加清单")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .foregroundStyle(.primary)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()

                Spacer(minLength: 0)

                ToolbarIconButton(symbol: "minus", help: "删除所选清单（仅限自建清单）") {
                    deletingTrack = selectedTrack
                }
                .disabled(selectedTrack?.origin != .user)
            }
            .padding(.horizontal, 12)
            .frame(height: 46)
        }
        .frame(width: 188)
        .frame(maxHeight: .infinity)
        .background(AppPalette.secondaryColumn(for: colorScheme))
    }

    private func columnHeading(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.leading, 10)
            .padding(.bottom, 1)
    }

    private func trackRow(_ track: Track, progress: (learned: Int, total: Int)?) -> some View {
        let subtitle = progress.map { "已掌握 \($0.learned) / \($0.total)" } ?? "暂无知识点"
        return KnowledgeColumnRow(title: track.name, subtitle: subtitle, isSelected: selectedPage == .track(track.id)) {
            selectedPage = .track(track.id)
        }
    }

    private var trackProgress: [String: (learned: Int, total: Int)] {
        library.catalog.topics.reduce(into: [:]) { result, topic in
            result[topic.trackID, default: (0, 0)].total += 1
            if isLearned(topic.id) { result[topic.trackID, default: (0, 0)].learned += 1 }
        }
    }

    // MARK: 知识点

    private func topicPage(_ track: Track) -> some View {
        let all = orderedTopics(in: track)
        let rows = matching(all)
        let learned = all.filter { isLearned($0.topic.id) }.count
        return VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 8) {
                    Text(track.name)
                        .font(.system(size: 15, weight: .semibold))
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    searchField
                    ToolbarIconButton(symbol: "plus", help: "添加知识点") { addTopic(to: track) }
                    trackActions(track)
                }
                if !all.isEmpty {
                    HStack(spacing: 10) {
                        if track.id == "c-cpp" {
                            SegmentedPillControl(
                                items: Dialect.allCases.map { .init($0.rawValue, value: $0) },
                                selection: dialect, compact: true
                            ) { dialect = $0 }
                            .fixedSize()
                        }
                        ProgressView(value: Double(learned), total: Double(all.count))
                            .tint(AppPalette.greenTint(for: colorScheme))
                            .accessibilityLabel("掌握进度")
                        Text("已掌握 \(learned) / \(all.count)")
                            .font(.system(size: 11.5).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .fixedSize()
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 14)
            .padding(.bottom, 12)

            Rectangle()
                .fill(AppPalette.chromeDivider(for: colorScheme))
                .frame(height: 0.5)

            if all.isEmpty {
                ContentUnavailableView {
                    Label("清单还没有知识点", systemImage: "list.bullet")
                } actions: {
                    Button("添加知识点") { addTopic(to: track) }
                }
            } else if rows.isEmpty {
                ContentUnavailableView.search(text: query)
            } else {
                ScrollView {
                    SettingsSection {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                                if index > 0 { SettingsCardDivider() }
                                topicRow(row.topic, indentation: query.isEmpty ? row.depth : 0)
                            }
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 14)
                }
            }
        }
    }

    private var searchField: some View {
        HStack(spacing: 5) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            TextField("搜索知识点", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.tertiary)
                .help("清除搜索")
            }
        }
        .padding(.horizontal, 8)
        .frame(width: 158, height: 24)
        .background(
            Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.055),
            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
        )
    }

    private func trackActions(_ track: Track) -> some View {
        ToolbarMenuButton(symbol: "ellipsis.circle", help: "批量设置", inPanel: false) {
            Button("勾选基础项为已掌握") {
                requestMastery(library.catalog.topicsForBatch(trackID: track.id, basicOnly: true, dialect: dialectID(in: track)), state: .directMastered)
            }
            Button("全部设为已掌握") {
                requestMastery(library.catalog.topicsForBatch(trackID: track.id, dialect: dialectID(in: track)), state: .directMastered)
            }
            Button("全部设为未掌握") {
                requestMastery(library.catalog.topicsForBatch(trackID: track.id, dialect: dialectID(in: track)), state: .overrideUnmastered)
            }
            Divider()
            Button("全部恢复自动推导") {
                requestMastery(library.catalog.topicsForBatch(trackID: track.id, dialect: dialectID(in: track)), state: nil)
            }
        }
    }

    private func topicRow(_ topic: Topic, indentation: Int, reviewSubtitle: String? = nil) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(topic.name)
                    .font(.system(size: 13))
                    .lineLimit(1)
                if let reviewSubtitle {
                    Text(reviewSubtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else if !topic.aliases.isEmpty {
                    Text(topic.aliases.prefix(4).joined(separator: "  "))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            masteryMenu(topic)
            if reviewSubtitle == nil {
                topicActions(topic)
            } else {
                Button("复习") { openReview(topic) }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
        .padding(.leading, 14 + CGFloat(min(indentation, 3)) * 18)
        .padding(.trailing, 10)
        .padding(.vertical, 6)
        .frame(minHeight: 42)
    }

    private func masteryMenu(_ topic: Topic) -> some View {
        let resolved = mastery[topic.id]
        let state = resolved?.state ?? .unknown
        let selected = library.selectedFamiliarity(resolved)
        let derived = resolved?.sources.filter { $0.kind != .direct } ?? []
        return Menu {
            ForEach([MasteryRecord.State.understood, .familiar, .directMastered], id: \.self) { mark in
                Button { setFamiliarity(mark, for: topic) } label: {
                    if selected == mark {
                        Label(MasteryPill.title(mark), systemImage: "checkmark")
                    } else {
                        Text(MasteryPill.title(mark))
                    }
                }
            }
            Divider()
            if state != .unknown && state != .overrideUnmastered {
                Button("设为未掌握") { requestMastery(subtree(of: topic), state: .overrideUnmastered) }
            }
            switch state {
            case .overrideUnmastered, .understood, .familiar, .directMastered:
                Button("恢复自动推导") { requestMastery([topic], state: nil) }
            case .unknown, .synchronized, .inherited:
                EmptyView()
            }
            if !derived.isEmpty {
                Section("掌握来源") {
                    ForEach(Array(derived.enumerated()), id: \.offset) { _, source in
                        Text(source.topicIDs.map(topicPathLabel).joined(separator: " → "))
                    }
                }
            }
        } label: {
            MasteryPill(state: state)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("调整熟悉度")
        .accessibilityLabel("\(topic.name)的熟悉度")
        .accessibilityValue(MasteryPill.title(state))
    }

    private func topicActions(_ topic: Topic) -> some View {
        ToolbarMenuButton(symbol: "ellipsis", help: "知识点操作", inPanel: false) {
            if isLearned(topic.id) { Button("复习") { openReview(topic) } }
            if let track = library.catalog.tracks.first(where: { $0.id == topic.trackID }) {
                Button("添加子项…") { addTopic(to: track, parent: topic) }
            }
            if topic.origin == .user {
                Button("编辑知识点…") { sheet = .editTopic(topic, false) }
                Divider()
                Button("删除知识点…", role: .destructive) { deletingTopic = topic }
            }
        }
    }

    // MARK: 复习

    private var reviewPage: some View {
        let topics = library.catalog.topics.filter { isLearned($0.id) }
        var latestReviewDates: [String: Date] = [:]
        var recent: [Topic] = []
        for review in library.reviews {
            if let previous = latestReviewDates[review.topicID] {
                latestReviewDates[review.topicID] = max(previous, review.reviewedAt)
            } else {
                latestReviewDates[review.topicID] = review.reviewedAt
                if recent.count < 10, isLearned(review.topicID), let topic = model.topicsByID[review.topicID] {
                    recent.append(topic)
                }
            }
        }
        return VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                Text("复习")
                    .font(.system(size: 15, weight: .semibold))
                Text("回看已掌握知识点的历史讲解，或生成新的示例")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.vertical, 14)

            Rectangle()
                .fill(AppPalette.chromeDivider(for: colorScheme))
                .frame(height: 0.5)

            if topics.isEmpty {
                ContentUnavailableView("还没有已掌握的知识点", systemImage: "clock.arrow.circlepath")
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 17) {
                        if !recent.isEmpty {
                            reviewSection("最近复习", recent, dates: latestReviewDates)
                        }
                        reviewSection("已掌握", topics, dates: latestReviewDates)
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 14)
                }
            }
        }
    }

    private func reviewSection(_ title: String, _ topics: [Topic], dates: [String: Date]) -> some View {
        SettingsSection(title) {
            LazyVStack(spacing: 0) {
                ForEach(Array(topics.enumerated()), id: \.element.id) { index, topic in
                    if index > 0 { SettingsCardDivider() }
                    let track = model.trackName(topic.trackID)
                    let subtitle = dates[topic.id].map { "\(track) · \($0.formatted(.dateTime.month().day())) 已复习" } ?? track
                    topicRow(topic, indentation: 0, reviewSubtitle: subtitle)
                }
            }
        }
    }

    private func openReview(_ topic: Topic) {
        perform {
            let entry = try model.latestHistory(teaching: topic.id)
            let lesson = entry?.result.lessons.first { $0.topicID == topic.id }
            if lesson != nil { try model.updateKnowledge { $0.recordReview(of: topic.id) } }
            sheet = .review(ReviewInfo(
                topic: topic, lesson: lesson, source: entry?.source,
                language: entry?.language, savedAt: entry?.savedAt
            ))
        }
    }

    // MARK: 操作

    private func addTopic(to track: Track, parent: Topic? = nil) {
        sheet = .editTopic(Topic(
            id: "\(track.id).\(UUID().uuidString.lowercased())", trackID: track.id,
            name: "", parentID: parent?.id, dialect: parent?.dialect ?? dialectID(in: track)
        ), true)
    }

    private func addTrack(name: String, aliases: [String], kind: Track.Kind, useTemplate: Bool) throws {
        var id = ""
        try model.updateKnowledge {
            id = try $0.addTrack(name: name, kind: kind, aliases: aliases, copyingTemplate: useTemplate)
        }
        selectedPage = .track(id)
    }

    private func isLearned(_ id: String) -> Bool {
        switch mastery[id]?.state {
        case .directMastered, .synchronized, .inherited: true
        case .unknown, .overrideUnmastered, .understood, .familiar, nil: false
        }
    }

    /// 「已掌握」与教学浮窗一致作用于整个子树（多项时先确认）；「已读懂」「已熟悉」只改当前知识点。
    private func setFamiliarity(_ mark: MasteryRecord.State, for topic: Topic) {
        if mark == .directMastered {
            requestMastery(subtree(of: topic), state: mark)
        } else {
            perform { try model.updateKnowledge { $0.setMastery(mark, for: [topic.id]) } }
        }
    }

    private func subtree(of topic: Topic) -> [Topic] {
        let track = library.catalog.tracks.first { $0.id == topic.trackID }
        return library.catalog.topicsForBatch(topicID: topic.id, dialect: track.flatMap { dialectID(in: $0) })
    }

    private func requestMastery(_ topics: [Topic], state: MasteryRecord.State?) {
        guard !topics.isEmpty else { return }
        if let topic = topics.first, topics.count == 1 {
            perform { try model.updateKnowledge { $0.setMastery(state, for: [topic.id]) } }
        } else {
            sheet = .batch(MasteryBatch(topics: topics, state: state))
        }
    }

    private func perform(_ action: () throws -> Void) {
        do { try action() } catch { errorMessage = error.localizedDescription }
    }

    private func dialectID(in track: Track) -> String? { track.id == "c-cpp" ? dialect.idValue : nil }

    private func topicPathLabel(_ id: String) -> String {
        guard let topic = model.topicsByID[id] else { return id }
        return "\(model.trackName(topic.trackID)) · \(topic.name)"
    }

    private func orderedTopics(in track: Track) -> [TopicRow] {
        let children = Dictionary(grouping: library.catalog.topics.filter { $0.trackID == track.id }, by: \.parentID)
        func collect(parent: String?, depth: Int) -> [TopicRow] {
            children[parent, default: []].flatMap { topic in
                [TopicRow(topic: topic, depth: depth)] + collect(parent: topic.id, depth: depth + 1)
            }
        }
        let filter = dialectID(in: track)
        return collect(parent: nil, depth: 0).filter { filter == nil || $0.topic.dialect == nil || $0.topic.dialect == filter }
    }

    private func matching(_ rows: [TopicRow]) -> [TopicRow] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return rows }
        return rows.filter { row in
            row.topic.name.localizedCaseInsensitiveContains(text)
                || row.topic.aliases.contains { $0.localizedCaseInsensitiveContains(text) }
        }
    }

    private enum Page: Hashable {
        case track(String)
        case review
    }

    private enum Dialect: String, CaseIterable, Identifiable {
        case both = "C 与 C++"
        case c = "C"
        case cpp = "C++"

        var id: Self { self }
        var idValue: String? {
            switch self {
            case .both: nil
            case .c: "c"
            case .cpp: "cpp"
            }
        }
    }

    private enum Sheet: Identifiable {
        case addTrack(Track.Kind)
        case editTopic(Topic, Bool)
        case batch(MasteryBatch)
        case review(ReviewInfo)

        var id: String {
            switch self {
            case .addTrack: "new-track"
            case .editTopic: "edit-topic"
            case .batch: "batch"
            case .review: "review"
            }
        }
    }

    private struct TopicRow: Identifiable {
        let topic: Topic
        let depth: Int
        var id: String { topic.id }
    }
}

/// 中栏清单行，与服务页的服务列表同一样式。
private struct KnowledgeColumnRow: View {
    let title: String
    let subtitle: String
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background { SettingsColumnRowBackground(isSelected: isSelected, isHovered: isHovered) }
            .contentShape(.rect(cornerRadius: 8.5))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// 知识点的熟悉度标签，配色与教学浮窗的熟悉度按钮一致。
private struct MasteryPill: View {
    let state: ResolvedMastery.State

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    static func title(_ state: ResolvedMastery.State) -> String {
        switch state {
        case .unknown: "未学"
        case .overrideUnmastered: "未掌握"
        case .understood: "已读懂"
        case .familiar: "已熟悉"
        case .directMastered: "已掌握"
        case .inherited: "继承掌握"
        case .synchronized: "同步掌握"
        }
    }

    static func title(_ mark: MasteryRecord.State) -> String {
        switch mark {
        case .understood: "已读懂"
        case .familiar: "已熟悉"
        case .directMastered: "已掌握"
        case .overrideUnmastered: "未掌握"
        }
    }

    var body: some View {
        let (tint, ink) = colors
        HStack(spacing: 3) {
            Text(Self.title(state))
                .font(.system(size: 11, weight: .medium))
            Image(systemName: "chevron.down")
                .font(.system(size: 7, weight: .bold))
                .opacity(0.65)
        }
        .foregroundStyle(ink)
        .padding(.leading, 8)
        .padding(.trailing, 6)
        .frame(minWidth: 62, minHeight: 20)
        .background(tint.opacity(fillOpacity), in: Capsule())
        .overlay {
            Capsule()
                .strokeBorder(tint.opacity(colorScheme == .dark ? 0.34 : 0.24), lineWidth: 0.5)
                .allowsHitTesting(false)
        }
        .contentShape(Capsule())
        .onHover { isHovered = $0 }
    }

    private var fillOpacity: Double {
        let base = colorScheme == .dark ? 0.18 : 0.11
        return isHovered ? base + 0.07 : base
    }

    private var colors: (Color, Color) {
        switch state {
        case .unknown, .overrideUnmastered:
            (Color.primary.opacity(0.5), Color.secondary)
        case .understood:
            (AppPalette.blueTint(for: colorScheme), AppPalette.blueInk(for: colorScheme))
        case .familiar:
            (AppPalette.amberTint(for: colorScheme), AppPalette.amberInk(for: colorScheme))
        case .directMastered, .inherited, .synchronized:
            (AppPalette.greenTint(for: colorScheme), AppPalette.greenInk(for: colorScheme))
        }
    }
}

private struct MasteryBatch {
    let topics: [Topic]
    let state: MasteryRecord.State?

    var title: String {
        switch state {
        case .directMastered: "设为已掌握"
        case .understood: "设为已读懂"
        case .familiar: "设为已熟悉"
        case .overrideUnmastered: "设为未掌握"
        case nil: "恢复自动推导"
        }
    }
}

private struct MasteryBatchSheet: View {
    let change: MasteryBatch
    let onSave: () throws -> Void
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("\(change.title) \(change.topics.count) 个知识点").font(.headline)
            List(change.topics) { topic in Text(topic.name) }
            if let error { Text(error).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(change.title) {
                    do { try onSave(); dismiss() } catch { self.error = error.localizedDescription }
                }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .frame(width: 400, height: 310)
    }
}

private struct ReviewInfo {
    let topic: Topic
    let lesson: Lesson?
    let source: String?
    let language: String?
    let savedAt: Date?
}

private struct TopicReviewSheet: View {
    let info: ReviewInfo
    let onGenerate: (() -> Void)?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(info.topic.name).font(.title2.weight(.semibold))
            if let lesson = info.lesson {
                if let date = info.savedAt {
                    Text("历史解释 · \(date.formatted(.dateTime.month().day().hour().minute()))")
                        .font(.caption).foregroundStyle(.secondary)
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if let source = info.source {
                            Text(source).font(.system(.body, design: .monospaced))
                                .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                                .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
                        }
                        LessonMarkdown(content: lesson.body, language: info.language)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                }
            } else {
                ContentUnavailableView("还没有保存的解释", systemImage: "text.book.closed")
            }
            HStack {
                if let onGenerate { Button("生成示例", action: onGenerate) }
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 500, height: 350)
    }
}

private struct EditTrack: View {
    let kind: Track.Kind
    let onSave: (String, [String], Bool) throws -> Void
    @State private var name = ""
    @State private var aliases = ""
    @State private var useTemplate = false
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        KnowledgeEditor(
            title: kind == .framework ? "添加框架清单" : "添加语言清单", error: error,
            saveDisabled: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        ) {
            TextField("名称", text: $name)
            TextField("别名（以逗号分隔）", text: $aliases)
            if kind == .language { Toggle("使用通用编程清单作为模板", isOn: $useTemplate) }
        } onSave: {
            do {
                try onSave(name.trimmingCharacters(in: .whitespacesAndNewlines), knowledgeList(aliases), useTemplate)
                dismiss()
            } catch { self.error = error.localizedDescription }
        }
        .frame(width: 430, height: 260)
    }
}

private struct EditTopic: View {
    @State private var topic: Topic
    @State private var aliasText: String
    @State private var error: String?
    let isNew: Bool
    let onSave: (Topic) throws -> Void
    @Environment(\.dismiss) private var dismiss

    init(topic: Topic, isNew: Bool, onSave: @escaping (Topic) throws -> Void) {
        _topic = State(initialValue: topic)
        _aliasText = State(initialValue: topic.aliases.joined(separator: ", "))
        self.isNew = isNew
        self.onSave = onSave
    }

    var body: some View {
        KnowledgeEditor(
            title: isNew ? "添加知识点" : "编辑知识点", error: error,
            saveDisabled: topic.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        ) {
            TextField("名称", text: $topic.name)
            TextField("别名（以逗号分隔）", text: $aliasText)
            Toggle("加入基础项", isOn: $topic.isBasic)
        } onSave: {
            var edited = topic
            edited.name = topic.name.trimmingCharacters(in: .whitespacesAndNewlines)
            edited.aliases = knowledgeList(aliasText)
            do { try onSave(edited); dismiss() } catch { self.error = error.localizedDescription }
        }
        .frame(width: 430, height: 250)
    }
}

struct KnowledgeEditor<Content: View>: View {
    let title: String
    let error: String?
    var saveDisabled = false
    var actionTitle = "保存"
    @ViewBuilder let form: () -> Content
    let onSave: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline)
            Form { form() }.formStyle(.grouped)
            if let error { Text(error).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(actionTitle, action: onSave).disabled(saveDisabled).keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
    }

}

func knowledgeList(_ text: String) -> [String] {
    var seen: Set<String> = []
    return text.components(separatedBy: CharacterSet(charactersIn: ",，\n"))
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty && seen.insert($0).inserted }
}
