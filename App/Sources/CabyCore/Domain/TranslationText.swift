import Foundation

public enum TranslationText {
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
