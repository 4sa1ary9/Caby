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
final class CabyDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem?
    private var model: CabyModel?
    private let selection = SelectionCapture()
    private var captureTask: (task: Task<Void, Never>, restorePanels: (() -> Void)?)?
    private var teachingPanel: TeachingPanelController?
    private var translationPanel: TranslationPanelController?
    private let settingsNavigation = SettingsView.Navigation()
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
                translateSource: { [weak self] text, frame in
                    self?.cancelCapture()
                    self?.teachingPanel?.hideIfUnpinned()
                    let stays = self?.teachingPanel?.visiblePinnedPanel != nil
                    self?.translationPanel?.show(.teaching, text: text, anchor: Self.handoffAnchor(frame, sourceStays: stays))
                },
                openSettings: { [weak self] in self?.openServiceSettings() }
            )
            translationPanel = TranslationPanelController(app: model) { [weak self] page in
                self?.showSettings(page)
            }
            installShortcuts(using: model.settings)
            installMonitors()
            showMenuBarIcon()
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
        translationPanel?.hide()
        cancelCapture()
        model?.cancel()
        for monitor in [mouseMonitor, keyMonitor, localMonitor].compactMap({ $0 }) {
            NSEvent.removeMonitor(monitor)
        }
    }

    private func installMenu() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = DeviceSettings.MenuBarIcon.cabbage.image
        let menu = NSMenu()
        menu.delegate = self
        func add(_ title: String, _ action: Selector, _ shortcut: KeyboardShortcuts.Name? = nil) {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            if let shortcut { item.setShortcut(for: shortcut) }
        }
        add("配置模型服务…", #selector(openServiceSettings))
        menu.addItem(.separator())
        add("划词解释", #selector(explainSelection), .explainSelection)
        add("手动输入", #selector(manualInput), .manualInput)
        add("截图教学", #selector(screenshot), .screenshotTeaching)
        menu.addItem(.separator())
        add("划词翻译", #selector(translateSelection), .translateSelection)
        add("截图翻译", #selector(translateScreenshot), .translateScreenshot)
        add("输入翻译", #selector(inputTranslation), .inputTranslation)
        add("截图识字", #selector(recognizeScreenshot), .recognizeScreenshot)
        menu.addItem(.separator())
        add("我的知识库", #selector(openLibrary))
        add("历史", #selector(openHistory))
        menu.addItem(.separator())
        menu.addItem(withTitle: "设置…", action: #selector(openSettings), keyEquivalent: ",").target = self
        menu.addItem(withTitle: "退出 Caby", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu
        statusItem = item
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        let configured = model?.activeProfile != nil
        menu.items.prefix(2).forEach { $0.isHidden = configured }
    }

    func menuWillOpen(_ menu: NSMenu) {
        // 菜单跟踪期间由菜单项接收按键，防止关闭菜单后全局快捷键再次触发。
        KeyboardShortcuts.disable(KeyboardShortcuts.Name.cabyShortcuts)
    }

    func menuDidClose(_ menu: NSMenu) {
        KeyboardShortcuts.enable(KeyboardShortcuts.Name.cabyShortcuts)
    }

    /// 设置中换了菜单栏图标后立即生效。
    private func showMenuBarIcon() {
        guard let model else { return }
        statusItem?.button?.image = withObservationTracking { model.settings.menuBarIcon.image } onChange: {
            Task { @MainActor [weak self] in self?.showMenuBarIcon() }
        }
    }

    private func installShortcuts(using settings: DeviceSettings) {
        CabyShortcuts.restoreSaved(settings.shortcuts)
        KeyboardShortcuts.onKeyUp(for: .explainSelection) { [weak self] in self?.explainSelection() }
        KeyboardShortcuts.onKeyUp(for: .manualInput) { [weak self] in self?.manualInput() }
        KeyboardShortcuts.onKeyUp(for: .screenshotTeaching) { [weak self] in self?.screenshot() }
        KeyboardShortcuts.onKeyUp(for: .translateSelection) { [weak self] in self?.translateSelection() }
        KeyboardShortcuts.onKeyUp(for: .translateScreenshot) { [weak self] in self?.translateScreenshot() }
        KeyboardShortcuts.onKeyUp(for: .inputTranslation) { [weak self] in self?.inputTranslation() }
        KeyboardShortcuts.onKeyUp(for: .recognizeScreenshot) { [weak self] in self?.recognizeScreenshot() }
    }

    @objc private func explainSelection() { captureSelection(forTranslation: false) }
    @objc private func translateSelection() { captureSelection(forTranslation: true) }

    private func captureSelection(forTranslation: Bool) {
        guard let model else { return }
        teachingPanel?.hideBubble()
        cancelCapture()
        translationPanel?.hideIfUnpinned()
        if forTranslation {
            teachingPanel?.hideIfUnpinned()
        } else {
            model.cancel()
        }
        let bounds = SelectionCapture.selectionBounds() ?? (forTranslation ? NSRect(origin: NSEvent.mouseLocation, size: .zero) : nil)
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { if !Task.isCancelled { captureTask = nil } }
            do {
                let snapshot = try await selection.capture()
                try Task.checkCancellation()
                if forTranslation {
                    translationPanel?.show(.selection, text: snapshot.text, anchor: bounds)
                } else {
                    model.start(snapshot)
                    teachingPanel?.show(anchor: bounds, keyboard: false)
                }
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                showCaptureError(error, translation: forTranslation ? .selection : nil, anchor: bounds)
            }
        }
        captureTask = (task, nil)
    }

    @objc private func manualInput() {
        guard let model else { return }
        cancelCapture()
        translationPanel?.hideIfUnpinned()
        teachingPanel?.hideBubble()
        model.showInput()
        teachingPanel?.show(anchor: nil, keyboard: true)
    }

    @objc private func inputTranslation() {
        cancelCapture()
        teachingPanel?.hideBubble()
        teachingPanel?.hideIfUnpinned()
        translationPanel?.show(.input, anchor: nil)
    }

    @objc private func screenshot() { captureScreenshot(translation: nil) }
    @objc private func translateScreenshot() { captureScreenshot(translation: .screenshot) }
    @objc private func recognizeScreenshot() { captureScreenshot(translation: .recognition) }

    private func captureScreenshot(translation source: TranslationModel.Source?) {
        guard let model, captureTask?.restorePanels == nil else { return }
        let forTranslation = source != nil
        cancelCapture()
        teachingPanel?.hideBubble()
        teachingPanel?.hideIfUnpinned()
        translationPanel?.hideIfUnpinned()
        let teaching = teachingPanel?.visiblePinnedPanel
        let translation = translationPanel?.visiblePinnedPanel
        let other = forTranslation ? teaching : translation
        let keepPosition = translation != nil
        let pinned = [teaching, translation].compactMap { $0 }
        let keyPanel = pinned.first(where: \.isKeyWindow)
        PanelTooltipPresenter.shared.dismiss()
        model.showsContext = false
        for panel in pinned { panel.orderOut(nil) }
        let restorePanels = {
            for panel in pinned { panel.orderFrontRegardless() }
            keyPanel?.makeKey()
        }
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { if !Task.isCancelled { captureTask = nil } }
            do {
                let recognition = try await ScreenshotCapture.capture(forTranslation: forTranslation)
                try Task.checkCancellation()
                guard let recognition else {
                    restorePanels()
                    return
                }
                other?.orderFrontRegardless()
                if let source {
                    translationPanel?.show(source, text: recognition.text,
                                           anchor: NSRect(origin: recognition.location, size: .zero),
                                           uncertain: recognition.uncertain, keepPosition: keepPosition)
                } else {
                    model.showInput(recognition.text, screenshot: true, uncertain: recognition.uncertain)
                    teachingPanel?.show(anchor: nil, keyboard: true)
                }
            } catch {
                guard !Task.isCancelled else { return }
                other?.orderFrontRegardless()
                showCaptureError(error, translation: source, anchor: nil,
                                 keepPosition: keepPosition)
            }
        }
        captureTask = (task, restorePanels)
    }

    private func showCaptureError(_ error: Error, translation: TranslationModel.Source?, anchor: NSRect?,
                                  keepPosition: Bool = false) {
        if let translation {
            translationPanel?.show(translation, anchor: anchor, error: error.localizedDescription,
                                   keepPosition: keepPosition)
        } else {
            model?.showInput()
            model?.failure = .init(error)
            teachingPanel?.show(anchor: anchor, keyboard: true)
        }
    }

    private func cancelCapture() {
        captureTask?.task.cancel()
        captureTask?.restorePanels?()
        captureTask = nil
    }

    func windowWillClose(_ notification: Notification) {
        guard let closingWindow = notification.object as? NSWindow else { return }
        let windows = [settingsWindow, historyWindow, onboardingWindow].compactMap { $0 }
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
            MainActor.assumeIsolated {
                if type != .leftMouseUp { self?.translationPanel?.hideIfUnpinned() }
                self?.teachingPanel?.handleOutsideMouse(type)
            }
        }
        installGlobalKeyMonitor()
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) {
            [weak self] event in
            guard let teachingPanel = self?.teachingPanel, let translationPanel = self?.translationPanel else { return event }
            if self?.handleReadingShortcut(event) == true { return nil }
            guard let event = translationPanel.handleLocalEvent(event) else { return nil }
            return teachingPanel.handleLocalEvent(event)
        }
    }

    private func handleReadingShortcut(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown, let window = event.window, window is FloatingPanel || window === historyWindow,
              let model else { return false }
        let modifiers = event.modifierFlags.intersection([.command, .option, .shift, .control])
        let current = model.settings.readingSize.rawValue
        let size: DeviceSettings.ReadingSize?
        switch event.charactersIgnoringModifiers {
        case "+", "=":
            guard modifiers == .command || modifiers == [.command, .shift] else { return false }
            size = .init(rawValue: current + 1)
        case "-" where modifiers == .command: size = .init(rawValue: current - 1)
        case "0" where modifiers == .command: size = .standard
        default: return false
        }
        if let size { model.updateSettingsFromPanel { $0.readingSize = size } }
        return true
    }

    private func installGlobalKeyMonitor() {
        guard keyMonitor == nil, AXIsProcessTrusted() else { return }
        keyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 {
                MainActor.assumeIsolated {
                    guard self?.captureTask?.restorePanels == nil else { return }
                    if self?.model?.showsContext != true { self?.translationPanel?.hideIfUnpinned() }
                    self?.teachingPanel?.handleGlobalEscape()
                }
            }
        }
    }

    /// 教学浮窗收起时让翻译浮窗接在原顶边，钉住时以整个教学浮窗为锚点。
    private static func handoffAnchor(_ frame: NSRect, sourceStays: Bool) -> NSRect {
        sourceStays ? frame : NSRect(x: frame.minX, y: frame.maxY + 8, width: frame.width, height: 0)
    }

    @objc private func openLibrary() { showSettings(.knowledge) }

    private func generateReview(_ topic: Topic) {
        guard let model else { return }
        cancelCapture()
        translationPanel?.hideIfUnpinned()
        model.start(.init(text: topic.aliases.first ?? topic.name, origin: .manual), review: topic)
        teachingPanel?.show(anchor: nil, keyboard: false)
    }

    @objc private func openServiceSettings() { showSettings(.services) }

    private func showSettings(_ page: SettingsView.Page) {
        settingsNavigation.page = page
        openSettings()
    }

    @objc private func openSettings() {
        guard let model else { return }
        if let window = settingsWindow {
            if !window.isVisible && !window.isMiniaturized { window.center() }
            bringToFront(window)
        } else {
            let settings = SettingsView(model: model, navigation: settingsNavigation) { [weak self] topic in
                self?.generateReview(topic)
            }
            settingsWindow = present(
                settings, title: "Caby 设置", size: NSSize(width: 860, height: 600),
                minSize: NSSize(width: 760, height: 480), seamlessTitlebar: true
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
                HistoryView(model: model, entries: try model.history()) { [weak self] entry in
                    self?.cancelCapture()
                    try model.openHistory(entry)
                    self?.translationPanel?.hideIfUnpinned()
                    self?.teachingPanel?.show(anchor: nil, keyboard: false)
                },
                title: "历史", size: NSSize(width: 760, height: 520), minSize: NSSize(width: 600, height: 400)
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
