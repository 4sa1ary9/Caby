import AppKit
import Testing
@testable import CabyApp

@MainActor
@Test func selectionIconCancelsPreviousDragAndIgnoresOrphanMouseUp() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let model = try CabyModel(directory: directory, secrets: .debugFile(directory))
    let panel = TeachingPanelController(model: model, cancelCapture: {}, explainSelection: {},
                                        translateSource: { _, _ in }, openSettings: {})
    defer { panel.hideBubble() }
    let end = NSPoint(x: 20, y: 5)
    panel.handleOutsideMouse(.leftMouseDown, at: .zero)
    panel.handleOutsideMouse(.leftMouseUp, at: end)
    #expect(panel.pendingBubble == nil)
    try model.updateSettings { $0.showsSelectionIcon = true }
    panel.handleOutsideMouse(.leftMouseDown, at: .zero)
    panel.handleOutsideMouse(.leftMouseUp, at: end)
    let pending = try #require(panel.pendingBubble)
    panel.handleOutsideMouse(.leftMouseDown, at: .zero)
    #expect(pending.isCancelled)
    panel.handleOutsideMouse(.leftMouseUp, at: end)
    let replacement = try #require(panel.pendingBubble)
    panel.hide()
    #expect(replacement.isCancelled)
    panel.handleOutsideMouse(.leftMouseDown, at: .zero)
    panel.hideBubble()
    panel.handleOutsideMouse(.leftMouseUp, at: end)
    #expect(panel.pendingBubble == nil)
}

@MainActor
@Test func menuGroupsKeepSavedShortcutKeys() {
    let groups = CabyShortcut.groups.map { $0.map(\.action.rawValue) }
    #expect(groups == [
        ["selection", "manual", "screenshot"],
        ["translateSelection", "translateScreenshot", "inputTranslation", "recognizeScreenshot"],
    ])
}

@MainActor
@Test func savedShortcutDistinguishesClearedFromUnconfigured() throws {
    let command = try #require(CabyShortcut.all.first)
    let initial = try #require(command.defaultShortcut)
    #expect(command.savedShortcut(in: [:], fallback: initial) == initial)
    #expect(command.savedShortcut(in: ["selection": ""], fallback: initial) == nil)
    let saved = String(decoding: try JSONEncoder().encode(initial), as: UTF8.self)
    #expect(command.savedShortcut(in: ["selection": saved], fallback: nil) == initial)
}
