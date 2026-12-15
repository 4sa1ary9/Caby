import Foundation

public struct LearnerProfile: Codable, Equatable, Sendable {
    public var role: String?
    public var tags: [String] = []
    public var primaryTrackIDs: [String] = []
    public var enabledFrameworkIDs: [String] = []

    public init() {}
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
}

public struct KnowledgeData: Codable, Equatable, Sendable {
    public var catalog: Curriculum
    public var learner: LearnerProfile
    public var teachingLanguage = "简体中文"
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

    public mutating func applyOnboardingChoices(
        _ choices: LearnerProfile, mastered: Set<String>, from initial: KnowledgeData
    ) {
        if choices.role != initial.learner.role { learner.role = choices.role }
        if choices.tags != initial.learner.tags { learner.tags = choices.tags }

        let trackIDs = catalog.tracks.map(\.id)
        func merge(_ selected: [String], starting: [String], current: [String]) -> [String] {
            let before = Set(starting)
            let after = Set(selected)
            guard before != after else { return current }
            let merged = Set(current).subtracting(before.subtracting(after)).union(after.subtracting(before))
            return trackIDs.filter(merged.contains)
        }
        learner.primaryTrackIDs = merge(
            choices.primaryTrackIDs, starting: initial.learner.primaryTrackIDs, current: learner.primaryTrackIDs
        )
        learner.enabledFrameworkIDs = merge(
            choices.enabledFrameworkIDs, starting: initial.learner.enabledFrameworkIDs, current: learner.enabledFrameworkIDs
        )

        let previouslyMastered = Set(initial.mastery.filter { $0.state == .directMastered }.map(\.topicID))
        let added = mastered.subtracting(previouslyMastered).intersection(catalog.topics.map(\.id))
        let removed = previouslyMastered.subtracting(mastered)
        mastery.removeAll { added.contains($0.topicID) || ($0.state == .directMastered && removed.contains($0.topicID)) }
        mastery += added.sorted().map { .init(topicID: $0, state: .directMastered) }
    }

    /// 新建清单；`copyingTemplate` 时复制通用清单的全部知识点。
    public mutating func addTrack(_ track: Track, copyingTemplate: Bool) throws {
        guard catalog.track(named: track.name) == nil else {
            throw DataStoreError.invalidKnowledge("已经有同名清单。")
        }
        catalog.tracks.append(track)
        if copyingTemplate { catalog.topics += catalog.templateTopics(for: track.id) }
    }

    /// 删除清单，同时清掉它的知识点、相关继承规则、掌握与复习记录、学习画像引用和同步组成员。
    public mutating func removeTrack(_ id: String) {
        let removed = Set(catalog.topics.filter { $0.trackID == id }.map(\.id))
        catalog.tracks.removeAll { $0.id == id }
        catalog.topics.removeAll { $0.trackID == id }
        catalog.inheritanceRules.removeAll { $0.sourceTrackID == id || $0.targetTrackID == id }
        mastery.removeAll { removed.contains($0.topicID) }
        reviews.removeAll { removed.contains($0.topicID) }
        learner.primaryTrackIDs.removeAll { $0 == id }
        learner.enabledFrameworkIDs.removeAll { $0 == id }
        for index in syncGroups.indices { syncGroups[index].trackIDs.remove(id) }
        syncGroups.removeAll { $0.trackIDs.isEmpty }
    }

    /// 新增或替换知识点；同一清单里名称或别名不能指向另一个知识点。
    public mutating func upsertTopic(_ topic: Topic) throws {
        if let existing = catalog.topic(named: topic.name, trackID: topic.trackID), existing.id != topic.id {
            throw DataStoreError.invalidKnowledge("此清单已有同名知识点。")
        }
        if let index = catalog.topics.firstIndex(where: { $0.id == topic.id }) {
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
            catalog: catalog, records: mastery, rules: catalog.inheritanceRules,
            syncGroups: syncGroups, syncEnabled: syncEnabled
        )
    }
}

public struct DeviceSettings: Codable, Equatable, Sendable {
    public static let defaultSidebarWidth = 325.0

    public var onboardingCompleted = false
    public var defaultMode: TeachingMode = .logicAndSyntax
    public var lessonLayout: LessonLayout = .cards
    public var showsTopicsInSidebar = false
    public var sidebarWidth = defaultSidebarWidth
    public var panelPinned = false
    public var activeProfileID: UUID?
    public var readsContext = false
    public var showsSelectionIcon = false
    public var historyEnabled = true
    public var historyLimit = 100
    public var cacheEnabled = true
    public var theme: Theme = .system
    public var windowFrame: String?
    public var shortcuts: [String: String] = [:]

    public enum LessonLayout: String, Codable, Sendable {
        case overview, cards
    }

    public enum Theme: String, Codable, CaseIterable, Sendable {
        case system, light, dark
    }

    public init() {}

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        onboardingCompleted = try values.decode(Bool.self, forKey: .onboardingCompleted)
        defaultMode = try values.decode(TeachingMode.self, forKey: .defaultMode)
        lessonLayout = try values.decodeIfPresent(LessonLayout.self, forKey: .lessonLayout) ?? .cards
        showsTopicsInSidebar = try values.decodeIfPresent(Bool.self, forKey: .showsTopicsInSidebar) ?? false
        sidebarWidth = try values.decodeIfPresent(Double.self, forKey: .sidebarWidth) ?? Self.defaultSidebarWidth
        panelPinned = try values.decodeIfPresent(Bool.self, forKey: .panelPinned) ?? false
        activeProfileID = try values.decodeIfPresent(UUID.self, forKey: .activeProfileID)
        readsContext = try values.decode(Bool.self, forKey: .readsContext)
        showsSelectionIcon = try values.decode(Bool.self, forKey: .showsSelectionIcon)
        historyEnabled = try values.decode(Bool.self, forKey: .historyEnabled)
        historyLimit = try values.decode(Int.self, forKey: .historyLimit)
        cacheEnabled = try values.decode(Bool.self, forKey: .cacheEnabled)
        theme = try values.decode(Theme.self, forKey: .theme)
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
