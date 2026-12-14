import AppKit
import SwiftUI

extension View {
    func panelTooltip(_ message: String, onHover: @escaping (Bool) -> Void = { _ in }) -> some View {
        background { PanelTooltipAnchor(message: message, onHover: onHover) }
    }
}

private struct PanelTooltipAnchor: NSViewRepresentable {
    let message: String
    let onHover: (Bool) -> Void

    func makeNSView(context: Context) -> AnchorView {
        let view = AnchorView()
        view.clipsToBounds = true
        view.addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: view, userInfo: nil
        ))
        return view
    }

    func updateNSView(_ view: AnchorView, context: Context) {
        view.message = message
        view.onHover = onHover
    }

    final class AnchorView: NSView {
        var message = ""
        var onHover: (Bool) -> Void = { _ in }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func mouseEntered(with event: NSEvent) {
            onHover(true)
            PanelTooltipPresenter.shared.hover(self) { [weak self] in
                guard let message = self?.message, !message.isEmpty else { return nil }
                return message
            }
        }

        override func mouseExited(with event: NSEvent) {
            onHover(false)
            PanelTooltipPresenter.shared.leave(self)
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if newWindow !== window { PanelTooltipPresenter.shared.leave(self) }
            super.viewWillMove(toWindow: newWindow)
        }
    }
}

@MainActor
final class PanelTooltipPresenter {
    static let shared = PanelTooltipPresenter()

    private var panel: NSPanel?
    private weak var anchor: NSView?
    private var pending: Task<Void, Never>?
    private var localMonitor: Any?
    private var globalMonitor: Any?

    private init() {}

    func hover(_ view: NSView, message: @escaping () -> String?) {
        dismiss()
        anchor = view
        let dismissEvents: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: dismissEvents) { [weak self] event in
            MainActor.assumeIsolated { self?.dismiss() }
            return event
        }
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: dismissEvents) { [weak self] _ in
            MainActor.assumeIsolated { self?.dismiss() }
        }
        pending = Task { [weak self, weak view] in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled, let self, let view, self.anchor === view, let message = message() else { return }
            self.show(message, at: view)
        }
    }

    func leave(_ view: NSView) {
        if anchor === view { dismiss() }
    }

    func dismiss() {
        pending?.cancel()
        pending = nil
        anchor = nil
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        localMonitor = nil
        globalMonitor = nil
        panel?.orderOut(nil)
    }

    private func show(_ message: String, at view: NSView) {
        guard let window = view.window, window.isVisible, !view.isHiddenOrHasHiddenAncestor else {
            dismiss()
            return
        }
        let visibleBounds = view.visibleRect.intersection(view.bounds)
        guard !visibleBounds.isEmpty else {
            dismiss()
            return
        }
        let anchorFrame = window.convertToScreen(view.convert(visibleBounds, to: nil))
        let mouse = NSEvent.mouseLocation
        guard anchorFrame.contains(mouse),
              let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? window.screen
        else {
            dismiss()
            return
        }

        let visible = screen.visibleFrame.insetBy(dx: 5, dy: 5)
        let label = NSTextField(wrappingLabelWithString: message)
        let font = NSFont.systemFont(ofSize: 11)
        label.font = font
        label.textColor = .labelColor
        label.setAccessibilityElement(false)
        let width = min(220, visible.width, ceil((message as NSString).size(withAttributes: [.font: font]).width) + 16)
        let textBounds = NSRect(x: 0, y: 0, width: width - 16, height: .greatestFiniteMagnitude)
        let height = ceil(label.cell?.cellSize(forBounds: textBounds).height ?? 14) + 10
        label.frame = NSRect(x: 8, y: 5, width: width - 16, height: height - 10)

        let surface = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        surface.material = .toolTip
        surface.state = .active
        surface.wantsLayer = true
        surface.layer?.cornerRadius = 6
        surface.layer?.masksToBounds = true
        surface.addSubview(label)

        let tooltip = panel ?? makePanel()
        panel = tooltip
        tooltip.appearance = window.effectiveAppearance
        tooltip.level = window.level
        tooltip.contentView = surface
        let below = anchorFrame.minY - height - 5
        let x = min(max(anchorFrame.midX - width / 2, visible.minX), visible.maxX - width)
        let y = min(max(below >= visible.minY ? below : anchorFrame.maxY + 5, visible.minY), visible.maxY - height)
        tooltip.setFrame(NSRect(x: x, y: y, width: width, height: height), display: true)
        tooltip.orderFrontRegardless()
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.transient, .ignoresCycle, .moveToActiveSpace, .fullScreenAuxiliary]
        return panel
    }
}
