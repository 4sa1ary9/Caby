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
    let comment = String(repeating: "a", count: PromptBuilder.maximumSourceLength - 1)
    model.load(.selection, text: "// " + comment, uncertain: false, error: nil)
    #expect(model.submission?.text == comment && model.errorMessage == nil)
    model.resetResult()
}

@MainActor
@Test func targetChangesUseOnlySubmittedTextAndFailedSettingsKeepTheTranslation() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let app = try CabyModel(directory: directory, secrets: .debugFile(directory))
    try app.addProfile(.init(presetID: "fixture", name: "A", protocolKind: .openAICompatible,
                             baseURL: "https://fixture.invalid", modelID: "a", requiresKey: true))
    let model = TranslationModel(app: app)
    defer { model.resetResult() }
    model.load(.input, text: "", uncertain: false, error: nil)
    let markdown = "## 原文\n正文"
    model.edit(markdown)
    model.selectTarget("English")
    #expect(model.submission == nil && model.lanes.first?.isGenerating == false)
    model.translate()
    model.edit("尚未提交的文字")
    model.selectTarget("日本語")
    let lane = try #require(model.lanes.first)
    #expect(model.submission?.text == markdown && model.submission?.target == "日本語")
    #expect(model.draftChanged && model.submission?.isMarkdown == true)
    let settingsFile = directory.appending(path: "device-settings.json")
    try FileManager.default.removeItem(at: settingsFile)
    try FileManager.default.createDirectory(at: settingsFile, withIntermediateDirectories: false)
    model.selectTarget(nil)
    #expect(model.errorMessage != nil && model.target == "日本語")
    #expect(model.lanes.first === lane && lane.isGenerating && model.submission?.target == "日本語")
    try FileManager.default.removeItem(at: settingsFile)
    try app.updateSettings { $0.translationTarget = nil }
    model.retry()
    #expect(model.submission?.text == markdown && model.submission?.target == nil)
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
    #expect(model.errorMessage != nil && idle.failure == nil)
    #expect(!idle.isGenerating)
    model.select(.polish, for: idle)
    #expect(!idle.canRetry)
    model.retry(idle)
    #expect(idle.isGenerating)
}

@MainActor
@Test func retriesUseTheLatestEnabledServiceAndIgnoreDetachedCards() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let app = try CabyModel(directory: directory, secrets: .debugFile(directory))
    var first = APIProfile(presetID: "fixture", name: "A", protocolKind: .openAICompatible,
                           baseURL: "https://fixture.invalid", modelID: "a", requiresKey: true)
    try app.addProfile(first)
    let second = APIProfile(presetID: "fixture", name: "B", protocolKind: .openAICompatible,
                            baseURL: "https://fixture.invalid", modelID: "b", requiresKey: true)
    try app.addProfile(second)
    let model = TranslationModel(app: app)
    defer { model.resetResult() }
    model.load(.selection, text: "original", uncertain: false, error: nil)
    let original = try #require(model.lanes.first)
    first.modelID = "edited"
    try app.saveProfile(first, key: nil)
    try app.updateSettings { $0.selectTranslationPreset(TranslationPreset.polish.id, for: first.id) }
    #expect(original.profile.modelID == "a" && original.submittedPreset == .translate)
    #expect(model.preset(of: original) == .polish)
    model.retry(original)
    #expect(original.profile == first && original.submittedPreset == .polish && model.preset(of: original) == .polish)
    model.stop(original)
    try app.deleteProfile(id: first.id)
    #expect(model.firstExpandedLane == nil)
    model.retry(original)
    model.select(.translate, for: original)
    #expect(!original.isGenerating && app.settings.translationPresetIDs.isEmpty)
    model.syncProfiles()
    let replacement = try #require(model.lanes.first)
    #expect(replacement.id == second.id && !replacement.isGenerating)
    model.retry()
    #expect(!replacement.isGenerating)
    try app.updateSettings { $0.setTranslationCollapsed(true, for: second.id) }
    model.retry(replacement)
    #expect(!replacement.isGenerating)
    try app.updateSettings { $0.setTranslationCollapsed(false, for: second.id) }
    model.retry(replacement)
    #expect(replacement.isGenerating)
}

@MainActor
@Test func stoppingOneTranslationKeepsComparisonRunningAndAllowsRetry() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let app = try CabyModel(directory: directory, secrets: .debugFile(directory))
    for name in ["a", "b"] {
        try app.addProfile(.init(presetID: "fixture", name: name, protocolKind: .openAICompatible,
                                 baseURL: "https://fixture.invalid", modelID: name, requiresKey: true))
    }
    let model = TranslationModel(app: app)
    defer { model.resetResult() }
    model.load(.selection, text: "original", uncertain: false, error: nil)
    model.toggle(app.profiles[1])
    let first = try #require(model.lanes.first)
    let second = try #require(model.lanes.last)
    model.stop(first)
    #expect(!first.isGenerating && first.waitingSince == nil && first.canRetry)
    #expect(second.isGenerating && model.firstExpandedLane === first)
    model.edit("draft")
    model.retry()
    #expect(first.isGenerating && model.submission?.text == "original")
}

@MainActor
@Test func translationAboveSelectionKeepsBottomUntilDragged() {
    let screen = CGRect(x: 0, y: 0, width: 1200, height: 800)
    let selection = CGRect(x: 100, y: 130, width: 90, height: 20)
    let above = TranslationPanelController.anchoredFrame(near: selection, in: screen, width: 420)
    #expect(above.locksBottom && above.frame.minY == selection.maxY + 8)
    let grown = TranslationPanelController.fittedFrame(above.frame, in: screen, contentHeight: 900, locksBottom: above.locksBottom)
    #expect(grown.minY == above.frame.minY && grown.maxY == 794)
    let shrunk = TranslationPanelController.fittedFrame(grown, in: screen, contentHeight: 96, locksBottom: above.locksBottom)
    #expect(shrunk.minY == above.frame.minY && shrunk.height == 96)
    let moved = shrunk.offsetBy(dx: 30, dy: 100)
    let resized = TranslationPanelController.fittedFrame(moved, in: screen, contentHeight: 160, locksBottom: false)
    #expect(resized.maxY == moved.maxY && resized.height == 160)
}
