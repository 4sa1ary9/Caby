import Foundation

public enum TranslationText {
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
