import AppKit
import ApplicationServices
import CabyCore
import KeyboardShortcuts
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    enum Page: String, CaseIterable {
        case general = "通用"
        case shortcuts = "快捷键"
        case services = "服务"
        case teaching = "教学"
        case data = "数据"

        var symbol: String {
            switch self {
            case .general: "gearshape"
            case .shortcuts: "keyboard"
            case .services: "server.rack"
            case .teaching: "book.closed"
            case .data: "externaldrive"
            }
        }

        var selectedSymbol: String {
            switch self {
            case .general: "gearshape.fill"
            case .shortcuts: "keyboard.fill"
            case .services: "server.rack"
            case .teaching: "book.closed.fill"
            case .data: "externaldrive.fill"
            }
        }

        var subtitle: String {
            switch self {
            case .general: "启动行为、界面外观与系统权限"
            case .shortcuts: "配置全局快捷键，清除后立即释放系统占用"
            case .services: "管理大模型服务、API Key 与当前活动服务"
            case .teaching: "设置讲解语言、默认模式与浮窗展示方式"
            case .data: "管理知识库导入导出、备份恢复与历史缓存"
            }
        }
    }

    let model: CabyModel
    @State private var page: Page
    @State private var reports = ""
    @State private var startsAtLogin = SMAppService.mainApp.status == .enabled
    @State private var permissions = (accessibility: false, screenCapture: false)
    @Environment(\.colorScheme) private var colorScheme

    init(model: CabyModel, initialPage: Page = .general) {
        self.model = model
        _page = State(initialValue: initialPage)
    }

    private static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0"
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Rectangle()
                .fill(AppPalette.chromeDivider(for: colorScheme))
                .frame(width: 0.5)
            detailPane
        }
        .onChange(of: model.settings.theme) { _, theme in
            NSApplication.shared.appearance = theme.nsAppearance
        }
        .onChange(of: page) { _, _ in
            reports = ""
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            startsAtLogin = SMAppService.mainApp.status == .enabled
            if page == .general { refreshPermissions() }
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer().frame(height: 38)

            HStack(spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                        .fill(
                            colorScheme == .dark
                                ? Color(red: 0.24, green: 0.34, blue: 0.64)
                                : Color(red: 0.18, green: 0.25, blue: 0.49)
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                .strokeBorder(Color.white.opacity(colorScheme == .dark ? 0.18 : 0.14), lineWidth: 0.5)
                        }
                    Image(systemName: "chevron.left.forwardslash.chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .frame(width: 24, height: 24)
                .shadow(color: .black.opacity(colorScheme == .dark ? 0.24 : 0.10), radius: 2, y: 1)
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 0.5) {
                    Text("Caby")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text("设置")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 16)

            VStack(spacing: 3) {
                ForEach(Page.allCases, id: \.self) { item in
                    SettingsSidebarItem(
                        title: item.rawValue,
                        symbol: page == item ? item.selectedSymbol : item.symbol,
                        isSelected: page == item
                    ) {
                        page = item
                    }
                }
            }
            .padding(.horizontal, 10)

            Spacer(minLength: 12)

            Text("v\(Self.appVersion)")
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(.tertiary)
                .padding(.horizontal, 14)
                .padding(.bottom, 13)
        }
        .frame(width: 174)
        .frame(maxHeight: .infinity)
        .background(SettingsSidebarBackdrop())
    }

    private var detailPane: some View {
        VStack(spacing: 0) {
            pageHeader
            Rectangle()
                .fill(AppPalette.chromeDivider(for: colorScheme))
                .frame(height: 0.5)
            Group {
                switch page {
                case .general: general
                case .shortcuts: shortcuts
                case .services: ServiceSettings(model: model)
                case .teaching: teaching
                case .data: KnowledgeDataSettings(model: model)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppPalette.canvas(for: colorScheme))
    }

    private var pageHeader: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(page.rawValue)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.primary)
                Text(page.subtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            if page == .services {
                if let active = model.activeProfile {
                    SettingsSemanticBadge(
                        text: "活动：\(active.name)",
                        symbol: "checkmark.circle.fill",
                        tone: .green
                    )
                } else {
                    SettingsSemanticBadge(
                        text: "未启用服务",
                        symbol: "exclamationmark.circle.fill",
                        tone: .amber
                    )
                }
            }
        }
        .padding(.horizontal, 22)
        .frame(height: 58)
    }

    private var general: some View {
        SettingsPageScroll {
            SettingsSection("启动与外观") {
                SettingsRow("登录时启动 Caby", subtitle: "系统登录后自动启动并常驻菜单栏") {
                    Toggle("登录时启动 Caby", isOn: Binding(get: { startsAtLogin }, set: setLogin))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
                SettingsCardDivider()
                SettingsRow("外观", subtitle: "设置教学浮窗与设置窗口的浅色或深色主题") {
                    SegmentedPillControl(
                        items: [
                            .init("跟随系统", value: DeviceSettings.Theme.system),
                            .init("浅色", value: DeviceSettings.Theme.light),
                            .init("深色", value: DeviceSettings.Theme.dark),
                        ],
                        selection: model.settings.theme
                    ) { theme in
                        model.updateSettings { $0.theme = theme }
                    }
                    .fixedSize()
                }
                SettingsCardDivider()
                SettingsRow("拖选完成后显示划词图标", subtitle: "划选代码后在选区旁显示快捷解释按钮，点击后才发起请求") {
                    Toggle("拖选完成后显示划词图标", isOn: device(\.showsSelectionIcon))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
            }

            SettingsSection(
                "系统权限",
                footer: "如果列表里没有 Caby，请点「＋」添加当前使用的 Caby.app。更新后仍显示未授权时，可移除旧条目再添加。"
            ) {
                permission(
                    "辅助功能",
                    subtitle: "读取当前应用中选中的代码与选区位置",
                    granted: permissions.accessibility,
                    kind: .accessibility
                )
                SettingsCardDivider()
                permission(
                    "屏幕录制",
                    subtitle: "截取屏幕区域并通过本地 OCR 识别代码",
                    granted: permissions.screenCapture,
                    kind: .screenCapture
                )
                if !permissions.accessibility || !permissions.screenCapture {
                    SettingsCardDivider()
                    SettingsRow("重启以生效", subtitle: "如果系统已开启屏幕录制，重启 Caby 后查看授权状态") {
                        Button("重启 Caby", action: relaunchApp)
                            .buttonStyle(.bordered)
                            .controlSize(.regular)
                    }
                }
            }
            .onAppear(perform: refreshPermissions)

            feedback
        }
    }

    private enum PermissionKind {
        case accessibility
        case screenCapture

        var pane: String {
            switch self {
            case .accessibility: "Privacy_Accessibility"
            case .screenCapture: "Privacy_ScreenCapture"
            }
        }
    }

    private func permission(_ title: String, subtitle: String, granted: Bool, kind: PermissionKind) -> some View {
        SettingsRow(title, subtitle: subtitle) {
            HStack(spacing: 10) {
                SettingsSemanticBadge(
                    text: granted ? "已授权" : "未授权",
                    symbol: granted ? "checkmark.circle.fill" : "exclamationmark.circle.fill",
                    tone: granted ? .green : .amber
                )
                Button("前往设置") {
                    openPermissionSettings(kind)
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
                .accessibilityLabel("前往\(title)设置")
            }
            .fixedSize()
        }
    }

    private func refreshPermissions() {
        permissions = (AXIsProcessTrusted(), CGPreflightScreenCaptureAccess())
    }

    private func openPermissionSettings(_ kind: PermissionKind) {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(kind.pane)") else { return }
        if NSWorkspace.shared.open(url) {
            if kind == .screenCapture {
                UserDefaults.standard.set(true, forKey: CabyApplication.permissionSettingsResumeKey)
            }
        } else {
            reports = "无法打开系统设置。请手动前往「隐私与安全性」。"
        }
    }

    private func relaunchApp() {
        let bundle = Bundle.main.bundleURL
        guard bundle.pathExtension == "app" else {
            reports = "当前并非 .app 运行包，请手动重启。"
            return
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [
            "-c",
            #"while kill -0 "$1" 2>/dev/null; do /bin/sleep 0.1; done; exec /usr/bin/open "$2" --args "$3""#,
            "caby-relaunch", String(ProcessInfo.processInfo.processIdentifier), bundle.path,
            CabyApplication.showSettingsArgument,
        ]
        do {
            try process.run()
            NSApplication.shared.terminate(nil)
        } catch {
            reports = error.localizedDescription
        }
    }

    private var shortcuts: some View {
        SettingsPageScroll {
            SettingsSection(
                "全局快捷键",
                footer: "清除后，组合键会立即释放。也可以从菜单栏使用这三项功能。"
            ) {
                recorder("划词解释", purpose: "讲解当前应用中选中的代码", .explainSelection)
                SettingsCardDivider()
                recorder("手动输入", purpose: "打开可输入或粘贴代码的浮窗", .manualInput)
                SettingsCardDivider()
                recorder("截图教学", purpose: "截取屏幕区域并识别代码", .screenshotTeaching)
            }

            HStack(alignment: .center, spacing: 12) {
                Text("默认快捷键：⌥C · ⌥⇧C · ⌥⇧S")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.tertiary)
                Spacer(minLength: 8)
                Button("恢复默认快捷键", action: restoreShortcuts)
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
            }
            .padding(.horizontal, 4)

            feedback
        }
    }

    private func recorder(_ title: String, purpose: String, _ name: KeyboardShortcuts.Name) -> some View {
        SettingsRow(title, subtitle: purpose) {
            HStack(spacing: 8) {
                KeyboardShortcuts.Recorder(for: name) { shortcut in
                    saveShortcut(shortcut, for: name)
                }
                .accessibilityLabel("\(title)快捷键")
                Button("清除") { saveShortcut(nil, for: name) }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                    .accessibilityLabel("清除\(title)快捷键")
                    .disabled(model.settings.shortcuts[name.rawValue] == "" || name.shortcut == nil)
            }
            .fixedSize()
        }
    }

    private func saveShortcut(_ shortcut: KeyboardShortcuts.Shortcut?, for name: KeyboardShortcuts.Name) {
        reports = CabyShortcuts.save(shortcut, for: name, model: model)
            ? "" : (model.errorMessage ?? "无法保存快捷键。")
    }

    private func restoreShortcuts() {
        let names = KeyboardShortcuts.Name.cabyShortcuts
        do {
            var shortcuts = model.settings.shortcuts
            let encoder = JSONEncoder()
            for name in names {
                shortcuts[name.rawValue] = try name.defaultShortcut.map {
                    String(decoding: try encoder.encode($0), as: UTF8.self)
                } ?? ""
            }
            model.updateSettings { $0.shortcuts = shortcuts }
            guard model.settings.shortcuts == shortcuts else {
                reports = model.errorMessage ?? "无法保存默认快捷键。"
                return
            }
            // 清除旧注册，避免交换过的按键在逐项恢复时互相注销。
            for name in names { KeyboardShortcuts.setShortcut(nil, for: name) }
            for name in names { KeyboardShortcuts.setShortcut(name.defaultShortcut, for: name) }
            reports = ""
        } catch {
            reports = error.localizedDescription
        }
    }

    private var teaching: some View {
        SettingsPageScroll {
            SettingsSection("教学语言") {
                SettingsRow("讲解语言", subtitle: "代码解释与语法讲解使用的自然语言") {
                    SettingsInputBox {
                        TextField("简体中文", text: knowledge(\.teachingLanguage))
                            .textFieldStyle(.plain)
                            .font(.system(size: 12.5))
                            .accessibilityLabel("讲解语言")
                    }
                    .frame(width: 176)
                }
                SettingsCardDivider()
                SettingsRow("保留英文术语", subtitle: "讲解时保留常见编程概念的英文原词") {
                    Toggle("保留英文术语", isOn: knowledge(\.keepsEnglishTerms))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
            }

            SettingsSection("讲解方式") {
                SettingsRow("默认教学模式", subtitle: "打开教学浮窗时默认展示的讲解结构") {
                    SegmentedPillControl(
                        items: TeachingMode.allCases.map { .init($0.displayName, value: $0) },
                        selection: model.settings.defaultMode
                    ) { mode in
                        model.setMode(mode)
                    }
                    .fixedSize()
                }
                SettingsCardDivider()
                SettingsRow("继承后的教学", subtitle: "知识点由已掌握语言继承而来时的处理策略") {
                    Picker("继承后的教学", selection: knowledge(\.inheritancePolicy)) {
                        Text("仅讲目标语言写法").tag(InheritancePolicy.briefSyntax)
                        Text("跳过对应知识点").tag(InheritancePolicy.skipAll)
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(width: 164)
                    .accessibilityLabel("继承后的教学")
                }
                SettingsCardDivider()
                SettingsRow("默认展开知识点侧边栏", subtitle: "打开教学浮窗时自动在右侧展开本次涉及知识点") {
                    Toggle("默认展开知识点侧边栏", isOn: device(\.showsTopicsInSidebar))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
            }

            SettingsSection(
                "源码上下文",
                footer: "开启后，发送选区时会附加当前文档中可读取的有限上下文。"
            ) {
                SettingsRow("默认读取完整上下文", subtitle: "划词解释时自动尝试读取当前文件的上下文片段") {
                    Toggle("默认读取完整上下文", isOn: device(\.readsContext))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
            }

            feedback
        }
    }

    @ViewBuilder private var feedback: some View {
        if !reports.isEmpty {
            SettingsStatusBanner(text: reports, symbol: "info.circle", tone: .neutral)
        }
    }

    private func device<T>(_ key: WritableKeyPath<DeviceSettings, T>) -> Binding<T> {
        Binding(get: { model.settings[keyPath: key] }, set: { value in
            if key == \DeviceSettings.defaultMode, let mode = value as? TeachingMode {
                model.setMode(mode)
            } else if key == \DeviceSettings.readsContext, let enabled = value as? Bool {
                model.setContext(enabled)
            } else {
                model.updateSettings { $0[keyPath: key] = value }
            }
        })
    }

    private func knowledge<T>(_ key: WritableKeyPath<KnowledgeData, T>) -> Binding<T> {
        Binding(get: { model.knowledge[keyPath: key] }, set: { value in
            do {
                try model.updateKnowledge(metadataOnly: true) { $0[keyPath: key] = value }
            } catch { reports = error.localizedDescription }
        })
    }

    private func setLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
            startsAtLogin = SMAppService.mainApp.status == .enabled
            reports = SMAppService.mainApp.status == .requiresApproval ? "需要在系统设置的登录项中确认。" : ""
        } catch {
            reports = error.localizedDescription
        }
    }
}

private struct SettingsSidebarItem: View {
    let title: String
    let symbol: String
    let isSelected: Bool
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        let activeInk = AppPalette.activeInk(for: colorScheme)

        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(
                        isSelected
                            ? activeInk
                            : (isHovered ? Color.primary.opacity(0.84) : Color.secondary)
                    )
                    .frame(width: 18, alignment: .center)
                Text(title)
                    .font(.system(size: 13, weight: isSelected ? .medium : .regular))
                    .foregroundStyle(
                        isSelected
                            ? Color.primary
                            : (isHovered ? Color.primary : Color.primary.opacity(0.80))
                    )
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background {
                if isSelected {
                    shape
                        .fill(Color.accentColor.opacity(colorScheme == .dark ? 0.22 : 0.115))
                        .overlay {
                            shape.strokeBorder(
                                Color.accentColor.opacity(colorScheme == .dark ? 0.28 : 0.16),
                                lineWidth: 0.5
                            )
                        }
                } else if isHovered {
                    shape.fill(Color.primary.opacity(colorScheme == .dark ? 0.065 : 0.048))
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct SettingsSidebarBackdrop: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar
        view.blendingMode = .behindWindow
        view.state = .followsWindowActiveState
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

@MainActor
extension DeviceSettings.Theme {
    var nsAppearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

extension TeachingMode {
    var displayName: String {
        switch self {
        case .logicOnly: "逻辑概览"
        case .logicAndSyntax: "逻辑 + 语法"
        case .syntaxOnly: "仅语法"
        }
    }
}
