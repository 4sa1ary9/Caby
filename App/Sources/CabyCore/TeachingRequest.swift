import Foundation

public enum TeachingRequest {
    public enum Kind: Equatable, Sendable {
        case teaching(partitions: [TeachingPartition], bypassCache: Bool = false)
        case followUp(TeachingFollowUp)
        case expand(topicID: String)
    }

    public enum Update: Equatable, Sendable {
        case waitingForResponse
        case responseStarted
        case cached(TeachingResult)
        case preview(TeachingResult)
        case committed(TeachingResult)
        case cacheMessage(String)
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
    ) async throws -> TeachingResult {
        try Task.checkCancellation()

        let partitions: [TeachingPartition]
        var force: Set<String> = []
        var followUp: TeachingFollowUp?
        var bypassCache = false
        var commitsTeaching = false
        var publishesPreview = true
        switch kind {
        case let .teaching(requested, bypass):
            partitions = requested
            bypassCache = bypass
            commitsTeaching = true
        case let .followUp(request):
            partitions = [.followup]
            followUp = request
        case let .expand(topicID):
            partitions = [.syntax]
            force = [topicID]
            publishesPreview = false
        }

        func mainTeachingResult(_ result: TeachingResult) -> TeachingResult {
            commitsTeaching ? applyingLessonBudget(to: result) : result
        }

        let cacheRevision = store.cacheRevision
        var combined = TeachingResult()
        var missing: [(partition: TeachingPartition, key: TeachingCacheKey?, prompt: TeachingPrompt?)] = []
        for partition in partitions {
            let prepared = cacheEnabled ? try preparePartition(
                partition, profile: profile, forceExplainTopicIDs: force, followUp: followUp
            ) : nil
            if let key = prepared?.key, !bypassCache {
                do {
                    if let stored = try store.cachedResult(for: key) {
                        let cached = mainTeachingResult(stored)
                        combined.merge(cached)
                        if commitsTeaching { onUpdate(.cached(cached)) }
                        continue
                    }
                } catch {
                    onUpdate(.cacheMessage("读取教学缓存失败，已改用活动服务。\(error.localizedDescription)"))
                }
            }
            missing.append((partition, prepared?.key, prepared?.prompt))
        }
        guard !missing.isEmpty else { return combined }

        let prompt: TeachingPrompt
        if missing.count == 1, let prepared = missing[0].prompt {
            prompt = prepared
        } else {
            let sections = Set(missing.flatMap { $0.partition.sections })
            prompt = try self.prompt(for: sections, forceExplainTopicIDs: force, followUp: followUp)
        }
        var parser = StructuredStreamParser(
            source: source.text, requestedSections: prompt.requestedSections,
            depthByTopicID: prompt.depthByTopicID, forceExplainTopicIDs: prompt.forceExplainTopicIDs
        )
        var preview = TeachingResult()
        var committedPartitions: Set<TeachingPartition> = []
        var ended = false

        var waiting = commitsTeaching
        if waiting { onUpdate(.waitingForResponse) }
        do {
            for try await event in client.stream(profile: profile, apiKey: apiKey, prompt: prompt) {
                try Task.checkCancellation()
                switch event {
                case let .textDelta(delta):
                    if waiting, !delta.isEmpty {
                        waiting = false
                        onUpdate(.responseStarted)
                    }
                    let events = parser.append(delta)
                    if publishesPreview, !events.isEmpty {
                        events.forEach { preview.apply($0) }
                        onUpdate(.preview(mainTeachingResult(preview)))
                    }
                    if commitsTeaching, events.contains(where: {
                        if case .sectionCompleted = $0 { return true }
                        return false
                    }) {
                        for (partition, _, _) in missing where !committedPartitions.contains(partition) {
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
        if cacheRevision == store.cacheRevision {
            for case let (_, key?, _) in missing {
                do { try store.cacheResult(received, for: key) }
                catch { onUpdate(.cacheMessage("保存教学缓存失败。\(error.localizedDescription)")) }
            }
        }
        return combined
    }
}
