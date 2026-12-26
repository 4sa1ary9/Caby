import Foundation
import Testing
@testable import CabyCore

@Test func legacySQLiteProfileDefaultsToLowThinking() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try DataStore(directory: directory)
    let legacy = """
        {
            "id": "B73EAAEF-8392-4AE3-B679-9F6C4C861D09",
            "presetID": "fixture", "name": "旧配置", "protocolKind": "openAICompatible",
            "baseURL": "https://caby-fixtures.invalid/v1", "modelID": "fixture-model",
            "requiresKey": true, "timeout": 45, "maxOutputTokens": 4096
        }
        """
    try store.sqlite.execute("INSERT INTO api_profiles(id, payload) VALUES (?, ?)", [
        .text("B73EAAEF-8392-4AE3-B679-9F6C4C861D09"), .blob(Data(legacy.utf8))
    ])
    let profiles = try store.profiles()
    var profile = try #require(profiles.first)
    #expect(profile.thinkingEffort == .low)
    #expect(profile.modelID == "fixture-model")
    profile.thinkingEffort = .off
    try store.saveProfile(profile)
    #expect(try store.profiles() == [profile])
}

@Test func masteryRecordsReadLegacySQLitePayloadsAndRoundTripNewLevels() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try DataStore(directory: directory)
    let topicIDs = Array(try store.knowledge().catalog.topics.prefix(2).map(\.id))
    #expect(topicIDs.count == 2)
    let legacyStates = ["directMastered", "overrideUnmastered"]
    for (topicID, state) in zip(topicIDs, legacyStates) {
        let payload = Data(#"{"topicID":"\#(topicID)","state":"\#(state)"}"#.utf8)
        try store.sqlite.execute("INSERT INTO mastery_records(topic_id, payload) VALUES (?, ?)", [
            .text(topicID), .blob(payload),
        ])
    }

    let old = try store.knowledge()
    #expect(old.mastery.map(\.state.rawValue).sorted() == legacyStates.sorted())
    var edited = old
    for (topicID, state) in zip(topicIDs, [MasteryRecord.State.understood, .familiar]) {
        edited.setMastery(state, for: [topicID])
    }
    let saved = try store.saveKnowledge(edited, previous: old)
    #expect(try store.knowledge().mastery.map(\.state.rawValue).sorted() == ["familiar", "understood"])
    edited = saved
    edited.setMastery(nil, for: topicIDs)
    _ = try store.saveKnowledge(edited, previous: saved)
    #expect(try store.knowledge().mastery.isEmpty)
}

@Test func legacyDeviceSettingsDefaultAndSaveTeachingLayout() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try DataStore(directory: directory)
    let file = directory.appending(path: "device-settings.json")
    var saved = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(DeviceSettings())) as? [String: Any])
    saved.removeValue(forKey: "lessonLayout")
    saved.removeValue(forKey: "showsTopicsInSidebar")
    saved.removeValue(forKey: "sidebarWidth")
    saved.removeValue(forKey: "panelPinned")
    saved.removeValue(forKey: "resultHeight")
    saved.removeValue(forKey: "readingSize")
    saved["historyLimit"] = 42
    try JSONSerialization.data(withJSONObject: saved).write(to: file)

    var settings = try store.deviceSettings()
    #expect(settings.lessonLayout == .cards)
    #expect(!settings.showsTopicsInSidebar)
    #expect(settings.sidebarWidth == 325)
    #expect(!settings.panelPinned)
    #expect(settings.resultHeight == nil && settings.readingSize == .standard)
    #expect(settings.historyLimit == 42)
    settings.resultHeight = 610
    settings.readingSize = .extraLarge
    settings.lessonLayout = .overview
    settings.showsTopicsInSidebar = true
    settings.sidebarWidth = 390
    settings.panelPinned = true
    try store.saveDeviceSettings(settings)
    #expect(try store.deviceSettings() == settings)
}

@Test func backupRotationOnlyRemovesGeneratedDatabaseFiles() throws {
    let files = FileManager.default
    let directory = files.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? files.removeItem(at: directory) }
    let store = try DataStore(directory: directory)
    let seed = try store.backup()
    let folder = seed.deletingLastPathComponent()
    let previous = (1...5).map { folder.appending(path: "caby-170000000000\($0)-\(UUID().uuidString).db") }
    for snapshot in previous { try files.copyItem(at: seed, to: snapshot) }
    let renamed = folder.appending(path: "caby-000-keep.db")
    try files.moveItem(at: seed, to: renamed)
    let manuallyDated = folder.appending(path: "caby-20261226-\(UUID().uuidString).db")
    try files.copyItem(at: renamed, to: manuallyDated)
    let other = folder.appending(path: "caby-1000000000000-\(UUID().uuidString).db", directoryHint: .isDirectory)
    try files.createDirectory(at: other, withIntermediateDirectories: false)
    let link = folder.appending(path: "caby-1000000000001-\(UUID().uuidString).db")
    try files.createSymbolicLink(at: link, withDestinationURL: renamed)
    let current = try store.backup()
    let listed = try store.backups()
    #expect(files.fileExists(atPath: other.path))
    #expect(files.fileExists(atPath: renamed.path))
    #expect(files.fileExists(atPath: link.path))
    let expected = ([current, renamed, manuallyDated] + previous.dropFirst()).sorted { $0.lastPathComponent > $1.lastPathComponent }
    #expect(listed.map { $0.resolvingSymlinksInPath() } == expected.map { $0.resolvingSymlinksInPath() })
    #expect(current.cabyBackupDate != nil && renamed.cabyBackupDate == nil && manuallyDated.cabyBackupDate == nil)
    #expect(previous[0].cabyBackupDate == Date(timeIntervalSince1970: 1_700_000_000.001))
    #expect(!files.fileExists(atPath: previous[0].path))
}

@Test(arguments: [false, true])
func persistenceRoundTripAndBackupRestore(legacyPageSize: Bool) throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try DataStore(directory: directory)
    #expect(try store.sqlite.integer("SELECT count(*) FROM pragma_journal_mode WHERE journal_mode = 'wal'") == 1)
    #expect(try store.sqlite.integer("PRAGMA synchronous") == 1)
    let original = try store.knowledge()
    let topic = try #require(original.catalog.topics.first)
    let profile = APIProfile(
        presetID: "local", name: "本地", protocolKind: .openAICompatible,
        baseURL: "http://localhost:1234/v1", modelID: "local", requiresKey: false
    )
    var deviceSettings = try store.deviceSettings()
    deviceSettings.activeProfileID = profile.id
    try store.saveProfile(profile)
    try store.saveDeviceSettings(deviceSettings)
    var mastered = original
    mastered.setMastery(.directMastered, for: [topic.id])
    mastered.recordReview(of: topic.id)
    mastered = try store.saveKnowledge(mastered, previous: original)
    let entry = TeachingHistoryEntry(id: UUID(), source: "print(1)", language: "Python", result: .init())
    try store.saveHistory(entry, limit: 10)
    #expect(FileManager.default.fileExists(atPath: directory.appending(path: "caby.db-wal").path))
    let backup = try store.backup()
    #expect(try SQLite(backup, readOnly: true).integer("SELECT count(*) FROM pragma_journal_mode WHERE journal_mode = 'delete'") == 1)
    if legacyPageSize {
        let pageSize = try store.sqlite.integer("PRAGMA page_size") == 1024 ? 8192 : 1024
        let legacy = try SQLite(backup)
        try legacy.execute("DROP INDEX history_by_time")
        try legacy.execute("PRAGMA journal_mode = DELETE; PRAGMA page_size = \(pageSize); VACUUM")
        #expect(try legacy.integer("PRAGMA page_size") == pageSize)
    }
    var overridden = mastered
    overridden.setMastery(.overrideUnmastered, for: [topic.id])
    _ = try store.saveKnowledge(overridden, previous: mastered)
    try store.deleteHistory(id: entry.id)
    let needsKey = try store.restore(from: backup, clearingKeysIn: .debugFile(directory))
    #expect(needsKey.isEmpty)
    #expect(try store.sqlite.integer("SELECT count(*) FROM pragma_journal_mode WHERE journal_mode = 'wal'") == 1)
    let reopened = try DataStore(directory: directory)
    #expect(try reopened.sqlite.integer("SELECT count(*) FROM pragma_index_list('explanation_history') WHERE name = 'history_by_time'") == 1)
    #expect(try reopened.knowledge().catalog == original.catalog)
    #expect(try reopened.knowledge().mastery == [.init(topicID: topic.id, state: .directMastered)])
    #expect(try reopened.knowledge().reviews == mastered.reviews)
    #expect(try reopened.history(id: entry.id) == entry)
    #expect(try reopened.profiles() == [profile])
    #expect(try reopened.deviceSettings() == deviceSettings)
}

@Test func knowledgeMetadataWritesOnlyTheLearnerRow() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try DataStore(directory: directory)
    var preferences = try store.knowledge()
    let topic = try #require(preferences.catalog.topics.first)
    var records = preferences
    records.setMastery(.familiar, for: [topic.id])
    records.recordReview(of: topic.id)
    let before = try store.saveKnowledge(records, previous: preferences)
    let changes = try store.sqlite.integer("SELECT total_changes()")

    preferences.catalog.version += 1
    preferences.catalog.concepts = []
    preferences.catalog.defaultSyncConceptIDs = []
    preferences.catalog.topics = []
    preferences.learner.role = "后端开发"
    preferences.learner.primaryTrackIDs = [topic.trackID]
    preferences.teachingLanguage = "English"
    preferences.keepsEnglishTerms = false
    preferences.inheritancePolicy = .skipAll
    preferences.syncEnabled = true
    try store.saveKnowledgeMetadata(preferences)

    var expected = before
    expected.learner = preferences.learner
    expected.teachingLanguage = preferences.teachingLanguage
    expected.keepsEnglishTerms = preferences.keepsEnglishTerms
    expected.inheritancePolicy = preferences.inheritancePolicy
    expected.syncEnabled = preferences.syncEnabled
    #expect(try store.knowledge() == expected)
    #expect(try store.sqlite.integer("SELECT total_changes()") == changes + 1)

    preferences.learner.enabledFrameworkIDs = ["missing"]
    #expect(throws: DataStoreError.self) { try store.saveKnowledgeMetadata(preferences) }
    #expect(try store.knowledge() == expected)
}

@Test func knowledgeMetadataValidatesStoredSyncRulesBeforeEnabling() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let concept = "concept.loop"
    var catalog = Curriculum(
        tracks: [.init(id: "a", name: "A"), .init(id: "b", name: "B")],
        topics: [
            .init(id: "a.loop", trackID: "a", name: "循环", conceptID: concept),
            .init(id: "b.loop", trackID: "b", name: "循环", conceptID: concept),
        ]
    )
    catalog.inheritanceRules = [.init(sourceTrackID: "a", targetTrackID: "b", allowedConceptIDs: [concept])]
    let store = try DataStore(directory: directory, catalog: catalog)
    var preferences = try store.knowledge()
    var stored = preferences
    stored.syncGroups = [.init(conceptID: concept, trackIDs: ["a", "b"])]
    try store.saveKnowledge(stored)

    preferences.syncEnabled = true
    #expect(throws: MasteryResolver.RuleError.syncConflict(concept)) {
        try store.saveKnowledgeMetadata(preferences)
    }
    #expect(try store.knowledge() == stored)
}

@Test func incrementalWritesRejectTheSameDuplicateRecordsAsImports() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try DataStore(directory: directory)
    let original = try store.knowledge()
    let id = try #require(original.catalog.topics.first?.id)
    var duplicateMastery = original
    duplicateMastery.mastery = [.init(topicID: id, state: .familiar), .init(topicID: id, state: .understood)]
    var duplicateReview = original
    duplicateReview.recordReview(of: id)
    duplicateReview.reviews.append(duplicateReview.reviews[0])
    for edit in [duplicateMastery, duplicateReview] {
        #expect(throws: DataStoreError.self) { try KnowledgeTransfer.applying(edit, to: original) }
        #expect(throws: DataStoreError.self) { try store.saveKnowledge(edit, previous: original) }
    }
    #expect(try store.knowledge() == original)
}

@Test func knowledgeEditsPickTheWritePathAndKeepReadOrder() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try DataStore(directory: directory)
    let initial = try store.knowledge()
    let topics = initial.catalog.topics.prefix(3).map(\.id)

    var preferences = initial
    preferences.teachingLanguage = "English"
    var changes = try store.sqlite.integer("SELECT total_changes()")
    let saved = try store.saveKnowledge(preferences, previous: initial)
    #expect(try store.sqlite.integer("SELECT total_changes()") == changes + 1)
    #expect(try store.knowledge() == saved)

    var edited = saved
    edited.mastery = topics.reversed().map { .init(topicID: $0, state: .familiar) }
    edited.reviews = [
        .init(topicID: topics[0], reviewedAt: .init(timeIntervalSince1970: 1)),
        .init(topicID: topics[1], reviewedAt: .init(timeIntervalSince1970: 2)),
    ]
    changes = try store.sqlite.integer("SELECT total_changes()")
    let recorded = try store.saveKnowledge(edited, previous: saved)
    #expect(try store.sqlite.integer("SELECT total_changes()") == changes + 5)
    #expect(recorded.mastery.map(\.topicID) == topics.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) })
    #expect(recorded.reviews.map(\.topicID) == [topics[1], topics[0]])
    #expect(try store.knowledge() == recorded)

    var mastery = recorded
    mastery.setMastery(.directMastered, for: [topics[2]])
    mastery.setMastery(nil, for: [topics[0]])
    changes = try store.sqlite.integer("SELECT total_changes()")
    let masteryOnly = try store.saveKnowledge(mastery, previous: recorded)
    #expect(try store.sqlite.integer("SELECT total_changes()") == changes + 2)
    #expect(try store.knowledge() == masteryOnly)

    var reviewed = masteryOnly
    reviewed.recordReview(of: topics[2])
    changes = try store.sqlite.integer("SELECT total_changes()")
    let reviewOnly = try store.saveKnowledge(reviewed, previous: masteryOnly)
    #expect(try store.sqlite.integer("SELECT total_changes()") == changes + 1)
    #expect(reviewOnly.reviews.map(\.topicID) == [topics[2], topics[1], topics[0]])
    #expect(try store.knowledge() == reviewOnly)

    var catalogEdit = reviewOnly
    catalogEdit.catalog.topics[0].aliases.append("别名")
    catalogEdit.setMastery(.understood, for: [topics[0]])
    changes = try store.sqlite.integer("SELECT total_changes()")
    let rewritten = try store.saveKnowledge(catalogEdit, previous: reviewOnly)
    #expect(try store.sqlite.integer("SELECT total_changes()") > changes + catalogEdit.catalog.topics.count)
    #expect(try store.knowledge() == rewritten)
}

@Test func reviewOrderUsesFullDatesEvenForOldWholeSecondRows() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try DataStore(directory: directory)
    var knowledge = try store.knowledge()
    let id = try #require(knowledge.catalog.topics.first?.id)
    let early = ReviewRecord(topicID: id, reviewedAt: Date(timeIntervalSince1970: 42.25))
    let late = ReviewRecord(topicID: id, reviewedAt: Date(timeIntervalSince1970: 42.75))
    knowledge.reviews = [early]
    try store.saveKnowledge(knowledge)
    var edited = knowledge
    edited.reviews.append(late)
    let saved = try store.saveKnowledge(edited, previous: knowledge)
    #expect(saved.reviews == [late, early])
    #expect(try store.knowledge().reviews == saved.reviews)
    try store.sqlite.execute("UPDATE review_records SET reviewed_at = 42")
    #expect(try store.knowledge().reviews == saved.reviews)
}

@Test func knowledgeEditsCopyTemplatesRejectDuplicatesAndCascadeTrackRemoval() throws {
    let concept = "concept.loop"
    var catalog = Curriculum(
        tracks: [.init(id: "general", name: "通用", kind: .general), .init(id: "a", name: "A"), .init(id: "b", name: "B")],
        topics: [
            .init(id: "general.loop", trackID: "general", name: "循环", aliases: ["loop"], conceptID: concept, isBasic: true),
            .init(id: "general.range", trackID: "general", name: "区间", parentID: "general.loop"),
            .init(id: "a.loop", trackID: "a", name: "循环", conceptID: concept),
            .init(id: "b.loop", trackID: "b", name: "循环", conceptID: concept),
        ]
    )
    catalog.inheritanceRules = [.init(sourceTrackID: "a", targetTrackID: "b", allowedConceptIDs: [concept])]
    var data = KnowledgeData(catalog: catalog)

    let x = try data.addTrack(name: "X", kind: .tool, copyingTemplate: true)
    #expect(x.hasPrefix("user.") && data.catalog.tracks.last == Track(id: x, name: "X", kind: .tool))
    #expect(data.catalog.topics.filter { $0.trackID == x } == [
        .init(id: "\(x).general.loop", trackID: x, name: "循环", aliases: ["loop"], conceptID: concept, isBasic: true),
        .init(id: "\(x).general.range", trackID: x, name: "区间", parentID: "\(x).general.loop"),
    ])
    #expect(throws: DataStoreError.self) { try data.addTrack(name: " x ", copyingTemplate: false) }
    #expect(data.catalog.templateTopics(for: "language.y").map(\.parentID) == [nil, "language.y.general.loop"])

    #expect(throws: DataStoreError.self) {
        try data.upsertTopic(.init(id: "general.new", trackID: "general", name: "LOOP"))
    }
    var renamed = try #require(data.catalog.topics.first { $0.id == "general.range" })
    renamed.name = "范围"
    try data.upsertTopic(renamed)
    try data.upsertTopic(.init(id: "a.new", trackID: "a", name: "区间"))
    #expect(data.catalog.topics.first { $0.id == "general.range" }?.name == "范围")
    #expect(data.catalog.topics.last?.id == "a.new")

    data.mastery = [.init(topicID: "a.loop", state: .directMastered), .init(topicID: "b.loop", state: .familiar)]
    data.reviews = [.init(topicID: "a.new"), .init(topicID: "b.loop")]
    data.learner.primaryTrackIDs = ["a", "b"]
    data.learner.enabledFrameworkIDs = ["a"]
    data.syncGroups = [.init(conceptID: concept, trackIDs: ["a", "b"]), .init(conceptID: "concept.other", trackIDs: ["a"])]
    data.removeTrack("a")
    #expect(data.catalog.tracks.map(\.id) == ["general", "b", x])
    #expect(!data.catalog.topics.contains { $0.trackID == "a" })
    #expect(data.catalog.inheritanceRules.isEmpty)
    #expect(data.mastery.map(\.topicID) == ["b.loop"])
    #expect(data.reviews.map(\.topicID) == ["b.loop"])
    #expect(data.learner.primaryTrackIDs == ["b"] && data.learner.enabledFrameworkIDs.isEmpty)
    #expect(data.syncGroups == [.init(conceptID: concept, trackIDs: ["b"])])
    try KnowledgeTransfer.validate(data)

    data.mastery.append(.init(topicID: "general.range", state: .familiar))
    data.reviews.append(.init(topicID: "general.loop"))
    data.removeTopic("general.loop")
    #expect(!data.catalog.topics.contains { $0.id == "general.loop" || $0.id == "general.range" })
    #expect(data.mastery.map(\.topicID) == ["b.loop"])
    #expect(data.reviews.map(\.topicID) == ["b.loop"])
}

@Test func builtInCatalogUpgradeKeepsLearnerRecordsAndUserItems() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let latest = try Curriculum.bundled()
    #expect(latest.version == Curriculum.bundledVersion)
    try KnowledgeTransfer.validate(KnowledgeData(catalog: latest))
    var previous = latest
    previous.version -= 1
    let regex = try #require(previous.topics.firstIndex { $0.id == "python.regex" })
    previous.topics[regex].parentID = "python.basics"
    previous.topics[regex].name = "旧名称"
    let addedConcept = "concept.js_scope"
    previous.concepts.removeAll { $0.id == addedConcept }
    previous.inheritanceRules[0].allowedConceptIDs.remove(addedConcept)
    for index in previous.topics.indices where previous.topics[index].conceptID == addedConcept {
        previous.topics[index].conceptID = nil
    }

    let before: KnowledgeData
    let sql: String
    do {
        let store = try DataStore(directory: directory, catalog: previous)
        var knowledge = try store.knowledge()
        sql = try knowledge.addTrack(name: "SQL", copyingTemplate: true)
        knowledge.catalog.topics.append(.init(id: "python.user.note", trackID: "python", name: "自建知识点", parentID: "python.regex"))
        knowledge.mastery = [
            .init(topicID: "python.regex", state: .familiar), .init(topicID: "\(sql).general.closure", state: .directMastered),
        ]
        knowledge.reviews = [.init(topicID: "python.regex")]
        knowledge.catalog.inheritanceRules[0].isEnabled.toggle()
        knowledge.catalog.inheritanceRules[0].allowedConceptIDs.remove("concept.ternary")
        try store.saveKnowledge(knowledge)
        before = try store.knowledge()
    }

    let store = try DataStore(directory: directory)
    let upgraded = try store.knowledge()
    let userTopics = before.catalog.topics.filter { $0.origin == .user }.map(\.id)
    #expect(upgraded.catalog.version == latest.version)
    #expect(Array(upgraded.catalog.topics.prefix(latest.topics.count)) == latest.topics)
    #expect(upgraded.catalog.topics.dropFirst(latest.topics.count).map(\.id) == userTopics)
    #expect(upgraded.catalog.tracks.map(\.id) == latest.tracks.map(\.id) + [sql])
    var expectedRules = before.catalog.inheritanceRules
    expectedRules[0].allowedConceptIDs.insert(addedConcept)
    #expect(upgraded.catalog.inheritanceRules == expectedRules)
    #expect(upgraded.mastery == before.mastery && upgraded.reviews == before.reviews)
    #expect(try DataStore(directory: directory).sqlite.integer("SELECT total_changes()") == 0)
}

@Test(arguments: [
    "DELETE FROM learner_profile", "UPDATE api_profiles SET id = 'wrong'", "DROP TABLE explanation_cache",
    "ALTER TABLE review_records DROP COLUMN reviewed_at",
    "UPDATE mastery_records SET topic_id = (SELECT id FROM topics WHERE id != mastery_records.topic_id LIMIT 1)",
    "UPDATE review_records SET id = '00000000-0000-0000-0000-000000000001'",
    "UPDATE review_records SET topic_id = (SELECT id FROM topics WHERE id != review_records.topic_id LIMIT 1)",
    "UPDATE explanation_history SET id = '00000000-0000-0000-0000-000000000001'",
    "UPDATE topics SET track_id = (SELECT id FROM tracks WHERE id != topics.track_id LIMIT 1)"
])
func badBackupLeavesLiveDataAndKeysUntouched(damage: String) throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try DataStore(directory: directory)
    let secrets = SecretStore.debugFile(directory)
    var profile = APIProfile(
        presetID: "fixture", name: "测试", protocolKind: .openAICompatible,
        baseURL: "https://old.invalid/v1", modelID: "fixture", requiresKey: true
    )
    try store.saveProfile(profile)
    var knowledge = try store.knowledge()
    let topic = try #require(knowledge.catalog.topics.first?.id)
    knowledge.setMastery(.directMastered, for: [topic])
    knowledge.recordReview(of: topic)
    try store.saveKnowledge(knowledge)
    let entry = TeachingHistoryEntry(id: UUID(), source: "print(1)", language: "Python", result: .init())
    try store.saveHistory(entry, limit: 10)
    let backup = try store.backup()
    try SQLite(backup).execute(damage)
    profile.baseURL = "https://new.invalid/v1"
    try store.saveProfile(profile, key: "fixture-only", in: secrets)
    #expect(throws: DataStoreError.self) { try store.restore(from: backup, clearingKeysIn: secrets) }
    #expect(try store.profiles() == [profile])
    #expect(try secrets.key(for: profile.id) == "fixture-only")
    #expect(try store.sqlite.integer("SELECT count(*) FROM learner_profile") == 1)
    #expect(try store.knowledge() == knowledge)
    #expect(try store.history(id: entry.id) == entry)
}

@Test func restoringProfilesClearsKeysForChangedAndMissingAddresses() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try DataStore(directory: directory)
    let secrets = SecretStore.debugFile(directory)
    var changed = APIProfile(
        presetID: "fixture", name: "地址已换", protocolKind: .openAICompatible,
        baseURL: "https://old.invalid/v1", modelID: "fixture", requiresKey: true
    )
    var missing = changed
    missing.id = UUID()
    missing.name = "已删除服务"
    var unchanged = changed
    unchanged.id = UUID()
    unchanged.name = "地址未改"
    for profile in [changed, missing, unchanged] {
        try store.saveProfile(profile)
        try secrets.setKey("fixture-only", for: profile.id)
    }
    let backup = try store.backup()
    changed.baseURL = "https://new.invalid/v1"
    try store.saveProfile(changed)
    try store.deleteProfile(id: missing.id)

    // 目标库正在写入时 SQLite 会拒绝恢复，两个已清除的凭据都要放回。
    try store.sqlite.transaction {
        #expect(throws: DataStoreError.self) { try store.restore(from: backup, clearingKeysIn: secrets) }
        for profile in [changed, missing, unchanged] {
            let key = try secrets.key(for: profile.id)
            #expect(key == "fixture-only")
        }
    }
    let needsKey = try store.restore(from: backup, clearingKeysIn: secrets)
    #expect(Set(needsKey) == [changed.name, missing.name])
    #expect(try store.profiles().first?.baseURL == "https://old.invalid/v1")
    #expect(try secrets.key(for: changed.id) == nil)
    #expect(try secrets.key(for: missing.id) == nil)
    #expect(try secrets.key(for: unchanged.id) == "fixture-only")
}

@Test func profileKeyIsWrittenWithTheRowAndRolledBackWhenTheRowFails() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try DataStore(directory: directory)
    let secrets = SecretStore.debugFile(directory)
    let profile = APIProfile(
        presetID: "fixture", name: "服务", protocolKind: .openAICompatible,
        baseURL: "https://api.invalid/v1", modelID: "fixture", requiresKey: true
    )

    try store.saveProfile(profile, key: "fixture-only", in: secrets)
    #expect(try store.profiles() == [profile])
    #expect(try secrets.key(for: profile.id) == "fixture-only")
    try store.deleteProfile(id: profile.id, clearingKeyIn: secrets)
    #expect(try store.profiles().isEmpty)
    #expect(try secrets.key(for: profile.id) == nil)

    try store.saveProfile(profile, key: "fixture-old", in: secrets)
    try store.sqlite.execute("DROP TABLE api_profiles")
    #expect(throws: (any Error).self) { try store.saveProfile(profile, key: "fixture-new", in: secrets) }
    #expect(try secrets.key(for: profile.id) == "fixture-old")
    #expect(throws: (any Error).self) { try store.deleteProfile(id: profile.id, clearingKeyIn: secrets) }
    #expect(try secrets.key(for: profile.id) == "fixture-old")

    var settings = DeviceSettings()
    settings.activeProfileID = profile.id
    try store.saveDeviceSettings(settings)
    #expect(throws: (any Error).self) {
        _ = try store.updateProfiles(settings: settings) { $0.activeProfileID = nil } write: {
            try store.deleteProfile(id: profile.id, clearingKeyIn: secrets)
        }
    }
    #expect(try store.deviceSettings() == settings)
    #expect(try secrets.key(for: profile.id) == "fixture-old")
}

@Test func onboardingPreservesConcurrentKnowledgeEdits() throws {
    let catalog = try Curriculum.bundled()
    let topics = Array(catalog.topics.prefix(3).map(\.id))
    let track = try #require(catalog.tracks.first { $0.kind == .language })
    let rule = try #require(catalog.inheritanceRules.first { $0.isEnabled })
    var initial = KnowledgeData(catalog: catalog)
    initial.learner.role = "学生"
    initial.mastery = [.init(topicID: topics[0], state: .directMastered)]
    var current = initial
    current.learner.role = "手动添加的角色"
    current.teachingLanguage = "English"
    current.mastery.append(.init(topicID: topics[1], state: .familiar))

    var draft = OnboardingDraft(initial)
    draft.trackIDs = [track.id]
    draft.masteredIDs = [topics[2]]
    draft.disabledRules = [OnboardingDraft.ruleID(rule)]
    current.applyOnboarding(draft)

    #expect(current.learner.role == "手动添加的角色")
    #expect(current.learner.primaryTrackIDs == [track.id])
    #expect(current.teachingLanguage == "English")
    #expect(current.mastery == [
        .init(topicID: topics[1], state: .familiar), .init(topicID: topics[2], state: .directMastered),
    ])
    #expect(current.catalog.inheritanceRules.first { OnboardingDraft.ruleID($0) == OnboardingDraft.ruleID(rule) }?.isEnabled == false)

    try draft.addLanguage(named: "  \(track.name)  ")
    #expect(draft.addedTrackIDs.isEmpty)
    try draft.addLanguage(named: " Elixir ")
    let elixir = try #require(draft.addedTrackIDs.first)
    let template = catalog.templateTopics(for: elixir)
    draft.role = "  "
    draft.tags = " 后端、 数据，,ML \n 后端 "
    draft.masteredIDs.insert(template[0].id)
    current.applyOnboarding(draft)

    #expect(current.learner.role == nil && current.learner.tags == ["后端", "数据", "ML"])
    #expect(current.catalog.tracks.last == Track(id: elixir, name: "Elixir"))
    #expect(current.catalog.topics.filter { $0.trackID == elixir } == template)
    #expect(current.learner.primaryTrackIDs == [track.id, elixir])
    #expect(current.mastery.contains(.init(topicID: template[0].id, state: .directMastered)))
}

@Test func knowledgeImportKeepsLocalConflictsAndRejectsCycles() throws {
    var local = KnowledgeData(catalog: try Curriculum.bundled())
    let topic = try #require(local.catalog.topics.first)
    local.mastery = [.init(topicID: topic.id, state: .directMastered)]
    var incoming = local
    incoming.mastery = [.init(topicID: topic.id, state: .overrideUnmastered)]
    let data = try KnowledgeTransfer.export(incoming)
    #expect(try KnowledgeTransfer.read(data) == incoming)
    #expect(KnowledgeTransfer.preview(incoming, local: local).conflicts.contains(topic.id))
    #expect(try KnowledgeTransfer.applying(incoming, to: local).mastery == local.mastery)

    let enabledRule = incoming.catalog.inheritanceRules.first { $0.isEnabled }
    let rule = try #require(enabledRule)
    incoming.catalog.inheritanceRules.append(.init(sourceTrackID: rule.targetTrackID, targetTrackID: rule.sourceTrackID))
    #expect(throws: (any Error).self) { try KnowledgeTransfer.applying(incoming, to: local) }
}

@Test func debugCredentialIsIsolatedWithOwnerOnlyPermissions() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = SecretStore.debugFile(directory)
    let id = UUID()
    try store.setKey("fixture-only", for: id)
    let file = directory.appending(path: "DebugCredentials/secrets.json")
    let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
    #expect(attributes[.posixPermissions] as? Int == 0o600)
    #expect(try store.key(for: id) == "fixture-only")
    try store.setKey(nil, for: id)
    #expect(try store.key(for: id) == nil)
}
