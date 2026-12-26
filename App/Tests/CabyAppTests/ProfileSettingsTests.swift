import CabyCore
import Foundation
import Testing
@testable import CabyApp

@MainActor
@Test func failedProfileChangesKeepSavedAndVisibleSelectionsInSync() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let secrets = SecretStore.debugFile(directory)
    let app = try CabyModel(directory: directory, secrets: secrets)
    let first = APIProfile(presetID: "fixture", name: "A", protocolKind: .openAICompatible,
                           baseURL: "https://fixture.invalid", modelID: "a", requiresKey: true)
    let settingsFile = directory.appending(path: "device-settings.json")
    try FileManager.default.createDirectory(at: settingsFile, withIntermediateDirectories: false)
    #expect(throws: (any Error).self) { try app.addProfile(first) }
    #expect(app.profiles.isEmpty && app.settings.activeProfileID == nil)
    #expect(try DataStore(directory: directory).profiles().isEmpty)
    try FileManager.default.removeItem(at: settingsFile)

    try app.addProfile(first)
    var invalid = first
    invalid.timeout = 0
    #expect(throws: LLMClientError.invalidParameters) { try app.saveProfile(invalid, key: "fixture-key") }
    invalid = first
    invalid.baseURL = "not a URL"
    #expect(throws: LLMClientError.invalidBaseURL) { try app.saveProfile(invalid, key: "fixture-key") }
    #expect(RequestFailure(LLMClientError.httpStatus(307)).needsSettings)
    #expect(app.profiles == [first])
    #expect(try app.profileKey(for: first.id) == nil)
    var second = first
    second.id = UUID()
    second.name = "B"
    try app.addProfile(second)
    try app.updateSettings {
        $0.setTranslationProfile(first.id, enabled: true, current: [], collapsed: true)
        $0.selectTranslationPreset(TranslationPreset.polish.id, for: first.id)
    }
    let before = app.settings
    let credentialFolder = directory.appending(path: "DebugCredentials")
    try FileManager.default.createDirectory(at: credentialFolder, withIntermediateDirectories: true)
    try Data("invalid".utf8).write(to: credentialFolder.appending(path: "secrets.json"))
    #expect(throws: (any Error).self) { try app.deleteProfile(id: first.id) }
    let reopened = try CabyModel(directory: directory, secrets: secrets)
    #expect(app.settings == before && reopened.settings == before)
    #expect(app.profiles == [first, second] && reopened.profiles == app.profiles)

    try FileManager.default.removeItem(at: credentialFolder)
    try app.deleteProfile(id: first.id)
    #expect(app.activeProfile == second && app.translationProfiles == [second])
    #expect(app.settings.translationProfileIDs.isEmpty && app.settings.collapsedTranslationProfileIDs.isEmpty)
    #expect(app.settings.translationPresetIDs.isEmpty)
    #expect(try DataStore(directory: directory).deviceSettings() == app.settings)
}
