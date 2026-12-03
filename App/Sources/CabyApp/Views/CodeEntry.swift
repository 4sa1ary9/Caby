import AppKit
import SwiftUI

struct CodeEntry: NSViewRepresentable {
    @Binding var text: String
    let onSubmit: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true

        let editor = Editor()
        editor.font = .monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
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
        editor.setAccessibilityLabel("代码或命令")
        editor.delegate = context.coordinator
        scroll.documentView = editor
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.text = $text
        guard let editor = scroll.documentView as? Editor else { return }
        editor.onSubmit = onSubmit
        guard !editor.string.utf8.elementsEqual(text.utf8) else { return }
        editor.string = text
        editor.needsDisplay = true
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

        private lazy var placeholder: (NSTextStorage, NSLayoutManager, NSTextContainer) = {
            let storage = NSTextStorage(
                string: "粘贴或输入代码、命令",
                attributes: [.foregroundColor: NSColor.placeholderTextColor]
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
            guard event.keyCode == 36 || event.keyCode == 76,
                  modifiers == .command || modifiers == .control else { return false }
            if !event.isARepeat, string.contains(where: { !$0.isWhitespace }) { onSubmit?() }
            return true
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            window.initialFirstResponder = self
            window.makeFirstResponder(self)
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
