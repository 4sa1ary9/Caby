import AppKit
import CabyCore
import KeyboardShortcuts
import SwiftUI

@main @MainActor
struct CabyApplication {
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

enum TeachingPanelLayout {
    static let defaultMainWidth: CGFloat = 500
    static let minimumMainWidth: CGFloat = 380
    static let defaultResultHeight: CGFloat = 500
    static let minimumSidebarWidth: CGFloat = 275
    static let maximumSidebarWidth: CGFloat = 460
    static let sidebarHandleWidth: CGFloat = 6

    static func sidebarWidth(_ preferredWidth: CGFloat, in windowWidth: CGFloat) -> CGFloat {
        min(
            max(preferredWidth, minimumSidebarWidth), maximumSidebarWidth,
            max(0, windowWidth - minimumMainWidth - sidebarHandleWidth)
        )
    }
}

@MainActor
final class CabyDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var statusItem: NSStatusItem?
    private var model: CabyModel?
    private let selection = SelectionCapture()
    private var captureTask: (task: Task<Void, Never>, isScreenshot: Bool)?
    private var panel: TeachingPanel?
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
    private var panelMainWidth = TeachingPanelLayout.defaultMainWidth

    func applicationDidFinishLaunching(_ notification: Notification) {
        installMenu()
        do {
            let model = try CabyModel()
            self.model = model
            installShortcuts(using: model.settings)
            installMonitors()
            if !model.settings.onboardingCompleted { openOnboarding() }
        } catch {
            NSAlert(error: error).runModal()
        }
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
                focus: { [weak self] in self?.focusPanel() },
                serviceSettings: { [weak self] in self?.openSettings() },
                preferredHeight: { [weak self] in self?.resizePanel(height: $0) },
                panelLayoutChanged: { [weak self] in self?.updatePanelLayout(enteringResult: $0) }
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
        let visible = screen.visibleFrame
        let stored = model.settings.windowFrame.map(NSRectFromString)
        panelMainWidth = max(TeachingPanelLayout.minimumMainWidth, stored?.width ?? TeachingPanelLayout.defaultMainWidth)
        let size = panelWidths(in: visible)
        let height = min(model.page == .result ? TeachingPanelLayout.defaultResultHeight : 340, visible.height * 0.8)
        let x = model.settings.panelPinned ? (stored?.minX ?? point.x) : (anchor?.minX ?? mouse.x)
        let lower = (anchor?.minY ?? mouse.y) - height - 8
        let y = model.settings.panelPinned ? (stored?.minY ?? lower) : (lower >= visible.minY ? lower : (anchor?.maxY ?? mouse.y) + 8)
        let frame = NSRect(x: x, y: y, width: size.width, height: height)
        programmaticResize = true
        panel.minSize = NSSize(width: size.minimum, height: 180)
        panel.setFrame(clamped(frame, to: visible), display: true)
        programmaticResize = false
        panel.contentView?.subviews.first?.frame = panel.contentView?.bounds ?? .zero
        panel.appearance = model.settings.theme == .system ? nil : NSAppearance(
            named: model.settings.theme == .dark ? .darkAqua : .aqua
        )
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

    private func sidebarFootprint(in width: CGFloat) -> CGFloat {
        guard let model, model.page == .result, model.settings.showsTopicsInSidebar else { return 0 }
        return TeachingPanelLayout.sidebarWidth(CGFloat(model.settings.sidebarWidth), in: width)
            + TeachingPanelLayout.sidebarHandleWidth
    }

    private func panelWidths(in visible: NSRect) -> (width: CGFloat, minimum: CGFloat) {
        let availableWidth = max(1, visible.width - 12)
        let sidebarWidth = sidebarFootprint(in: availableWidth)
        let minimumSidebar = sidebarWidth == 0 ? 0 : TeachingPanelLayout.minimumSidebarWidth + TeachingPanelLayout.sidebarHandleWidth
        return (
            min(panelMainWidth + sidebarWidth, availableWidth),
            min(TeachingPanelLayout.minimumMainWidth + minimumSidebar, availableWidth)
        )
    }

    private func updatePanelLayout(enteringResult: Bool) {
        guard !programmaticResize, let panel, panel.isVisible, let screen = panel.screen else { return }
        let visible = screen.visibleFrame
        let size = panelWidths(in: visible)
        var frame = panel.frame
        frame.size.width = size.width
        if enteringResult {
            let height = min(max(frame.height, TeachingPanelLayout.defaultResultHeight), visible.height * 0.8)
            frame.origin.y = frame.maxY - height
            frame.size.height = height
        }
        frame = clamped(frame, to: visible)
        programmaticResize = true
        defer { programmaticResize = false }
        let minimum = NSSize(width: size.minimum, height: 180)
        let shrinks = minimum.width < panel.minSize.width
        if shrinks { panel.minSize = minimum }
        if frame != panel.frame {
            panel.setFrame(frame, display: true, animate: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        }
        if !shrinks { panel.minSize = minimum }
    }

    private func resizePanel(height: CGFloat) {
        guard !programmaticResize, let panel, panel.isVisible, let screen = panel.screen, let model else { return }
        if model.page == .result, model.mode.sections.contains(.syntax), model.settings.lessonLayout == .cards {
            return
        }
        let newHeight = min(max(180, height + 4), screen.visibleFrame.height * 0.8)
        let old = panel.frame
        guard abs(newHeight - old.height) > 8 else { return }
        let resized = NSRect(x: old.minX, y: old.maxY - newHeight, width: old.width, height: newHeight)
        programmaticResize = true
        panel.setFrame(clamped(resized, to: screen.visibleFrame), display: true)
        programmaticResize = false
    }

    private func clamped(_ frame: NSRect, to screen: NSRect) -> NSRect {
        NSRect(
            x: max(screen.minX + 6, min(frame.minX, screen.maxX - frame.width - 6)),
            y: max(screen.minY + 6, min(frame.minY, screen.maxY - frame.height - 6)),
            width: frame.width, height: frame.height
        )
    }

    private func cancelCapture() {
        captureTask?.task.cancel()
        captureTask = nil
    }

    private func hidePanel() {
        cancelCapture()
        model?.cancel()
        panel?.orderOut(nil)
        bubble?.orderOut(nil)
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        guard !programmaticResize, let panel, notification.object as? NSWindow === panel else { return }
        let width = panel.frame.width
        panelMainWidth = max(TeachingPanelLayout.minimumMainWidth, width - sidebarFootprint(in: width))
        savePanelFrame(panel.frame)
    }

    func windowDidMove(_ notification: Notification) {
        guard !programmaticResize, let panel, panel.isVisible, !panel.inLiveResize,
              notification.object as? NSWindow === panel else { return }
        savePanelFrame(panel.frame)
    }

    private func savePanelFrame(_ frame: NSRect, pinned: Bool? = nil) {
        var stored = frame
        stored.size.width = panelMainWidth
        model?.updateSettings {
            $0.windowFrame = NSStringFromRect(stored)
            if let pinned { $0.panelPinned = pinned }
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        guard model?.settings.panelPinned != true, let panel, notification.object as? NSWindow === panel else { return }
        hidePanel()
    }

    private func installMonitors() {
        mouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .leftMouseUp]) {
            [weak self] event in
            let type = event.type
            MainActor.assumeIsolated { self?.outsideMouse(type) }
        }
        keyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 {
                MainActor.assumeIsolated {
                    if self?.panel?.isVisible == true { self?.hidePanel() }
                }
            }
        }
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
        bubble.setFrame(clamped(frame, to: screen.visibleFrame), display: true)
        bubble.orderFrontRegardless()
    }

    @objc private func openLibrary() {
        guard let model else { return }
        do {
            if let libraryWindow, libraryWindow.isVisible {
                NSApplication.shared.activate()
                libraryWindow.makeKeyAndOrderFront(nil)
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
        if let window = settingsWindow, window.isVisible {
            NSApplication.shared.activate()
            window.makeKeyAndOrderFront(nil)
        } else {
            settingsWindow = present(
                SettingsView(model: model), title: "Caby 设置", size: NSSize(width: 780, height: 540),
                toolbar: NSToolbar(identifier: "CabySettings")
            )
        }
    }

    @objc private func openHistory() {
        guard let model else { return }
        if let historyWindow, historyWindow.isVisible {
            NSApplication.shared.activate()
            historyWindow.makeKeyAndOrderFront(nil)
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
                self?.onboardingWindow?.orderOut(nil)
                if model.activeProfile == nil { self?.openSettings() }
            }, title: "开始使用 Caby", size: NSSize(width: 640, height: 500)
        )
    }

    private func present<V: View>(_ view: V, title: String, size: NSSize, toolbar: NSToolbar? = nil) -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable, .resizable],
            backing: .buffered, defer: false
        )
        window.title = title
        if let toolbar {
            window.toolbar = toolbar
            window.toolbarStyle = .unifiedCompact
        }
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: min(580, size.width), height: min(360, size.height))
        window.contentView = NSHostingView(rootView: view)
        window.center()
        NSApplication.shared.activate()
        window.makeKeyAndOrderFront(nil)
        return window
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
