import AppKit
import CabyCore
import Highlightr
import MarkdownUI
import SwiftUI

@MainActor
struct LessonMarkdown: View {
    let content: String
    let language: SnippetLanguage?

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Markdown(content)
            .markdownTheme(Self.theme)
            .markdownCodeSyntaxHighlighter(
                LessonCodeSyntaxHighlighter(fallbackLanguage: language, colorScheme: colorScheme)
            )
            .textSelection(.enabled)
    }

    private static let theme = MarkdownUI.Theme.basic
        .strong { FontWeight(.semibold) }
        .code {
            FontFamilyVariant(.monospaced)
            FontSize(.em(0.9))
            BackgroundColor(Color.secondary.opacity(0.12))
        }
        .heading4 { configuration in
            configuration.label
                .markdownTextStyle {
                    FontWeight(.semibold)
                    FontSize(.em(1))
                    ForegroundColor(.primary)
                }
                .markdownMargin(top: .em(0.55), bottom: .em(0.2))
        }
        .paragraph { configuration in
            configuration.label
                .fixedSize(horizontal: false, vertical: true)
                .relativeLineSpacing(.em(0.15))
                .markdownMargin(top: .zero, bottom: .em(0.55))
        }
        .codeBlock { configuration in
            VStack(alignment: .leading, spacing: 4) {
                if let language = configuration.language?.split(whereSeparator: \.isWhitespace).first {
                    Text(String(language))
                        .font(.system(.caption2, design: .monospaced, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                ScrollView(.horizontal) {
                    configuration.label
                        .fixedSize(horizontal: true, vertical: false)
                        .markdownTextStyle {
                            FontFamilyVariant(.monospaced)
                            FontSize(.em(0.9))
                        }
                }
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 6))
            .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(.quaternary, lineWidth: 0.5) }
            .markdownMargin(top: .em(0.2), bottom: .em(0.55))
        }
}

@MainActor
enum CodeHighlighting {
    private static let highlighter: Highlightr? = {
        let highlighter = Highlightr()
        highlighter?.ignoreIllegals = true
        return highlighter
    }()
    private static let cache: NSCache<NSArray, NSAttributedString> = {
        let cache = NSCache<NSArray, NSAttributedString>()
        cache.countLimit = 64
        cache.totalCostLimit = 2 * 1_024 * 1_024
        return cache
    }()
    private static var themeName: String?

    static func highlight(_ code: String, language: String?, colorScheme: ColorScheme) -> NSAttributedString? {
        guard let language = language?.split(whereSeparator: \.isWhitespace).first?.lowercased(),
              !["unknown", "text", "plain", "plaintext"].contains(language)
        else { return nil }

        let syntax: String
        switch language {
        case "shell", "sh", "zsh", "git": syntax = "bash"
        case "c++": syntax = "cpp"
        default: syntax = language
        }

        let theme = colorScheme == .dark ? "atom-one-dark" : "github"
        let key = [theme, syntax, code] as NSArray
        if let cached = cache.object(forKey: key) { return cached }

        guard let highlighter else { return nil }
        if themeName != theme {
            guard highlighter.setTheme(to: theme) else { return nil }
            themeName = theme
        }
        guard let result = highlighter.highlight(code, as: syntax),
              result.string.utf8.elementsEqual(code.utf8)
        else { return nil }

        cache.setObject(result, forKey: key, cost: code.utf8.count * 4)
        return result
    }
}

@MainActor
private struct LessonCodeSyntaxHighlighter: @preconcurrency CodeSyntaxHighlighter {
    let fallbackLanguage: SnippetLanguage?
    let colorScheme: ColorScheme

    func highlightCode(_ code: String, language: String?) -> Text {
        let declared = language.flatMap { $0.allSatisfy(\.isWhitespace) ? nil : $0 }
        guard let result = CodeHighlighting.highlight(
            code, language: declared ?? fallbackLanguage?.rawValue, colorScheme: colorScheme
        ) else { return Text(verbatim: code) }

        let source = result.string as NSString
        var text = AttributedString()
        result.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: source.length)) { value, range, _ in
            var run = AttributedString(source.substring(with: range))
            if let color = value as? NSColor {
                run.swiftUI.foregroundColor = Color(nsColor: color)
            }
            text.append(run)
        }
        return Text(text)
    }
}
