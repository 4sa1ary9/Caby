import AppKit
import CabyCore
import Testing
@testable import CabyApp

@MainActor
@Test func textCopyPreservesLineEndingsAndRejectsEmptyReplacement() {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let feedback = CopyFeedback<String>()
    let source = "  print(\"中文\")\r\n\t# 原文\n"
    feedback.copy(source, for: "代码", to: board)
    #expect(feedback.matches(source, for: "代码"))
    #expect(!feedback.matches(source + "新内容", for: "代码"))
    #expect(!feedback.matches(source, for: "回答"))
    #expect(board.string(forType: .string)?.utf8.elementsEqual(source.utf8) == true)
    let revision = board.changeCount
    feedback.copy("", for: "回答", to: board)
    #expect(board.changeCount == revision && feedback.target == nil)
}

@MainActor
@Test func translationCopyRequiresVisibleTextButKeepsItsWhitespace() {
    let lane = TranslationModel.Lane(profile: APIProfile(
        presetID: "fixture", name: "翻译", protocolKind: .openAICompatible,
        baseURL: "https://fixture.invalid", modelID: "a", requiresKey: false
    ))
    lane.append(" \r\n\t")
    lane.finish()
    #expect(lane.result.isEmpty)
    lane.append("  ")
    lane.append("译文\n")
    lane.finish()
    #expect(lane.result == "  译文\n")
}

@MainActor
@Test(arguments: [true, false])
func temporarySelectionRestoresMultipleItemsEvenWithoutText(hasText: Bool) async throws {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let first = NSPasteboardItem()
    first.setString("原文", forType: .string)
    first.setString("<p>原文</p>", forType: .html)
    let second = NSPasteboardItem()
    second.setString("第二项", forType: .string)
    try #require(board.writeObjects([first, second]))

    let selected = try await SelectionCapture.readTemporaryCopy(
        from: board, timeout: .milliseconds(40), sourceIsActive: { true }
    ) {
        if hasText { return board.copyText("  选区\n") }
        board.clearContents()
        return board.setData(Data([1, 2, 3]), forType: .init("com.caby.fixture"))
    }
    #expect(selected == (hasText ? "  选区\n" : nil))
    #expect(board.pasteboardItems?.compactMap { $0.string(forType: .string) } == ["原文", "第二项"])
    #expect(board.string(forType: .html) == "<p>原文</p>")
}

@MainActor
@Test func temporarySelectionIgnoresAnotherCopyWhileWaitingForText() async throws {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    try #require(board.copyText("原文"))
    let selected = try await SelectionCapture.readTemporaryCopy(
        from: board, timeout: .milliseconds(100), sourceIsActive: { true }
    ) {
        board.clearContents()
        Task { @MainActor in _ = board.copyText("用户后续复制") }
        return true
    }
    #expect(selected == nil)
    #expect(board.string(forType: .string) == "用户后续复制")
}

@MainActor
@Test func temporarySelectionRejectsTwoCopiesBeforeTheFirstPoll() async throws {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    try #require(board.copyText("原文"))
    let selected = try await SelectionCapture.readTemporaryCopy(
        from: board, timeout: .milliseconds(40), sourceIsActive: { true }
    ) {
        board.copyText("临时选区") && board.copyText("用户新复制")
    }
    #expect(selected == nil && board.string(forType: .string) == "用户新复制")
}

@MainActor
@Test func temporarySelectionChecksAtTheDeadlineAndRestoresEmptyClipboard() async throws {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    board.clearContents()
    let selected = try await SelectionCapture.readTemporaryCopy(
        from: board, timeout: .zero, sourceIsActive: { true }
    ) {
        board.copyText("立即返回")
    }
    #expect(selected == "立即返回" && (board.types ?? []).isEmpty)
}

@MainActor
@Test func temporarySelectionLeavesUnattributedNonTextAlone() async throws {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    try #require(board.copyText("原文"))
    let format = NSPasteboard.PasteboardType("com.caby.independent")
    let selected = try await SelectionCapture.readTemporaryCopy(
        from: board, timeout: .milliseconds(40), sourceIsActive: { true }
    ) {
        Task { @MainActor in
            board.clearContents()
            _ = board.setData(Data([4, 5]), forType: format)
        }
        return true
    }
    #expect(selected == nil && board.data(forType: format) == Data([4, 5]))
}

@MainActor
@Test func temporarySelectionDoesNotTouchTextFromANewFrontmostApp() async throws {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    try #require(board.copyText("原文"))
    var sourceIsActive = true
    let selected = try await SelectionCapture.readTemporaryCopy(
        from: board, timeout: .milliseconds(40), sourceIsActive: { sourceIsActive }
    ) {
        Task { @MainActor in
            sourceIsActive = false
            _ = board.copyText("新应用复制的文字")
        }
        return true
    }
    #expect(selected == nil && board.string(forType: .string) == "新应用复制的文字")
}
