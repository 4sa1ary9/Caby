import AppKit
import ApplicationServices
import CabyCore
import KeyboardShortcuts
import SwiftUI

@main @MainActor
struct CabyApplication {
    static let permissionSettingsResumeKey = "resumePermissionSettings"
    static let showSettingsArgument = "--show-settings"

    static func main() {
        let app = NSApplication.shared
        let delegate = CabyDelegate()
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        installMainMenu(for: app)
        withExtendedLifetime(delegate) { app.run() }
    }

    private static func installMainMenu(for app: NSApplication) {
        let main = NSMenu()

        let application = NSMenu(title: "Caby")
        application.addItem(withTitle: "退出 Caby", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        let editing = NSMenu(title: "编辑")
        for item in StandardEdit.items {
            let menuItem = editing.addItem(withTitle: item.title, action: item.action, keyEquivalent: item.key)
            menuItem.keyEquivalentModifierMask = item.modifiers
        }

        let windows = NSMenu(title: "窗口")
        windows.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")

        for submenu in [application, editing, windows] {
            main.addItem(withTitle: submenu.title, action: nil, keyEquivalent: "").submenu = submenu
        }
        app.mainMenu = main
        app.windowsMenu = windows
    }
}

private enum StandardEdit {
    static let items: [(title: String, action: Selector, key: String, modifiers: NSEvent.ModifierFlags)] = [
        ("撤销", NSSelectorFromString("undo:"), "z", .command),
        ("重做", NSSelectorFromString("redo:"), "z", [.command, .shift]),
        ("剪切", #selector(NSText.cut(_:)), "x", .command),
        ("复制", #selector(NSText.copy(_:)), "c", .command),
        ("粘贴", #selector(NSText.paste(_:)), "v", .command),
        ("全选", #selector(NSText.selectAll(_:)), "a", .command),
    ]
}

enum TeachingPanelEvent {
    case reflow(enteringResult: Bool)
    case inputAppeared
    case resultMeasured(CGFloat)
    case sidebarDragged(translation: CGFloat, ended: Bool, windowWidth: CGFloat)
}

@MainActor
final class CabyDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var statusItem: NSStatusItem?
    private var model: CabyModel?
    private let selection = SelectionCapture()
    private var captureTask: (task: Task<Void, Never>, isScreenshot: Bool)?
    private var panel: TeachingPanel?
    private var capsulePanel: NSPanel?
    private var expandedPanelFrame: NSRect?
    private var bubble: NSPanel?
    private var libraryWindow: NSWindow?
    private var settingsWindow: NSWindow?
    private var historyWindow: NSWindow?
    private var onboardingWindow: NSWindow?
    private var mouseMonitor: Any?
    private var keyMonitor: Any?
    private var localMonitor: Any?
    private var selectionStart: NSPoint?
    private var programmaticResize = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        installMenu()
        do {
            let model = try CabyModel()
            self.model = model
            NSApplication.shared.appearance = model.settings.theme.nsAppearance
            installShortcuts(using: model.settings)
            installMonitors()
            let resumePermissions = UserDefaults.standard.bool(forKey: CabyApplication.permissionSettingsResumeKey)
            UserDefaults.standard.removeObject(forKey: CabyApplication.permissionSettingsResumeKey)
            if resumePermissions || CommandLine.arguments.contains(CabyApplication.showSettingsArgument) {
                openSettings()
            } else if !model.settings.onboardingCompleted {
                openOnboarding()
            }
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        if model != nil { installGlobalKeyMonitor() }
    }

    private func installMenu() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "chevron.left.forwardslash.chevron.right", accessibilityDescription: "Caby")
        let menu = NSMenu()
        for (title, action, key) in [
            ("划词解释", #selector(explainSelection), ""),
            ("手动输入", #selector(manualInput), ""),
            ("截图教学", #selector(screenshot), ""),
            ("我的知识库", #selector(openLibrary), ""),
            ("历史", #selector(openHistory), ""),
            ("设置…", #selector(openSettings), ","),
        ] {
            menu.addItem(withTitle: title, action: action, keyEquivalent: key).target = self
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "退出 Caby", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu
        statusItem = item
    }

    private func installShortcuts(using settings: DeviceSettings) {
        CabyShortcuts.restoreSaved(settings.shortcuts)
        KeyboardShortcuts.onKeyUp(for: .explainSelection) { [weak self] in self?.explainSelection() }
        KeyboardShortcuts.onKeyUp(for: .manualInput) { [weak self] in self?.manualInput() }
        KeyboardShortcuts.onKeyUp(for: .screenshotTeaching) { [weak self] in self?.screenshot() }
    }

    @objc private func explainSelection() {
        guard let model else { return }
        bubble?.orderOut(nil)
        cancelCapture()
        model.cancel()
        let bounds = SelectionCapture.selectionBounds()
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { if !Task.isCancelled { captureTask = nil } }
            do {
                let snapshot = try await selection.capture()
                try Task.checkCancellation()
                model.start(snapshot)
                showPanel(anchor: bounds, keyboard: false)
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                model.showInput()
                model.errorMessage = error.localizedDescription
                showPanel(anchor: bounds, keyboard: true)
            }
        }
        captureTask = (task, false)
    }

    @objc private func manualInput() {
        guard let model else { return }
        cancelCapture()
        bubble?.orderOut(nil)
        model.showInput()
        showPanel(anchor: nil, keyboard: true)
    }

    @objc private func screenshot() {
        guard let model, captureTask?.isScreenshot != true else { return }
        hidePanel()
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { if !Task.isCancelled { captureTask = nil } }
            do {
                guard let recognition = try await ScreenshotCapture.capture() else { return }
                try Task.checkCancellation()
                model.showInput(recognition.text, screenshot: true, uncertain: recognition.uncertain)
                showPanel(anchor: nil, keyboard: true)
            } catch {
                guard !Task.isCancelled else { return }
                model.showInput()
                model.errorMessage = error.localizedDescription
                showPanel(anchor: nil, keyboard: true)
            }
        }
        captureTask = (task, true)
    }

    private func showPanel(anchor: NSRect?, keyboard: Bool) {
        guard let model else { return }
        capsulePanel?.orderOut(nil)
        expandedPanelFrame = nil
        if panel == nil {
            let window = TeachingPanel(
                contentRect: NSRect(x: 0, y: 0, width: TeachingPanelLayout.defaultMainWidth, height: 360),
                styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel, .resizable],
                backing: .buffered, defer: false
            )
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.standardWindowButton(.closeButton)?.isHidden = true
            window.standardWindowButton(.miniaturizeButton)?.isHidden = true
            window.standardWindowButton(.zoomButton)?.isHidden = true
            window.isFloatingPanel = true
            window.isMovableByWindowBackground = true
            window.hidesOnDeactivate = false
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.onEscape = { [weak self] in self?.hidePanel() }
            let background = NSVisualEffectView()
            background.material = .hudWindow
            background.blendingMode = .behindWindow
            background.state = .active
            let host = NSHostingView(rootView: TeachingView(
                model: model,
                close: { [weak self] in self?.hidePanel() },
                pin: { [weak self] value in
                    guard let self, let panel else { return }
                    savePanelFrame(panel.frame, pinned: value)
                },
                collapseToCapsule: { [weak self] in self?.collapseToCapsule() },
                focus: { [weak self] in self?.focusPanel() },
                serviceSettings: { [weak self] in self?.openSettings() },
                panelEvent: { [weak self] in self?.handlePanelEvent($0) }
            ))
            host.safeAreaRegions = []
            host.autoresizingMask = [.width, .height]
            background.addSubview(host)
            window.contentView = background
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
        panel.appearance = model.settings.theme.nsAppearance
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
        guard let model else { return }
        switch event {
        case let .sidebarDragged(translation, ended, windowWidth):
            if let width = model.panelLayout.dragSidebar(
                by: translation, ended: ended, preferredWidth: CGFloat(model.settings.sidebarWidth), in: windowWidth
            ) {
                model.updateSettings { $0.sidebarWidth = Double(width) }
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
            resizePanel(resultBodyHeight: nil, using: model)
        case let .resultMeasured(height):
            resizePanel(resultBodyHeight: height, using: model)
        }
    }

    private func resizePanel(resultBodyHeight: CGFloat?, using model: CabyModel) {
        guard !programmaticResize, let panel, panel.isVisible, let screen = panel.screen,
              let frame = model.panelLayout.measuredFrame(
                  panel.frame, in: screen.visibleFrame, resultBodyHeight: resultBodyHeight,
                  isResult: model.page == .result, mode: model.mode, lessonLayout: model.settings.lessonLayout
              )
        else { return }
        applyPanelFrame(frame, to: panel)
    }

    private func applyPanelFrame(_ frame: NSRect, to panel: TeachingPanel, minSize: NSSize? = nil, animate: Bool = false) {
        programmaticResize = true
        defer { programmaticResize = false }
        // AppKit uses the current minimum when applying a narrower frame.
        if let minSize, minSize.width < panel.minSize.width { panel.minSize = minSize }
        if frame != panel.frame { panel.setFrame(frame, display: true, animate: animate) }
        if let minSize, panel.minSize != minSize { panel.minSize = minSize }
    }

    private func cancelCapture() {
        captureTask?.task.cancel()
        captureTask = nil
    }

    private func collapseToCapsule() {
        guard let panel, let model else { return }
        PanelTooltipPresenter.shared.dismiss()
        let screen = panel.screen ?? NSScreen.main
        expandedPanelFrame = panel.frame
        savePanelFrame(panel.frame, pinned: true)
        panel.orderOut(nil)

        if capsulePanel == nil {
            let capsule = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 176, height: 38),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered, defer: false
            )
            capsule.isOpaque = false
            capsule.backgroundColor = .clear
            capsule.hasShadow = true
            capsule.isFloatingPanel = true
            capsule.level = .floating
            capsule.isMovableByWindowBackground = true
            capsule.hidesOnDeactivate = false
            capsule.isReleasedWhenClosed = false
            capsule.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            let host = NSHostingView(rootView: FloatingCapsuleView(model: model) { [weak self] in
                self?.expandFromCapsule()
            })
            host.sizingOptions = .intrinsicContentSize
            capsule.contentView = host
            capsulePanel = capsule
        }
        guard let capsulePanel else { return }
        capsulePanel.appearance = model.settings.theme.nsAppearance
        capsulePanel.contentView?.layoutSubtreeIfNeeded()
        let fitted = capsulePanel.contentView?.fittingSize ?? NSSize(width: 176, height: 38)
        let size = NSSize(width: max(136, ceil(fitted.width)), height: 38)
        var frame = NSRect(x: panel.frame.minX, y: panel.frame.maxY - size.height, width: size.width, height: size.height)
        if let visible = screen?.visibleFrame {
            frame = TeachingPanelLayout.clamped(frame, to: visible)
        }
        capsulePanel.setFrame(frame, display: true)
        capsulePanel.orderFrontRegardless()
    }

    private func expandFromCapsule() {
        guard let capsule = capsulePanel, let panel, let model else { return }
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
        panel.appearance = model.settings.theme.nsAppearance
        savePanelFrame(frame, pinned: true)
        if model.page != .result {
            focusPanel()
        } else {
            panel.orderFrontRegardless()
        }
    }

    private func hidePanel() {
        PanelTooltipPresenter.shared.dismiss()
        cancelCapture()
        model?.cancel()
        expandedPanelFrame = nil
        capsulePanel?.orderOut(nil)
        panel?.orderOut(nil)
        bubble?.orderOut(nil)
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        guard !programmaticResize, let panel, let model, notification.object as? NSWindow === panel else { return }
        model.panelLayout.finishLiveResize(panel.frame, isResult: model.page == .result, settings: model.settings)
        savePanelFrame(panel.frame)
    }

    func windowDidMove(_ notification: Notification) {
        guard !programmaticResize, let panel, panel.isVisible, !panel.inLiveResize,
              notification.object as? NSWindow === panel else { return }
        savePanelFrame(panel.frame)
    }

    private func savePanelFrame(_ frame: NSRect, pinned: Bool? = nil) {
        guard let model else { return }
        let stored = model.panelLayout.savedFrame(from: frame)
        model.updateSettings {
            $0.windowFrame = NSStringFromRect(stored)
            if let pinned { $0.panelPinned = pinned }
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        guard model?.settings.panelPinned != true, let panel, notification.object as? NSWindow === panel else { return }
        hidePanel()
    }

    func windowWillClose(_ notification: Notification) {
        guard let closingWindow = notification.object as? NSWindow else { return }
        let windows = [settingsWindow, libraryWindow, historyWindow, onboardingWindow].compactMap { $0 }
        guard windows.contains(where: { $0 === closingWindow }) else { return }
        if closingWindow === settingsWindow {
            UserDefaults.standard.removeObject(forKey: CabyApplication.permissionSettingsResumeKey)
        }
        if !windows.contains(where: { $0 !== closingWindow && ($0.isVisible || $0.isMiniaturized) }) {
            NSApplication.shared.setActivationPolicy(.accessory)
        }
    }

    private func installMonitors() {
        mouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .leftMouseUp]) {
            [weak self] event in
            let type = event.type
            MainActor.assumeIsolated { self?.outsideMouse(type) }
        }
        installGlobalKeyMonitor()
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) {
            [weak self] event in
            guard let self else { return event }
            if let panel = self.panel, panel.isVisible {
                if event.type == .keyDown, event.window === panel {
                    if event.keyCode == 53 {
                        self.hidePanel()
                        return nil
                    }
                    if (event.keyCode == 123 || event.keyCode == 124),
                       event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
                       (panel.firstResponder as? NSTextView)?.isEditable != true,
                       self.model?.moveLessonCard(by: event.keyCode == 123 ? -1 : 1) == true {
                        return nil
                    }
                }
                if event.type != .keyDown, event.window !== panel, self.model?.settings.panelPinned != true {
                    self.hidePanel()
                }
            }
            return event
        }
    }

    private func installGlobalKeyMonitor() {
        guard keyMonitor == nil, AXIsProcessTrusted() else { return }
        keyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 {
                MainActor.assumeIsolated {
                    if self?.panel?.isVisible == true { self?.hidePanel() }
                }
            }
        }
    }

    private func outsideMouse(_ type: NSEvent.EventType) {
        if type == .leftMouseUp {
            defer { selectionStart = nil }
            guard model?.settings.showsSelectionIcon == true, let selectionStart,
                  hypot(NSEvent.mouseLocation.x - selectionStart.x, NSEvent.mouseLocation.y - selectionStart.y) > 4
            else { return }
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(120))
                guard let self, let bounds = SelectionCapture.selectionBounds(), !bounds.isEmpty else { return }
                self.showBubble(near: bounds)
            }
        } else {
            selectionStart = type == .leftMouseDown ? NSEvent.mouseLocation : nil
            bubble?.orderOut(nil)
            if panel?.isVisible == true, model?.settings.panelPinned != true { hidePanel() }
        }
    }

    private func showBubble(near bounds: NSRect) {
        if bubble == nil {
            let window = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 36, height: 30),
                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
            )
            window.level = .floating
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            window.hasShadow = true
            let button = NSButton(
                image: NSImage(systemSymbolName: "curlybraces", accessibilityDescription: "划词解释")!,
                target: self, action: #selector(explainSelection)
            )
            button.bezelStyle = .rounded
            button.toolTip = "划词解释"
            window.contentView = button
            bubble = window
        }
        guard let bubble, let screen = NSScreen.screens.first(where: { $0.frame.contains(bounds.center) }) else { return }
        let frame = NSRect(x: bounds.maxX + 5, y: bounds.minY - 34, width: 36, height: 30)
        bubble.setFrame(TeachingPanelLayout.clamped(frame, to: screen.visibleFrame), display: true)
        bubble.orderFrontRegardless()
    }

    @objc private func openLibrary() {
        guard let model else { return }
        do {
            if let libraryWindow, libraryWindow.isVisible || libraryWindow.isMiniaturized {
                bringToFront(libraryWindow)
                return
            }
            let library = try KnowledgeLibrary(model: model) { [weak self] topic in
                guard let self else { return }
                self.cancelCapture()
                model.start(.init(text: topic.aliases.first ?? topic.name, origin: .manual), review: topic)
                self.showPanel(anchor: nil, keyboard: false)
            }
            libraryWindow = present(library, title: "我的知识库", size: NSSize(width: 760, height: 540))
        } catch { NSAlert(error: error).runModal() }
    }

    @objc private func openSettings() {
        guard let model else { return }
        if let window = settingsWindow {
            if !window.isVisible && !window.isMiniaturized { window.center() }
            bringToFront(window)
        } else {
            settingsWindow = present(
                SettingsView(model: model), title: "Caby 设置", size: NSSize(width: 800, height: 560),
                minSize: NSSize(width: 700, height: 460), seamlessTitlebar: true
            )
        }
    }

    @objc private func openHistory() {
        guard let model else { return }
        if let historyWindow, historyWindow.isVisible || historyWindow.isMiniaturized {
            bringToFront(historyWindow)
            return
        }
        do {
            historyWindow = present(
                HistoryView(model: model, entries: try model.store.history()),
                title: "历史", size: NSSize(width: 700, height: 460)
            )
        } catch { NSAlert(error: error).runModal() }
    }

    private func openOnboarding() {
        guard let model else { return }
        onboardingWindow = present(
            OnboardingView(model: model) { [weak self] in
                if model.activeProfile == nil { self?.openSettings() }
                self?.onboardingWindow?.close()
            }, title: "开始使用 Caby", size: NSSize(width: 640, height: 500)
        )
    }

    private func present<V: View>(
        _ view: V, title: String, size: NSSize, minSize: NSSize? = nil, seamlessTitlebar: Bool = false
    ) -> NSWindow {
        var styleMask: NSWindow.StyleMask = [.titled, .closable, .resizable]
        if seamlessTitlebar {
            styleMask.insert(.fullSizeContentView)
            styleMask.insert(.miniaturizable)
        }
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size), styleMask: styleMask,
            backing: .buffered, defer: false
        )
        window.title = title
        if seamlessTitlebar {
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.isMovableByWindowBackground = true
        }
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.delegate = self
        window.collectionBehavior = [.moveToActiveSpace]
        if seamlessTitlebar { window.collectionBehavior.formUnion([.fullScreenAuxiliary, .canJoinAllApplications]) }
        window.minSize = minSize ?? NSSize(width: min(580, size.width), height: min(360, size.height))
        let host = NSHostingView(rootView: view)
        if seamlessTitlebar { host.safeAreaRegions = [] }
        window.contentView = host
        window.center()
        bringToFront(window)
        return window
    }

    private func bringToFront(_ window: NSWindow) {
        let app = NSApplication.shared
        if app.activationPolicy() != .regular { app.setActivationPolicy(.regular) }
        if app.isHidden { app.unhide(nil) }
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.orderFrontRegardless()
        // 菜单栏菜单结束跟踪后再激活，避免菜单关闭时还原旧焦点。
        DispatchQueue.main.async { [weak window] in
            guard let window, window.isVisible, !window.isMiniaturized else { return }
            if !app.isActive {
                let frontmost = NSWorkspace.shared.frontmostApplication
                if frontmost?.processIdentifier == NSRunningApplication.current.processIdentifier
                    || frontmost.map({ NSRunningApplication.current.activate(from: $0, options: []) }) != true {
                    app.activate()
                }
            }
            window.orderFrontRegardless()
            window.makeKeyAndOrderFront(nil)
        }
    }
}

@MainActor
private final class TeachingPanel: NSPanel {
    var onEscape: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onEscape?() }
    override func performClose(_ sender: Any?) { onEscape?() }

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
