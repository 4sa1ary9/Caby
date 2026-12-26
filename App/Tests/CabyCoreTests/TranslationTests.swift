import Foundation
import Testing
import CabyCore

struct TranslationTests {
    @Test func translationMenuKeepsCollapsePreferenceWhileSettingsCanClearIt() {
        var settings = DeviceSettings()
        let a = UUID(), b = UUID()
        settings.activeProfileID = a
        settings.setTranslationCollapsed(true, for: a)
        #expect(settings.translationProfileIDs.isEmpty)
        settings.setTranslationProfile(a, enabled: false, current: [a], collapsed: false)
        #expect(settings.collapsedTranslationProfileIDs == [a])
        settings.setTranslationProfile(a, enabled: false, current: [a, b])
        #expect(settings.translationProfileIDs == [b] && settings.collapsedTranslationProfileIDs == [a])
        settings.setTranslationProfile(a, enabled: true, current: [b])
        #expect(settings.translationProfileIDs == [b, a])
        settings.setTranslationProfile(a, enabled: false, current: [a, b], collapsed: false)
        #expect(settings.translationProfileIDs == [b] && settings.collapsedTranslationProfileIDs.isEmpty)
    }

    @Test func translationSelectionUsesAvailableProfilesAndCleansUpRemovedPresets() {
        let profiles = ["A", "B"].map {
            APIProfile(presetID: "fixture", name: $0, protocolKind: .openAICompatible,
                       baseURL: "https://fixture.invalid", modelID: $0, requiresKey: true, temperature: 0.3)
        }
        var settings = DeviceSettings()
        settings.activeProfileID = profiles[0].id
        settings.translationProfileIDs = [UUID()]
        #expect(settings.translationProfiles(from: profiles) == [profiles[0]])
        settings.translationProfileIDs = profiles.reversed().map(\.id)
        #expect(settings.translationProfiles(from: profiles) == profiles)

        var preset = TranslationPreset.custom(named: "注释")
        settings.saveTranslationPreset(preset)
        settings.selectTranslationPreset(preset.id, for: profiles[0].id)
        settings.selectTranslationPreset(TranslationPreset.polish.id, for: profiles[1].id)
        preset.maxOutputTokens = 2048
        settings.saveTranslationPreset(preset)
        var request = profiles[0]
        settings.translationPreset(for: request.id).apply(to: &request)
        #expect(request.maxOutputTokens == 2048 && request.temperature == 0.3 && request.thinkingEffort == .off)
        settings.removeTranslationPreset(preset.id)
        settings.removeTranslationPreset(TranslationPreset.polish.id)
        #expect(settings.translationPresets == [.translate, .polish])
        #expect(settings.translationPresetIDs == [profiles[1].id.uuidString: TranslationPreset.polish.id])
        #expect(settings.translationPreset(for: profiles[0].id) == .translate)
    }

    @Test func presetsBuildRequestsAndFillVariablesOnce() {
        let builtIn = PromptBuilder.translation(
            preset: .translate, source: "Hello world", target: nil, teachingLanguage: "简体中文", isMarkdown: false
        )
        #expect(builtIn.user == "Hello world")
        #expect(builtIn.system == PromptBuilder.translation(source: "Hello world", target: nil, teachingLanguage: "简体中文"))
        let polish = PromptBuilder.translation(
            preset: .polish, source: "i has a apple", target: "日本語", teachingLanguage: "简体中文", isMarkdown: false
        )
        #expect(polish.user == "i has a apple" && polish.system.contains("不要翻译") && !polish.system.contains("日本語"))

        var custom = TranslationPreset(name: "注释", mode: .custom, systemPrompt: "把$query.detectFromLang译成$query.detectToLang。",
                                       userPrompt: "原文：$query.text")
        let source = "The variable $query.detectToLang is reserved."
        let filled = PromptBuilder.translation(
            preset: custom, source: source, target: nil, teachingLanguage: "简体中文", isMarkdown: false
        )
        #expect(filled.system == "把English译成简体中文。")
        #expect(filled.user == "原文：\(source)")
        custom.userPrompt = "  "
        #expect(PromptBuilder.translation(
            preset: custom, source: "你好，世界", target: "日本語", teachingLanguage: "简体中文", isMarkdown: false
        ) == (system: "把简体中文译成日本語。", user: "你好，世界"))
    }

    @Test func automaticTargetFollowsTeachingLanguage() {
        #expect(TranslationText.automaticTarget(for: "Hello, how are you today?", teachingLanguage: "简体中文") == "简体中文")
        #expect(TranslationText.automaticTarget(for: "今天天气很好，我们去公园散步吧。", teachingLanguage: "简体中文") == "English")
        #expect(TranslationText.automaticTarget(for: "Hello, how are you today?", teachingLanguage: "English") == "简体中文")
        for language in ["english", "英语"] {
            #expect(TranslationText.automaticTarget(for: "Hello, how are you today?", teachingLanguage: language) == "简体中文")
        }
        #expect(TranslationText.detectedLanguage("你好，世界") == "简体中文")
        #expect(TranslationText.detectedLanguage("這個變數儲存使用者設定。") == "繁體中文")
    }

    @Test func presetSettingsDefaultForOldFilesAndFallBackAfterDeletion() throws {
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(DeviceSettings())) as? [String: Any])
        json.removeValue(forKey: "translationPresets")
        json.removeValue(forKey: "translationPresetIDs")
        var settings = try JSONDecoder().decode(DeviceSettings.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(settings.translationPresets == [.translate, .polish])
        let profile = UUID()
        #expect(settings.translationPreset(for: profile) == .translate)
        let custom = TranslationPreset.custom(named: "自定义")
        settings.translationPresets.append(custom)
        settings.translationPresetIDs[profile.uuidString] = custom.id
        let saved = try JSONDecoder().decode(DeviceSettings.self, from: JSONEncoder().encode(settings))
        #expect(saved.translationPreset(for: profile) == custom)
        settings.translationPresets.removeLast()
        #expect(settings.translationPreset(for: profile) == .translate)
        var editedDefault = TranslationPreset.translate
        editedDefault.maxOutputTokens = 2048
        settings.saveTranslationPreset(editedDefault)
        #expect(settings.translationPreset(for: profile) == editedDefault)
        #expect(settings.translationPreset(for: UUID()) == editedDefault)
    }

    @Test func detectsMarkdownBlocks() {
        for text in [
            "# Title\nBody", "###### Title\nBody", "```swift\nlet x = 1\n```",
            "~~~\ntext\n~~~", "| A | B |\n| :--- | ---: |", "A | B\n---|---", "> Quote",
            "- first\n- second", "1. first\n2. second"
        ] {
            #expect(TranslationText.isMarkdown(text))
        }
        for text in [
            // 全是 # 或 * 开头的行与 Python 注释、JSDoc 无法区分，Caby 优先按代码注释处理。
            "# comment\n# another comment", " * first\n * second", "* one\n* two",
            "ordinary\nwrapped text", "// first\n// second", "/**\n * first\n * second\n */",
            "let my_value = a * b\nprint(my_value)", "#include <stdio.h>", "####### too many",
            "one | two", "---", "*", "_", "- one item", "1. one item"
        ] {
            #expect(!TranslationText.isMarkdown(text))
        }
    }

    @Test func preservesCapturedMarkdownBeforeCommentStrippingAndReflow() {
        for text in ["# Title\nBody", "# Title\r\nBody  \r\nNext", "A | B\n---|---\n1 | 2", "# 标题\n---\n## 小节"] {
            #expect(TranslationText.isMarkdown(text))
            #expect(TranslationText.prepareCapturedText(text, stripsCommentMarkers: true) == text)
            #expect(TranslationText.prepareCapturedText(text, stripsCommentMarkers: false) == text)
        }
        #expect(TranslationText.prepareCapturedText("// first\n// second", stripsCommentMarkers: true) == "first second")
        #expect(TranslationText.prepareCapturedText("# Compute the sum\n# of values", stripsCommentMarkers: true) == "Compute the sum of values")
    }

    @Test func requestsMarkdownSourceOnlyForMarkdown() {
        let prompt = PromptBuilder.translation(source: "# Title\nBody", target: "中文", teachingLanguage: "English", isMarkdown: true)
        #expect(prompt.contains("相同的 Markdown 结构") && prompt.contains("只翻译自然语言"))
        #expect(prompt.contains("URL、图片地址、代码块、行内代码") && prompt.contains("逐字保留"))
        #expect(prompt.contains("直接输出 Markdown 源码") && prompt.contains("不要用代码块包裹整篇译文"))
        let plain = PromptBuilder.translation(source: "Plain text", target: "中文", teachingLanguage: "English")
        #expect(plain.contains("只输出译文") && !plain.contains("Markdown 源码"))
    }

    @Test func joinsEnglishWrapsAndSplitWords() {
        #expect(TranslationText.joinSoftWraps("Image segmen-\r\ntation is\nuseful.") == "Image segmentation is useful.")
        #expect(TranslationText.joinSoftWraps("GPU-\nBased") == "GPU- Based")
    }

    @Test func joinsCJKWithoutSpaces() {
        #expect(TranslationText.joinSoftWraps("这是一段\n中文。\n日本語\n한국어") == "这是一段中文。日本語한국어")
    }

    @Test func preservesListBoundaries() {
        let list = "Items\n- first\nitem\n* second\n• third\n1. fourth\n2) fifth"
        #expect(TranslationText.joinSoftWraps(list) == "Items\n- first item\n* second\n• third\n1. fourth\n2) fifth")
    }

    @Test func keepsBlankLinesBetweenParagraphs() {
        #expect(TranslationText.joinSoftWraps("one\ntwo\n\n\n三\n四") == "one two\n\n\n三四")
    }

    @Test func leavesCodeUntouched() {
        for code in [
            "#include <stdio.h>\r\n#define LIMIT 2", "#!/bin/zsh", "#if DEBUG\n#endif",
            "// description\nreturn value", "# note\nx + y", "/**/", "/* */", "*",
            "/* note */ int x = 1;", "<!-- note --> <div>text</div>", "#selector(save:)", "# include <stdio.h>"
        ] {
            let prepared = TranslationText.prepareCapturedText(code, stripsCommentMarkers: true)
            #expect(Array(prepared.utf8) == Array(code.utf8), "应保留原文 \(code.debugDescription)")
        }
        let comments = "// first\r\n// second"
        #expect(TranslationText.prepareCapturedText(comments, stripsCommentMarkers: false).utf8.elementsEqual(comments.utf8))
        for code in ["def double(x):\n    return x * 2", "let x = 2;\r\nrun(x);", "x = 1\nprint(x)", "print(x)\nprint(y)"] {
            #expect(TranslationText.joinSoftWraps(code) == code)
        }
    }

    @Test func stripsMarkersWhenEveryLineIsComment() {
        let lines = "  // Returns the sum\n  // of a and b."
        #expect(TranslationText.joinSoftWraps(TranslationText.stripCommentMarkers(lines)) == "Returns the sum of a and b.")
        let doc = "/**\n * Returns the sum\n * of a and b.\n *\n * @param a first\n */"
        #expect(TranslationText.stripCommentMarkers(doc) == "Returns the sum\nof a and b.\n\n@param a first")
        #expect(TranslationText.stripCommentMarkers("# 计算总和\n## 第二行") == "计算总和\n第二行")
        #expect(TranslationText.stripCommentMarkers("<!-- note -->") == "note")
        #expect(TranslationText.stripCommentMarkers("-- SQL note") == "SQL note")
        for mixed in ["# comment\nprint(x)", "let x = 1 // note", "plain text", "a - b\n-- c"] {
            #expect(TranslationText.stripCommentMarkers(mixed) == mixed)
        }
    }

    @Test func usesDictionaryOnlyForSingleTerms() {
        for term in [" yield\n", "camelCase", "PascalCase", "gradient_accumulation_steps", "kebab-case", "os.path", "$var"] {
            let prompt = PromptBuilder.translation(source: term, target: "日本語", teachingLanguage: "简体中文")
            #expect(prompt.contains("词典式释义") && prompt.contains("日本語"))
        }
        for text in ["two words", "os.path()", "中文", String(repeating: "x", count: 65)] {
            let prompt = PromptBuilder.translation(source: text, target: nil, teachingLanguage: "简体中文")
            #expect(prompt.contains("只输出译文") && prompt.contains("首选目标语言是简体中文"))
        }
    }
}
