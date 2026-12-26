import AppKit
import Testing
@testable import CabyApp

@MainActor
@Test func selectionIconRequiresOriginalDocumentRangeAndExactText() {
    func target(_ text: String? = "éx", file: String = "a", start: Int = 7, x: CGFloat = 20) -> SelectionCapture.Target {
        .init(app: .current, text: text, range: NSRange(location: start, length: 2), title: "编辑器",
              documentURL: URL(filePath: "/tmp/" + file), bounds: CGRect(x: x, y: 0, width: 12, height: 20))
    }
    let icon = target()
    #expect(target(x: 130).matches(icon))
    #expect(!target(file: "b").matches(icon))
    #expect(!target(start: 9).matches(icon))
    #expect(!target("e\u{301}x").matches(icon))
    #expect(!target(nil, x: 130).matches(target(nil)))
    #expect(!target("", x: 130).matches(target("")))
}

@MainActor
@Test func selectionRejectsAnotherApplicationAndCancelledRequestBeforeReading() async throws {
    await #expect(throws: SelectionCapture.Error.sourceChanged) {
        try await SelectionCapture.target(in: .current)
    }
    let request = Task { try await SelectionCapture.target(in: .current) }
    request.cancel()
    await #expect(throws: CancellationError.self) { try await request.value }
}

@MainActor
@Test func selectionIconCancelsPreviousDragAndIgnoresOrphanMouseUp() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let model = try CabyModel(directory: directory, secrets: .debugFile(directory))
    let panel = TeachingPanelController(model: model, cancelCapture: {}, explainSelection: { _ in },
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
