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
        let segments = MarkdownDocumentBuilder.segments(from: content, colorScheme: colorScheme)
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                switch segment {
                case let .prose(key, attributed):
                    NativeSelectableText(
                        renderKey: key,
                        attributedText: attributed,
                        inset: .zero
                    )
                case let .codeBlock(blockLanguage, code):
                    markdownCodeBlock(code: code, language: blockLanguage)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func markdownCodeBlock(code: String, language blockLanguage: String?) -> some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        let declared = blockLanguage?.split(whereSeparator: \.isWhitespace).first.map(String.init)
        let syntax = declared ?? (language == .unknown ? nil : language?.rawValue)
        let attributed = CodeHighlighting.attributedCodeText(code, language: syntax, colorScheme: colorScheme)
        let key = "code:\(colorScheme == .dark ? "d" : "l"):\(syntax ?? ""):\(code)"
        return VStack(alignment: .leading, spacing: 4) {
            if let declared {
                Text(declared)
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 11)
                    .padding(.top, 8)
            }
            NativeSelectableText(
                renderKey: key,
                attributedText: attributed,
                inset: NSSize(width: 11, height: declared == nil ? 9 : 6)
            )
            .padding(.bottom, declared == nil ? 0 : 3)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.035), in: shape)
        .overlay { shape.strokeBorder(Color.primary.opacity(0.075), lineWidth: 0.5).allowsHitTesting(false) }
    }
}

/// 非滚动、只读、原生 AppKit NSTextView，消除 macOS SwiftUI Text.textSelection 的选区抖动并阻止拖选时误拖窗口。
@MainActor
struct NativeSelectableText: NSViewRepresentable {
    let renderKey: String
    let attributedText: NSAttributedString
    var inset: NSSize = .zero

    func makeNSView(context: Context) -> SelectableNSTextView {
        let view = SelectableNSTextView()
        view.drawsBackground = false
        view.isEditable = false
        view.isSelectable = true
        view.isRichText = true
        view.isHorizontallyResizable = false
        view.isVerticallyResizable = false
        view.isAutomaticLinkDetectionEnabled = false
        view.displaysLinkToolTips = true
        view.textContainerInset = inset
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.textContainer?.heightTracksTextView = false
        view.textContainer?.lineBreakMode = .byWordWrapping
        view.linkTextAttributes = [
            .foregroundColor: NSColor.linkColor,
            .underlineStyle: NSUnderlineStyle.single.rawValue,
            .cursor: NSCursor.pointingHand
        ]
        return view
    }

    func updateNSView(_ view: SelectableNSTextView, context: Context) {
        var changed = false
        if view.textContainerInset != inset {
            view.textContainerInset = inset
            changed = true
        }
        if view.renderKey != renderKey {
            view.renderKey = renderKey
            view.textStorage?.setAttributedString(attributedText)
            changed = true
        }
        if changed {
            view.invalidateIntrinsicContentSize()
            view.needsLayout = true
            view.needsDisplay = true
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView view: SelectableNSTextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width > 0 else { return nil }
        return CGSize(width: width, height: view.measuredHeight(for: width))
    }

    final class SelectableNSTextView: NSTextView {
        var renderKey = ""

        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func layout() {
            super.layout()
            guard let textContainer else { return }
            let target = NSSize(
                width: max(1, bounds.width - 2 * textContainerInset.width),
                height: .greatestFiniteMagnitude
            )
            if abs(textContainer.containerSize.width - target.width) > 0.5
                || textContainer.containerSize.height != target.height
            {
                textContainer.containerSize = target
            }
        }

        func measuredHeight(for width: CGFloat) -> CGFloat {
            guard let layoutManager, let textContainer else { return 18 }
            let target = NSSize(
                width: max(1, width - 2 * textContainerInset.width),
                height: .greatestFiniteMagnitude
            )
            if abs(textContainer.containerSize.width - target.width) > 0.5
                || textContainer.containerSize.height != target.height
            {
                textContainer.containerSize = target
            }
            layoutManager.ensureLayout(for: textContainer)
            let used = max(
                layoutManager.usedRect(for: textContainer).maxY,
                layoutManager.extraLineFragmentUsedRect.maxY
            )
            return max(16, ceil(used + 2 * textContainerInset.height))
        }
    }
}

@MainActor
private enum MarkdownDocumentBuilder {
    enum Segment {
        case prose(key: String, attributed: NSAttributedString)
        case codeBlock(language: String?, code: String)
    }

    private struct ProseBlock {
        let leafKind: PresentationIntent.Kind?
        let listItemOrdinal: Int?
        let listOrdered: Bool
        let listDepth: Int
        let isBlockQuote: Bool
        let isTableHeader: Bool
        let text: NSMutableAttributedString
    }

    static func segments(from markdown: String, colorScheme: ColorScheme) -> [Segment] {
        let options = AttributedString.MarkdownParsingOptions(
            allowsExtendedAttributes: false,
            interpretedSyntax: .full,
            failurePolicy: .returnPartiallyParsedIfPossible
        )
        guard let parsed = try? AttributedString(markdown: markdown, options: options), !parsed.characters.isEmpty else {
            return [.prose(key: "plain:\(colorScheme == .dark ? "d" : "l"):\(markdown)", attributed: plainFallback(markdown))]
        }

        var result: [Segment] = []
        var proseBlocks: [ProseBlock] = []
        var currentBlockID: Int?
        var currentTableRowID: Int?
        var currentTableCellID: Int?
        var activeCode: (id: Int, language: String?, text: String)?
        var proseIndex = 0
        let dark = colorScheme == .dark

        func flushProse() {
            guard !proseBlocks.isEmpty else { return }
            let rendered = composeProse(proseBlocks)
            if rendered.length > 0 {
                let key = "prose:\(dark ? "d" : "l"):\(proseIndex):\(markdown)"
                result.append(.prose(key: key, attributed: rendered))
                proseIndex += 1
            }
            proseBlocks.removeAll()
            currentBlockID = nil
            currentTableRowID = nil
            currentTableCellID = nil
        }

        func flushCode() {
            guard let code = activeCode else { return }
            let trimmed = code.text.hasSuffix("\n") ? String(code.text.dropLast()) : code.text
            result.append(.codeBlock(language: code.language, code: trimmed))
            activeCode = nil
        }

        for run in parsed.runs {
            let text = String(parsed[run.range].characters)
            let components = run.presentationIntent?.components ?? []

            if let codeComponent = components.first(where: {
                if case .codeBlock = $0.kind { return true }
                return false
            }) {
                flushProse()
                let languageHint: String?
                if case let .codeBlock(hint) = codeComponent.kind { languageHint = hint } else { languageHint = nil }
                if var active = activeCode, active.id == codeComponent.identity {
                    active.text += text
                    activeCode = active
                } else {
                    flushCode()
                    activeCode = (codeComponent.identity, languageHint, text)
                }
                continue
            }

            flushCode()

            let tableRow = components.first {
                switch $0.kind {
                case .tableHeaderRow, .tableRow: return true
                default: return false
                }
            }
            if let tableRow {
                let isHeader: Bool
                if case .tableHeaderRow = tableRow.kind { isHeader = true } else { isHeader = false }
                let cellID = components.first(where: {
                    if case .tableCell = $0.kind { return true }
                    return false
                })?.identity
                if currentTableRowID != tableRow.identity {
                    proseBlocks.append(ProseBlock(
                        leafKind: tableRow.kind, listItemOrdinal: nil, listOrdered: false, listDepth: 0,
                        isBlockQuote: false, isTableHeader: isHeader, text: NSMutableAttributedString()
                    ))
                    currentTableRowID = tableRow.identity
                    currentTableCellID = cellID
                    currentBlockID = nil
                } else if cellID != currentTableCellID {
                    proseBlocks[proseBlocks.count - 1].text.append(NSAttributedString(
                        string: "  |  ",
                        attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.tertiaryLabelColor]
                    ))
                    currentTableCellID = cellID
                }
                proseBlocks[proseBlocks.count - 1].text.append(
                    styledRun(text, run: run, headerLevel: nil, isBlockQuote: false, isTableHeader: isHeader, dark: dark)
                )
                continue
            }

            currentTableRowID = nil
            currentTableCellID = nil

            let leaf = components.first
            let blockID = leaf?.identity ?? -1
            let headerLevel: Int? = {
                if case let .header(level) = leaf?.kind { return level }
                return nil
            }()
            let isBlockQuote = components.contains {
                if case .blockQuote = $0.kind { return true }
                return false
            }

            if currentBlockID != blockID {
                let listItem = components.first {
                    if case .listItem = $0.kind { return true }
                    return false
                }
                let ordinal: Int? = {
                    if case let .listItem(value) = listItem?.kind { return value }
                    return nil
                }()
                let listContainer = components.first {
                    switch $0.kind {
                    case .orderedList, .unorderedList: return true
                    default: return false
                    }
                }
                let isOrdered: Bool = {
                    if case .orderedList = listContainer?.kind { return true }
                    return false
                }()
                let listDepth = components.reduce(into: 0) { count, item in
                    switch item.kind {
                    case .orderedList, .unorderedList: count += 1
                    default: break
                    }
                }
                let block = ProseBlock(
                    leafKind: leaf?.kind,
                    listItemOrdinal: ordinal,
                    listOrdered: isOrdered,
                    listDepth: max(0, listDepth - 1),
                    isBlockQuote: isBlockQuote,
                    isTableHeader: false,
                    text: NSMutableAttributedString()
                )
                if let ordinal {
                    let marker = isOrdered ? "\(ordinal). " : "• "
                    block.text.append(NSAttributedString(
                        string: marker,
                        attributes: [
                            .font: NSFont.systemFont(ofSize: 13, weight: .regular),
                            .foregroundColor: NSColor.secondaryLabelColor
                        ]
                    ))
                }
                proseBlocks.append(block)
                currentBlockID = blockID
            }

            guard !proseBlocks.isEmpty else { continue }
            proseBlocks[proseBlocks.count - 1].text.append(
                styledRun(
                    text, run: run, headerLevel: headerLevel,
                    isBlockQuote: isBlockQuote, isTableHeader: false, dark: dark
                )
            )
        }

        flushCode()
        flushProse()

        if result.isEmpty {
            return [.prose(key: "plain:\(dark ? "d" : "l"):\(markdown)", attributed: plainFallback(markdown))]
        }
        return result
    }

    private static func styledRun(
        _ text: String,
        run: AttributedString.Runs.Run,
        headerLevel: Int?,
        isBlockQuote: Bool,
        isTableHeader: Bool,
        dark: Bool
    ) -> NSAttributedString {
        let inline = run.inlinePresentationIntent ?? []
        let isCode = inline.contains(.code)
        let isBold = inline.contains(.stronglyEmphasized) || headerLevel != nil || isTableHeader
        let isItalic = inline.contains(.emphasized)
        let baseSize: CGFloat = {
            guard let level = headerLevel else { return 13 }
            return level <= 2 ? 14 : 13
        }()

        var font: NSFont
        if isCode {
            font = NSFont.monospacedSystemFont(ofSize: baseSize * 0.88, weight: isBold ? .semibold : .regular)
        } else {
            font = NSFont.systemFont(ofSize: baseSize, weight: isBold ? .semibold : .regular)
        }
        if isItalic {
            font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
        }

        var attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: isBlockQuote ? NSColor.secondaryLabelColor : NSColor.labelColor
        ]
        if isCode {
            attributes[.backgroundColor] = dark
                ? NSColor(white: 1.0, alpha: 0.11)
                : NSColor(white: 0.0, alpha: 0.065)
        }
        if inline.contains(.strikethrough) {
            attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
        }
        if let link = run.link {
            attributes[.link] = link
            attributes[.foregroundColor] = NSColor.linkColor
        }
        return NSAttributedString(string: text, attributes: attributes)
    }

    private static func composeProse(_ blocks: [ProseBlock]) -> NSAttributedString {
        let combined = NSMutableAttributedString()
        for (index, block) in blocks.enumerated() {
            let isFirst = index == 0
            let isLast = index == blocks.count - 1
            let style = NSMutableParagraphStyle()
            style.lineBreakMode = .byWordWrapping

            if case .header = block.leafKind {
                style.lineSpacing = 2.6
                style.paragraphSpacingBefore = isFirst ? 0 : 8
                style.paragraphSpacing = isLast ? 0 : 4
            } else if block.listItemOrdinal != nil {
                style.lineSpacing = 3.0
                style.paragraphSpacing = isLast ? 0 : 4
                let baseIndent = CGFloat(block.listDepth) * 14
                style.firstLineHeadIndent = 2 + baseIndent
                style.headIndent = (block.listOrdered ? 20 : 14) + baseIndent
            } else if block.isBlockQuote {
                style.lineSpacing = 3.0
                style.paragraphSpacing = isLast ? 0 : 6
                style.firstLineHeadIndent = 10
                style.headIndent = 10
            } else {
                style.lineSpacing = 3.2
                style.paragraphSpacing = isLast ? 0 : 8
            }

            let entry = NSMutableAttributedString(attributedString: block.text)
            if !isLast { entry.append(NSAttributedString(string: "\n")) }
            entry.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: entry.length))
            combined.append(entry)
        }
        return combined
    }

    private static func plainFallback(_ text: String) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 3.2
        style.lineBreakMode = .byWordWrapping
        return NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 13),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: style
        ])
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

    static func attributedCodeText(
        _ code: String, language: String?, colorScheme: ColorScheme, highlightedRanges: [NSRange] = []
    ) -> NSAttributedString {
        let rendered = highlight(code, language: language, colorScheme: colorScheme)
        let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 3.5
        style.lineBreakMode = .byWordWrapping

        let styled = NSMutableAttributedString(
            attributedString: rendered ?? NSAttributedString(string: code, attributes: [.foregroundColor: NSColor.labelColor])
        )
        let full = NSRange(location: 0, length: styled.length)
        styled.addAttribute(.font, value: font, range: full)
        styled.addAttribute(.paragraphStyle, value: style, range: full)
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
        return styled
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
