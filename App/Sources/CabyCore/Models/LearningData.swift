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
    public var lessonLayout: LessonLayout = .overview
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
        lessonLayout = try values.decodeIfPresent(LessonLayout.self, forKey: .lessonLayout) ?? .overview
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
