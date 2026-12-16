import Testing
import CabyCore

struct SnippetDetectorTests {
    @Test func recognizesBuiltInTracksWithoutFileMetadata() {
        let examples: [(String, SnippetLanguage, String)] = [
            ("result = [x * 2 for x in data if x > 0]", .python, "python"),
            ("#include <stdio.h>\nint main(void) { return 0; }", .c, "c-cpp"),
            ("std::vector<int> values{1, 2, 3};", .cpp, "c-cpp"),
            ("public static void main(String[] args) { System.out.println(1); }", .java, "java"),
            ("func double(x int) int { return x * 2 }", .go, "go"),
            ("use std::collections::HashMap;\nfn main() { println!(\"hi\"); }", .rust, "rust"),
            ("type Pair<T> = [T, T];", .typescript, "typescript"),
            ("const double = x => x * 2;", .javascript, "javascript"),
            ("lsof -i :8080\nawk '{print $1}' ports.txt", .shell, "shell"),
            ("$ git rebase -i HEAD~3", .git, "git"),
            ("计算两次并返回结果", .unknown, "general"),
        ]
        for (source, language, trackID) in examples {
            let result = SnippetDetector.detect(source)
            #expect(result.language == language, "选区 \(source)")
            #expect(result.trackID == trackID, "选区 \(source)")
        }
    }

    @Test func usesFileAndEditorHintsWithoutOverridingCommandsOrConfusingSharedSyntax() {
        #expect(SnippetDetector.detect("total += 1", fileExtension: ".PY").language == .python)
        #expect(SnippetDetector.detect("const x = 1;", fileExtension: "tsx").language == .typescript)
        #expect(SnippetDetector.detect("total += 1", languageHint: "C++").language == .cpp)
        #expect(SnippetDetector.detect("git status", fileExtension: "py").language == .git)
        #expect(SnippetDetector.detect("fn main() {}", fileExtension: "c").language == .rust)
        #expect(SnippetDetector.detect("func start() {}", fileExtension: "swift").language == .swift)
        #expect(SnippetDetector.detect(#"{"items": [1, 2]}"#, fileExtension: "py").language == .python)
        #expect(SnippetDetector.detect("echo ready\ngit status").language == .shell)
        #expect(SnippetDetector.detect("#!/usr/bin/env zsh\nwhich swift").confidence == .high)
        #expect(SnippetDetector.detect("foo(bar)").confidence == .low)
    }

    @Test func detectsFrameworksAndKeepsJSONOutOfLanguageInheritance() {
        let code = "import torch\nfrom transformers import Trainer\nfrom langgraph.graph import StateGraph"
        let result = SnippetDetector.detect(code)
        #expect(result.language == .python)
        #expect(result.frameworkTrackIDs == ["pytorch", "transformers", "langchain"])
        let json = SnippetDetector.detect("  {\r\n  \"note\": \"torch.Tensor(1)\"\r\n} ", fileExtension: "js")
        #expect(json.language == .json)
        #expect(json.trackID == "general")
        #expect(json.frameworkTrackIDs.isEmpty)
        #expect(SnippetDetector.detect("1234", fileExtension: "json").language == .json)
    }

    @Test func matchesFrameworkImportsAndAliasesOnIdentifierBoundaries() {
        let catalog = Curriculum(tracks: [
            Track(id: "numpy", name: "NumPy", kind: .framework, aliases: ["np", "@org/np.js"])
        ], topics: [])
        for code in ["import numpy as np", "from numpy.linalg import norm", "np.array(x)",
                     "require('np')", #"import { array } from "@org/np.js""#] {
            #expect(SnippetDetector.detect(code, curriculum: catalog).frameworkTrackIDs == ["numpy"])
        }
        for code in ["import numpy_helper", "snp.array(x)", "np_helper.x", "require('@org/npXjs')"] {
            #expect(SnippetDetector.detect(code, curriculum: catalog).frameworkTrackIDs.isEmpty)
        }
    }

    @Test func includesEnabledFrameworkTopicsInTeaching() throws {
        let catalog = Curriculum(tracks: [
            Track(id: "pytorch", name: "PyTorch", kind: .framework, aliases: ["pt"], origin: .builtIn)
        ], topics: [Topic(id: "pt.tensor", trackID: "pytorch", name: "Tensor")])
        var knowledge = KnowledgeData(catalog: catalog)
        let source = SourceSnapshot(text: "pt.tensor(1)", origin: .manual)
        #expect(SnippetDetector.detect(source.text, curriculum: catalog).frameworkTrackIDs.isEmpty)
        knowledge.learner.enabledFrameworkIDs = ["pytorch"]
        let session = try ExplanationSession(source: source, knowledge: knowledge)
        #expect(session.teachingDepth(for: "pt.tensor") == .full)
        #expect(SnippetDetector.detect("import torch\npt.tensor(1)", curriculum: catalog,
                                       enabledFrameworkIDs: ["pytorch"]).frameworkTrackIDs == ["pytorch"])
    }

    @Test func usesNamedCustomTrackWithoutInventingASyntaxIdentity() {
        let catalog = Curriculum(
            tracks: [Track(id: "user.elixir", name: "Elixir", aliases: ["ex"])],
            topics: []
        )
        let example = "   value |> IO.inspect()\r\n"
        let result = SnippetDetector.detect(example, fileExtension: "ex", curriculum: catalog)
        #expect(result.language == .unknown)
        #expect(result.languageLabel == "Elixir")
        #expect(result.trackID == "user.elixir")
        #expect(SnippetDetector.detect(example).trackID == "general")
    }

    @Test func matchesUnicodeSnippetsAndLimitsShebangDetectionToFirstLine() {
        let shell = SnippetDetector.detect("#!/🐱/env zsh\r\n# python3")
        #expect(shell.language == .shell)
        #expect(shell.confidence == .high)
        #expect(SnippetDetector.detect("#!/🐱/env python3.12\r\n# zsh").language == .python)
        let python = SnippetDetector.detect("# 🐱\r\nimport torch")
        #expect(python.language == .python)
        #expect(python.frameworkTrackIDs == ["pytorch"])
        #expect(SnippetDetector.detect("❯ sudo git status --short").language == .git)
    }
}
