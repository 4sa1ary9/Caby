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

    public func resolver() -> MasteryResolver {
        MasteryResolver(
            catalog: catalog, records: mastery, rules: catalog.inheritanceRules,
            syncGroups: syncGroups, syncEnabled: syncEnabled
        )
    }
}

public struct DeviceSettings: Codable, Equatable, Sendable {
    public var onboardingCompleted = false
    public var defaultMode: TeachingMode = .logicAndSyntax
    public var activeProfileID: UUID?
    public var readsContext = false
    public var showsSelectionIcon = false
    public var historyEnabled = true
    public var historyLimit = 100
    public var cacheEnabled = true
    public var theme: Theme = .system
    public var windowFrame: String?
    public var shortcuts: [String: String] = [:]

    public enum Theme: String, Codable, CaseIterable, Sendable {
        case system, light, dark
    }

    public init() {}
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
