import Foundation

public struct ExplanationSession: Sendable {
    public let id = UUID()
    public let source: SourceSnapshot
    public let detected: DetectedSnippet
    public let profile: APIProfile
    public let context: PromptContext?
    public let catalog: Curriculum
    private let learner: PromptLearner
    private let topics: [PromptTopic]
    private let teachingLanguage: String
    private let keepsEnglishTerms: Bool
    private let inheritancePolicy: InheritancePolicy

    public init(
        source: SourceSnapshot, knowledge: KnowledgeData, profile: APIProfile, context: PromptContext? = nil
    ) throws {
        self.source = source
        self.profile = profile
        self.context = context
        catalog = knowledge.catalog
        detected = SnippetDetector.detect(
            source.text, fileExtension: source.documentURL?.pathExtension, curriculum: knowledge.catalog
        )
        let names = Dictionary(uniqueKeysWithValues: knowledge.catalog.tracks.map { ($0.id, $0.name) })
        learner = PromptLearner(
            role: knowledge.learner.role, tags: knowledge.learner.tags,
            primaryLanguages: knowledge.learner.primaryTrackIDs.compactMap { names[$0] }
        )
        teachingLanguage = knowledge.teachingLanguage
        keepsEnglishTerms = knowledge.keepsEnglishTerms
        inheritancePolicy = knowledge.inheritancePolicy
        let mastery = try knowledge.resolver().resolve()
        let trackIDs = Set([detected.trackID] + detected.frameworkTrackIDs)
        topics = knowledge.catalog.topics.filter { trackIDs.contains($0.trackID) }.map {
            PromptTopic(topic: $0, depth: mastery[$0.id]?.teachingDepth(policy: knowledge.inheritancePolicy) ?? .full)
        }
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
        for partition: TeachingPartition, forceExplainTopicIDs: Set<String> = [],
        followUp: TeachingFollowUp? = nil
    ) throws -> TeachingCacheKey {
        TeachingCacheKey(
            partition: partition,
            prompt: try prompt(for: partition.sections, forceExplainTopicIDs: forceExplainTopicIDs, followUp: followUp),
            catalogVersion: catalog.version, inheritancePolicy: inheritancePolicy, profile: profile
        )
    }

    public func teachingDepth(for topicID: String) -> TeachingDepth? {
        topics.first { $0.id == topicID }?.depth
    }
}

extension TeachingMode {
    public var partitions: [TeachingPartition] {
        TeachingPartition.allCases.filter { $0 != .followup && $0.sections.isSubset(of: sections) }
    }
}

extension TeachingResult {
    public func partition(_ partition: TeachingPartition) -> Self? {
        guard partition.sections.isSubset(of: completedSections) else { return nil }
        return TeachingResult(
            overview: partition == .overview ? overview : nil,
            lessons: partition == .syntax ? lessons : [],
            topics: partition == .syntax ? topics : nil,
            warnings: warnings, followup: partition == .followup ? followup : nil,
            status: status, completedSections: partition.sections
        )
    }

    public mutating func merge(_ result: Self) {
        if let overview = result.overview { self.overview = overview }
        if result.completedSections.contains(.syntax) { lessons = result.lessons }
        if let topics = result.topics { self.topics = topics }
        if let warnings = result.warnings { self.warnings = warnings }
        if let followup = result.followup { self.followup = followup }
        markdownFallback = result.markdownFallback
        completedSections.formUnion(result.completedSections)
        status = result.status
    }
}
