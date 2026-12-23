import AppKit
import CabyCore

@MainActor
final class TranslationPanelController: NSObject, NSWindowDelegate {
    private let app: CabyModel
    private let model: TranslationModel
    private let openSettings: (SettingsView.Page) -> Void
    private var panel: FloatingPanel?
    private static let minimumHeight: CGFloat = 80
    private var contentHeight = minimumHeight
    private var locksBottom = false
    private var applyingFrame = false

    init(app: CabyModel, openSettings: @escaping (SettingsView.Page) -> Void) {
        self.app = app
        model = TranslationModel(app: app)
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
            let view = TranslationView(model: model, toggleInput: { [weak self] in self?.toggleInput() },
                                       close: close, openSettings: openSettings) { [weak self] height in
                self?.contentHeight = height
                self?.fitContent()
            }
            let window = FloatingPanel(size: NSSize(width: 420, height: contentHeight), content: view, onClose: close)
            window.minSize = NSSize(width: 320, height: Self.minimumHeight)
            window.delegate = self
            panel = window
        }
        guard let panel else { return }
        if !keepPosition && visiblePinnedPanel == nil {
            guard let frame = openingFrame(for: source, anchor: anchor, width: panel.frame.width) else { return }
            apply(frame, to: panel)
        }
        panel.contentView?.layoutSubtreeIfNeeded()
        fitContent(beforeShowing: true)
        if error != nil || source == .input || source == .recognition {
            focusInput(in: panel)
        } else {
            panel.makeFirstResponder(nil)
            panel.orderFrontRegardless()
        }
    }

    private func toggleInput() {
        guard model.canToggleInput, let panel else { return }
        let expanding = !model.showsInput
        model.toggleInput()
        guard expanding, model.showsInput else { return }
        // 等 SwiftUI 把新编辑器挂到窗口，CodeEntry 会登记 initialFirstResponder。
        Task { @MainActor in
            guard panel.isVisible, model.showsInput else { return }
            focusInput(in: panel)
        }
    }

    private func focusInput(in panel: NSPanel) {
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
        panel.contentView?.layoutSubtreeIfNeeded()
        panel.makeFirstResponder(panel.initialFirstResponder)
    }

    /// 从教学浮窗翻译时跟随来源，其余入口按设置定位。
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
        locksBottom = false
        let height = Self.minimumHeight
        let width = min(saved?.width ?? width, visible.width - 12)
        let frame: NSRect
        if let saved {
            frame = NSRect(x: saved.minX, y: saved.maxY - height, width: width, height: height)
        } else if placement == .center {
            // 译文会让浮窗向下长高，顶边略高于屏幕中线，长高后整体仍接近居中。
            let top = visible.midY + min(160, visible.height / 2 - 6)
            frame = NSRect(x: visible.midX - width / 2, y: top - height, width: width, height: height)
        } else {
            (frame, locksBottom) = Self.anchoredFrame(near: bounds, in: visible, width: width)
        }
        return TeachingPanelLayout.clamped(frame, to: visible)
    }

    static func anchoredFrame(near bounds: NSRect, in visible: NSRect, width: CGFloat) -> (frame: NSRect, locksBottom: Bool) {
        let gap: CGFloat = 8
        let reservedHeight: CGFloat = 240
        let above = bounds.minY - gap - reservedHeight < visible.minY
        let y = above ? bounds.maxY + gap : bounds.minY - gap - minimumHeight
        return (NSRect(x: bounds.minX, y: y, width: width, height: minimumHeight), above)
    }

    private func fitContent(beforeShowing: Bool = false) {
        guard !applyingFrame, let panel, beforeShowing || panel.isVisible, !panel.inLiveResize,
              let visible = panel.screen?.visibleFrame else { return }
        let frame = Self.fittedFrame(panel.frame, in: visible, contentHeight: contentHeight, locksBottom: locksBottom)
        apply(frame, to: panel)
    }

    static func fittedFrame(_ current: NSRect, in visible: NSRect, contentHeight: CGFloat, locksBottom: Bool) -> NSRect {
        let room = locksBottom ? visible.maxY - current.minY : current.maxY - visible.minY
        let height = max(minimumHeight, min(contentHeight, room - 6, visible.height - 12))
        let desired = NSRect(x: current.minX, y: locksBottom ? current.minY : current.maxY - height,
                             width: min(current.width, visible.width - 12), height: height)
        return TeachingPanelLayout.clamped(desired, to: visible)
    }

    private func apply(_ frame: NSRect, to panel: NSPanel) {
        guard panel.frame != frame else { return }
        applyingFrame = true
        defer { applyingFrame = false }
        panel.setFrame(frame, display: panel.isVisible)
    }

    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        NSSize(width: frameSize.width, height: sender.frame.height)
    }

    func windowDidEndLiveResize(_ notification: Notification) { fitContent() }
    func windowWillMove(_ notification: Notification) {
        if !applyingFrame { locksBottom = false }
    }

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
            case "i": toggleInput()
            case "c":
                let text = panel.firstResponder as? NSTextView
                guard panel.isKeyWindow, text?.isEditable != true,
                      text?.selectedRanges.contains(where: { $0.rangeValue.length > 0 }) != true,
                      let lane = model.firstExpandedLane, !lane.result.isEmpty else { return event }
                model.copy(lane)
            case "r": model.retry()
            default: return event
            }
            return nil
        }
        return event
    }
}
