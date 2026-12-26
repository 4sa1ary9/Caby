import Foundation

public struct LearnerProfile: Codable, Equatable, Sendable {
    public var role: String?
    public var tags: [String] = []
    public var primaryTrackIDs: [String] = []
    public var enabledFrameworkIDs: [String] = []

    public init() {}

    package var tagText: String { tags.joined(separator: "、") }

    package mutating func updateIdentity(role input: String, tags text: String) {
        if input != (role ?? "") {
            let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
            role = value.isEmpty ? nil : value
        }
        guard text != tagText else { return }
        var seen = Set<String>()
        tags = text.split { $0.isNewline || "、，,".contains($0) }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }
}

/// 首次引导中收集的选择；完成时由 `KnowledgeData.applyOnboarding(_:)` 一次合并进知识库。
public struct OnboardingDraft: Sendable {
    /// 引导开始时的知识库快照，加上引导中新增的语言清单。
    public private(set) var knowledge: KnowledgeData
    public private(set) var addedTrackIDs: Set<String> = []
    public var role: String
    public var tags: String
    public var trackIDs: Set<String>
    public var frameworkIDs: Set<String>
    public var masteredIDs: Set<String>
    /// 取消勾选的继承建议，键见 `ruleID(_:)`。
    public var disabledRules: Set<String> = []

    public init(_ knowledge: KnowledgeData) {
        self.knowledge = knowledge
        role = knowledge.learner.role ?? ""
        tags = knowledge.learner.tagText
        trackIDs = Set(knowledge.learner.primaryTrackIDs)
        frameworkIDs = Set(knowledge.learner.enabledFrameworkIDs)
        masteredIDs = Set(knowledge.mastery.filter { $0.state == .directMastered }.map(\.topicID))
    }

    /// 添加并勾选自定义语言；同名清单已存在时只勾选它。
    public mutating func addLanguage(named name: String) throws {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        if let existing = knowledge.catalog.track(named: name) {
            trackIDs.insert(existing.id)
        } else {
            let id = try knowledge.addTrack(name: name, copyingTemplate: true)
            addedTrackIDs.insert(id)
            trackIDs.insert(id)
        }
    }

    public static func ruleID(_ rule: InheritanceRule) -> String {
        // 引导草稿沿用字符串键，导入的清单 ID 可能包含分隔符。
        [rule.id.source, rule.id.target].map {
            $0.replacing("%", with: "%25").replacing("/", with: "%2F")
        }.joined(separator: "/")
    }
}

public struct ReviewRecord: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var topicID: String
    public var reviewedAt: Date

    public init(topicID: String, reviewedAt: Date = .now) {
        id = UUID()
        self.topicID = topicID
        self.reviewedAt = reviewedAt
    }

    static func newestFirst(_ lhs: Self, _ rhs: Self) -> Bool {
        lhs.reviewedAt == rhs.reviewedAt ? lhs.id < rhs.id : lhs.reviewedAt > rhs.reviewedAt
    }
}

public struct KnowledgeData: Codable, Equatable, Sendable {
    public var catalog: Curriculum
    public var learner: LearnerProfile
    public static let defaultTeachingLanguage = "简体中文"
    public var teachingLanguage = Self.defaultTeachingLanguage
    public var keepsEnglishTerms = true
    public var inheritancePolicy: InheritancePolicy = .briefSyntax
    public var mastery: [MasteryRecord] = []
    public var syncGroups: [ConceptSyncGroup] = []
    public var syncEnabled = false
    public var reviews: [ReviewRecord] = []

    public init(catalog: Curriculum, learner: LearnerProfile = .init()) {
        self.catalog = catalog
        self.learner = learner
    }

    package var effectiveTeachingLanguage: String {
        let language = teachingLanguage.trimmingCharacters(in: .whitespacesAndNewlines)
        return language.isEmpty ? Self.defaultTeachingLanguage : language
    }

    /// 把首次引导的选择合并进当前知识库。以引导开始时的快照为基准三方合并：
    /// 只改用户在引导中改过的项，引导期间在别处做的修改保留。
    public mutating func applyOnboarding(_ draft: OnboardingDraft) {
        let initial = draft.knowledge
        let newTracks = draft.addedTrackIDs.subtracting(catalog.tracks.map(\.id))
        catalog.tracks += initial.catalog.tracks.filter { newTracks.contains($0.id) }
        catalog.topics += initial.catalog.topics.filter { newTracks.contains($0.trackID) }

        var edited = initial.learner
        edited.updateIdentity(role: draft.role, tags: draft.tags)
        if edited.role != initial.learner.role { learner.role = edited.role }
        if edited.tags != initial.learner.tags { learner.tags = edited.tags }

        let trackIDs = catalog.tracks.map(\.id)
        func merge(_ selected: [String], starting: [String], current: [String]) -> [String] {
            let before = Set(starting)
            let after = Set(selected)
            guard before != after else { return current }
            let merged = Set(current).subtracting(before.subtracting(after)).union(after.subtracting(before))
            return trackIDs.filter(merged.contains)
        }
        let draftTrackIDs = initial.catalog.tracks.map(\.id)
        learner.primaryTrackIDs = merge(
            draftTrackIDs.filter(draft.trackIDs.contains),
            starting: initial.learner.primaryTrackIDs, current: learner.primaryTrackIDs
        )
        learner.enabledFrameworkIDs = merge(
            draftTrackIDs.filter(draft.frameworkIDs.contains),
            starting: initial.learner.enabledFrameworkIDs, current: learner.enabledFrameworkIDs
        )

        let previouslyMastered = Set(initial.mastery.filter { $0.state == .directMastered }.map(\.topicID))
        let added = draft.masteredIDs.subtracting(previouslyMastered).intersection(catalog.topics.map(\.id))
        let removed = previouslyMastered.subtracting(draft.masteredIDs)
        mastery.removeAll { added.contains($0.topicID) || ($0.state == .directMastered && removed.contains($0.topicID)) }
        mastery += added.sorted().map { .init(topicID: $0, state: .directMastered) }

        for index in catalog.inheritanceRules.indices
        where draft.disabledRules.contains(OnboardingDraft.ruleID(catalog.inheritanceRules[index])) {
            catalog.inheritanceRules[index].isEnabled = false
        }
    }

    /// 新建用户清单并返回它的 ID；`copyingTemplate` 时复制通用清单的全部知识点。
    public mutating func addTrack(
        name: String, kind: Track.Kind = .language, aliases: [String] = [], copyingTemplate: Bool
    ) throws -> String {
        if let used = ([name] + aliases).first(where: { !catalog.matchingTracks(named: $0).isEmpty }) {
            throw DataStoreError.invalidKnowledge("已有清单使用名称或别名「\(used)」。")
        }
        let id = "user.\(UUID().uuidString.lowercased())"
        catalog.tracks.append(Track(id: id, name: name, kind: kind, aliases: aliases))
        if copyingTemplate { catalog.topics += catalog.templateTopics(for: id) }
        return id
    }

    /// 删除清单，同时清掉它的知识点、相关继承规则、掌握与复习记录、学习画像引用和同步组成员。
    public mutating func removeTrack(_ id: String) {
        let removed = Set(catalog.topics.filter { $0.trackID == id }.map(\.id))
        catalog.tracks.removeAll { $0.id == id }
        removeTopics(removed)
        catalog.inheritanceRules.removeAll { $0.sourceTrackID == id || $0.targetTrackID == id }
        learner.primaryTrackIDs.removeAll { $0 == id }
        learner.enabledFrameworkIDs.removeAll { $0 == id }
        for index in syncGroups.indices { syncGroups[index].trackIDs.remove(id) }
        var seen: Set<ConceptSyncGroup> = []
        syncGroups.removeAll { $0.trackIDs.isEmpty || !seen.insert($0).inserted }
    }

    /// 删除知识点及其全部子项，同时清掉它们的掌握与复习记录。
    public mutating func removeTopic(_ id: String) {
        removeTopics(Set(catalog.topicsForBatch(topicID: id).map(\.id)))
    }

    private mutating func removeTopics(_ removed: Set<String>) {
        catalog.topics.removeAll { removed.contains($0.id) }
        mastery.removeAll { removed.contains($0.topicID) }
        reviews.removeAll { removed.contains($0.topicID) }
    }

    /// 候选编号只在本次回答内有效。名称和别名必须指向同一条本地记录。
    package mutating func collect(_ candidate: DiscoveredTopic, fallbackTrackID: String, learned: Bool) throws {
        let tracks = catalog.matchingTracks(named: candidate.track)
        guard tracks.count <= 1 else { throw DataStoreError.invalidKnowledge("候选名称对应多个清单，未收录。") }
        let trackID = tracks.first?.id ?? fallbackTrackID
        guard catalog.tracks.contains(where: { $0.id == trackID }) else {
            throw DataStoreError.invalidKnowledge("对应的清单已不存在，未收录。")
        }
        let matches = catalog.matchingTopics(named: [candidate.name] + candidate.aliases, trackID: trackID)
        guard matches.count <= 1 else {
            throw DataStoreError.invalidKnowledge("「\(candidate.name)」的名称和别名对应多个知识点，未收录。")
        }
        let topic = matches.first ?? Topic(trackID: trackID, name: candidate.name, aliases: candidate.aliases)
        if matches.isEmpty { try upsertTopic(topic) }
        if learned { setMastery(.directMastered, for: [topic.id]) }
    }

    /// 新增或替换知识点；同一清单里名称或别名不能指向另一个知识点。
    public mutating func upsertTopic(_ topic: Topic) throws {
        let index = catalog.topics.firstIndex { $0.id == topic.id }
        let matches = catalog.matchingTopics(
            named: [topic.name] + topic.aliases, trackID: topic.trackID, replacing: index.map { catalog.topics[$0] }
        )
        if let existing = matches.first(where: { $0.id != topic.id }) {
            throw DataStoreError.invalidKnowledge("名称或别名已被此清单的「\(existing.name)」使用。")
        }
        if let index {
            catalog.topics[index] = topic
        } else {
            catalog.topics.append(topic)
        }
    }

    /// 设定这些知识点的掌握记录；`nil` 删除记录、恢复自动推导。记录顺序由 `DataStore` 保存时统一。
    public mutating func setMastery(_ state: MasteryRecord.State?, for topicIDs: some Sequence<String>) {
        let ids = Set(topicIDs)
        mastery.removeAll { ids.contains($0.topicID) && $0.state != state }
        guard let state else { return }
        mastery += ids.subtracting(mastery.lazy.map(\.topicID)).map { MasteryRecord(topicID: $0, state: state) }
    }

    public mutating func recordReview(of topicID: String) {
        reviews.insert(ReviewRecord(topicID: topicID), at: 0)
    }

    /// 熟悉度按钮当前选中的档位。
    public func selectedFamiliarity(_ resolved: ResolvedMastery?) -> MasteryRecord.State? {
        resolved?.selectedFamiliarity(policy: inheritancePolicy)
    }

    /// 点击熟悉度按钮：新档位直接选中，再点当前档位退回上一档；
    /// 从「已读懂」退回时若仍有同步或继承的掌握，记为「设为未掌握」以免被自动推导重新点亮。
    /// 返回点击前选中的档位。
    @discardableResult
    public mutating func selectFamiliarity(_ clicked: MasteryRecord.State, for topicID: String) throws -> MasteryRecord.State? {
        let resolver = resolver()
        let current = selectedFamiliarity(try resolver.resolve()[topicID])
        let hasAutomaticMastery = try clicked == .understood && current == .understood
            && resolver.hasAutomaticMastery(for: topicID)
        setMastery(clicked.afterClick(current: current, hasAutomaticMastery: hasAutomaticMastery), for: [topicID])
        return current
    }

    public func resolver() -> MasteryResolver {
        MasteryResolver(
            catalog: catalog, records: mastery,
            syncGroups: syncGroups, syncEnabled: syncEnabled
        )
    }
}

public struct DeviceSettings: Codable, Equatable, Sendable {
    public static let defaultSidebarWidth = 325.0

    public var onboardingCompleted = false
    public var defaultMode: TeachingMode = .logicAndSyntax
    public var lessonLayout: LessonLayout = .cards
    public var resultHeight: Double?
    public var readingSize: ReadingSize = .standard
    public var showsTopicsInSidebar = false
    public var sidebarWidth = defaultSidebarWidth
    public var panelPinned = false
    public var activeProfileID: UUID?
    /// 同时用于翻译的服务；为空时沿用教学服务。
    public var translationProfileIDs: [UUID] = []
    public var collapsedTranslationProfileIDs: [UUID] = []
    public var translationTarget: String?
    public var showsTranslationLanguageBar = true
    public var showsSelectionTranslationInput = true
    public var showsScreenshotTranslationInput = true
    /// 划词、截图与截图识字的翻译浮窗位置。
    public var translationPlacement: PanelPlacement = .mouse
    public var inputTranslationPlacement: PanelPlacement = .mouse
    public var translationPanelFrame: String?
    public var stripsCommentMarkers = true
    public var translationPresets: [TranslationPreset] = [.translate, .polish]
    /// 各翻译服务使用的预设，键为服务 ID；未指定或预设已删除时用「翻译」。
    public var translationPresetIDs: [String: UUID] = [:]
    public var copiesFirstTranslation = false
    public var readsContext = false
    public var showsSelectionIcon = false
    public var historyEnabled = true
    public var historyLimit = 100
    public var cacheEnabled = true
    public var theme: Theme = .system
    public var appIcon: AppIcon = .cabbage
    public var menuBarIcon: MenuBarIcon = .cabbage
    public var windowFrame: String?
    public var shortcuts: [String: String] = [:]

    /// 按服务列表顺序返回可用的翻译服务。旧选择都已删除时沿用教学服务。
    public func translationProfiles(from profiles: [APIProfile]) -> [APIProfile] {
        let selected = profiles.filter { translationProfileIDs.contains($0.id) }
        return selected.isEmpty ? profiles.filter { $0.id == activeProfileID } : selected
    }

    /// 浮窗菜单只改启用状态，设置页同时指定折叠状态。
    public mutating func setTranslationProfile(_ id: UUID, enabled: Bool, current: [UUID], collapsed: Bool? = nil) {
        guard enabled || current != [id] else { return }
        translationProfileIDs = enabled ? (current.contains(id) ? current : current + [id]) : current.filter { $0 != id }
        if let collapsed { setTranslationCollapsed(collapsed, for: id) }
    }

    public func translationPreset(for profileID: UUID) -> TranslationPreset {
        translationPresets.first { $0.id == translationPresetIDs[profileID.uuidString] } ?? .translate
    }

    public mutating func setTranslationCollapsed(_ collapsed: Bool, for id: UUID) {
        collapsedTranslationProfileIDs.removeAll { $0 == id }
        if collapsed { collapsedTranslationProfileIDs.append(id) }
    }

    public mutating func selectTranslationPreset(_ id: UUID, for profileID: UUID) {
        translationPresetIDs[profileID.uuidString] = id
    }

    public mutating func saveTranslationPreset(_ preset: TranslationPreset) {
        if let index = translationPresets.firstIndex(where: { $0.id == preset.id }) {
            translationPresets[index] = preset
        } else {
            translationPresets.append(preset)
        }
    }

    public mutating func removeTranslationPreset(_ id: UUID) {
        guard let index = translationPresets.firstIndex(where: { $0.id == id && $0.mode == .custom }) else { return }
        translationPresets.remove(at: index)
        translationPresetIDs = translationPresetIDs.filter { $0.value != id }
    }

    public enum LessonLayout: String, Codable, Sendable {
        case overview, cards
    }

    public enum ReadingSize: Int, Codable, CaseIterable, Sendable {
        case small, standard, large, extraLarge
    }

    public enum Theme: String, Codable, CaseIterable, Sendable {
        case system, light, dark
    }

    public enum PanelPlacement: String, Codable, CaseIterable, Sendable {
        case mouse, center, last
    }

    /// 程序坞图标；rawValue 对应打包生成的 AppIcon-<rawValue>.icns。
    public enum AppIcon: String, Codable, CaseIterable, Sendable {
        case cabbage, purple, night, code
    }

    public enum MenuBarIcon: String, Codable, CaseIterable, Sendable {
        case cabbage, solid, code
    }

    public init() {}

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        onboardingCompleted = try values.decode(Bool.self, forKey: .onboardingCompleted)
        defaultMode = try values.decode(TeachingMode.self, forKey: .defaultMode)
        lessonLayout = try values.decodeIfPresent(LessonLayout.self, forKey: .lessonLayout) ?? lessonLayout
        resultHeight = try values.decodeIfPresent(Double.self, forKey: .resultHeight)
        readingSize = try values.decodeIfPresent(ReadingSize.self, forKey: .readingSize) ?? readingSize
        showsTopicsInSidebar = try values.decodeIfPresent(Bool.self, forKey: .showsTopicsInSidebar) ?? showsTopicsInSidebar
        sidebarWidth = try values.decodeIfPresent(Double.self, forKey: .sidebarWidth) ?? sidebarWidth
        panelPinned = try values.decodeIfPresent(Bool.self, forKey: .panelPinned) ?? panelPinned
        activeProfileID = try values.decodeIfPresent(UUID.self, forKey: .activeProfileID)
        translationProfileIDs = try values.decodeIfPresent([UUID].self, forKey: .translationProfileIDs) ?? translationProfileIDs
        collapsedTranslationProfileIDs = try values.decodeIfPresent([UUID].self, forKey: .collapsedTranslationProfileIDs) ?? collapsedTranslationProfileIDs
        translationTarget = try values.decodeIfPresent(String.self, forKey: .translationTarget)
        showsTranslationLanguageBar = try values.decodeIfPresent(Bool.self, forKey: .showsTranslationLanguageBar) ?? showsTranslationLanguageBar
        showsSelectionTranslationInput = try values.decodeIfPresent(Bool.self, forKey: .showsSelectionTranslationInput) ?? showsSelectionTranslationInput
        showsScreenshotTranslationInput = try values.decodeIfPresent(Bool.self, forKey: .showsScreenshotTranslationInput) ?? showsScreenshotTranslationInput
        translationPlacement = try values.decodeIfPresent(PanelPlacement.self, forKey: .translationPlacement) ?? translationPlacement
        inputTranslationPlacement = try values.decodeIfPresent(PanelPlacement.self, forKey: .inputTranslationPlacement) ?? inputTranslationPlacement
        translationPanelFrame = try values.decodeIfPresent(String.self, forKey: .translationPanelFrame)
        stripsCommentMarkers = try values.decodeIfPresent(Bool.self, forKey: .stripsCommentMarkers) ?? stripsCommentMarkers
        translationPresets = try values.decodeIfPresent([TranslationPreset].self, forKey: .translationPresets) ?? translationPresets
        translationPresetIDs = try values.decodeIfPresent([String: UUID].self, forKey: .translationPresetIDs) ?? translationPresetIDs
        copiesFirstTranslation = try values.decodeIfPresent(Bool.self, forKey: .copiesFirstTranslation) ?? copiesFirstTranslation
        readsContext = try values.decode(Bool.self, forKey: .readsContext)
        showsSelectionIcon = try values.decode(Bool.self, forKey: .showsSelectionIcon)
        historyEnabled = try values.decode(Bool.self, forKey: .historyEnabled)
        historyLimit = try values.decode(Int.self, forKey: .historyLimit)
        cacheEnabled = try values.decode(Bool.self, forKey: .cacheEnabled)
        theme = try values.decode(Theme.self, forKey: .theme)
        appIcon = try values.decodeIfPresent(AppIcon.self, forKey: .appIcon) ?? appIcon
        menuBarIcon = try values.decodeIfPresent(MenuBarIcon.self, forKey: .menuBarIcon) ?? menuBarIcon
        windowFrame = try values.decodeIfPresent(String.self, forKey: .windowFrame)
        shortcuts = try values.decode([String: String].self, forKey: .shortcuts)
    }
}

public enum DataStoreError: LocalizedError {
    case sqlite(String)
    case unsupportedVersion(Int)
    case invalidKnowledge(String)

    public var errorDescription: String? {
        switch self {
        case let .sqlite(message): "无法读写 Caby 数据库。\(message)"
        case let .unsupportedVersion(version): "此版本的 Caby 无法打开版本 \(version) 的数据。"
        case let .invalidKnowledge(message): "知识库数据无效。\(message)"
        }
    }
}
