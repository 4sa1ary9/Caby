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
    for (topicID, state) in zip(topicIDs, [MasteryRecord.State.understood, .familiar]) {
        try store.setMastery(topicIDs: [topicID], state: state)
    }
    #expect(try store.knowledge().mastery.map(\.state.rawValue).sorted() == ["familiar", "understood"])
    try store.setMastery(topicIDs: topicIDs, state: nil)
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
    try JSONSerialization.data(withJSONObject: saved).write(to: file)

    var settings = try store.deviceSettings()
    #expect(settings.lessonLayout == .cards)
    #expect(!settings.showsTopicsInSidebar)
    #expect(settings.sidebarWidth == 325)
    #expect(!settings.panelPinned)
    settings.lessonLayout = .overview
    settings.showsTopicsInSidebar = true
    settings.sidebarWidth = 390
    settings.panelPinned = true
    try store.saveDeviceSettings(settings)
    #expect(try store.deviceSettings() == settings)
}

@Test func persistenceRoundTripAndBackupRestore() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try DataStore(directory: directory)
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
    try store.setMastery(topicIDs: [topic.id], state: .directMastered)
    let backup = try store.backup()
    try store.setMastery(topicIDs: [topic.id], state: .overrideUnmastered)
    let needsKey = try store.restore(from: backup, clearingKeysIn: .debugFile(directory))
    #expect(needsKey.isEmpty)
    let reopened = try DataStore(directory: directory)
    #expect(try reopened.knowledge().mastery == [.init(topicID: topic.id, state: .directMastered)])
    #expect(try reopened.profiles() == [profile])
    #expect(try reopened.deviceSettings() == deviceSettings)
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

    let needsKey = try store.restore(from: backup, clearingKeysIn: secrets)
    #expect(Set(needsKey) == [changed.name, missing.name])
    #expect(try store.profiles().first?.baseURL == "https://old.invalid/v1")
    #expect(try secrets.key(for: changed.id) == nil)
    #expect(try secrets.key(for: missing.id) == nil)
    #expect(try secrets.key(for: unchanged.id) == "fixture-only")
}

@Test func onboardingPreservesConcurrentKnowledgeEdits() throws {
    let catalog = try Curriculum.bundled()
    let topics = Array(catalog.topics.prefix(3).map(\.id))
    let track = try #require(catalog.tracks.first { $0.kind == .language })
    var initial = KnowledgeData(catalog: catalog)
    initial.mastery = [.init(topicID: topics[0], state: .directMastered)]
    var current = initial
    current.learner.role = "手动添加的角色"
    current.teachingLanguage = "English"
    current.mastery.append(.init(topicID: topics[1], state: .familiar))

    var choices = initial.learner
    choices.primaryTrackIDs = [track.id]
    current.applyOnboardingChoices(choices, mastered: [topics[2]], from: initial)

    #expect(current.learner.role == "手动添加的角色")
    #expect(current.learner.primaryTrackIDs == [track.id])
    #expect(current.teachingLanguage == "English")
    #expect(current.mastery == [
        .init(topicID: topics[1], state: .familiar), .init(topicID: topics[2], state: .directMastered),
    ])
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
