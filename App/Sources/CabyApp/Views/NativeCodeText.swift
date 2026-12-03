import AppKit
import CabyCore
import SwiftUI

struct NativeCodeText: NSViewRepresentable {
    @Environment(\.colorScheme) private var colorScheme
    let text: String
    let language: SnippetLanguage?
    let ranges: [NSRange]
    let scrollRequest: Int
    let selection: (Int) -> Void

    func makeNSView(context: Context) -> CodeScrollView {
        let scroll = CodeScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay

        let view = CodeTextView()
        view.drawsBackground = false
        view.isEditable = false
        view.isSelectable = true
        view.isRichText = true
        view.isHorizontallyResizable = false
        view.isVerticallyResizable = false
        view.textContainerInset = NSSize(width: 11, height: 9)
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.textContainer?.heightTracksTextView = false
        view.textContainer?.lineBreakMode = .byWordWrapping
        scroll.documentView = view
        return scroll
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView scroll: CodeScrollView, context: Context) -> CGSize? {
        guard let width = proposal.width, width > 0,
              let view = scroll.documentView as? CodeTextView else { return nil }
        return CGSize(width: width, height: min(232, view.measuredTextHeight(for: width, minimum: 28)))
    }

    func updateNSView(_ scroll: CodeScrollView, context: Context) {
        guard let view = scroll.documentView as? CodeTextView else { return }
        view.selection = selection
        let key = TextRenderKey(text: text, dark: colorScheme == .dark, language: language?.rawValue)
        if view.renderKey != key {
            view.renderKey = key
            view.highlightedRanges = []
            view.textStorage?.setAttributedString(CodeHighlighting.attributedCodeText(for: key))
            scroll.needsLayout = true
            scroll.invalidateIntrinsicContentSize()
            scroll.contentView.scroll(to: .zero)
            scroll.reflectScrolledClipView(scroll.contentView)
        }
        if view.highlightedRanges != ranges, let storage = view.textStorage {
            let highlight = NSColor.selectedTextBackgroundColor
            storage.beginEditing()
            for range in view.highlightedRanges { storage.removeAttribute(.backgroundColor, range: range) }
            view.highlightedRanges = ranges.filter { NSMaxRange($0) <= storage.length }
            for range in view.highlightedRanges { storage.addAttribute(.backgroundColor, value: highlight, range: range) }
            storage.endEditing()
        }
        if view.scrollRequest != scrollRequest {
            view.scrollRequest = scrollRequest
            if let range = ranges.first {
                DispatchQueue.main.async { [weak scroll, weak view] in
                    scroll?.layoutSubtreeIfNeeded()
                    view?.scrollRangeToVisible(NSRange(location: range.location, length: 0))
                }
            }
        }
    }

    final class CodeScrollView: NSScrollView {
        override func layout() {
            super.layout()
            guard let view = documentView as? CodeTextView else { return }
            let width = contentSize.width
            guard width > 0 else { return }
            let size = NSSize(width: width, height: max(contentSize.height, view.measuredTextHeight(for: width, minimum: 28)))
            if view.frame.size != size { view.setFrameSize(size) }
        }

        override func scrollWheel(with event: NSEvent) {
            if (documentView?.frame.height ?? 0) <= contentView.bounds.height {
                nextResponder?.scrollWheel(with: event)
            } else {
                super.scrollWheel(with: event)
            }
        }
    }

    final class CodeTextView: NSTextView {
        var selection: ((Int) -> Void)?
        var renderKey: TextRenderKey?
        var highlightedRanges: [NSRange] = []
        var scrollRequest = 0

        override func mouseDown(with event: NSEvent) {
            super.mouseDown(with: event)
            guard event.clickCount == 1, selectedRange().length == 0,
                  let layout = layoutManager, let container = textContainer
            else { return }
            let point = convert(event.locationInWindow, from: nil)
            let location = NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
            let index = layout.glyphIndex(for: location, in: container, fractionOfDistanceThroughGlyph: nil)
            guard index < layout.numberOfGlyphs,
                  layout.boundingRect(forGlyphRange: NSRange(location: index, length: 1), in: container).contains(location)
            else { return }
            selection?(layout.characterIndexForGlyph(at: index))
        }
    }
}

extension NSTextView {
    func syncTextContainerWidth(_ width: CGFloat) -> NSTextContainer? {
        guard let textContainer else { return nil }
        let size = NSSize(width: max(1, width - 2 * textContainerInset.width), height: .greatestFiniteMagnitude)
        if abs(textContainer.containerSize.width - size.width) > 0.5
            || textContainer.containerSize.height != size.height
        {
            textContainer.containerSize = size
        }
        return textContainer
    }

    func measuredTextHeight(for width: CGFloat, minimum: CGFloat) -> CGFloat {
        guard let layoutManager, let container = syncTextContainerWidth(width) else { return minimum }
        layoutManager.ensureLayout(for: container)
        let height = max(layoutManager.usedRect(for: container).maxY, layoutManager.extraLineFragmentUsedRect.maxY)
        return max(minimum, ceil(height + 2 * textContainerInset.height))
    }
}
