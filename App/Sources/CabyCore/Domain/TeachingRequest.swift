import Foundation

public enum TeachingRequest {
    public enum Kind: Equatable, Sendable {
        case teaching(partitions: [TeachingPartition], bypassCache: Bool = false)
        case followUp(TeachingFollowUp)
        case expand(topicID: String)
    }

    public enum Update: Equatable, Sendable {
        case cached(TeachingResult)
        case preview(TeachingResult)
        case committed(TeachingResult)
        case cacheMessage(String)
    }

    public struct Outcome: Equatable, Sendable {
        public let result: TeachingResult
        public let cacheMessage: String?

        public init(result: TeachingResult, cacheMessage: String? = nil) {
            self.result = result
            self.cacheMessage = cacheMessage
        }
    }
}

extension ExplanationSession {
    public func fulfill(
        _ kind: TeachingRequest.Kind,
        profile: APIProfile,
        apiKey: String?,
        store: DataStore,
        client: LLMClient,
        cacheEnabled: Bool,
        isolation: isolated (any Actor)? = #isolation,
        onUpdate: (TeachingRequest.Update) -> Void = { _ in }
    ) async throws -> TeachingRequest.Outcome {
        try Task.checkCancellation()

        let partitions: [TeachingPartition]
        let force: Set<String>
        let followUp: TeachingFollowUp?
        let bypassCache: Bool
        let publishesPreview: Bool
        let commitsTeaching: Bool
        switch kind {
        case let .teaching(requested, bypass):
            partitions = requested
            force = []
            followUp = nil
            bypassCache = bypass
            publishesPreview = true
            commitsTeaching = true
        case let .followUp(request):
            partitions = [.followup]
            force = []
            followUp = request
            bypassCache = false
            publishesPreview = true
            commitsTeaching = false
        case let .expand(topicID):
            partitions = [.syntax]
            force = [topicID]
            followUp = nil
            bypassCache = false
            publishesPreview = false
            commitsTeaching = false
        }

        func mainTeachingResult(_ result: TeachingResult) -> TeachingResult {
            commitsTeaching ? applyingLessonBudget(to: result) : result
        }

        var combined = TeachingResult()
        var missing: [(TeachingPartition, TeachingCacheKey)] = []
        var cacheMessage: String?
        for partition in partitions {
            let key = try cacheKey(
                for: partition, profile: profile, forceExplainTopicIDs: force, followUp: followUp
            )
            if cacheEnabled, !bypassCache {
                do {
                    if let stored = try store.cachedResult(for: key) {
                        let cached = mainTeachingResult(stored)
                        combined.merge(cached)
                        if commitsTeaching { onUpdate(.cached(cached)) }
                        continue
                    }
                } catch {
                    let message = "读取教学缓存失败，已改用活动服务。\(error.localizedDescription)"
                    cacheMessage = message
                    onUpdate(.cacheMessage(message))
                }
            }
            missing.append((partition, key))
        }
        guard !missing.isEmpty else {
            return TeachingRequest.Outcome(result: combined, cacheMessage: cacheMessage)
        }

        let sections = missing.reduce(into: Set<TeachingSection>()) { $0.formUnion($1.0.sections) }
        let prompt = try prompt(for: sections, forceExplainTopicIDs: force, followUp: followUp)
        var parser = StructuredStreamParser(
            source: source.text, requestedSections: prompt.requestedSections,
            depthByTopicID: prompt.depthByTopicID, forceExplainTopicIDs: force
        )
        var preview = TeachingResult()
        var committedPartitions: Set<TeachingPartition> = []
        var ended = false

        do {
            for try await event in client.stream(profile: profile, apiKey: apiKey, prompt: prompt) {
                try Task.checkCancellation()
                switch event {
                case let .textDelta(delta):
                    let events = parser.append(delta)
                    if publishesPreview, !events.isEmpty {
                        events.forEach { preview.apply($0) }
                        onUpdate(.preview(mainTeachingResult(preview)))
                    }
                    if commitsTeaching, events.contains(where: {
                        if case .sectionCompleted = $0 { return true }
                        return false
                    }) {
                        for (partition, _) in missing where !committedPartitions.contains(partition) {
                            if let completed = parser.result.partition(partition) {
                                committedPartitions.insert(partition)
                                onUpdate(.committed(mainTeachingResult(completed)))
                            }
                        }
                    }
                case .completed:
                    ended = true
                }
            }
        } catch {
            try Task.checkCancellation()
            let partial = parser.finish(providerCompleted: false)
            if commitsTeaching { onUpdate(.committed(mainTeachingResult(partial))) }
            throw error
        }

        try Task.checkCancellation()
        let received = mainTeachingResult(parser.finish(providerCompleted: ended))
        combined.merge(received)
        if cacheEnabled, received.status == .structured {
            for (partition, key) in missing {
                guard let data = received.partition(partition) else { continue }
                do { try store.cacheResult(data, for: key) }
                catch {
                    let message = "保存教学缓存失败。\(error.localizedDescription)"
                    cacheMessage = message
                    onUpdate(.cacheMessage(message))
                }
            }
        }
        return TeachingRequest.Outcome(result: combined, cacheMessage: cacheMessage)
    }
}
