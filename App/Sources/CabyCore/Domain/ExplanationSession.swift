import Foundation

public struct ExplanationSession: Sendable {
    public let id: UUID
    public let source: SourceSnapshot
    public let detected: DetectedSnippet
    public let context: PromptContext?
    public let catalog: Curriculum
    private let learner: PromptLearner
    private let topics: [PromptTopic]
    private let familiarityByTopicID: [String: TeachingFamiliarity]
    private let teachingLanguage: String
    private let keepsEnglishTerms: Bool
    private let inheritancePolicy: InheritancePolicy

    public init(
        source: SourceSnapshot, knowledge: KnowledgeData, context: PromptContext? = nil,
        id: UUID = UUID(), languageHint: String? = nil
    ) throws {
        self.id = id
        self.source = source
        self.context = context
        catalog = knowledge.catalog
        detected = SnippetDetector.detect(
            source.text, fileExtension: source.documentURL?.pathExtension, languageHint: languageHint, curriculum: knowledge.catalog,
            enabledFrameworkIDs: knowledge.learner.enabledFrameworkIDs
        )
        let names = Dictionary(uniqueKeysWithValues: knowledge.catalog.tracks.map { ($0.id, $0.name) })
        learner = PromptLearner(
            role: knowledge.learner.role, tags: knowledge.learner.tags,
            primaryLanguages: knowledge.learner.primaryTrackIDs.compactMap { names[$0] }
        )
        teachingLanguage = knowledge.effectiveTeachingLanguage
        keepsEnglishTerms = knowledge.keepsEnglishTerms
        inheritancePolicy = knowledge.inheritancePolicy
        let mastery = try knowledge.resolver().resolve()
        let trackIDs = Set([detected.trackID] + detected.frameworkTrackIDs)
        topics = knowledge.catalog.topics.filter { trackIDs.contains($0.trackID) }.map {
            PromptTopic(topic: $0, familiarity: mastery[$0.id]?.teachingFamiliarity(policy: knowledge.inheritancePolicy) ?? .unlearned)
        }
        familiarityByTopicID = Dictionary(topics.map { ($0.id, $0.familiarity) }, uniquingKeysWith: { first, _ in first })
    }

    public func prompt(
        for sections: Set<TeachingSection>, forceExplainTopicIDs: Set<String> = [],
        followUp: TeachingFollowUp? = nil
    ) throws -> TeachingPrompt {
        try PromptBuilder.build(PromptInput(
            source: source.text, requestedSections: sections, language: detected.languageLabel,
            frameworks: detected.frameworkTrackIDs.compactMap { id in catalog.tracks.first(where: { $0.id == id })?.name },
            learner: learner, teachingLanguage: teachingLanguage, retainEnglishTerms: keepsEnglishTerms,
            topics: topics, forceExplainTopicIDs: forceExplainTopicIDs, authorizedContext: context, followUp: followUp
        ))
    }

    public func cacheKey(
        for partition: TeachingPartition, profile: APIProfile, forceExplainTopicIDs: Set<String> = [],
        followUp: TeachingFollowUp? = nil
    ) throws -> TeachingCacheKey {
        try preparePartition(
            partition, profile: profile, forceExplainTopicIDs: forceExplainTopicIDs, followUp: followUp
        ).key
    }

    func preparePartition(
        _ partition: TeachingPartition, profile: APIProfile, forceExplainTopicIDs: Set<String>,
        followUp: TeachingFollowUp?
    ) throws -> (prompt: TeachingPrompt, key: TeachingCacheKey) {
        let prompt = try prompt(for: partition.sections, forceExplainTopicIDs: forceExplainTopicIDs, followUp: followUp)
        let key = TeachingCacheKey(
            partition: partition, prompt: prompt, catalogVersion: catalog.version,
            inheritancePolicy: inheritancePolicy, profile: profile
        )
        return (prompt, key)
    }

    public func teachingDepth(for topicID: String) -> TeachingDepth? {
        teachingFamiliarity(for: topicID)?.depth
    }

    public func teachingFamiliarity(for topicID: String) -> TeachingFamiliarity? {
        familiarityByTopicID[topicID]
    }

    func applyingLessonBudget(to result: TeachingResult) -> TeachingResult {
        let lessons = result.lessons
        guard !lessons.isEmpty else { return result }
        let knownIDs = Set((result.topics?.matchedIDs ?? []) + lessons.map(\.id))
        let unlearned = knownIDs.filter { familiarityByTopicID[$0] == .unlearned }.count
        let remaining = max(0, PromptBuilder.defaultLessonBudget - unlearned)
        let understood = lessons.filter { familiarityByTopicID[$0.id] == .understood }.prefix(remaining)
        let familiar = lessons.filter { familiarityByTopicID[$0.id] == .familiar }.prefix(remaining - understood.count)
        // 同档保留模型排序，筛选后也保留原有的卡片展示顺序。
        let optionalIDs = Set(understood.map(\.id)).union(familiar.map(\.id))
        var filtered = result
        filtered.lessons = lessons.filter { familiarityByTopicID[$0.id] == .unlearned || optionalIDs.contains($0.id) }
        return filtered
    }
}
