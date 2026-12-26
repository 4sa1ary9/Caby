extension LearnerProfile {
    func validateTracks(in tracks: Set<String>) throws {
        guard primaryTrackIDs.allSatisfy(tracks.contains), enabledFrameworkIDs.allSatisfy(tracks.contains) else {
            throw DataStoreError.invalidKnowledge("记录引用了不存在的清单或知识点。")
        }
    }
}

extension KnowledgeData {
    func validateRecords() throws {
        guard Set(mastery.lazy.map(\.topicID)).count == mastery.count,
              Set(reviews.lazy.map(\.id)).count == reviews.count
        else { throw DataStoreError.invalidKnowledge("掌握或复习记录存在重复 ID。") }
        let topics = Set(catalog.topics.lazy.map(\.id))
        guard mastery.allSatisfy({ topics.contains($0.topicID) }),
              reviews.allSatisfy({ topics.contains($0.topicID) })
        else { throw DataStoreError.invalidKnowledge("记录引用了不存在的知识点。") }
    }

    func validate() throws {
        try validateRecords()
        let tracks = Set(catalog.tracks.map(\.id))
        let topics = Dictionary(catalog.topics.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        guard tracks.count == catalog.tracks.count, topics.count == catalog.topics.count,
              Set(catalog.concepts.map(\.id)).count == catalog.concepts.count,
              Set(catalog.inheritanceRules.map(\.id)).count == catalog.inheritanceRules.count,
              Set(syncGroups).count == syncGroups.count,
              !tracks.union(topics.keys).union(catalog.ruleConceptIDs).contains(where: { $0.isEmpty || $0.contains("\0") })
        else { throw DataStoreError.invalidKnowledge("存在重复或空 ID。") }
        try learner.validateTracks(in: tracks)
        guard catalog.topics.allSatisfy({ tracks.contains($0.trackID) }) else {
            throw DataStoreError.invalidKnowledge("记录引用了不存在的清单或知识点。")
        }

        // 父项可以排在子项后面。接到已校验过的链时，只需检查本次连接是否跨清单。
        var checked = Set<String>()
        for topic in catalog.topics where !checked.contains(topic.id) {
            var parent = topic.parentID
            var path = Set([topic.id])
            while let id = parent {
                guard let item = topics[id], item.trackID == topic.trackID, path.insert(id).inserted else {
                    throw DataStoreError.invalidKnowledge("知识点 \(topic.id) 的父项关系无效。")
                }
                if checked.contains(id) { break }
                parent = item.parentID
            }
            checked.formUnion(path)
        }
        try resolver().validate()
    }
}
