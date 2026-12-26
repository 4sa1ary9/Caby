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
