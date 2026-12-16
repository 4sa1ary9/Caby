import AppKit
import CabyCore
import SwiftUI

enum TeachingPanelEvent {
    case reflow(enteringResult: Bool)
    case inputAppeared
    case resultMeasured(bodyHeight: CGFloat, showsActionBar: Bool)
    case sidebarDragged(translation: CGFloat, ended: Bool, windowWidth: CGFloat)
}

@MainActor
final class TeachingPanelController: NSObject, NSWindowDelegate {
    private let model: CabyModel
    private let cancelCapture: () -> Void
    private let explainSelection: () -> Void
    private let translateSource: (String, NSRect) -> Void
    private let openSettings: () -> Void
    private var panel: FloatingPanel?
    private var capsulePanel: NSPanel?
    private var expandedPanelFrame: NSRect?
    private var bubble: NSPanel?
    private var programmaticResize = false
    private var pendingFrameSave: (frame: NSRect, task: Task<Void, Never>)?
    private var selectionStart: NSPoint?

    init(
        model: CabyModel, cancelCapture: @escaping () -> Void,
        explainSelection: @escaping () -> Void, translateSource: @escaping (String, NSRect) -> Void,
        openSettings: @escaping () -> Void
    ) {
        self.model = model
        self.cancelCapture = cancelCapture
        self.explainSelection = explainSelection
        self.translateSource = translateSource
        self.openSettings = openSettings
    }

    func show(anchor: NSRect?, keyboard: Bool) {
        flushPendingFrameSave()
        capsulePanel?.orderOut(nil)
        expandedPanelFrame = nil
        if panel == nil {
            let view = TeachingView(
                model: model,
                close: { [weak self] in self?.hide() },
                pin: { [weak self] value in
                    guard let self, let panel else { return }
                    savePanelFrame(panel.frame, pinned: value)
                },
                collapseToCapsule: { [weak self] in self?.collapseToCapsule() },
                focus: { [weak self] in self?.focusPanel() },
                serviceSettings: { [weak self] in self?.openSettings() },
                translateSource: { [weak self] in
                    guard let self, let panel, let source = model.session?.source else { return }
                    translateSource(source.text, panel.frame)
                },
                panelEvent: { [weak self] in self?.handlePanelEvent($0) }
            )
            let window = FloatingPanel(
                size: NSSize(width: TeachingPanelLayout.defaultMainWidth, height: 360), content: view
            ) { [weak self] in self?.hide() }
            window.delegate = self
            panel = window
        }
        guard let panel else { return }
        let mouse = NSEvent.mouseLocation
        let point = anchor?.center ?? mouse
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) ?? NSScreen.main else { return }
        let stored = model.settings.windowFrame.map(NSRectFromString)
        let geometry = model.panelLayout.openingFrame(
            anchor: anchor, mouse: mouse, visibleFrame: screen.visibleFrame, savedFrame: stored,
            isResult: model.page == .result, settings: model.settings
        )
        applyPanelFrame(geometry.frame, to: panel, minSize: geometry.minSize)
        panel.contentView?.subviews.first?.frame = panel.contentView?.bounds ?? .zero
        if keyboard {
            focusPanel()
            if model.page != .result, let editor = panel.initialFirstResponder {
                panel.makeFirstResponder(editor)
            }
        } else {
            panel.orderFrontRegardless()
        }
    }

    private func focusPanel() {
        guard let panel else { return }
        NSApplication.shared.activate()
        panel.makeKeyAndOrderFront(nil)
    }

    private func handlePanelEvent(_ event: TeachingPanelEvent) {
        switch event {
        case let .sidebarDragged(translation, ended, windowWidth):
            if let width = model.panelLayout.dragSidebar(
                by: translation, ended: ended, preferredWidth: CGFloat(model.settings.sidebarWidth), in: windowWidth
            ) {
                model.updateSettingsFromPanel { $0.sidebarWidth = Double(width) }
            }
        case let .reflow(enteringResult):
            model.panelLayout.resetSidebarDrag()
            guard !programmaticResize, let panel, panel.isVisible, let screen = panel.screen else { return }
            let geometry = model.panelLayout.reflowedFrame(
                panel.frame, in: screen.visibleFrame, isResult: model.page == .result,
                enteringResult: enteringResult, settings: model.settings
            )
            applyPanelFrame(geometry.frame, to: panel, minSize: geometry.minSize,
                            animate: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        case .inputAppeared:
            resizePanel(resultBodyHeight: nil, showsActionBar: false)
        case let .resultMeasured(bodyHeight, showsActionBar):
            resizePanel(resultBodyHeight: bodyHeight, showsActionBar: showsActionBar)
        }
    }

    private func resizePanel(resultBodyHeight: CGFloat?, showsActionBar: Bool) {
        guard !programmaticResize, let panel, panel.isVisible, let screen = panel.screen else { return }
        // 在副本上测量：写回时只有布局真的变化才会通知观察者，避免流式输出时反复重绘。
        var layout = model.panelLayout
        let frame = layout.measuredFrame(
            panel.frame, in: screen.visibleFrame, resultBodyHeight: resultBodyHeight, showsActionBar: showsActionBar,
            isResult: model.page == .result, explanationID: model.session?.explanation?.id,
            mode: model.mode, lessonLayout: model.settings.lessonLayout
        )
        model.panelLayout = layout
        if let frame { applyPanelFrame(frame, to: panel) }
    }

    private func applyPanelFrame(_ frame: NSRect, to panel: FloatingPanel, minSize: NSSize? = nil, animate: Bool = false) {
        programmaticResize = true
        defer { programmaticResize = false }
        // AppKit uses the current minimum when applying a narrower frame.
        if let minSize, minSize.width < panel.minSize.width { panel.minSize = minSize }
        if frame != panel.frame { panel.setFrame(frame, display: true, animate: animate) }
        if let minSize, panel.minSize != minSize { panel.minSize = minSize }
    }

    func collapseToCapsule() {
        guard let panel else { return }
        PanelTooltipPresenter.shared.dismiss()
        let screen = panel.screen ?? NSScreen.main
        expandedPanelFrame = panel.frame
        savePanelFrame(panel.frame, pinned: true)
        panel.orderOut(nil)

        if capsulePanel == nil {
            let capsule = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 92, height: 34),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered, defer: false
            )
            capsule.isOpaque = false
            capsule.backgroundColor = .clear
            capsule.hasShadow = true
            capsule.isFloatingPanel = true
            capsule.level = .floating
            capsule.isMovable = true
            capsule.hidesOnDeactivate = false
            capsule.isReleasedWhenClosed = false
            capsule.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            let host = NSHostingView(rootView: FloatingCapsuleView { [weak self] in
                self?.expandFromCapsule()
            })
            host.sizingOptions = .intrinsicContentSize
            capsule.contentView = host
            capsulePanel = capsule
        }
        guard let capsulePanel else { return }
        capsulePanel.contentView?.layoutSubtreeIfNeeded()
        let fitted = capsulePanel.contentView?.fittingSize ?? NSSize(width: 92, height: 34)
        let size = NSSize(width: max(84, ceil(fitted.width)), height: 34)
        var frame = NSRect(x: panel.frame.minX, y: panel.frame.maxY - size.height, width: size.width, height: size.height)
        if let visible = screen?.visibleFrame {
            frame = TeachingPanelLayout.clamped(frame, to: visible)
        }
        capsulePanel.setFrame(frame, display: true)
        capsulePanel.orderFrontRegardless()
    }

    private func expandFromCapsule() {
        guard let capsule = capsulePanel, let panel else { return }
        PanelTooltipPresenter.shared.dismiss()
        let capsuleFrame = capsule.frame
        let screen = capsule.screen ?? panel.screen ?? NSScreen.main
        capsule.orderOut(nil)

        let targetSize = (expandedPanelFrame ?? panel.frame).size
        expandedPanelFrame = nil
        var frame = NSRect(
            x: capsuleFrame.minX,
            y: capsuleFrame.maxY - targetSize.height,
            width: targetSize.width,
            height: targetSize.height
        )
        if let visible = screen?.visibleFrame {
            frame = TeachingPanelLayout.clamped(frame, to: visible)
        }
        applyPanelFrame(frame, to: panel)
        panel.contentView?.subviews.first?.frame = panel.contentView?.bounds ?? .zero
        savePanelFrame(frame, pinned: true)
        if model.page != .result {
            focusPanel()
        } else {
            panel.orderFrontRegardless()
        }
    }

    var visiblePinnedPanel: NSPanel? {
        if let capsulePanel, capsulePanel.isVisible { return capsulePanel }
        return model.settings.panelPinned && panel?.isVisible == true ? panel : nil
    }

    func hideIfUnpinned() {
        if panel?.isVisible == true, !model.settings.panelPinned { hide() }
    }

    func hide() {
        flushPendingFrameSave()
        PanelTooltipPresenter.shared.dismiss()
        cancelCapture()
        model.session = nil
        model.cancel()
        expandedPanelFrame = nil
        capsulePanel?.orderOut(nil)
        panel?.orderOut(nil)
        hideBubble()
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        guard !programmaticResize, let panel, notification.object as? NSWindow === panel else { return }
        model.panelLayout.finishLiveResize(panel.frame, isResult: model.page == .result, settings: model.settings)
        savePanelFrame(panel.frame)
    }

    func windowDidMove(_ notification: Notification) {
        guard !programmaticResize, let panel, panel.isVisible, !panel.inLiveResize,
              notification.object as? NSWindow === panel else { return }
        pendingFrameSave?.task.cancel()
        let task = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            self?.flushPendingFrameSave()
        }
        pendingFrameSave = (panel.frame, task)
    }

    func flushPendingFrameSave() {
        guard let pendingFrameSave else { return }
        savePanelFrame(pendingFrameSave.frame)
    }

    private func savePanelFrame(_ frame: NSRect, pinned: Bool? = nil) {
        // An explicit frame replaces any pending drag save.
        pendingFrameSave?.task.cancel()
        pendingFrameSave = nil
        let stored = model.panelLayout.savedFrame(from: frame)
        model.updateSettingsFromPanel {
            $0.windowFrame = NSStringFromRect(stored)
            if let pinned { $0.panelPinned = pinned }
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        guard !model.settings.panelPinned, let panel, notification.object as? NSWindow === panel else { return }
        hide()
    }

    func showBubble(near bounds: NSRect) {
        if bubble == nil {
            let window = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 36, height: 30),
                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
            )
            window.level = .floating
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = true
            let surface = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: 36, height: 30))
            surface.material = .popover
            surface.state = .active
            surface.wantsLayer = true
            surface.layer?.cornerRadius = 8
            surface.layer?.masksToBounds = true
            let symbol = NSImage(systemSymbolName: "chevron.left.forwardslash.chevron.right", accessibilityDescription: "划词解释")!
                .withSymbolConfiguration(.init(pointSize: 13, weight: .semibold))!
            let button = NSButton(image: symbol, target: self, action: #selector(explainFromBubble))
            button.isBordered = false
            button.contentTintColor = .controlAccentColor
            button.toolTip = "划词解释"
            button.frame = surface.bounds
            button.autoresizingMask = [.width, .height]
            surface.addSubview(button)
            window.contentView = surface
            bubble = window
        }
        guard let bubble, let screen = NSScreen.screens.first(where: { $0.frame.contains(bounds.center) }) else { return }
        let frame = NSRect(x: bounds.maxX + 5, y: bounds.minY - 34, width: 36, height: 30)
        bubble.setFrame(TeachingPanelLayout.clamped(frame, to: screen.visibleFrame), display: true)
        bubble.orderFrontRegardless()
    }

    func hideBubble() {
        bubble?.orderOut(nil)
    }

    @objc private func explainFromBubble() {
        explainSelection()
    }

    func handleLocalEvent(_ event: NSEvent) -> NSEvent? {
        guard let panel, panel.isVisible else { return event }
        if event.type == .keyDown, event.window === panel {
            if event.keyCode == 53 {
                hide()
                return nil
            }
            if (event.keyCode == 123 || event.keyCode == 124),
               event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
               (panel.firstResponder as? NSTextView)?.isEditable != true,
               model.moveLessonCard(by: event.keyCode == 123 ? -1 : 1) {
                return nil
            }
        }
        if event.type != .keyDown, event.window !== panel, !model.settings.panelPinned {
            hide()
        }
        return event
    }

    func handleOutsideMouse(_ type: NSEvent.EventType) {
        if type == .leftMouseUp {
            defer { selectionStart = nil }
            let mouse = NSEvent.mouseLocation
            guard model.settings.showsSelectionIcon, let selectionStart,
                  hypot(mouse.x - selectionStart.x, mouse.y - selectionStart.y) > 4
            else { return }
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(120))
                guard let self, let bounds = SelectionCapture.selectionBounds(), !bounds.isEmpty else { return }
                showBubble(near: bounds)
            }
        } else {
            selectionStart = type == .leftMouseDown ? NSEvent.mouseLocation : nil
            hideBubble()
            hideIfUnpinned()
        }
    }

    func handleGlobalEscape() {
        if panel?.isVisible == true { hide() }
    }
}

@MainActor
final class FloatingPanel: NSPanel {
    private var onClose: (() -> Void)?

    convenience init<Content: View>(size: NSSize, content: Content, onClose: @escaping () -> Void) {
        self.init(contentRect: NSRect(origin: .zero, size: size),
                  styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel, .resizable],
                  backing: .buffered, defer: false)
        self.onClose = onClose
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        standardWindowButton(.closeButton)?.isHidden = true
        standardWindowButton(.miniaturizeButton)?.isHidden = true
        standardWindowButton(.zoomButton)?.isHidden = true
        isFloatingPanel = true
        isMovableByWindowBackground = true
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isReleasedWhenClosed = false

        let background = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        background.material = .hudWindow
        background.blendingMode = .behindWindow
        background.state = .active
        let host = NSHostingView(rootView: content)
        host.safeAreaRegions = []
        host.frame = background.bounds
        host.autoresizingMask = [.width, .height]
        background.addSubview(host)
        contentView = background
    }

    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onClose?() }
    override func performClose(_ sender: Any?) { onClose?() }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
        guard let key = event.charactersIgnoringModifiers?.lowercased(), modifiers.contains(.command) else {
            return super.performKeyEquivalent(with: event)
        }
        if key == "w", modifiers == .command {
            performClose(nil)
            return true
        }
        if let item = StandardEdit.items.first(where: { $0.key == key && $0.modifiers == modifiers }) {
            if NSApp.keyWindow === self, NSApp.sendAction(item.action, to: nil, from: self) {
                return true
            }
            var responder = firstResponder
            while let target = responder, target !== NSApp {
                if target.responds(to: item.action), NSApp.sendAction(item.action, to: target, from: self) {
                    return true
                }
                responder = target.nextResponder
            }
        }
        return super.performKeyEquivalent(with: event)
    }
}

private extension CGRect {
    var center: CGPoint { CGPoint(x: midX, y: midY) }
}
