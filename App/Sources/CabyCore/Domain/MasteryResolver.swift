import Foundation

public enum InheritancePolicy: String, Codable, Sendable {
    case skipAll
    case briefSyntax
}

public enum TeachingDepth: String, Codable, Sendable {
    case full
    case brief
    case skip
}

public enum TeachingFamiliarity: String, Codable, Sendable {
    case unlearned
    case understood
    case familiar
    case mastered

    var depth: TeachingDepth {
        switch self {
        case .unlearned, .understood: .full
        case .familiar: .brief
        case .mastered: .skip
        }
    }
}

public struct MasteryRecord: Codable, Equatable, Sendable {
    public enum State: String, Codable, Sendable {
        case understood
        case familiar
        case directMastered
        case overrideUnmastered

        public func afterClick(current: Self?, hasAutomaticMastery: Bool = false) -> Self? {
            guard self == current else { return self }
            switch self {
            case .directMastered: return .familiar
            case .familiar: return .understood
            case .understood: return hasAutomaticMastery ? .overrideUnmastered : nil
            case .overrideUnmastered: return self
            }
        }
    }

    public var topicID: String
    public var state: State

    public init(topicID: String, state: State) {
        self.topicID = topicID
        self.state = state
    }
}

public struct ConceptSyncGroup: Codable, Equatable, Sendable {
    public var conceptID: String
    public var trackIDs: Set<String>

    public init(conceptID: String, trackIDs: Set<String>) {
        self.conceptID = conceptID
        self.trackIDs = trackIDs
    }
}

public struct ResolvedMastery: Codable, Equatable, Sendable {
    public enum State: String, Codable, Sendable {
        case unknown
        case overrideUnmastered
        case understood
        case familiar
        case directMastered
        case synchronized
        case inherited
    }

    public struct Source: Codable, Hashable, Sendable {
        public enum Kind: String, Codable, Sendable {
            case direct
            case synchronized
            case inherited
        }

        public let kind: Kind
        public let topicIDs: [String]
    }

    public let state: State
    public let sources: [Source]
    public let hasIdenticalSyntax: Bool

    public func selectedFamiliarity(policy: InheritancePolicy) -> MasteryRecord.State? {
        switch state {
        case .understood: return .understood
        case .familiar: return .familiar
        case .directMastered: return .directMastered
        case .synchronized, .inherited: return teachingDepth(policy: policy) == .skip ? .directMastered : nil
        case .unknown, .overrideUnmastered: return nil
        }
    }

    public func teachingDepth(policy: InheritancePolicy = .briefSyntax) -> TeachingDepth {
        teachingFamiliarity(policy: policy).depth
    }

    public func teachingFamiliarity(policy: InheritancePolicy = .briefSyntax) -> TeachingFamiliarity {
        switch state {
        case .unknown, .overrideUnmastered: .unlearned
        case .understood: .understood
        case .familiar: .familiar
        case .directMastered: .mastered
        case .synchronized, .inherited: policy == .skipAll || hasIdenticalSyntax ? .mastered : .familiar
        }
    }
}

public struct MasteryResolver: Sendable {
    public enum RuleError: LocalizedError, Equatable, Sendable {
        case invalidTrack(String)
        case invalidConcept(String)
        case inheritanceCycle
        case syncConflict(String)

        public var errorDescription: String? {
            switch self {
            case let .invalidTrack(id): "规则引用了不存在或不参与语言继承的清单（\(id)）。"
            case let .invalidConcept(id): "规则引用了不存在的概念（\(id)）。"
            case .inheritanceCycle: "启用的单向继承规则会形成环路。"
            case let .syncConflict(id): "通用同步与单向继承在概念 \(id) 上形成环路。"
            }
        }
    }

    public let catalog: Curriculum
    public let records: [MasteryRecord]
    public let rules: [InheritanceRule]
    public let syncGroups: [ConceptSyncGroup]
    public let syncEnabled: Bool

    public init(
        catalog: Curriculum,
        records: [MasteryRecord] = [],
        rules: [InheritanceRule]? = nil,
        syncGroups: [ConceptSyncGroup] = [],
        syncEnabled: Bool = false
    ) {
        self.catalog = catalog
        self.records = records
        self.rules = rules ?? catalog.inheritanceRules
        self.syncGroups = syncGroups
        self.syncEnabled = syncEnabled
    }

    public func validate() throws {
        _ = try validatedRules()
    }

    private struct ValidatedRules {
        let eligibleTrackIDs: Set<String>
        let enabledRules: [InheritanceRule]
        let groupsByConcept: [String: [ConceptSyncGroup]]
    }

    private func validatedRules() throws -> ValidatedRules {
        let eligibleTrackIDs = Set(catalog.tracks.lazy.filter { $0.kind != .framework }.map(\.id))
        let conceptIDs = Set(catalog.concepts.lazy.map(\.id)).union(catalog.topics.lazy.compactMap(\.conceptID))
        for id in rules.flatMap({ [$0.sourceTrackID, $0.targetTrackID] }).sorted()
            where !eligibleTrackIDs.contains(id) {
            throw RuleError.invalidTrack(id)
        }
        for id in rules.flatMap(\.allowedConceptIDs).sorted() where !conceptIDs.contains(id) {
            throw RuleError.invalidConcept(id)
        }
        for group in syncGroups {
            guard conceptIDs.contains(group.conceptID) else {
                throw RuleError.invalidConcept(group.conceptID)
            }
            if let id = group.trackIDs.subtracting(eligibleTrackIDs).sorted().first {
                throw RuleError.invalidTrack(id)
            }
        }

        let enabledRules = rules.filter(\.isEnabled)
        if Self.hasCycle(enabledRules.map { ($0.sourceTrackID, $0.targetTrackID) }) {
            throw RuleError.inheritanceCycle
        }
        let groupsByConcept = Dictionary(grouping: syncEnabled ? syncGroups : [], by: \.conceptID)
        let validated = ValidatedRules(
            eligibleTrackIDs: eligibleTrackIDs, enabledRules: enabledRules, groupsByConcept: groupsByConcept
        )
        guard !groupsByConcept.isEmpty else { return validated }
        var tracksByConcept: [String: Set<String>] = [:]
        for topic in catalog.topics {
            if let conceptID = topic.conceptID, groupsByConcept[conceptID] != nil {
                tracksByConcept[conceptID, default: []].insert(topic.trackID)
            }
        }
        for conceptID in groupsByConcept.keys.sorted() {
            let mappedTracks = tracksByConcept[conceptID, default: []]
            var representatives: [String: String] = [:]
            for group in groupsByConcept[conceptID, default: []] {
                let tracks = group.trackIDs.intersection(mappedTracks).sorted()
                guard let first = tracks.first else { continue }
                let representative = representatives[first, default: first]
                let joined = Set(tracks.map { representatives[$0, default: $0] })
                for (track, current) in representatives where joined.contains(current) {
                    representatives[track] = representative
                }
                for track in tracks {
                    representatives[track] = representative
                }
            }
            let edges = enabledRules.compactMap { rule -> (String, String)? in
                guard rule.allowedConceptIDs.contains(conceptID),
                      mappedTracks.contains(rule.sourceTrackID), mappedTracks.contains(rule.targetTrackID)
                else { return nil }
                return (
                    representatives[rule.sourceTrackID, default: rule.sourceTrackID],
                    representatives[rule.targetTrackID, default: rule.targetTrackID]
                )
            }
            if Self.hasCycle(edges) {
                throw RuleError.syncConflict(conceptID)
            }
        }
        return validated
    }

    public func resolve() throws -> [String: ResolvedMastery] {
        let rules = try validatedRules()
        let topicsByID = indexedTopics()
        let explicit = explicitStates()
        var paths: [String: Set<ResolvedMastery.Source>] = [:]
        propagate(rules, topicsByID: topicsByID, explicit: explicit, paths: &paths)

        return topicsByID.mapValues { topic in
            let sources = paths[topic.id, default: []].sorted { left, right in
                if left.kind != right.kind { return left.kind.rawValue < right.kind.rawValue }
                return left.topicIDs.lexicographicallyPrecedes(right.topicIDs)
            }
            let state: ResolvedMastery.State
            switch explicit[topic.id] {
            case .overrideUnmastered:
                state = .overrideUnmastered
            case .understood:
                state = .understood
            case .familiar:
                state = .familiar
            case .directMastered:
                state = .directMastered
            case nil:
                if sources.contains(where: { $0.kind == .synchronized }) {
                    state = .synchronized
                } else {
                    state = sources.isEmpty ? .unknown : .inherited
                }
            }
            return ResolvedMastery(
                state: state,
                sources: sources,
                hasIdenticalSyntax: topic.conceptID.map(AgnosticConcept.identicalSyntaxIDs.contains) ?? false
            )
        }
    }

    /// Reports whether a sync or inheritance path reaches the topic after ignoring its explicit records.
    public func hasAutomaticMastery(for topicID: String) throws -> Bool {
        let rules = try validatedRules()
        let topicsByID = indexedTopics()
        guard topicsByID[topicID] != nil else { return false }
        var paths: [String: Set<ResolvedMastery.Source>] = [:]
        return propagate(rules, topicsByID: topicsByID, explicit: explicitStates(excluding: topicID),
                         paths: &paths, stoppingAt: topicID)
    }

    private func indexedTopics() -> [String: Topic] {
        Dictionary(catalog.topics.lazy.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    private func explicitStates(excluding topicID: String? = nil) -> [String: MasteryRecord.State] {
        Dictionary(records.lazy.filter { $0.topicID != topicID }.map { ($0.topicID, $0.state) },
                   uniquingKeysWith: { first, second in first == .overrideUnmastered ? first : second })
    }

    @discardableResult
    private func propagate(
        _ rules: ValidatedRules, topicsByID: [String: Topic], explicit: [String: MasteryRecord.State],
        paths: inout [String: Set<ResolvedMastery.Source>], stoppingAt targetID: String? = nil
    ) -> Bool {
        var topicIDsByConceptAndTrack: [String: [String: [String]]] = [:]
        for topic in catalog.topics {
            if let conceptID = topic.conceptID, rules.eligibleTrackIDs.contains(topic.trackID) {
                topicIDsByConceptAndTrack[conceptID, default: [:]][topic.trackID, default: []].append(topic.id)
            }
        }
        let rulesBySource = Dictionary(grouping: rules.enabledRules, by: \.sourceTrackID)
        var pending: [(topicID: String, source: ResolvedMastery.Source?)] = []
        var visited: Set<String> = []

        func visit(
            _ topicID: String, kind: ResolvedMastery.Source.Kind, prefix: @autoclosure () -> [String] = []
        ) -> Bool {
            if let state = explicit[topicID], state != .directMastered { return false }
            if let targetID {
                if topicID == targetID { return true }
                if visited.insert(topicID).inserted { pending.append((topicID, nil)) }
            } else {
                let source = ResolvedMastery.Source(kind: kind, topicIDs: prefix() + [topicID])
                if paths[topicID, default: []].insert(source).inserted { pending.append((topicID, source)) }
            }
            return false
        }

        for topic in catalog.topics where explicit[topic.id] == .directMastered {
            _ = visit(topic.id, kind: .direct)
            guard let conceptID = topic.conceptID, rules.eligibleTrackIDs.contains(topic.trackID) else { continue }
            for group in rules.groupsByConcept[conceptID, default: []] where group.trackIDs.contains(topic.trackID) {
                for trackID in group.trackIDs where trackID != topic.trackID {
                    for match in topicIDsByConceptAndTrack[conceptID]?[trackID] ?? [] {
                        if visit(match, kind: .synchronized, prefix: [topic.id]) { return true }
                    }
                }
            }
        }

        while let next = pending.popLast() {
            guard let topic = topicsByID[next.topicID], let conceptID = topic.conceptID,
                  rules.eligibleTrackIDs.contains(topic.trackID) else { continue }
            for rule in rulesBySource[topic.trackID, default: []] where rule.allowedConceptIDs.contains(conceptID) {
                for match in topicIDsByConceptAndTrack[conceptID]?[rule.targetTrackID] ?? [] {
                    if visit(match, kind: .inherited, prefix: next.source?.topicIDs ?? []) { return true }
                }
            }
        }
        return false
    }

    private static func hasCycle(_ edges: [(String, String)]) -> Bool {
        let outgoing = Dictionary(grouping: edges, by: { $0.0 })
        var incoming: [String: Int] = [:]
        for (source, target) in edges {
            incoming[source, default: 0] += 0
            incoming[target, default: 0] += 1
        }
        var roots = incoming.keys.filter { incoming[$0] == 0 }
        var remaining = incoming.count
        while let root = roots.popLast() {
            remaining -= 1
            for (_, target) in outgoing[root, default: []] {
                incoming[target, default: 0] -= 1
                if incoming[target] == 0 {
                    roots.append(target)
                }
            }
        }
        return remaining > 0
    }
}
