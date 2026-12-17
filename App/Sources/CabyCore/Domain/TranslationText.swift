import Foundation
import NaturalLanguage

public enum TranslationText {
    /// 翻译浮窗与设置中可选的目标语言，也是本地语言检测结果使用的名称。
    public static let languages = [
        "简体中文", "繁體中文", "English", "日本語", "한국어", "Français", "Deutsch", "Español", "Русский"
    ]

    /// 本地检测原文语言，返回 languages 中的名称；其他语言返回中文名，无法判断时返回 nil。
    public static func detectedLanguage(_ text: String) -> String? {
        guard let language = NLLanguageRecognizer.dominantLanguage(for: text) else { return nil }
        // 短中文常被误判为繁体：转成简体后不变，说明没有繁体专用字。
        if language == .simplifiedChinese || language == .traditionalChinese {
            return text.applyingTransform(StringTransform("Hant-Hans"), reverse: false) == text ? languages[0] : languages[1]
        }
        let codes: [NLLanguage] = [.simplifiedChinese, .traditionalChinese, .english, .japanese, .korean,
                                   .french, .german, .spanish, .russian]
        if let index = codes.firstIndex(of: language) { return languages[index] }
        return Locale(identifier: "zh-Hans").localizedString(forLanguageCode: language.rawValue)
    }

    /// 「自动」目标语言：译为讲解语言；原文已是讲解语言时译为英语，讲解语言本身是英语时译为简体中文。
    public static func automaticTarget(for text: String, teachingLanguage: String) -> String {
        guard detectedLanguage(text) == teachingLanguage else { return teachingLanguage }
        return teachingLanguage == "English" ? "简体中文" : "English"
    }

    public static func isMarkdown(_ text: String) -> Bool {
        // 每行都是注释（Python 的 #、JSDoc 的 * 等）时按代码注释处理，不当作标题或列表。
        if stripCommentMarkers(text) != text { return false }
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
        guard !isMarkdown(text) else { return text }
        return joinSoftWraps(stripsCommentMarkers ? stripCommentMarkers(text) : text)
    }

    /// 选区每一行都是注释时去掉注释符号，只留注释文字；混有代码时原样返回。
    public static func stripCommentMarkers(_ text: String) -> String {
        let marker = /^\h*(?:\/\/+!?|#+!?|--(?!>)|\/\*+!?|<!--|\*+(?!\/))\h?/
        let closer = /\h*(?:\*+\/|-->)\h*$/
        let fence = /\h*(?:\/\*+!?|<!--|\*+\/|-->)\h*/
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        let content = lines.filter { $0.contains { !$0.isWhitespace } }
        guard !content.isEmpty,
              content.allSatisfy({ $0.prefixMatch(of: marker) != nil || $0.wholeMatch(of: fence) != nil }) else { return text }
        return lines.filter { $0.wholeMatch(of: fence) == nil }
            .map { $0.replacing(closer, with: "").replacing(marker, with: "") }
            .joined(separator: "\n")
    }

    public static func joinSoftWraps(_ text: String) -> String {
        let code = #"(?m)^(?:\h+\S|```|import\h+[\w.]+|[\w.]+(?:\(|\h*=(?!=)))|[;{}]\h*$"#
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
