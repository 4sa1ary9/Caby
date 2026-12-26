import AppKit
import ApplicationServices
import Carbon
import CabyCore
import SelectedTextKit

@MainActor
final class SelectionCapture {
    enum Error: LocalizedError {
        case permissionRequired
        case sourceChanged
        case noSelection
        case copyInProgress
        case restoreFailed

        var errorDescription: String? {
            switch self {
            case .permissionRequired: "请在系统设置中允许 Caby 使用辅助功能，或手动输入文字。"
            case .sourceChanged: "来源应用已切换，请重新选中文字。"
            case .noSelection: "无法读取选区。请选中文字，或直接在此输入。"
            case .copyInProgress: "正在读取选区，请稍后重试。"
            case .restoreFailed: "未能恢复原剪贴板，已停止读取选区。"
            }
        }
    }

    private var isCopying = false

    func capture() async throws -> SourceSnapshot {
        guard AXIsProcessTrusted() else { throw Error.permissionRequired }
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier
        else { throw Error.noSelection }
        let pid = app.processIdentifier
        let bundleID = app.bundleIdentifier
        let selection = await Task.detached(priority: .userInitiated) {
            SelectionAccessibility.readSelection(pid: pid, bundleID: bundleID)
        }.value
        try Task.checkCancellation()
        try requireFrontmost(pid)

        let selected: String?
        if let text = selection.text, !text.isEmpty {
            selected = text
        } else {
            selected = try? await AXManager.shared.getSelectedTextByAX()
            try Task.checkCancellation()
            try requireFrontmost(pid)
        }

        let text: String
        let origin: SourceSnapshot.Origin
        if let selected, !selected.isEmpty {
            text = selected
            origin = .accessibility
        } else {
            guard selection.range?.length != 0 else { throw Error.noSelection }
            guard let copied = try await copySelection(pid: pid, bundleID: bundleID) else {
                throw Error.noSelection
            }
            text = copied
            origin = .copy
        }

        return SourceSnapshot(
            text: text, origin: origin, processID: pid, bundleID: bundleID,
            windowTitle: selection.title, documentURL: selection.documentURL, selectedRange: selection.range
        )
    }

    static func selectionBounds() -> CGRect? {
        guard AXIsProcessTrusted(),
              let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
              pid != ProcessInfo.processInfo.processIdentifier,
              let primaryScreen = NSScreen.screens.first,
              let bounds = SelectionAccessibility.bounds(pid: pid), bounds.width > 0, bounds.height > 0
        else { return nil }
        let frame = CGRect(x: bounds.minX, y: primaryScreen.frame.maxY - bounds.maxY,
                           width: bounds.width, height: bounds.height)
        return NSScreen.screens.contains { $0.frame.intersects(frame) } ? frame : nil
    }

    private func requireFrontmost(_ pid: pid_t) throws {
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { throw Error.sourceChanged }
    }

    private func copySelection(pid: pid_t, bundleID: String?) async throws -> String? {
        guard !isCopying else { throw Error.copyInProgress }
        isCopying = true
        defer { isCopying = false }
        let menuItem = SelectionAccessibility.copyMenuItem(pid: pid)
        let text = try await Self.readTemporaryCopy(
            from: .general, timeout: .milliseconds(bundleID == "com.apple.Safari" ? 400 : 175),
            sourceIsActive: { NSWorkspace.shared.frontmostApplication?.processIdentifier == pid }
        ) {
            menuItem.map { AXUIElementPerformAction($0, kAXPressAction as CFString) == .success } == true
                || Self.postCopy(to: pid)
        }
        try Task.checkCancellation()
        try requireFrontmost(pid)
        return text
    }

    static func readTemporaryCopy(
        from pasteboard: NSPasteboard, timeout: Duration,
        sourceIsActive: @escaping @MainActor () -> Bool, performCopy: () -> Bool
    ) async throws -> String? {
        guard sourceIsActive() else { return nil }
        let initialCount = pasteboard.changeCount
        let types = (pasteboard.pasteboardItems ?? []).map { Set($0.types) }
        let original = pasteboard.backupItems()
        try Task.checkCancellation()
        guard !types.contains(where: \.isEmpty),
              !types.isEmpty || (pasteboard.types ?? []).isEmpty,
              types == original.map({ Set($0.types) }),
              sourceIsActive(), pasteboard.changeCount == initialCount, performCopy() else { return nil }

        let expected = initialCount + 1
        let changedImmediately = pasteboard.changeCount == expected
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        // 触发复制后即使取消请求也要等到可以恢复。只接受一次所有权变更。
        let selected = await Task { @MainActor () -> String? in
            while true {
                let count = pasteboard.changeCount
                if count != initialCount {
                    guard count == expected, sourceIsActive() else { return nil }
                    if let text = pasteboard.string(forType: .string), !text.isEmpty { return text }
                }
                let now = clock.now
                guard now < deadline else { return nil }
                try? await clock.sleep(until: min(deadline, now + .milliseconds(8)))
            }
        }.value

        // 延迟出现的图片、文件或其他应用的复制不能用旧快照覆盖。
        if selected == nil, !changedImmediately {
            let current = pasteboard.types ?? []
            guard sourceIsActive(), current.isEmpty || current == [.string] else { return nil }
        }
        guard pasteboard.changeCount == expected else { return nil }
        if original.isEmpty {
            pasteboard.clearContents()
        } else if !pasteboard.restoreItems(original) {
            throw Error.restoreFailed
        }
        return sourceIsActive() ? selected : nil
    }

    private static func postCopy(to pid: pid_t) -> Bool {
        guard let down = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_C), keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_C), keyDown: false)
        else { return false }
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.postToPid(pid)
        up.postToPid(pid)
        return true
    }
}

enum SelectionAccessibility {
    struct Selection: Sendable {
        let text: String?
        let range: NSRange?
        let title: String?
        let documentURL: URL?
    }

    static func application(pid: pid_t) -> AXUIElement {
        let element = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(element, 0.15)
        return element
    }

    static func readSelection(pid: pid_t, bundleID: String?) -> Selection {
        let app = application(pid: pid)
        var focus = element(app, kAXFocusedUIElementAttribute)
        var text = focus.flatMap { value($0, kAXSelectedTextAttribute) as? String }
        if (text?.isEmpty ?? true), isElectronEditor(bundleID) {
            if AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue) == .success {
                focus = element(app, kAXFocusedUIElementAttribute)
                text = focus.flatMap { value($0, kAXSelectedTextAttribute) as? String }
            }
        }
        let window = element(app, kAXFocusedWindowAttribute)
        return Selection(
            text: text, range: focus.flatMap(selectionRange),
            title: window.flatMap { value($0, kAXTitleAttribute) as? String },
            documentURL: documentURL(focus: focus, window: window)
        )
    }

    static func selectionRange(_ element: AXUIElement) -> NSRange? {
        guard let value = typedValue(value(element, kAXSelectedTextRangeAttribute), as: .cfRange) else { return nil }
        var range = CFRange()
        guard AXValueGetValue(value, .cfRange, &range), range.location >= 0, range.length >= 0 else { return nil }
        return NSRange(location: range.location, length: range.length)
    }

    static func bounds(pid: pid_t) -> CGRect? {
        let app = application(pid: pid)
        guard let focus = element(app, kAXFocusedUIElementAttribute) else { return nil }
        if let range = selectionRange(focus), range.length > 0,
           let encoded = value(focus, kAXSelectedTextRangeAttribute),
           let box = rect(parameterized(focus, kAXBoundsForRangeParameterizedAttribute, encoded)) {
            return box
        }
        guard let markers = value(focus, "AXSelectedTextMarkerRange"),
              let text = parameterized(focus, "AXStringForTextMarkerRange", markers) as? String,
              !text.isEmpty
        else { return nil }
        return rect(parameterized(focus, "AXBoundsForTextMarkerRange", markers))
    }

    static func copyMenuItem(pid: pid_t) -> AXUIElement? {
        let app = application(pid: pid)
        guard let menuBar = element(app, kAXMenuBarAttribute),
              var menus = value(menuBar, kAXChildrenAttribute) as? [AXUIElement]
        else { return nil }
        if menus.indices.contains(3) {
            let likelyEditMenu = menus.remove(at: 3)
            menus.insert(likelyEditMenu, at: 0)
        }
        for item in menus {
            let submenus = value(item, kAXChildrenAttribute) as? [AXUIElement] ?? []
            for menu in submenus {
                let commands = value(menu, kAXChildrenAttribute) as? [AXUIElement] ?? []
                if let copyItem = commands.first(where: isCopyItem) { return copyItem }
            }
        }
        return nil
    }

    static func documentURL(focus: AXUIElement?, window: AXUIElement?) -> URL? {
        for element in [focus, window].compactMap({ $0 }) {
            guard let document = value(element, kAXDocumentAttribute) else { continue }
            if let url = document as? URL, url.isFileURL { return url }
            if let path = document as? String {
                if path.hasPrefix("/") { return URL(fileURLWithPath: path) }
                if let url = URL(string: path), url.isFileURL { return url }
            }
        }
        return nil
    }

    static func element(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
        guard let result = value(element, attribute), CFGetTypeID(result) == AXUIElementGetTypeID() else { return nil }
        return (result as! AXUIElement)
    }

    static func value(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var result: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, attribute as CFString, &result) == .success ? result : nil
    }

    private static func parameterized(_ element: AXUIElement, _ attribute: String, _ value: CFTypeRef) -> CFTypeRef? {
        var result: CFTypeRef?
        return AXUIElementCopyParameterizedAttributeValue(element, attribute as CFString, value, &result) == .success
            ? result : nil
    }

    private static func typedValue(_ value: CFTypeRef?, as type: AXValueType) -> AXValue? {
        guard let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        let result = value as! AXValue
        return AXValueGetType(result) == type ? result : nil
    }

    private static func rect(_ value: CFTypeRef?) -> CGRect? {
        if let encoded = typedValue(value, as: .cgRect) {
            var bounds = CGRect.zero
            return AXValueGetValue(encoded, .cgRect, &bounds) ? bounds : nil
        }
        return (value as? NSValue)?.rectValue
    }

    private static func isCopyItem(_ item: AXUIElement) -> Bool {
        let copy = SystemMenuItem.copy
        if value(item, kAXIdentifierAttribute) as? String != copy.rawValue {
            guard copy.matchesTitle(value(item, kAXTitleAttribute) as? String),
                  (value(item, "AXMenuItemCmdChar") as? String)?.uppercased() == copy.shortcutChar,
                  (value(item, "AXMenuItemCmdModifiers") as? Int) == 0
            else { return false }
        }
        return value(item, kAXEnabledAttribute) as? Bool == true
    }

    private static func isElectronEditor(_ bundleID: String?) -> Bool {
        guard let bundleID else { return false }
        return bundleID.hasPrefix("com.microsoft.VSCode") || [
            "com.todesktop.230313mzl4w4u92", "com.exafunction.windsurf", "com.google.antigravity"
        ].contains(bundleID)
    }
}
