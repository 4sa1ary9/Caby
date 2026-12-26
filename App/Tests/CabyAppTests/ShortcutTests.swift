import Foundation
import Testing
@testable import CabyApp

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
