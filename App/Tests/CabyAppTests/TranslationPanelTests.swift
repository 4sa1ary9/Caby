import AppKit
import CabyCore
import Testing
@testable import CabyApp

@MainActor
@Test func translationTextWrapsAroundCopyButtonAfterResize() throws {
    let view = NativeSelectableText.SelectableNSTextView()
    view.configureReadOnlyWrapping(inset: .zero)
    view.topRightExclusion = CGSize(width: 24, height: 18)
    view.textStorage?.setAttributedString(.plainProse(String(repeating: "译文", count: 40), size: 14))
    let layout = try #require(view.layoutManager)
    for width: CGFloat in [372, 272] {
        view.setFrameSize(NSSize(width: width, height: 200))
        view.layoutSubtreeIfNeeded()
        var range = NSRange()
        let first = layout.lineFragmentRect(forGlyphAt: 0, effectiveRange: &range)
        let second = layout.lineFragmentRect(forGlyphAt: NSMaxRange(range), effectiveRange: nil)
        #expect(first.maxX == width - view.topRightExclusion.width)
        #expect(second.maxX == width)
    }
}

@MainActor
@Test func translationInputVisibilityPersistsBySource() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let model = try TranslationModel(app: CabyModel(directory: directory, secrets: .debugFile(directory)))
    model.load(.selection, text: "first", uncertain: false, error: nil)
    model.toggleInput()
    model.load(.selection, text: "second", uncertain: false, error: nil)
    #expect(!model.showsInput)
    model.load(.selection, text: "", uncertain: false, error: "取词失败")
    model.edit("draft")
    #expect(model.showsInput)

    let app = try CabyModel(directory: directory, secrets: .debugFile(directory))
    let reopened = TranslationModel(app: app)
    reopened.load(.screenshot, text: "screenshot", uncertain: false, error: nil)
    #expect(reopened.showsInput)
    reopened.toggleInput()
    reopened.load(.teaching, text: "source", uncertain: false, error: nil)
    #expect(!reopened.showsInput)
    reopened.toggleInput()
    #expect(app.settings.showsSelectionTranslationInput && !app.settings.showsScreenshotTranslationInput)
    reopened.load(.input, text: "", uncertain: false, error: nil)
    #expect(reopened.showsInput && !reopened.canToggleInput)
}

@MainActor
@Test func savingCardSettingsDoesNotDismissAnUnresolvedInputError() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let app = try CabyModel(directory: directory, secrets: .debugFile(directory))
    try app.addProfile(.init(presetID: "fixture", name: "a", protocolKind: .openAICompatible,
                             baseURL: "https://fixture.invalid", modelID: "a", requiresKey: true))
    let model = TranslationModel(app: app)
    let input = String(repeating: "a", count: PromptBuilder.maximumSourceLength + 1)
    model.load(.input, text: input, uncertain: false, error: nil)
    let message = try #require(model.errorMessage)
    let lane = try #require(model.lanes.first)
    model.toggleCollapsed(lane)
    #expect(model.isCollapsed(lane) && model.errorMessage == message)
    model.edit("short")
    #expect(model.errorMessage == nil && model.submission == nil)
}

@MainActor
@Test func switchingTranslationServiceKeepsOtherCards() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let app = try CabyModel(directory: directory, secrets: .debugFile(directory))
    let profiles = ["a", "b", "c"].map {
        APIProfile(presetID: "fixture", name: $0, protocolKind: .openAICompatible,
                   baseURL: "https://fixture.invalid", modelID: $0, requiresKey: true)
    }
    for profile in profiles { try app.addProfile(profile) }
    let model = TranslationModel(app: app)
    defer { model.resetResult() }
    model.load(.input, text: "", uncertain: false, error: nil)
    model.edit("original")
    let initial = try #require(model.lanes.first)
    model.retry()
    model.retry(initial)
    #expect(model.submission == nil && !initial.isGenerating)
    model.toggle(profiles[1], replacing: initial)
    #expect(app.translationProfiles == [profiles[1]] && model.submission == nil)
    try app.updateKnowledge { $0.teachingLanguage = "  " }
    model.translate()
    #expect(model.submission?.teachingLanguage == "简体中文")
    let first = try #require(model.lanes.first)
    model.toggle(profiles[0])
    let comparison = try #require(model.lanes.first)
    model.edit("draft")
    model.retry()
    #expect(model.text == "draft" && model.submission?.text == "original")
    #expect(model.lanes.first === comparison && comparison.isGenerating)
    model.toggle(profiles[2], replacing: first)
    #expect(app.translationProfiles.map(\.modelID) == ["a", "c"])
    #expect(!first.isGenerating && model.lanes.first === comparison)
    #expect(model.lanes.last?.isGenerating == true && model.submission?.text == "original")
    model.toggle(profiles[0])
    #expect(app.translationProfiles == [profiles[2]])
    try app.updateSettings { $0.setTranslationCollapsed(true, for: profiles[0].id) }
    model.toggle(profiles[0])
    let idle = try #require(model.lanes.first)
    try app.updateSettings { $0.setTranslationCollapsed(false, for: idle.id) }
    model.edit("")
    model.retry()
    #expect(!idle.isGenerating && model.submission?.text == "original")
    let settingsFile = directory.appending(path: "device-settings.json")
    try FileManager.default.removeItem(at: settingsFile)
    try FileManager.default.createDirectory(at: settingsFile, withIntermediateDirectories: false)
    model.toggleCollapsed(idle)
    model.retry()
    #expect(model.errorMessage != nil && idle.errorMessage == nil)
    #expect(!idle.isGenerating)
    model.select(.polish, for: idle)
    #expect(!idle.canRetry)
    model.retry(idle)
    #expect(idle.isGenerating)
}
