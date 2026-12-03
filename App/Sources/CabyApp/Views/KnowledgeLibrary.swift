import AppKit
import CabyCore
import SwiftUI

@MainActor
struct KnowledgeLibrary: View {
    let model: CabyModel
    let onGenerateReview: ((Topic) -> Void)?
    @State private var library: KnowledgeData
    @State private var mastery: [String: ResolvedMastery]
    @State private var selectedPage: Page?
    @State private var dialect: Dialect = .both
    @State private var sheet: Sheet?
    @State private var deletingTrack: Track?
    @State private var errorMessage: String?

    private var store: DataStore { model.store }

    init(model: CabyModel, onGenerateReview: ((Topic) -> Void)? = nil) throws {
        self.model = model
        self.onGenerateReview = onGenerateReview
        let initial = model.knowledge
        _library = State(initialValue: initial)
        _mastery = State(initialValue: try initial.resolver().resolve())
        _selectedPage = State(initialValue: initial.catalog.tracks.first.map { .track($0.id) })
    }

    var body: some View {
        NavigationSplitView {
            List(selection: $selectedPage) {
                Section("语言与工具") {
                    ForEach(library.catalog.tracks.filter { $0.kind != .framework }) { track in
                        Label(track.name, systemImage: track.kind == .tool ? "terminal" : "curlybraces")
                            .tag(Page.track(track.id))
                    }
                }
                Section("框架") {
                    ForEach(library.catalog.tracks.filter { $0.kind == .framework }) { track in
                        Label(track.name, systemImage: "shippingbox").tag(Page.track(track.id))
                    }
                }
                Section {
                    Label("复习", systemImage: "clock.arrow.circlepath").tag(Page.review)
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 150, ideal: 185)
            .safeAreaInset(edge: .bottom) {
                HStack {
                    Menu {
                        Button("添加语言清单") { sheet = .addTrack(.language) }
                        Button("添加框架清单") { sheet = .addTrack(.framework) }
                    } label: {
                        Label("添加清单", systemImage: "plus")
                    }
                    .menuStyle(.borderlessButton)
                    Spacer()
                    Menu {
                        Button("学习画像与教学偏好") { sheet = .preferences }
                        Button("高级继承规则") { sheet = .rules }
                    } label: {
                        Label("学习设置", systemImage: "slider.horizontal.3").labelStyle(.iconOnly)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .help("学习设置")
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(.bar)
            }
        } detail: {
            if selectedPage == .review {
                reviewPage
            } else if let track = selectedTrack {
                topicPage(track)
            } else {
                ContentUnavailableView("选择知识清单", systemImage: "list.bullet")
            }
        }
        .onChange(of: model.knowledge) { _, knowledge in
            perform { try load(knowledge) }
        }
        .sheet(item: $sheet) { item in
            switch item {
            case .preferences:
                LearningPreferences(knowledge: library) { learner, language, retainsEnglish, policy in
                    try write(metadataOnly: true) { knowledge in
                        knowledge.learner = learner
                        knowledge.teachingLanguage = language
                        knowledge.keepsEnglishTerms = retainsEnglish
                        knowledge.inheritancePolicy = policy
                    }
                }
            case .rules:
                KnowledgeRuleSettings(knowledge: library) { syncEnabled, syncGroups, rules in
                    var knowledge = try store.knowledge()
                    knowledge.syncEnabled = syncEnabled
                    if knowledge.syncGroups == syncGroups, knowledge.catalog.inheritanceRules == rules {
                        try store.saveKnowledgeMetadata(knowledge)
                    } else {
                        knowledge.syncGroups = syncGroups
                        knowledge.catalog.inheritanceRules = rules
                        try store.saveKnowledge(knowledge)
                    }
                    model.knowledge = knowledge
                }
            case let .addTrack(kind):
                EditTrack(kind: kind) { name, aliases, useTemplate in
                    try addTrack(name: name, aliases: aliases, kind: kind, useTemplate: useTemplate)
                }
            case let .editTopic(topic, isNew):
                EditTopic(topic: topic, isNew: isNew) { edited in
                    try write { knowledge in
                        let catalog = knowledge.catalog
                        if let existing = catalog.topic(named: edited.name, trackID: edited.trackID),
                           existing.id != edited.id {
                            throw DataStoreError.invalidKnowledge("此清单已有同名知识点。")
                        }
                        if let index = catalog.topics.firstIndex(where: { $0.id == edited.id }) {
                            knowledge.catalog.topics[index] = edited
                        } else {
                            knowledge.catalog.topics.append(edited)
                        }
                    }
                }
            case let .batch(change):
                MasteryBatchSheet(change: change) {
                    try saveMastery(change.topics, state: change.state)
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
            Button("删除清单", role: .destructive) { perform { try removeTrack(track) } }
            Button("取消", role: .cancel) {}
        } message: { track in
            let topicIDs = Set(library.catalog.topics.filter { $0.trackID == track.id }.map(\.id))
            let rules = library.catalog.inheritanceRules.filter { $0.sourceTrackID == track.id || $0.targetTrackID == track.id }
            Text("将删除 \(topicIDs.count) 个知识点、关联掌握与复习记录，以及 \(rules.count) 条继承规则。")
        }
    }

    private var selectedTrack: Track? {
        guard case let .track(id) = selectedPage else { return nil }
        return library.catalog.tracks.first { $0.id == id }
    }

    private func topicPage(_ track: Track) -> some View {
        let rows = orderedTopics(in: track)
        let learned = rows.filter { isLearned($0.topic.id) }.count
        let direct = rows.filter { mastery[$0.topic.id]?.state == .directMastered }.count
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text(track.name).font(.title2.weight(.semibold))
                    Spacer()
                    if track.id == "c-cpp" {
                        Picker("方言", selection: $dialect) {
                            ForEach(Dialect.allCases) { value in Text(value.rawValue).tag(value) }
                        }
                        .labelsHidden()
                        .accessibilityLabel("方言")
                        .fixedSize()
                    }
                    trackActions(track)
                }
                if !rows.isEmpty {
                    HStack {
                        ProgressView(value: Double(learned), total: Double(rows.count))
                            .accessibilityLabel("掌握进度")
                        Text("已掌握 \(learned) / \(rows.count) · 直接 \(direct)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            Divider()
            if rows.isEmpty {
                ContentUnavailableView {
                    Label("清单还没有知识点", systemImage: "list.bullet")
                } actions: {
                    Button("添加知识点") { addTopic(to: track) }
                }
            } else {
                List(rows) { row in
                    topicRow(row.topic, indentation: row.depth)
                }
                .listStyle(.inset)
            }
        }
    }

    private func trackActions(_ track: Track) -> some View {
        Menu {
            Button("添加知识点") { addTopic(to: track) }
            Divider()
            Button("勾选基础项") {
                requestMastery(library.catalog.topicsForBatch(trackID: track.id, basicOnly: true, dialect: dialectID(in: track)), state: .directMastered)
            }
            Button("设为全部掌握") {
                requestMastery(library.catalog.topicsForBatch(trackID: track.id, dialect: dialectID(in: track)), state: .directMastered)
            }
            Button("设为全部未掌握") {
                requestMastery(library.catalog.topicsForBatch(trackID: track.id, dialect: dialectID(in: track)), state: .overrideUnmastered)
            }
            Button("全部恢复自动推导") {
                requestMastery(library.catalog.topicsForBatch(trackID: track.id, dialect: dialectID(in: track)), state: nil)
            }
            if track.origin == .user {
                Divider()
                Button("删除清单…", role: .destructive) { deletingTrack = track }
            }
        } label: {
            Label("清单操作", systemImage: "ellipsis.circle").labelStyle(.iconOnly)
        }
        .fixedSize()
    }

    private func topicRow(_ topic: Topic, indentation: Int, inReview: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Toggle(isOn: Binding(get: { isLearned(topic.id) }, set: { learned in
                let track = library.catalog.tracks.first { $0.id == topic.trackID }
                let affected = library.catalog.topicsForBatch(topicID: topic.id, dialect: track.flatMap { dialectID(in: $0) })
                requestMastery(affected, state: learned ? .directMastered : .overrideUnmastered)
            })) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(topic.name).lineLimit(2)
                    if inReview {
                        Text("\(trackName(topic.trackID))\(latestReviewLabel(topic.id))")
                            .font(.caption).foregroundStyle(.secondary)
                    } else if !topic.aliases.isEmpty {
                        Text(topic.aliases.prefix(4).joined(separator: "  "))
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
            .toggleStyle(.checkbox)
            Spacer(minLength: 3)
            if let state = mastery[topic.id] {
                statusLabel(state)
            }
            Menu {
                if isLearned(topic.id) { Button("复习") { openReview(topic) } }
                if mastery[topic.id]?.state == .synchronized || mastery[topic.id]?.state == .inherited {
                    Button("设为直接掌握") { requestMastery([topic], state: .directMastered) }
                }
                if mastery[topic.id]?.state != .unknown {
                    Button("设为未掌握") { requestMastery([topic], state: .overrideUnmastered) }
                }
                switch mastery[topic.id]?.state {
                case .overrideUnmastered, .understood, .familiar, .directMastered:
                    Button("恢复自动推导") { requestMastery([topic], state: nil) }
                default: EmptyView()
                }
                if let track = library.catalog.tracks.first(where: { $0.id == topic.trackID }) {
                    Button("添加子项") { addTopic(to: track, parent: topic) }
                }
                if topic.origin == .user {
                    Button("编辑知识点") { sheet = .editTopic(topic, false) }
                }
            } label: {
                Label("知识点操作", systemImage: "ellipsis").labelStyle(.iconOnly)
            }
            .fixedSize()
        }
        .padding(.vertical, 4)
        .padding(.leading, CGFloat(min(indentation, 3)) * 16)
    }

    @ViewBuilder
    private func statusLabel(_ mastery: ResolvedMastery) -> some View {
        let label: String = switch mastery.state {
        case .directMastered: "直接掌握"
        case .understood: "已读懂"
        case .familiar: "已熟悉"
        case .inherited: "继承"
        case .synchronized: "通用同步"
        case .overrideUnmastered: "设为未掌握"
        case .unknown: ""
        }
        if !label.isEmpty {
            if mastery.sources.contains(where: { $0.kind != .direct }) {
                Menu {
                    ForEach(Array(mastery.sources.enumerated()), id: \.offset) { _, source in
                        Text(source.topicIDs.map(topicPathLabel).joined(separator: " → "))
                    }
                } label: {
                    Text(label).font(.caption)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .accessibilityLabel("查看\(label)来源")
            } else {
                Text(label).font(.caption).foregroundStyle(.secondary).fixedSize()
            }
        }
    }

    private var reviewPage: some View {
        let topics = library.catalog.topics.filter { isLearned($0.id) }
        let recent = library.reviews.compactMap { review in topics.first { $0.id == review.topicID } }
        var seen: Set<String> = []
        let uniqueRecent = recent.filter { seen.insert($0.id).inserted }
        return VStack(alignment: .leading, spacing: 0) {
            Text("复习").font(.title2.weight(.semibold)).padding(20)
            Divider()
            if topics.isEmpty {
                ContentUnavailableView("还没有已掌握的知识点", systemImage: "clock.arrow.circlepath")
            } else {
                List {
                    if !uniqueRecent.isEmpty {
                        Section("最近复习") {
                            ForEach(uniqueRecent.prefix(10)) { topic in reviewRow(topic) }
                        }
                    }
                    Section("已掌握") {
                        ForEach(topics) { topic in reviewRow(topic) }
                    }
                }
                .listStyle(.inset)
            }
        }
    }

    private func reviewRow(_ topic: Topic) -> some View {
        HStack {
            topicRow(topic, indentation: 0, inReview: true)
            Button("复习") { openReview(topic) }
        }
    }

    private func openReview(_ topic: Topic) {
        perform {
            let existing = try store.history().lazy.compactMap { entry in
                entry.result.lessons.first(where: { $0.topicID == topic.id }).map { (entry, $0) }
            }.first
            if existing != nil {
                try store.recordReview(ReviewRecord(topicID: topic.id))
                model.knowledge = try store.knowledge()
            }
            sheet = .review(ReviewInfo(
                topic: topic,
                lesson: existing?.1,
                source: existing?.0.source,
                language: existing?.0.language,
                savedAt: existing?.0.savedAt
            ))
        }
    }

    private func addTopic(to track: Track, parent: Topic? = nil) {
        sheet = .editTopic(Topic(
            id: "\(track.id).\(UUID().uuidString.lowercased())", trackID: track.id,
            name: "", parentID: parent?.id, dialect: parent?.dialect ?? dialectID(in: track)
        ), true)
    }

    private func addTrack(name: String, aliases: [String], kind: Track.Kind, useTemplate: Bool) throws {
        let id = "user.\(UUID().uuidString.lowercased())"
        try write { knowledge in
            guard knowledge.catalog.track(named: name) == nil else {
                throw DataStoreError.invalidKnowledge("已经有同名清单。")
            }
            knowledge.catalog.tracks.append(Track(id: id, name: name, kind: kind, aliases: aliases))
            if useTemplate {
                let template = knowledge.catalog.topics.filter { $0.trackID == "general" }
                knowledge.catalog.topics += template.map { topic in
                    Topic(
                        id: "\(id).\(topic.id)", trackID: id, name: topic.name,
                        aliases: topic.aliases, conceptID: topic.conceptID,
                        parentID: topic.parentID.map { "\(id).\($0)" },
                        isBasic: topic.isBasic
                    )
                }
            }
        }
        selectedPage = .track(id)
    }

    private func removeTrack(_ track: Track) throws {
        try write { knowledge in
            let id = track.id
            let removed = Set(knowledge.catalog.topics.filter { $0.trackID == id }.map(\.id))
            knowledge.catalog.tracks.removeAll { $0.id == id }
            knowledge.catalog.topics.removeAll { $0.trackID == id }
            knowledge.catalog.inheritanceRules.removeAll { $0.sourceTrackID == id || $0.targetTrackID == id }
            knowledge.mastery.removeAll { removed.contains($0.topicID) }
            knowledge.reviews.removeAll { removed.contains($0.topicID) }
            knowledge.learner.primaryTrackIDs.removeAll { $0 == id }
            knowledge.learner.enabledFrameworkIDs.removeAll { $0 == id }
            for index in knowledge.syncGroups.indices { knowledge.syncGroups[index].trackIDs.remove(id) }
            knowledge.syncGroups.removeAll { $0.trackIDs.isEmpty }
        }
    }

    private func isLearned(_ id: String) -> Bool {
        switch mastery[id]?.state {
        case .directMastered, .synchronized, .inherited: true
        case .unknown, .overrideUnmastered, .understood, .familiar, nil: false
        }
    }

    private func requestMastery(_ topics: [Topic], state: MasteryRecord.State?) {
        guard !topics.isEmpty else { return }
        if topics.count == 1 {
            perform { try saveMastery(topics, state: state) }
        } else {
            sheet = .batch(MasteryBatch(topics: topics, state: state))
        }
    }

    private func saveMastery(_ topics: [Topic], state: MasteryRecord.State?) throws {
        try store.setMastery(topicIDs: topics.map(\.id), state: state)
        model.knowledge = try store.knowledge()
    }

    private func write(metadataOnly: Bool = false, _ change: (inout KnowledgeData) throws -> Void) throws {
        var knowledge = try store.knowledge()
        try change(&knowledge)
        if metadataOnly { try store.saveKnowledgeMetadata(knowledge) }
        else { try store.saveKnowledge(knowledge) }
        model.knowledge = knowledge
    }

    private func load(_ knowledge: KnowledgeData) throws {
        guard knowledge != library else { return }
        mastery = try knowledge.resolver().resolve()
        library = knowledge
        if case .track = selectedPage, selectedTrack == nil {
            selectedPage = knowledge.catalog.tracks.first.map { .track($0.id) }
        }
    }

    private func perform(_ action: () throws -> Void) {
        do { try action() } catch { errorMessage = error.localizedDescription }
    }

    private func dialectID(in track: Track) -> String? { track.id == "c-cpp" ? dialect.idValue : nil }

    private func trackName(_ id: String) -> String {
        library.catalog.tracks.first { $0.id == id }?.name ?? id
    }

    private func topicPathLabel(_ id: String) -> String {
        guard let topic = library.catalog.topics.first(where: { $0.id == id }) else { return id }
        return "\(trackName(topic.trackID)) · \(topic.name)"
    }

    private func latestReviewLabel(_ id: String) -> String {
        guard let date = library.reviews.first(where: { $0.topicID == id })?.reviewedAt else { return "" }
        return " · \(date.formatted(.dateTime.month().day())) 已复习"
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
        case preferences
        case rules
        case addTrack(Track.Kind)
        case editTopic(Topic, Bool)
        case batch(MasteryBatch)
        case review(ReviewInfo)

        var id: String {
            switch self {
            case .preferences: "preferences"
            case .rules: "rules"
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
