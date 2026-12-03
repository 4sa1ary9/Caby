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

enum StandardEdit {
    static let items: [(title: String, action: Selector, key: String, modifiers: NSEvent.ModifierFlags)] = [
        ("撤销", NSSelectorFromString("undo:"), "z", .command),
        ("重做", NSSelectorFromString("redo:"), "z", [.command, .shift]),
        ("剪切", #selector(NSText.cut(_:)), "x", .command),
        ("复制", #selector(NSText.copy(_:)), "c", .command),
        ("粘贴", #selector(NSText.paste(_:)), "v", .command),
        ("全选", #selector(NSText.selectAll(_:)), "a", .command),
    ]
}

@MainActor
final class CabyDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var statusItem: NSStatusItem?
    private var model: CabyModel?
    private let selection = SelectionCapture()
    private var captureTask: (task: Task<Void, Never>, isScreenshot: Bool)?
    private var teachingPanel: TeachingPanelController?
    private var libraryWindow: NSWindow?
    private var settingsWindow: NSWindow?
    private var historyWindow: NSWindow?
    private var onboardingWindow: NSWindow?
    private var mouseMonitor: Any?
    private var keyMonitor: Any?
    private var localMonitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        installMenu()
        do {
            let model = try CabyModel()
            self.model = model
            teachingPanel = TeachingPanelController(
                model: model,
                cancelCapture: { [weak self] in self?.cancelCapture() },
                explainSelection: { [weak self] in self?.explainSelection() },
                openSettings: { [weak self] in self?.openSettings() }
            )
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

    func applicationWillTerminate(_ notification: Notification) {
        teachingPanel?.flushPendingFrameSave()
        cancelCapture()
        model?.cancel()
        for monitor in [mouseMonitor, keyMonitor, localMonitor].compactMap({ $0 }) {
            NSEvent.removeMonitor(monitor)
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
        teachingPanel?.hideBubble()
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
                teachingPanel?.show(anchor: bounds, keyboard: false)
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                model.showInput()
                model.errorMessage = error.localizedDescription
                teachingPanel?.show(anchor: bounds, keyboard: true)
            }
        }
        captureTask = (task, false)
    }

    @objc private func manualInput() {
        guard let model else { return }
        cancelCapture()
        teachingPanel?.hideBubble()
        model.showInput()
        teachingPanel?.show(anchor: nil, keyboard: true)
    }

    @objc private func screenshot() {
        guard let model, captureTask?.isScreenshot != true else { return }
        teachingPanel?.hide()
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { if !Task.isCancelled { captureTask = nil } }
            do {
                guard let recognition = try await ScreenshotCapture.capture() else { return }
                try Task.checkCancellation()
                model.showInput(recognition.text, screenshot: true, uncertain: recognition.uncertain)
                teachingPanel?.show(anchor: nil, keyboard: true)
            } catch {
                guard !Task.isCancelled else { return }
                model.showInput()
                model.errorMessage = error.localizedDescription
                teachingPanel?.show(anchor: nil, keyboard: true)
            }
        }
        captureTask = (task, true)
    }

    private func cancelCapture() {
        captureTask?.task.cancel()
        captureTask = nil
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
            MainActor.assumeIsolated { self?.teachingPanel?.handleOutsideMouse(type) }
        }
        installGlobalKeyMonitor()
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) {
            [weak self] event in
            guard let teachingPanel = self?.teachingPanel else { return event }
            return teachingPanel.handleLocalEvent(event)
        }
    }

    private func installGlobalKeyMonitor() {
        guard keyMonitor == nil, AXIsProcessTrusted() else { return }
        keyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 {
                MainActor.assumeIsolated { self?.teachingPanel?.handleGlobalEscape() }
            }
        }
    }

    @objc private func openLibrary() {
        guard let model else { return }
        if let libraryWindow, libraryWindow.isVisible || libraryWindow.isMiniaturized {
            bringToFront(libraryWindow)
            return
        }
        let library = KnowledgeLibrary(model: model) { [weak self] topic in
            guard let self else { return }
            self.cancelCapture()
            model.start(.init(text: topic.aliases.first ?? topic.name, origin: .manual), review: topic)
            self.teachingPanel?.show(anchor: nil, keyboard: false)
        }
        libraryWindow = present(library, title: "我的知识库", size: NSSize(width: 760, height: 540))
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
                HistoryView(model: model, entries: try model.history()),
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
