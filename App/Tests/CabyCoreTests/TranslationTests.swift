import Testing
import CabyCore

struct TranslationTests {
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
