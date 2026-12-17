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
        for text in ["# Title\nBody", "# Title\r\nBody  \r\nNext", "A | B\n---|---\n1 | 2"] {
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
