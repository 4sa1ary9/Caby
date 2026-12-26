import Foundation
import NaturalLanguage

public enum TranslationText {
    private static let choices: [(code: NLLanguage, name: String)] = [
        (.simplifiedChinese, "简体中文"), (.traditionalChinese, "繁體中文"), (.english, "English"),
        (.japanese, "日本語"), (.korean, "한국어"), (.french, "Français"), (.german, "Deutsch"),
        (.spanish, "Español"), (.russian, "Русский")
    ]
    public static let languages = choices.map(\.name)

    /// 本地检测原文语言，返回 languages 中的名称；其他语言返回中文名，无法判断时返回 nil。
    public static func detectedLanguage(_ text: String) -> String? {
        guard var language = NLLanguageRecognizer.dominantLanguage(for: text) else { return nil }
        // 短中文常被误判为繁体：转成简体后不变，说明没有繁体专用字。
        if language == .simplifiedChinese || language == .traditionalChinese {
            language = text.applyingTransform(StringTransform("Hant-Hans"), reverse: false) == text
                ? .simplifiedChinese : .traditionalChinese
        }
        if let choice = choices.first(where: { $0.code == language }) { return choice.name }
        return Locale(identifier: "zh-Hans").localizedString(forLanguageCode: language.rawValue)
    }

    /// 「自动」目标语言：译为讲解语言；原文已是讲解语言时译为英语，讲解语言本身是英语时译为简体中文。
    public static func automaticTarget(for text: String, teachingLanguage: String) -> String {
        automaticTarget(from: detectedLanguage(text), teachingLanguage: teachingLanguage)
    }

    static func automaticTarget(from language: String?, teachingLanguage: String) -> String {
        guard let language else { return teachingLanguage }
        let code = choices.first(where: { $0.name == language })?.code
        let localized = code.flatMap { Locale(identifier: "zh-Hans").localizedString(forLanguageCode: $0.rawValue) }
        guard language.caseInsensitiveCompare(teachingLanguage) == .orderedSame || localized == teachingLanguage
        else { return teachingLanguage }
        return code == .english ? "简体中文" : "English"
    }

    public static func isMarkdown(_ text: String) -> Bool {
        // 每行都是注释（Python 的 #、JSDoc 的 * 等）时按代码注释处理，不当作标题或列表。
        hasMarkdownBlock(text) && stripCommentMarkers(text) == text
    }

    private static func hasMarkdownBlock(_ text: String) -> Bool {
        var hasListItem = false
        for line in text.split(whereSeparator: \.isNewline) {
            if line.prefixMatch(of: /^ {0,3}(?:#{1,6}\h+\S|```|~~~|>\h+\S)/) != nil {
                return true
            }
            if line.contains("|"), line.wholeMatch(of: /\h*\|?\h*:?-+:?\h*(?:\|\h*:?-+:?\h*)*\|?\h*/) != nil {
                return true
            }
            if line.prefixMatch(of: /^ {0,3}(?:[-*+]|[0-9]{1,9}[.)])\h+\S/) != nil {
                if hasListItem { return true }
                hasListItem = true
            }
        }
        return false
    }

    public static func prepareCapturedText(_ text: String, stripsCommentMarkers: Bool) -> String {
        let stripped = stripCommentMarkers(text)
        if stripped != text { return stripsCommentMarkers ? joinSoftWraps(stripped) : text }
        return hasMarkdownBlock(text) ? text : joinSoftWraps(text)
    }

    /// 选区每一行都是注释时去掉注释符号，只留注释文字；混有代码时原样返回。
    public static func stripCommentMarkers(_ text: String) -> String {
        let marker = /^\h*(?:\/\/+!?|#+!?|--(?!>|-+\h*$)|\/\*+!?|<!--|\*+(?!\/))\h?/
        let closer = /\h*(?:\*+\/|-->)\h*$/
        let fence = /\h*(?:\/\*+!?|\/\*{2,}\/|<!--|\*+\/|-->)\h*/
        let mixedBlock = /^\h*(?:\/\*|<!--|\*).*?(?:\*\/|-->)\h*\S/
        let directive = /^\h*#(?:!\h*\/|\w+\(|\h*(?:include|define|pragma|undef|import)\b|(?:if|ifdef|ifndef|else|elif|endif|error|warning|line)\b)/
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        let content = lines.filter { $0.contains { !$0.isWhitespace } }
        guard !content.isEmpty, content.allSatisfy({ line in
            line.prefixMatch(of: directive) == nil && line.prefixMatch(of: mixedBlock) == nil &&
            (line.prefixMatch(of: marker) != nil || line.wholeMatch(of: fence) != nil)
        }) else { return text }
        let stripped = lines.filter { $0.wholeMatch(of: fence) == nil }
            .map { $0.replacing(closer, with: "").replacing(marker, with: "") }
            .joined(separator: "\n")
        return stripped.allSatisfy(\.isWhitespace) ? text : stripped
    }

    public static func joinSoftWraps(_ text: String) -> String {
        let code = #"(?m)^(?:\h+\S|#|//|/\*|--|<!--|```|import\h+[\w.]+|[\w.]+(?:\(|\h*=(?!=)))|[;{}]\h*$"#
        guard text.contains(where: \.isNewline),
              text.range(of: code, options: .regularExpression) == nil,
              SnippetDetector.detect(text).language == .unknown else { return text }

        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        var result = ""
        let cjk = /[\p{Han}\p{Hiragana}\p{Katakana}\p{Hangul}、。！？，]/
        var previous = ""
        for (index, raw) in lines.enumerated() {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if index > 0 {
                if previous.isEmpty || line.isEmpty || line.prefixMatch(of: /[-*•]|[0-9]+[.)]/) != nil {
                    result += "\n"
                } else if previous.suffix(2).wholeMatch(of: /[a-z]-/) != nil, line.prefixMatch(of: /[a-z]/) != nil {
                    result.removeLast()
                } else if previous.suffix(1).wholeMatch(of: cjk) == nil || line.prefixMatch(of: cjk) == nil {
                    result += " "
                }
            }
            result += line
            previous = line
        }
        return result
    }
}
