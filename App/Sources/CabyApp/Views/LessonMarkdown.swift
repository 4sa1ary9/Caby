import AppKit
import CabyCore
import SwiftUI

@MainActor
struct LessonMarkdown: View {
    let content: String
    let language: String?
    var topRightExclusion: CGSize = .zero

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.readingSize) private var readingSize

    var body: some View {
        let segments = MarkdownDocumentBuilder.segments(from: content, colorScheme: colorScheme, readingSize: readingSize)
        VStack(alignment: .leading, spacing: 8) {
            ForEach(segments.indices, id: \.self) { index in
                let exclusion = index == 0 ? topRightExclusion : .zero
                switch segments[index] {
                case let .prose(attributed):
                    NativeSelectableText(attributedText: attributed, topRightExclusion: exclusion)
                case let .codeBlock(blockLanguage, code):
                    markdownCodeBlock(code: code, language: blockLanguage, exclusion: exclusion)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func markdownCodeBlock(code: String, language blockLanguage: String?, exclusion: CGSize) -> some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        let declared = blockLanguage?.split(whereSeparator: \.isWhitespace).first.map(String.init)
        let syntax = declared ?? language
        let attributed = CodeHighlighting.attributedCodeText(code, language: syntax, colorScheme: colorScheme, readingSize: readingSize)
        return VStack(alignment: .leading, spacing: 4) {
            if let declared {
                Text(declared)
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 11)
                    .padding(.trailing, exclusion.width)
                    .padding(.top, 8)
            }
            NativeSelectableText(
                attributedText: attributed,
                inset: NSSize(width: 11, height: declared == nil ? 9 : 6),
                topRightExclusion: declared == nil ? exclusion : .zero
            )
            .padding(.bottom, declared == nil ? 0 : 3)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .codeSurface(for: colorScheme, shape: shape)
    }
}

/// 非滚动、只读、原生 AppKit NSTextView，消除 macOS SwiftUI Text.textSelection 的选区抖动并阻止拖选时误拖窗口。
extension NSTextView {
    /// 只读、可选中、随宽度换行的富文本视图。
    func configureReadOnlyWrapping(inset: NSSize) {
        drawsBackground = false
        isEditable = false
        isSelectable = true
        isRichText = true
        isHorizontallyResizable = false
        isVerticallyResizable = false
        textContainerInset = inset
        textContainer?.lineFragmentPadding = 0
        textContainer?.widthTracksTextView = true
        textContainer?.heightTracksTextView = false
        textContainer?.lineBreakMode = .byWordWrapping
    }
}

@MainActor
struct NativeSelectableText: NSViewRepresentable {
    let attributedText: NSAttributedString
    var inset: NSSize = .zero
    var topRightExclusion: CGSize = .zero

    static func code(_ text: String, language: String?, scheme: ColorScheme, readingSize: DeviceSettings.ReadingSize) -> Self {
        Self(attributedText: CodeHighlighting.attributedCodeText(text, language: language, colorScheme: scheme, readingSize: readingSize),
             inset: NSSize(width: 12, height: 10))
    }

    func makeNSView(context: Context) -> SelectableNSTextView {
        let view = SelectableNSTextView()
        view.configureReadOnlyWrapping(inset: inset)
        view.isAutomaticLinkDetectionEnabled = false
        view.displaysLinkToolTips = true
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
        if view.topRightExclusion != topRightExclusion {
            view.topRightExclusion = topRightExclusion
            changed = true
        }
        if view.renderedText !== attributedText {
            view.renderedText = attributedText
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
        let height = view.measuredTextHeight(for: width, minimum: 16, updateExclusion: view.updateExclusion)
        return CGSize(width: width, height: height)
    }

    final class SelectableNSTextView: NSTextView {
        var renderedText: NSAttributedString?
        var topRightExclusion: CGSize = .zero

        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func layout() {
            super.layout()
            _ = syncTextContainerWidth(bounds.width)
            updateExclusion(for: bounds.width)
        }

        func updateExclusion(for width: CGFloat) {
            guard let textContainer else { return }
            guard topRightExclusion != .zero else {
                if !textContainer.exclusionPaths.isEmpty { textContainer.exclusionPaths = [] }
                return
            }
            let rect = NSRect(x: width - textContainerInset.width - topRightExclusion.width, y: 0,
                              width: topRightExclusion.width, height: topRightExclusion.height - textContainerInset.height)
            if textContainer.exclusionPaths.first?.bounds != rect {
                textContainer.exclusionPaths = [NSBezierPath(rect: rect)]
            }
        }
    }
}

@MainActor
private enum MarkdownDocumentBuilder {
    enum Segment {
        case prose(NSAttributedString)
        case codeBlock(language: String?, code: String)
    }

    private final class Document {
        let segments: [Segment]

        init(_ segments: [Segment]) { self.segments = segments }
    }

    private static let cache: NSCache<TextRenderKey, Document> = {
        let cache = NSCache<TextRenderKey, Document>()
        cache.countLimit = 48
        cache.totalCostLimit = 2 * 1_024 * 1_024
        return cache
    }()

    private struct ProseBlock {
        let leafKind: PresentationIntent.Kind?
        let listItemOrdinal: Int?
        let listOrdered: Bool
        let listDepth: Int
        let isBlockQuote: Bool
        let isTableHeader: Bool
        let text: NSMutableAttributedString
    }

    static func segments(from markdown: String, colorScheme: ColorScheme, readingSize: DeviceSettings.ReadingSize) -> [Segment] {
        let key = TextRenderKey(text: markdown, dark: colorScheme == .dark, readingSize: readingSize)
        if let document = cache.object(forKey: key) { return document.segments }
        let segments = buildSegments(from: markdown, dark: key.dark, size: 13 + readingSize.offset)
        cache.setObject(Document(segments), forKey: key, cost: markdown.utf8.count * 4)
        return segments
    }

    private static func buildSegments(from markdown: String, dark: Bool, size: CGFloat) -> [Segment] {
        let options = AttributedString.MarkdownParsingOptions(
            allowsExtendedAttributes: false,
            interpretedSyntax: .full,
            failurePolicy: .returnPartiallyParsedIfPossible
        )
        guard let parsed = try? AttributedString(markdown: markdown, options: options), !parsed.characters.isEmpty else {
            return [.prose(.plainProse(markdown, size: size))]
        }

        var result: [Segment] = []
        var proseBlocks: [ProseBlock] = []
        var currentBlockID: Int?
        var currentTableRowID: Int?
        var currentTableCellID: Int?
        var activeCode: (id: Int, language: String?, text: String)?
        func flushProse() {
            guard !proseBlocks.isEmpty else { return }
            let rendered = composeProse(proseBlocks)
            if rendered.length > 0 {
                result.append(.prose(rendered))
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
                        attributes: [.font: NSFont.systemFont(ofSize: size), .foregroundColor: NSColor.tertiaryLabelColor]
                    ))
                    currentTableCellID = cellID
                }
                proseBlocks[proseBlocks.count - 1].text.append(
                    styledRun(text, run: run, headerLevel: nil, isBlockQuote: false, isTableHeader: isHeader, dark: dark, size: size)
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
                            .font: NSFont.systemFont(ofSize: size, weight: .regular),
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
                    isBlockQuote: isBlockQuote, isTableHeader: false, dark: dark, size: size
                )
            )
        }

        flushCode()
        flushProse()

        if result.isEmpty {
            return [.prose(.plainProse(markdown, size: size))]
        }
        return result
    }

    private static func styledRun(
        _ text: String,
        run: AttributedString.Runs.Run,
        headerLevel: Int?,
        isBlockQuote: Bool,
        isTableHeader: Bool,
        dark: Bool, size: CGFloat
    ) -> NSAttributedString {
        let inline = run.inlinePresentationIntent ?? []
        let isCode = inline.contains(.code)
        let isBold = inline.contains(.stronglyEmphasized) || headerLevel != nil || isTableHeader
        let isItalic = inline.contains(.emphasized)
        let baseSize = (headerLevel ?? 3) <= 2 ? size + 1 : size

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
        return NSAttributedString(string: inline.contains(.softBreak) ? "\n" : text, attributes: attributes)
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
                style.paragraphSpacingBefore = isFirst ? 0 : 10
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
}

extension NSAttributedString {
    static func plainProse(_ text: String, size: CGFloat = 13) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 3.2
        style.lineBreakMode = .byWordWrapping
        return NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: size),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: style
        ])
    }
}
