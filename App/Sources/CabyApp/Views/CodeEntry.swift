import AppKit
import CabyCore
import SwiftUI

struct CodeEntry: NSViewRepresentable {
    @Binding var text: String
    @Environment(\.readingSize) private var readingSize
    var forTranslation = false
    let onSubmit: () -> Void

    private var font: NSFont {
        forTranslation ? .systemFont(ofSize: 14 + readingSize.offset)
            : .monospacedSystemFont(ofSize: NSFont.systemFontSize + readingSize.offset, weight: .regular)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true

        let editor = Editor()
        editor.forTranslation = forTranslation
        editor.font = font
        editor.textColor = .labelColor
        editor.drawsBackground = false
        editor.isRichText = false
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isContinuousSpellCheckingEnabled = false
        editor.allowsUndo = true
        editor.isHorizontallyResizable = false
        editor.isVerticallyResizable = true
        editor.autoresizingMask = [.width]
        editor.textContainerInset = NSSize(width: 10, height: 9)
        editor.textContainer?.lineFragmentPadding = 0
        editor.textContainer?.widthTracksTextView = true
        editor.textContainer?.containerSize.height = .greatestFiniteMagnitude
        editor.setAccessibilityLabel(forTranslation ? "翻译原文" : "代码或命令")
        editor.delegate = context.coordinator
        scroll.documentView = editor
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.text = $text
        guard let editor = scroll.documentView as? Editor else { return }
        editor.onSubmit = onSubmit
        if editor.font != font {
            editor.font = font
            editor.needsDisplay = true
            scroll.invalidateIntrinsicContentSize()
        }
        guard !editor.string.utf8.elementsEqual(text.utf8) else { return }
        editor.string = text
        if forTranslation {
            editor.setSelectedRange(NSRange(location: 0, length: 0))
            editor.scrollRangeToVisible(editor.selectedRange())
        }
        editor.needsDisplay = true
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        guard forTranslation, let width = proposal.width, width.isFinite,
              let editor = nsView.documentView as? Editor, let font = editor.font else { return nil }
        let inset = editor.textContainerInset
        // 末尾换行后也为插入光标留一行。
        let bounds = ((text + "\u{200B}") as NSString).boundingRect(
            with: NSSize(width: max(1, width - 2 * inset.width), height: 180),
            options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font]
        )
        return CGSize(width: width, height: min(180, max(66, ceil(bounds.height) + 2 * inset.height)))
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var text: Binding<String>

        init(text: Binding<String>) {
            self.text = text
        }

        func textDidChange(_ notification: Notification) {
            guard let editor = notification.object as? NSTextView else { return }
            text.wrappedValue = editor.string
            editor.needsDisplay = true
        }
    }

    private final class Editor: NSTextView {
        var onSubmit: (() -> Void)?
        var forTranslation = false

        private lazy var placeholder: (NSTextStorage, NSLayoutManager, NSTextContainer) = {
            let storage = NSTextStorage(
                string: forTranslation ? "输入原文，按回车翻译" : "粘贴或输入代码、命令",
                attributes: [.foregroundColor: NSColor.secondaryLabelColor]
            )
            let layout = NSLayoutManager()
            let container = NSTextContainer(containerSize: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
            container.lineFragmentPadding = textContainer?.lineFragmentPadding ?? 0
            storage.addLayoutManager(layout)
            layout.addTextContainer(container)
            return (storage, layout, container)
        }()
        private var placeholderFont: NSFont?

        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            handleSubmit(event) || super.performKeyEquivalent(with: event)
        }

        override func keyDown(with event: NSEvent) {
            if !handleSubmit(event) { super.keyDown(with: event) }
        }

        private func handleSubmit(_ event: NSEvent) -> Bool {
            let modifiers = event.modifierFlags.intersection([.command, .control, .shift, .option])
            guard event.keyCode == 36 || event.keyCode == 76, !hasMarkedText(),
                  modifiers == .command || modifiers == .control || (forTranslation && modifiers.isEmpty)
            else { return false }
            if !event.isARepeat, string.contains(where: { !$0.isWhitespace }) { onSubmit?() }
            return true
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            window.initialFirstResponder = self
            if !forTranslation { window.makeFirstResponder(self) }
        }

        override func draw(_ dirtyRect: NSRect) {
            super.draw(dirtyRect)
            guard textStorage?.length == 0, let font, let textContainer, let layoutManager else { return }

            // 与编辑器共用字体、容器原点和行片段设置，避免占位文字另算基线。
            let (storage, layout, container) = placeholder
            if placeholderFont != font {
                storage.addAttribute(.font, value: font, range: NSRange(location: 0, length: storage.length))
                placeholderFont = font
            }
            let width = textContainer.containerSize.width
            if container.containerSize.width != width { container.containerSize.width = width }
            let glyphs = layout.glyphRange(for: container)
            guard glyphs.length > 0 else { return }
            let placeholderBaseline = layout.location(forGlyphAt: glyphs.location).y
            let caretBaseline = layoutManager.defaultBaselineOffset(for: font)
            var origin = textContainerOrigin
            origin.y += caretBaseline - placeholderBaseline
            layout.drawGlyphs(forGlyphRange: glyphs, at: origin)
        }
    }
}
