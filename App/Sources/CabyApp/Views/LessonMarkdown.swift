import AppKit
import CabyCore
import JavaScriptCore
import MarkdownUI
import SwiftUI

@MainActor
struct LessonMarkdown: View {
    let content: String
    let language: SnippetLanguage?

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Markdown(content)
            .offlineMarkdownImages()
            .markdownTheme(Self.theme)
            .markdownCodeSyntaxHighlighter(
                LessonCodeSyntaxHighlighter(fallbackLanguage: language, colorScheme: colorScheme)
            )
            .textSelection(.enabled)
    }

    private static let theme = MarkdownUI.Theme.basic
        .text {
            FontSize(13)
            ForegroundColor(.primary)
        }
        .strong { FontWeight(.semibold) }
        .code {
            FontFamilyVariant(.monospaced)
            FontSize(.em(0.88))
            BackgroundColor(Color.primary.opacity(0.065))
        }
        .heading4 { configuration in
            configuration.label
                .markdownTextStyle {
                    FontWeight(.semibold)
                    FontSize(13)
                    ForegroundColor(.primary)
                }
                .markdownMargin(top: .em(0.6), bottom: .em(0.25))
        }
        .paragraph { configuration in
            configuration.label
                .fixedSize(horizontal: false, vertical: true)
                .relativeLineSpacing(.em(0.24))
                .markdownMargin(top: .zero, bottom: .em(0.6))
        }
        .codeBlock { configuration in
            let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
            VStack(alignment: .leading, spacing: 5) {
                if let language = configuration.language?.split(whereSeparator: \.isWhitespace).first {
                    Text(String(language))
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }
                ScrollView(.horizontal) {
                    configuration.label
                        .fixedSize(horizontal: true, vertical: false)
                        .markdownTextStyle {
                            FontFamilyVariant(.monospaced)
                            FontSize(12)
                        }
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.035), in: shape)
            .overlay { shape.strokeBorder(Color.primary.opacity(0.075), lineWidth: 0.5) }
            .markdownMargin(top: .em(0.25), bottom: .em(0.6))
        }
}

extension View {
    func offlineMarkdownImages() -> some View {
        markdownImageProvider(.asset)
            .markdownInlineImageProvider(.asset)
    }
}

@MainActor
enum CodeHighlighting {
    private static let renderHTML: JSValue? = {
        guard let scriptURL = Bundle.module.url(forResource: "highlight.min", withExtension: "js"),
              let script = try? String(contentsOf: scriptURL, encoding: .utf8),
              let context = JSContext() else { return nil }
        context.evaluateScript("var console = { log(){}, warn(){}, error(){} };")
        context.evaluateScript(script)
        return context.evaluateScript("""
        (function(code, syntax) {
            if (syntax && hljs.getLanguage(syntax)) {
                return hljs.highlight(code, { language: syntax, ignoreIllegals: true }).value;
            }
            return hljs.highlightAuto(code).value;
        })
        """)
    }()

    private static let htmlTokens = try! NSRegularExpression(
        pattern: #"<span class="([^"]+)">|</span>|&(?:quot|apos|lt|gt|amp|#(?:[xX][0-9a-fA-F]+|[0-9]+));"#
    )
    private static let cache: NSCache<NSArray, NSAttributedString> = {
        let cache = NSCache<NSArray, NSAttributedString>()
        cache.countLimit = 64
        cache.totalCostLimit = 2 * 1_024 * 1_024
        return cache
    }()
    static func highlight(_ code: String, language: String?, colorScheme: ColorScheme) -> NSAttributedString? {
        let language = language?.split(whereSeparator: \.isWhitespace).first?.lowercased() ?? ""
        let syntax: String
        switch language {
        case "shell", "sh", "zsh", "git": syntax = "bash"
        case "c++": syntax = "cpp"
        default: syntax = language
        }

        let dark = colorScheme == .dark
        let key = [dark ? "dark" : "light", syntax, code] as NSArray
        if let cached = cache.object(forKey: key), cached.string.utf8.elementsEqual(code.utf8) { return cached }
        guard let value = renderHTML?.call(withArguments: [code, syntax]), value.isString,
              let html = value.toString() else { return nil }
        let result = attributedCode(html, dark: dark)
        guard result.string.utf8.elementsEqual(code.utf8) else { return nil }
        cache.setObject(result, forKey: key, cost: code.utf8.count * 4)
        return result
    }

    static func text(
        _ code: String, language: String?, colorScheme: ColorScheme, highlightedRanges: [NSRange] = []
    ) -> Text {
        let rendered = highlight(code, language: language, colorScheme: colorScheme)
        let styled = NSMutableAttributedString(attributedString: rendered ?? NSAttributedString(string: code))
        for range in highlightedRanges where range.location < styled.length && range.length <= styled.length - range.location {
            styled.addAttribute(.backgroundColor, value: NSColor.controlAccentColor.withAlphaComponent(0.14), range: range)
        }

        // 让多片段之间的独立省略行（⋯）以克制的浅灰呈现，不抢代码正文视线。
        let source = styled.string as NSString
        var lineStart = 0
        while lineStart < source.length {
            let lineRange = source.lineRange(for: NSRange(location: lineStart, length: 0))
            let lineText = source.substring(with: lineRange).trimmingCharacters(in: .whitespacesAndNewlines)
            if lineText == "⋯" {
                styled.addAttribute(.foregroundColor, value: NSColor.tertiaryLabelColor, range: lineRange)
            }
            lineStart = NSMaxRange(lineRange)
        }

        var text = AttributedString()
        styled.enumerateAttributes(in: NSRange(location: 0, length: styled.length)) { attributes, range, _ in
            var run = AttributedString(source.substring(with: range))
            if let color = attributes[.foregroundColor] as? NSColor {
                run.swiftUI.foregroundColor = Color(nsColor: color)
            }
            if let color = attributes[.backgroundColor] as? NSColor {
                run.swiftUI.backgroundColor = Color(nsColor: color)
            }
            text.append(run)
        }
        return Text(text)
    }

    private static func attributedCode(_ html: String, dark: Bool) -> NSAttributedString {
        let source = html as NSString
        let result = NSMutableAttributedString()
        var colors: [NSColor] = [.labelColor]
        var offset = 0

        func append(_ text: String) {
            result.append(NSAttributedString(string: text, attributes: [.foregroundColor: colors[colors.count - 1]]))
        }

        for match in htmlTokens.matches(in: html, range: NSRange(location: 0, length: source.length)) {
            if match.range.location > offset {
                append(source.substring(with: NSRange(location: offset, length: match.range.location - offset)))
            }
            let classes = match.range(at: 1)
            let token = source.substring(with: match.range)
            if classes.location != NSNotFound {
                colors.append(tokenColor(source.substring(with: classes), dark: dark) ?? colors[colors.count - 1])
            } else if token == "</span>" {
                if colors.count > 1 { colors.removeLast() }
            } else {
                append(decodeEntity(token))
            }
            offset = NSMaxRange(match.range)
        }
        if offset < source.length { append(source.substring(from: offset)) }
        return result
    }

    private static func decodeEntity(_ entity: String) -> String {
        switch entity {
        case "&quot;": return "\""
        case "&apos;": return "'"
        case "&lt;": return "<"
        case "&gt;": return ">"
        case "&amp;": return "&"
        default:
            let digits = entity.dropFirst(2).dropLast()
            let isHex = digits.first == "x" || digits.first == "X"
            guard let value = UInt32(isHex ? digits.dropFirst() : digits, radix: isHex ? 16 : 10),
                  let scalar = UnicodeScalar(value) else { return entity }
            return String(scalar)
        }
    }

    private static func tokenColor(_ classes: String, dark: Bool) -> NSColor? {
        let token = classes.split(separator: " ").first { $0.hasPrefix("hljs-") }?.dropFirst(5)
        let hex: UInt32
        switch token {
        case "comment", "quote": hex = dark ? 0x8eab79 : 0x397343
        case "keyword", "selector-tag", "meta", "doctag": hex = dark ? 0xe29be3 : 0xad2577
        case "string", "regexp", "template-tag": hex = dark ? 0xb5d787 : 0xb12732
        case "number", "literal", "symbol": hex = dark ? 0xeac185 : 0x1557ad
        case "title", "function", "built_in", "type", "section", "name", "tag": hex = dark ? 0x8bc9f2 : 0x156681
        case "attr", "attribute", "property", "variable", "template-variable": hex = dark ? 0x95d2c8 : 0x6d418c
        case "subst", "params": return .labelColor
        default: return nil
        }
        return NSColor(
            srgbRed: CGFloat((hex >> 16) & 0xff) / 255,
            green: CGFloat((hex >> 8) & 0xff) / 255,
            blue: CGFloat(hex & 0xff) / 255,
            alpha: 1
        )
    }
}

@MainActor
private struct LessonCodeSyntaxHighlighter: @preconcurrency CodeSyntaxHighlighter {
    let fallbackLanguage: SnippetLanguage?
    let colorScheme: ColorScheme

    func highlightCode(_ code: String, language: String?) -> Text {
        let declared = language.flatMap { $0.allSatisfy(\.isWhitespace) ? nil : $0 }
        return CodeHighlighting.text(
            code, language: declared ?? fallbackLanguage?.rawValue, colorScheme: colorScheme
        )
    }
}
