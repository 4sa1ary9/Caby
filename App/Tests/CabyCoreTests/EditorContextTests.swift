import Foundation
import Testing
@testable import CabyCore

@Test func editorContextKeepsDeclarationsLinesAndPromptBudget() throws {
    let body = (1...200).map { "value_\($0) = \($0)" }
    let buffer = (["import os", "from pathlib import Path"] + body + ["print(value_100)"] + body).joined(separator: "\n")
    let selected = "print(value_100)"
    let range = NSRange(try #require(buffer.range(of: selected)), in: buffer)
    let title = String(repeating: "长", count: 300)

    let (context, lines) = try #require(PromptContext.surrounding(range, in: buffer, selectedText: selected, title: title))
    #expect(context.fileOrWindowName?.count == 200)
    #expect(context.text.hasPrefix("导入与声明\nimport os\nfrom pathlib import Path\n\n选区之前\n"))
    #expect(context.text.contains("\n选区之后\n\nvalue_1 = 1"))
    #expect(lines == 143...263)
    #expect(try PromptBuilder.build(PromptInput(source: selected, requestedSections: [.overview], authorizedContext: context)).user.contains("value_199"))

    #expect(PromptContext.surrounding(range, in: buffer, selectedText: "print(value_101)", title: nil) == nil)
    #expect(PromptContext(title: "  ") == nil)
    #expect(PromptContext(title: "main.py")?.fileOrWindowName == "main.py")
}
