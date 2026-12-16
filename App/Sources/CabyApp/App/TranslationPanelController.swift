import AppKit
import CabyCore

@MainActor
final class TranslationPanelController: NSObject, NSWindowDelegate {
    private let app: CabyModel
    private let model: TranslationModel
    private let explainSource: (String, NSRect) -> Void
    private let openSettings: (SettingsView.Page) -> Void
    private var panel: FloatingPanel?
    private var contentHeight: CGFloat = 240

    init(app: CabyModel, explainSource: @escaping (String, NSRect) -> Void,
         openSettings: @escaping (SettingsView.Page) -> Void) {
        self.app = app
        model = TranslationModel(app: app)
        self.explainSource = explainSource
        self.openSettings = openSettings
    }

    var visiblePinnedPanel: NSPanel? {
        model.pinned && panel?.isVisible == true ? panel : nil
    }

    func show(_ source: TranslationModel.Source, text: String = "", anchor: NSRect?,
              uncertain: Bool = false, error: String? = nil, keepPosition: Bool = false) {
        model.load(source, text: text, uncertain: uncertain, error: error)
        if panel == nil {
            let close: () -> Void = { [weak self] in self?.hide() }
            let view = TranslationView(
                model: model, close: close, openSettings: openSettings,
                explainSource: { [weak self] in
                    guard let self, let panel else { return }
                    explainSource(model.text, panel.frame)
                }
            ) { [weak self] height in
                self?.contentHeight = height
                self?.fitContent()
            }
            let window = FloatingPanel(size: NSSize(width: 420, height: contentHeight), content: view, onClose: close)
            window.minSize = NSSize(width: 320, height: 150)
            window.delegate = self
            panel = window
        }
        guard let panel else { return }
        if !keepPosition && visiblePinnedPanel == nil {
            guard let frame = openingFrame(for: source, anchor: anchor, width: panel.frame.width) else { return }
            panel.setFrame(frame, display: false)
        }
        if error != nil || source == .input || source == .recognition {
            NSApp.activate()
            panel.makeKeyAndOrderFront(nil)
            panel.contentView?.layoutSubtreeIfNeeded()
            panel.makeFirstResponder(panel.initialFirstResponder)
        } else {
            panel.makeFirstResponder(nil)
            panel.orderFrontRegardless()
        }
        fitContent()
    }

    /// 互转时总是接在来源浮窗旁；其余入口按设置跟随鼠标、居中或回到上次位置。
    private func openingFrame(for source: TranslationModel.Source, anchor: NSRect?, width: CGFloat) -> NSRect? {
        let placement: DeviceSettings.PanelPlacement = switch source {
        case .teaching: .mouse
        case .input: app.settings.inputTranslationPlacement
        case .selection, .screenshot, .recognition: app.settings.translationPlacement
        }
        let bounds = anchor ?? NSRect(origin: NSEvent.mouseLocation, size: .zero)
        let saved = placement == .last ? app.settings.translationPanelFrame.map(NSRectFromString) : nil
        let point = saved.map { NSPoint(x: $0.midX, y: $0.maxY - 1) } ?? NSPoint(x: bounds.midX, y: bounds.midY)
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) ?? NSScreen.main else { return nil }
        let visible = screen.visibleFrame
        let height = min(240, visible.height - 12)
        let width = min(saved?.width ?? width, visible.width - 12)
        let frame: NSRect
        if let saved {
            frame = NSRect(x: saved.minX, y: saved.maxY - height, width: width, height: height)
        } else if placement == .center {
            // 译文会让浮窗向下长高，顶边略高于屏幕中线，长高后整体仍接近居中。
            let top = visible.midY + min(160, visible.height / 2 - 6)
            frame = NSRect(x: visible.midX - width / 2, y: top - height, width: width, height: height)
        } else {
            let below = bounds.minY - height - 8
            frame = NSRect(x: bounds.minX, y: below >= visible.minY ? below : bounds.maxY + 8, width: width, height: height)
        }
        return TeachingPanelLayout.clamped(frame, to: visible)
    }

    private func fitContent() {
        guard let panel, panel.isVisible, !panel.inLiveResize, let visible = panel.screen?.visibleFrame else { return }
        let current = panel.frame
        let height = min(contentHeight, max(panel.minSize.height, current.maxY - visible.minY - 6), visible.height - 12)
        let desired = NSRect(x: current.minX, y: current.maxY - height,
                             width: min(current.width, visible.width - 12), height: height)
        let frame = TeachingPanelLayout.clamped(desired, to: visible)
        if frame != current { panel.setFrame(frame, display: true) }
    }

    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        NSSize(width: frameSize.width, height: sender.frame.height)
    }

    func windowDidEndLiveResize(_ notification: Notification) { fitContent() }
    func windowDidMove(_ notification: Notification) { fitContent() }
    func windowDidResignKey(_ notification: Notification) { hideIfUnpinned() }

    func hideIfUnpinned() {
        if !model.pinned && panel?.isVisible == true { hide() }
    }

    func hide() {
        if let panel, panel.isVisible {
            let frame = NSStringFromRect(panel.frame)
            if frame != app.settings.translationPanelFrame { app.updateSettingsFromPanel { $0.translationPanelFrame = frame } }
        }
        model.resetResult()
        PanelTooltipPresenter.shared.dismiss()
        panel?.orderOut(nil)
    }

    func handleLocalEvent(_ event: NSEvent) -> NSEvent? {
        guard let panel, panel.isVisible else { return event }
        if event.type != .keyDown {
            if event.window !== panel { hideIfUnpinned() }
            return event
        }
        guard event.window === panel else { return event }
        if event.keyCode == 53 {
            if (panel.firstResponder as? NSTextView)?.hasMarkedText() == true { return event }
            hide()
            return nil
        }
        if event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command {
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "p": model.pinned.toggle()
            case "i": model.showsInput.toggle()
            case "r": model.translate()
            default: return event
            }
            return nil
        }
        return event
    }
}
