import Testing
@testable import CabyCore

private let loop = "concept.loop"

private func rule(_ source: String, _ target: String, enabled: Bool = true) -> InheritanceRule {
    .init(sourceTrackID: source, targetTrackID: target, allowedConceptIDs: [loop], isEnabled: enabled)
}

private func fixture(withoutLoopIn missingTrack: String? = nil) -> Curriculum {
    let ids = ["a", "b", "c", "d", "e"]
    return Curriculum(
        tracks: ids.map { Track(id: $0, name: $0) } + [Track(id: "framework", name: "框架", kind: .framework)],
        topics: ids.filter { $0 != missingTrack }.map {
            Topic(id: "\($0).loop", trackID: $0, name: "循环", conceptID: loop)
        } + [
            Topic(id: "b.unique", trackID: "b", name: "独有语法"),
            Topic(id: "framework.loop", trackID: "framework", name: "框架循环", conceptID: loop),
        ]
    )
}

@Test
func transitivePathsAndIntermediateOverrides() throws {
    let catalog = fixture()
    let edges = [rule("a", "b"), rule("b", "c"), rule("a", "d"), rule("d", "c"), rule("c", "e", enabled: false)]
    let seed = MasteryRecord(topicID: "a.loop", state: .directMastered)
    let original = try MasteryResolver(catalog: catalog, records: [seed], rules: edges).resolve()

    #expect(original["a.loop"]?.state == .directMastered)
    #expect(original["b.unique"]?.state == .unknown)
    #expect(original["framework.loop"]?.state == .unknown)
    #expect(original["e.loop"]?.state == .unknown)
    #expect(original["c.loop"]?.state == .inherited)
    #expect(original["c.loop"]?.sources.map(\.topicIDs) == [
        ["a.loop", "b.loop", "c.loop"], ["a.loop", "d.loop", "c.loop"],
    ])
    #expect(original["c.loop"]?.teachingDepth(policy: .skipAll) == .skip)
    #expect(original["c.loop"]?.teachingDepth(policy: .briefSyntax) == .brief)

    let override = MasteryRecord(topicID: "b.loop", state: .overrideUnmastered)
    let resolved = try MasteryResolver(catalog: catalog, records: [seed, override], rules: edges).resolve()
    #expect(resolved["b.loop"]?.state == .overrideUnmastered)
    #expect(resolved["b.loop"]?.teachingDepth() == .full)
    #expect(resolved["c.loop"]?.sources.map(\.topicIDs) == [["a.loop", "d.loop", "c.loop"]])

    let restore = try MasteryResolver(catalog: catalog, records: [seed], rules: edges).resolve()
    #expect(restore["b.loop"]?.state == .inherited)
    #expect(restore["c.loop"]?.sources.count == 2)
}

@Test
func directionalPropagationStopsAtTracksWithoutMappings() throws {
    let edges = [rule("a", "b"), rule("b", "c")]
    let upstream = MasteryRecord(topicID: "a.loop", state: .directMastered)
    let missing = try MasteryResolver(catalog: fixture(withoutLoopIn: "b"), records: [upstream], rules: edges).resolve()
    #expect(missing["c.loop"]?.state == .unknown)

    let downstream = MasteryRecord(topicID: "c.loop", state: .directMastered)
    let reversed = try MasteryResolver(catalog: fixture(), records: [downstream], rules: edges).resolve()
    #expect(reversed["a.loop"]?.state == .unknown)
    #expect(reversed["b.loop"]?.state == .unknown)
}

@Test
func onlyDirectMasterySeedsBidirectionalSync() throws {
    let catalog = fixture()
    let edges = [rule("b", "c")]
    let groups = [
        ConceptSyncGroup(conceptID: loop, trackIDs: ["a", "b"]),
        ConceptSyncGroup(conceptID: loop, trackIDs: ["c", "d"]),
    ]
    let seed = MasteryRecord(topicID: "a.loop", state: .directMastered)
    let resolved = try MasteryResolver(
        catalog: catalog, records: [seed], rules: edges, syncGroups: groups, syncEnabled: true
    ).resolve()
    #expect(resolved["b.loop"]?.state == .synchronized)
    #expect(resolved["c.loop"]?.sources.map(\.topicIDs) == [["a.loop", "b.loop", "c.loop"]])
    #expect(resolved["d.loop"]?.state == .unknown)

    let disabled = try MasteryResolver(catalog: catalog, records: [seed], rules: edges, syncGroups: groups).resolve()
    #expect(disabled["a.loop"]?.state == .directMastered)
    #expect(disabled["b.loop"]?.state == .unknown)
    #expect(disabled["c.loop"]?.state == .unknown)
}

@Test func automaticMasteryMatchesResolutionWithTheTargetRecordRemoved() throws {
    let catalog = fixture()
    let edges = [rule("b", "c"), rule("c", "d"), rule("d", "e", enabled: false)]
    let groups = [ConceptSyncGroup(conceptID: loop, trackIDs: ["a", "b"])]
    let seed = MasteryRecord(topicID: "a.loop", state: .directMastered)
    let framework = MasteryRecord(topicID: "framework.loop", state: .directMastered)
    let scenarios: [(records: [MasteryRecord], sync: Bool, automatic: Set<String>)] = [
        ([seed, framework], true, ["b.loop", "c.loop", "d.loop"]),
        ([seed], false, []),
        ([seed, .init(topicID: "c.loop", state: .overrideUnmastered)], true, ["b.loop", "c.loop"]),
        ([seed, .init(topicID: "b.loop", state: .understood)], true, ["b.loop"]),
        ([.init(topicID: "b.loop", state: .directMastered)], true, ["a.loop", "c.loop", "d.loop"]),
    ]
    for (records, sync, automatic) in scenarios {
        let resolver = MasteryResolver(catalog: catalog, records: records, rules: edges, syncGroups: groups, syncEnabled: sync)
        for id in catalog.topics.map(\.id) + ["missing"] {
            let cleared = try MasteryResolver(
                catalog: catalog, records: records.filter { $0.topicID != id },
                rules: edges, syncGroups: groups, syncEnabled: sync
            ).resolve()
            let hasAutomatic = try resolver.hasAutomaticMastery(for: id)
            #expect(hasAutomatic == (cleared[id]?.sources.isEmpty == false))
            #expect(hasAutomatic == automatic.contains(id))
        }
    }
    #expect(throws: MasteryResolver.RuleError.inheritanceCycle) {
        try MasteryResolver(catalog: catalog, rules: [rule("a", "b"), rule("b", "a")])
            .hasAutomaticMastery(for: "missing")
    }
}

@Test(arguments: [MasteryRecord.State.understood, .familiar])
func partialMasteryControlsDepthAndBlocksDerivation(_ state: MasteryRecord.State) throws {
    let catalog = fixture()
    let edges = [rule("a", "b"), rule("b", "c")]
    let groups = [ConceptSyncGroup(conceptID: loop, trackIDs: ["b", "e"])]
    let partial = MasteryRecord(topicID: "b.loop", state: state)
    let inheritanceSeed = MasteryRecord(topicID: "a.loop", state: .directMastered)
    let syncSeed = MasteryRecord(topicID: "e.loop", state: .directMastered)

    let alone = try MasteryResolver(
        catalog: catalog, records: [partial], rules: edges, syncGroups: groups, syncEnabled: true
    ).resolve()
    #expect(alone["c.loop"]?.state == .unknown)
    #expect(alone["e.loop"]?.state == .unknown)

    let withSeeds = try MasteryResolver(
        catalog: catalog, records: [inheritanceSeed, syncSeed, partial],
        rules: edges, syncGroups: groups, syncEnabled: true
    ).resolve()
    let expectedDepth: TeachingDepth = state == .understood ? .full : .brief
    #expect(withSeeds["b.loop"]?.state == (state == .understood ? .understood : .familiar))
    #expect(withSeeds["b.loop"]?.teachingDepth(policy: .skipAll) == expectedDepth)
    #expect(withSeeds["b.loop"]?.teachingDepth(policy: .briefSyntax) == expectedDepth)
    #expect(withSeeds["b.loop"]?.sources.isEmpty == true)
    #expect(withSeeds["c.loop"]?.state == .unknown)

    let cleared = try MasteryResolver(
        catalog: catalog, records: [inheritanceSeed, syncSeed],
        rules: edges, syncGroups: groups, syncEnabled: true
    ).resolve()
    #expect(cleared["b.loop"]?.state == .synchronized)
    #expect(cleared["b.loop"]?.sources.map(\.kind).contains(.inherited) == true)
    #expect(cleared["c.loop"]?.state == .inherited)
}

@Test
func familiarityClicksSelectDirectlyAndStepDownOnRepeat() throws {
    typealias State = MasteryRecord.State
    #expect(State.understood.afterClick(current: nil) == .understood)
    #expect(State.directMastered.afterClick(current: .understood) == .directMastered)
    #expect(State.understood.afterClick(current: .directMastered) == .understood)
    #expect(State.familiar.afterClick(current: .understood) == .familiar)
    #expect(State.directMastered.afterClick(current: .directMastered) == .familiar)
    #expect(State.familiar.afterClick(current: .familiar) == .understood)
    #expect(State.understood.afterClick(current: .understood) == nil)
    #expect(State.understood.afterClick(current: .understood, hasAutomaticMastery: true) == .overrideUnmastered)

    let resolved = try MasteryResolver(
        catalog: fixture(), records: [.init(topicID: "a.loop", state: .directMastered)],
        rules: [rule("b", "c")], syncGroups: [.init(conceptID: loop, trackIDs: ["a", "b"])], syncEnabled: true
    ).resolve()
    for id in ["b.loop", "c.loop"] {
        let automatic = try #require(resolved[id])
        let selected = automatic.selectedFamiliarity(policy: .skipAll)
        #expect(selected == .directMastered)
        #expect(automatic.selectedFamiliarity(policy: .briefSyntax) == nil)
        #expect(State.directMastered.afterClick(current: selected) == .familiar)
        #expect(State.understood.afterClick(current: selected) == .understood)
    }
}

@Test
func familiarityClickOnKnowledgeStartsFromTheShownLevel() throws {
    var knowledge = KnowledgeData(catalog: fixture())
    knowledge.catalog.inheritanceRules = [rule("a", "b")]
    knowledge.setMastery(.directMastered, for: ["a.loop"])
    func click(_ level: MasteryRecord.State, _ id: String) throws -> MasteryRecord.State? {
        try knowledge.selectFamiliarity(level, for: id)
        return knowledge.mastery.first { $0.topicID == id }?.state
    }

    // 没有自动推导的掌握：重复点击逐档退回，最后删除记录。
    #expect(try click(.familiar, "b.unique") == .familiar)
    #expect(try click(.familiar, "b.unique") == .understood)
    #expect(try click(.understood, "b.unique") == nil)

    // 简要语法策略下继承项显示为未选中；从「已读懂」退回时须记为「设为未掌握」，挡住继承。
    #expect(try knowledge.selectedFamiliarity(knowledge.resolver().resolve()["b.loop"]) == nil)
    #expect(try click(.understood, "b.loop") == .understood)
    #expect(try knowledge.selectFamiliarity(.understood, for: "b.loop") == .understood)
    #expect(knowledge.mastery.first { $0.topicID == "b.loop" }?.state == .overrideUnmastered)

    // 全部跳过策略下继承项显示为「已掌握」，再点它退回「已熟悉」。
    knowledge.setMastery(nil, for: ["b.loop"])
    knowledge.inheritancePolicy = .skipAll
    #expect(try knowledge.selectFamiliarity(.directMastered, for: "b.loop") == .directMastered)
    #expect(knowledge.mastery.first { $0.topicID == "b.loop" }?.state == .familiar)
}

@Test
func validatesDirectAndImplicitInheritanceCycles() throws {
    let catalog = fixture()
    #expect(throws: MasteryResolver.RuleError.inheritanceCycle) {
        try MasteryResolver(catalog: catalog, rules: [rule("a", "b"), rule("b", "a")]).validate()
    }

    let sameGroup = [ConceptSyncGroup(conceptID: loop, trackIDs: ["a", "c"])]
    #expect(throws: MasteryResolver.RuleError.syncConflict(loop)) {
        try MasteryResolver(
            catalog: catalog, rules: [rule("a", "b"), rule("b", "c")], syncGroups: sameGroup, syncEnabled: true
        ).validate()
    }

    let twoGroups = [
        ConceptSyncGroup(conceptID: loop, trackIDs: ["a", "d"]),
        ConceptSyncGroup(conceptID: loop, trackIDs: ["b", "c"]),
    ]
    #expect(throws: MasteryResolver.RuleError.syncConflict(loop)) {
        try MasteryResolver(
            catalog: catalog, rules: [rule("a", "b"), rule("c", "d")], syncGroups: twoGroups, syncEnabled: true
        ).validate()
    }
}

@Test
func bundledCurriculumKeepsSharedSyntaxAndDialectBoundaries() throws {
    let catalog = try Curriculum.bundled()
    #expect(catalog.tracks.count == 13)
    #expect(catalog.tracks.filter { $0.kind == .framework }.count == 3)
    #expect(catalog.track(named: " C++ ")?.id == "c-cpp")
    #expect(catalog.topic(named: "rebase -i", trackID: "git")?.id == "git.rebase")
    #expect(catalog.topicsForBatch(topicID: "python.function").contains { $0.id == "python.keyword-arguments" })
    let cTopics = catalog.topicsForBatch(trackID: "c-cpp", dialect: "c")
    #expect(cTopics.contains { $0.id == "c-cpp.c-function" })
    #expect(!cTopics.contains { $0.id == "c-cpp.templates" || $0.id == "c-cpp.raii" })

    let states = try MasteryResolver(catalog: catalog, records: [
        MasteryRecord(topicID: "typescript.optional-chain", state: .directMastered),
        MasteryRecord(topicID: "typescript.narrowing", state: .directMastered),
    ]).resolve()
    #expect(states["javascript.optional-chain"]?.state == .inherited)
    #expect(states["javascript.optional-chain"]?.teachingDepth() == .skip)
    #expect(states["javascript.nullish"]?.state == .unknown)
    #expect(states["python.decorator"]?.state == .unknown)
}

@Test func discoveredTopicsUseLocalIdentityAndRejectAmbiguousAliases() throws {
    var data = KnowledgeData(catalog: fixture())
    func candidate(_ name: String, aliases: [String] = [], track: String = "B") -> DiscoveredTopic {
        DiscoveredTopic(candidateID: "a.loop", track: track, name: name, aliases: aliases,
                        sourceReferences: [.init(quote: "for")])
    }
    let original = data
    #expect(throws: DataStoreError.self) {
        try data.collect(candidate("循环", aliases: ["独有语法"]), fallbackTrackID: "a", learned: true)
    }
    #expect(data == original)
    try data.collect(candidate("迭代", aliases: [" 循环 "]), fallbackTrackID: "a", learned: true)
    #expect(data.mastery == [.init(topicID: "b.loop", state: .directMastered)])
    #expect(data.catalog == original.catalog)

    let new = candidate("生成器", aliases: ["Generator"], track: "未知清单")
    try data.collect(new, fallbackTrackID: "b", learned: false)
    try data.collect(candidate(" ｇｅｎｅｒａｔｏｒ "), fallbackTrackID: "a", learned: false)
    let saved = try #require(data.catalog.topic(named: "生成器", trackID: "b"))
    #expect(saved.id != new.candidateID && data.catalog.topics.count == original.catalog.topics.count + 1)
    #expect(data.mastery.count == 1)
}

@Test func topicEditsMatchEveryAliasWithinTheirTrack() throws {
    var data = KnowledgeData(catalog: fixture())
    var topic = try #require(data.catalog.topic(named: "独有语法", trackID: "b"))
    topic.aliases = [" Loop "]
    try data.upsertTopic(topic)
    let saved = data
    #expect(throws: DataStoreError.self) {
        try data.upsertTopic(.init(id: "b.new", trackID: "b", name: "新语法", aliases: ["ＬＯＯＰ"]))
    }
    topic.aliases.append(" 循环 ")
    #expect(throws: DataStoreError.self) { try data.upsertTopic(topic) }
    #expect(data == saved)
    try data.upsertTopic(.init(id: "a.new", trackID: "a", name: "新语法", aliases: ["loop"]))
    #expect(data.catalog.topic(named: "loop", trackID: "a")?.id == "a.new")
    #expect(throws: DataStoreError.self) {
        try data.addTrack(name: "新清单", aliases: [" Ａ "], copyingTemplate: false)
    }

    var legacy = Topic(id: "b.legacy", trackID: "b", name: "旧条目", aliases: ["loop"])
    data.catalog.topics.append(legacy)
    legacy.isBasic = true
    try data.upsertTopic(legacy)
    #expect(data.catalog.topics.last == legacy)
}

@Test func knowledgeValidationRejectsInvalidAncestryRegardlessOfRowOrder() throws {
    var data = KnowledgeData(catalog: fixture())
    let child = try #require(data.catalog.topics.firstIndex { $0.id == "b.unique" })
    let parentIndex = try #require(data.catalog.topics.firstIndex { $0.id == "b.loop" })
    data.catalog.topics[child].parentID = "b.loop"
    try KnowledgeTransfer.validate(data)
    data.catalog.topics.swapAt(child, parentIndex)
    try KnowledgeTransfer.validate(data)
    data.catalog.topics.swapAt(child, parentIndex)
    for parent in ["a.loop", "missing", "b.unique"] {
        data.catalog.topics[child].parentID = parent
        #expect(throws: DataStoreError.self) { try KnowledgeTransfer.validate(data) }
    }
    data.catalog.topics[child].parentID = "b.loop"
    data.catalog.topics[parentIndex].parentID = "b.unique"
    #expect(throws: DataStoreError.self) { try KnowledgeTransfer.validate(data) }
}

@Test func topicBatchTraversesAllLevelsBeforeFilteringDialectAndKeepsCatalogOrder() {
    let catalog = Curriculum(tracks: [.init(id: "a", name: "A")], topics: [
        .init(id: "leaf", trackID: "a", name: "叶项", parentID: "child", dialect: "c", isBasic: true),
        .init(id: "root", trackID: "a", name: "根项"),
        .init(id: "other", trackID: "a", name: "独立项"),
        .init(id: "child", trackID: "a", name: "中间项", parentID: "root", dialect: "cpp", isBasic: true),
    ])
    #expect(catalog.topicsForBatch(topicID: "root").map(\.id) == ["leaf", "root", "child"])
    #expect(catalog.topicsForBatch(topicID: "root", dialect: "c").map(\.id) == ["leaf", "root"])
    #expect(catalog.topicsForBatch(topicID: "missing").isEmpty)
    let rows = catalog.orderedTopics(trackID: "a", dialect: "c")
    #expect(rows.map(\.id) == ["root", "leaf", "other"])
    #expect(rows.map(\.depth) == [0, 2, 0])
    #expect(catalog.topicsForBatch(trackID: "a", dialect: "c").map(\.id) == ["leaf", "root", "other"])
    #expect(catalog.topicsForBatch(trackID: "a", basicOnly: true, dialect: "c").map(\.id) == ["leaf"])
}

@Test func ruleIdentitySurvivesOnboardingAndImport() throws {
    let first = InheritanceRule(sourceTrackID: "a/b", targetTrackID: "c")
    let second = InheritanceRule(sourceTrackID: "a", targetTrackID: "b/c")
    var data = KnowledgeData(catalog: Curriculum(
        tracks: ["a/b", "a", "b/c", "c"].map { Track(id: $0, name: $0) },
        topics: [], inheritanceRules: [first, second]
    ))
    let original = data
    var draft = OnboardingDraft(data)
    draft.disabledRules.insert(OnboardingDraft.ruleID(first))
    data.applyOnboarding(draft)
    #expect(data.catalog.inheritanceRules.map(\.isEnabled) == [false, true])
    #expect(KnowledgeTransfer.preview(data, local: original).conflicts == ["a/b → c"])
    #expect(try KnowledgeTransfer.applying(data, to: original) == original)
}

@Test func removingTrackCoalescesOverlappingSyncGroups() throws {
    var data = KnowledgeData(catalog: fixture())
    #expect(data.catalog.syncTracks(for: loop).map(\.id) == ["a", "b", "c", "d", "e"])
    #expect(data.catalog.sharedConceptIDs(for: rule("a", "b")) == [loop])
    let group = ConceptSyncGroup(conceptID: loop, trackIDs: ["b", "c"])
    data.syncGroups = [.init(conceptID: loop, trackIDs: ["a", "b", "c"]), group]
    data.removeTrack("a")
    #expect(data.syncGroups == [group])
    try KnowledgeTransfer.validate(data)
}

@Test func namingAnExistingConceptDuringUpgradeKeepsTheUsersAllowlist() throws {
    var previous = fixture()
    previous.inheritanceRules = [.init(sourceTrackID: "a", targetTrackID: "b")]
    #expect(previous.ruleConcepts == [.init(id: loop, name: loop)])
    #expect(previous.initialSyncConceptID == loop)
    var latest = previous
    latest.version += 1
    latest.concepts = [.init(id: loop, name: "循环"), .init(id: "brand.new", name: "新概念")]
    latest.inheritanceRules[0].allowedConceptIDs = [loop, "brand.new"]
    let upgraded = previous.upgraded(to: latest)
    #expect(upgraded.ruleConcepts == latest.concepts)
    #expect(upgraded.inheritanceRules[0].allowedConceptIDs == ["brand.new"])
    let seed = MasteryRecord(topicID: "a.loop", state: .directMastered)
    #expect(try MasteryResolver(catalog: upgraded, records: [seed]).resolve()["b.loop"]?.state == .unknown)
}

@Test func removingTheLastMappingKeepsExistingRulesUsable() throws {
    var original = KnowledgeData(catalog: fixture())
    original.catalog.inheritanceRules = [rule("a", "b")]
    original.syncGroups = [.init(conceptID: loop, trackIDs: ["c", "d"])]
    var edited = original
    for topic in original.catalog.topics where topic.conceptID == loop { edited.removeTopic(topic.id) }
    try KnowledgeTransfer.validate(edited)
    #expect(edited.catalog.inheritanceRules == original.catalog.inheritanceRules && edited.syncGroups == original.syncGroups)
    #expect(edited.catalog.initialSyncConceptID == nil)

    var replacement = fixture()
    for index in replacement.topics.indices { replacement.topics[index].conceptID = nil }
    let upgraded = original.catalog.upgraded(to: replacement)
    try MasteryResolver(catalog: upgraded).validate()
    #expect(fixture().upgraded(to: replacement).concepts.isEmpty)
    let synced = fixture().upgraded(to: replacement, preserving: original.syncGroups)
    #expect(synced.ruleConceptIDs == [loop])
    let merged = try KnowledgeTransfer.applying(
        .init(catalog: replacement), to: original, strategy: .merge(preferImported: true)
    )
    #expect(merged.catalog.inheritanceRules == original.catalog.inheritanceRules && merged.syncGroups == original.syncGroups)
}

@Test(arguments: ["", "concept\0other"])
func importsRejectInvalidDeclaredAndImplicitConceptIDs(_ invalid: String) {
    let local = KnowledgeData(catalog: fixture())
    var declared = local
    declared.catalog.concepts = [.init(id: invalid, name: "无效概念")]
    var implicit = local
    implicit.catalog.topics[0].conceptID = invalid
    for input in [declared, implicit] {
        #expect(throws: DataStoreError.self) { try KnowledgeTransfer.applying(input, to: local) }
    }
}

@Test func importedSyncSuggestionsDoNotSelectGroupsOrChangeTheLocalSwitch() throws {
    var local = KnowledgeData(catalog: fixture())
    local.catalog.defaultSyncConceptIDs = [loop]
    local.syncGroups = [.init(conceptID: loop, trackIDs: ["a", "b"])]
    var incoming = KnowledgeData(catalog: fixture())
    incoming.catalog.defaultSyncConceptIDs = ["absent", "concept.new"]
    incoming.catalog.concepts = [.init(id: "concept.new", name: "新概念")]
    incoming.syncEnabled = true
    incoming.syncGroups = [.init(conceptID: loop, trackIDs: ["c", "d"])]
    let imported = try KnowledgeTransfer.read(KnowledgeTransfer.export(incoming))
    #expect(imported.catalog.initialSyncConceptID == loop)
    let merged = try KnowledgeTransfer.applying(imported, to: local)
    #expect(!merged.syncEnabled && merged.syncGroups == local.syncGroups + incoming.syncGroups)
    #expect(merged.catalog.defaultSyncConceptIDs == ["absent", "concept.new", loop])
    #expect(merged.catalog.initialSyncConceptID == loop)
    let preferred = try KnowledgeTransfer.applying(imported, to: local, strategy: .merge(preferImported: true))
    #expect(preferred.syncEnabled && preferred.syncGroups == incoming.syncGroups + local.syncGroups)
    #expect(try KnowledgeTransfer.applying(imported, to: local, strategy: .replace) == incoming)
}

@Test func importReportsConflictingConceptsAndReviewsBeforeMerging() throws {
    var local = KnowledgeData(catalog: fixture())
    local.catalog.concepts = [.init(id: loop, name: "循环")]
    local.recordReview(of: "a.loop")
    var incoming = local
    incoming.catalog.concepts[0].name = "Loop"
    incoming.reviews[0].topicID = "b.loop"
    let preview = KnowledgeTransfer.preview(incoming, local: local)
    #expect(Set(preview.conflicts) == [loop, local.reviews[0].id.uuidString])
    #expect(try KnowledgeTransfer.applying(incoming, to: local) == local)
    #expect(try KnowledgeTransfer.applying(incoming, to: local, strategy: .merge(preferImported: true)) == incoming)
}

@Test func importReportsPreferencesEvenWhenEveryRecordMatches() throws {
    let local = KnowledgeData(catalog: fixture())
    var incoming = local
    incoming.learner.role = "学生"
    incoming.teachingLanguage = "English"
    incoming.keepsEnglishTerms = false
    incoming.inheritancePolicy = .skipAll
    incoming.syncEnabled = true
    let preview = KnowledgeTransfer.preview(incoming, local: local)
    #expect(preview.newTracks == 0 && preview.newTopics == 0)
    #expect(preview.conflictDescriptions.contains("偏好 · 教学语言"))
    #expect(Set(preview.conflicts) == ["学习画像", "教学语言", "保留英文术语", "继承后的教学", "启用通用同步"])
    #expect(try KnowledgeTransfer.applying(incoming, to: local) == local)
    #expect(try KnowledgeTransfer.applying(incoming, to: local, strategy: .merge(preferImported: true)) == incoming)
}

@Test func importDisambiguatesConflictingRecordsWithTheSameID() throws {
    var local = KnowledgeData(catalog: fixture())
    let id = try #require(local.catalog.topics.first?.id)
    local.mastery = [.init(topicID: id, state: .directMastered)]
    var incoming = local
    incoming.catalog.topics[0].name = "循环结构"
    incoming.mastery = [.init(topicID: id, state: .overrideUnmastered)]
    let preview = KnowledgeTransfer.preview(incoming, local: local)
    #expect(preview.conflicts == [id])
    #expect(Set(preview.conflictDescriptions) == ["知识点 · \(id)", "掌握状态 · \(id)"])
}
