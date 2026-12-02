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
    @State private var permissionTick = 0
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
                .fill(SettingsPalette.chromeDivider(for: colorScheme))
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
            permissionTick &+= 1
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
                .fill(SettingsPalette.chromeDivider(for: colorScheme))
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
        .background(SettingsPalette.canvas(for: colorScheme))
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

            TimelineView(.periodic(from: .now, by: 1)) { _ in
                let _ = permissionTick
                let accessibilityGranted = AXIsProcessTrusted()
                let screenCaptureGranted = CGPreflightScreenCaptureAccess()
                SettingsSection(
                    "系统权限",
                    footer: "划词解释使用辅助功能，截图教学使用屏幕录制。更新应用后如仍显示未授权，请在系统设置中移除旧条目并重新添加。"
                ) {
                    permission(
                        "辅助功能",
                        subtitle: "读取当前应用中选中的代码与选区位置",
                        granted: accessibilityGranted,
                        kind: .accessibility
                    )
                    SettingsCardDivider()
                    permission(
                        "屏幕录制",
                        subtitle: "截取屏幕区域并通过本地 OCR 识别代码",
                        granted: screenCaptureGranted,
                        kind: .screenCapture
                    )
                    if !accessibilityGranted || !screenCaptureGranted {
                        SettingsCardDivider()
                        SettingsRow("重启以生效", subtitle: "授予屏幕录制权限或更新应用后需重启 Caby") {
                            Button("重启 Caby", action: relaunchApp)
                                .buttonStyle(.bordered)
                                .controlSize(.regular)
                        }
                    }
                }
            }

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
                    requestAndOpenPermission(kind)
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
                .accessibilityLabel("前往\(title)设置")
            }
            .fixedSize()
        }
    }

    private func requestAndOpenPermission(_ kind: PermissionKind) {
        switch kind {
        case .accessibility:
            if !AXIsProcessTrusted() {
                let options = ["AXTrustedCheckOptionPrompt" as CFString: kCFBooleanTrue!] as CFDictionary
                _ = AXIsProcessTrustedWithOptions(options)
            }
        case .screenCapture:
            if !CGPreflightScreenCaptureAccess() {
                _ = CGRequestScreenCaptureAccess()
            }
        }
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(kind.pane)") {
            NSWorkspace.shared.open(url)
        }
    }

    private func relaunchApp() {
        let bundlePath = Bundle.main.bundleURL.path
        guard bundlePath.hasSuffix(".app") else {
            reports = "当前并非 .app 运行包，请手动重启。"
            return
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "sleep 0.35; open \"$1\"", "_", bundlePath]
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
                SettingsRow("在浮窗右侧显示知识点", subtitle: "将本次涉及的知识点列表移至浮窗右侧独立侧栏") {
                    Toggle("在浮窗右侧显示知识点", isOn: device(\.showsTopicsInSidebar))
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
                var data = try model.store.knowledge()
                data[keyPath: key] = value
                try model.store.saveKnowledge(data)
                model.knowledge = data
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

private struct ServiceSettings: View {
    private enum Work { case connection, models }

    let model: CabyModel
    @State private var selection: UUID?
    @State private var draft: APIProfile?
    @State private var key = ""
    @State private var showsKey = false
    @State private var showsAdvanced = false
    @State private var localModels: [String] = []
    @State private var status: (text: String, symbol: String, tone: SettingsStatusTone)?
    @State private var work: Work?
    @State private var confirmRemove = false
    @State private var confirmDestination = false
    @State private var confirmTestDestination = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 0) {
            profileList
            Rectangle()
                .fill(SettingsPalette.chromeDivider(for: colorScheme))
                .frame(width: 0.5)
            if let id = selection, draft != nil {
                profileForm(id)
            } else {
                emptyDetail
            }
        }
        .onAppear {
            if selection == nil {
                selection = model.activeProfile?.id ?? model.profiles.first?.id
            }
        }
        .onChange(of: selection) { _, id in load(id) }
        .confirmationDialog("删除此服务及其 API Key？", isPresented: $confirmRemove) {
            Button("删除服务", role: .destructive, action: remove)
        }
        .confirmationDialog("服务地址已改变。确认要在新地址使用此 API Key？", isPresented: $confirmDestination) {
            Button("保存新地址", action: save)
        }
        .confirmationDialog("测试连接会将 API Key 发送到尚未保存的新地址。", isPresented: $confirmTestDestination) {
            Button("测试新地址", action: test)
        }
    }

    private var emptyDetail: some View {
        VStack(spacing: 10) {
            Image(systemName: "server.rack")
                .font(.system(size: 26, weight: .light))
                .foregroundStyle(.tertiary)
            Text("添加服务")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.primary)
            Text("从列表下方选择服务商预设，再填写 API Key 或读取本地模型。")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 260)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var profileList: some View {
        VStack(spacing: 0) {
            ScrollView {
                if model.profiles.isEmpty {
                    Text("尚未配置服务")
                        .font(.system(size: 12))
                        .foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.top, 36)
                } else {
                    VStack(spacing: 4) {
                        ForEach(model.profiles) { profile in
                            let active = profile.id == model.settings.activeProfileID
                            let isSelected = profile.id == selection
                            ServiceProfileRow(
                                name: profile.name,
                                modelID: profile.modelID,
                                active: active,
                                isSelected: isSelected
                            ) {
                                selection = profile.id
                            }
                        }
                    }
                    .padding(10)
                }
            }
            .disabled(work != nil)

            if draft == nil, let status {
                SettingsStatusBanner(text: status.text, symbol: status.symbol, tone: status.tone)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 8)
            }

            Rectangle()
                .fill(SettingsPalette.chromeDivider(for: colorScheme))
                .frame(height: 0.5)

            HStack(spacing: 6) {
                Menu {
                    ForEach(model.presets) { preset in
                        Button(preset.name) { add(preset) }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "plus")
                            .font(.system(size: 11, weight: .semibold))
                        Text("添加服务")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .foregroundStyle(.primary)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()

                Spacer(minLength: 0)

                ServiceToolbarIconButton(
                    symbol: "minus",
                    help: "删除所选服务",
                    disabled: selection == nil || work != nil
                ) {
                    confirmRemove = true
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 46)
            .disabled(work != nil)
        }
        .frame(width: 188)
        .frame(maxHeight: .infinity)
        .background(SettingsPalette.secondaryColumn(for: colorScheme))
    }

    private func profileForm(_ id: UUID) -> some View {
        let isActive = model.settings.activeProfileID == id
        let suggested = preset?.suggestedModels ?? []
        let candidates = suggested + localModels.filter { !suggested.contains($0) }

        return VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    SettingsSection("连接配置") {
                        formFieldRow("名称") {
                            SettingsInputBox {
                                TextField("服务名称", text: field(\.name))
                                    .textFieldStyle(.plain)
                                    .font(.system(size: 12.5))
                                    .accessibilityLabel("名称")
                            }
                        }

                        if draft?.requiresKey == true || draft?.presetID == "custom" {
                            SettingsCardDivider()
                            formFieldRow("API Key") {
                                SettingsInputBox {
                                    HStack(spacing: 6) {
                                        if showsKey {
                                            TextField("输入 API Key", text: $key)
                                                .textFieldStyle(.plain)
                                                .font(.system(size: 12, design: .monospaced))
                                        } else {
                                            SecureField("输入 API Key", text: $key)
                                                .textFieldStyle(.plain)
                                                .font(.system(size: 12))
                                        }
                                        Button { showsKey.toggle() } label: {
                                            Image(systemName: showsKey ? "eye.slash" : "eye")
                                                .font(.system(size: 11.5))
                                                .foregroundStyle(.secondary)
                                                .frame(width: 20, height: 18)
                                                .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                        .help(showsKey ? "隐藏 API Key" : "显示 API Key")
                                        .accessibilityLabel(showsKey ? "隐藏 API Key" : "显示 API Key")
                                    }
                                }
                            }
                        }

                        SettingsCardDivider()
                        formFieldRow("模型") {
                            VStack(alignment: .leading, spacing: 7) {
                                HStack(spacing: 6) {
                                    SettingsInputBox {
                                        TextField("模型 ID", text: field(\.modelID))
                                            .textFieldStyle(.plain)
                                            .font(.system(size: 12, design: .monospaced))
                                            .accessibilityLabel("模型 ID")
                                    }
                                    if !candidates.isEmpty {
                                        Menu {
                                            ForEach(candidates, id: \.self) { candidate in
                                                Button {
                                                    draft?.modelID = candidate
                                                } label: {
                                                    if draft?.modelID == candidate {
                                                        Label(candidate, systemImage: "checkmark")
                                                    } else {
                                                        Text(candidate)
                                                    }
                                                }
                                            }
                                        } label: {
                                            Text("可用模型")
                                                .font(.system(size: 12, weight: .medium))
                                        }
                                        .menuStyle(.borderedButton)
                                        .controlSize(.regular)
                                        .fixedSize()
                                    }
                                }
                                if draft?.requiresKey == false {
                                    HStack(spacing: 8) {
                                        Button("读取本地模型", action: loadModels)
                                            .buttonStyle(.bordered)
                                            .controlSize(.small)
                                        if work == .models {
                                            ProgressView().controlSize(.mini)
                                            Text("正在读取本地模型…")
                                                .font(.system(size: 11.5))
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                }
                            }
                        }

                        SettingsCardDivider()
                        formFieldRow("Base URL") {
                            SettingsInputBox {
                                TextField("https://api.example.com/v1", text: field(\.baseURL))
                                    .textFieldStyle(.plain)
                                    .font(.system(size: 12, design: .monospaced))
                                    .accessibilityLabel("Base URL")
                            }
                        }
                    }

                    SettingsSection(
                        "模型行为",
                        footer: "代码教学建议选「不思考」或「低」，以缩短响应时间。"
                    ) {
                        SettingsRow("思考强度") {
                            SegmentedPillControl(
                                items: [
                                    .init("不思考", value: ThinkingEffort.off),
                                    .init("低", value: ThinkingEffort.low),
                                    .init("中", value: ThinkingEffort.medium),
                                ],
                                selection: draft?.thinkingEffort ?? .low
                            ) { effort in
                                draft?.thinkingEffort = effort
                            }
                            .fixedSize()
                        }
                    }

                    SettingsSection {
                        Button {
                            showsAdvanced.toggle()
                        } label: {
                            HStack(spacing: 7) {
                                Image(systemName: showsAdvanced ? "chevron.down" : "chevron.right")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 11)
                                Text("高级选项")
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(.primary)
                                Spacer(minLength: 8)
                                if !showsAdvanced {
                                    Text("超时 \(Int((draft?.timeout ?? 45).rounded())) 秒")
                                        .font(.system(size: 11.5).monospacedDigit())
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 11)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityValue(showsAdvanced ? "已展开" : "已折叠")

                        if showsAdvanced {
                            if draft?.presetID == "custom" {
                                SettingsCardDivider()
                                SettingsRow("接口协议") {
                                    Picker("接口协议", selection: field(\.protocolKind)) {
                                        Text("OpenAI-compatible").tag(ProviderProtocol.openAICompatible)
                                        Text("Anthropic").tag(ProviderProtocol.anthropic)
                                    }
                                    .labelsHidden()
                                    .pickerStyle(.menu)
                                    .frame(width: 176)
                                    .accessibilityLabel("接口协议")
                                }
                                SettingsCardDivider()
                                SettingsRow("需要 API Key") {
                                    Toggle("需要 API Key", isOn: field(\.requiresKey))
                                        .labelsHidden()
                                        .toggleStyle(.switch)
                                        .controlSize(.small)
                                }
                            }
                            SettingsCardDivider()
                            SettingsRow("请求超时") {
                                HStack(spacing: 6) {
                                    SettingsInputBox {
                                        TextField("45", value: field(\.timeout), format: .number)
                                            .textFieldStyle(.plain)
                                            .font(.system(size: 12.5).monospacedDigit())
                                            .multilineTextAlignment(.trailing)
                                            .accessibilityLabel("请求超时（秒）")
                                    }
                                    .frame(width: 68)
                                    Text("秒")
                                        .font(.system(size: 12))
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }

                    if work == .connection {
                        HStack(spacing: 7) {
                            ProgressView().controlSize(.small)
                                .accessibilityLabel("正在测试连接")
                            Text("正在测试连接…")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 4)
                    } else if let status {
                        SettingsStatusBanner(text: status.text, symbol: status.symbol, tone: status.tone)
                    }

                    Text("测试连接使用固定测试文本。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 4)
                }
                .padding(.horizontal, 20)
                .padding(.top, 16)
                .padding(.bottom, 18)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .disabled(work != nil)

            Rectangle()
                .fill(SettingsPalette.chromeDivider(for: colorScheme))
                .frame(height: 0.5)

            HStack(spacing: 8) {
                Button("设为活动服务") { model.updateSettings { $0.activeProfileID = id } }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                    .disabled(isActive || work != nil)

                if let preset {
                    Button("恢复默认") { restoreDefaults(from: preset) }
                        .buttonStyle(.bordered)
                        .controlSize(.regular)
                        .disabled(work != nil)
                }

                Spacer(minLength: 8)

                Button("测试连接", action: testWithReview)
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                    .disabled(work != nil)

                Button("保存", action: saveWithReview)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.regular)
                    .disabled(work != nil)
            }
            .padding(.horizontal, 18)
            .frame(height: 46)
            .background(SettingsPalette.footerBar(for: colorScheme))
        }
    }

    private func formFieldRow<Field: View>(_ title: String, @ViewBuilder field: () -> Field) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Text(title)
                .font(.system(size: 12.5))
                .foregroundStyle(.primary)
                .frame(width: 68, alignment: .leading)
            field()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9.5)
    }

    private func restoreDefaults(from preset: ProviderPreset) {
        let defaults = preset.newProfile()
        draft?.baseURL = defaults.baseURL
        draft?.modelID = defaults.modelID
        draft?.thinkingEffort = defaults.thinkingEffort
        draft?.protocolKind = defaults.protocolKind
        draft?.requiresKey = defaults.requiresKey
        draft?.timeout = defaults.timeout
        draft?.temperature = defaults.temperature
    }

    private var preset: ProviderPreset? { model.presets.first { $0.id == draft?.presetID } }

    private func field<T>(_ path: WritableKeyPath<APIProfile, T>) -> Binding<T> {
        let value = draft![keyPath: path]
        return Binding(get: { draft?[keyPath: path] ?? value }, set: { draft?[keyPath: path] = $0 })
    }

    private func load(_ id: UUID?) {
        draft = model.profiles.first { $0.id == id }
        showsKey = false
        localModels = []
        status = nil
        do { key = try id.flatMap { try model.secrets.key(for: $0) } ?? "" }
        catch { key = ""; status = (error.localizedDescription, "exclamationmark.circle", .error) }
        if let draft, ["ollama", "lmstudio"].contains(draft.presetID), draft.modelID.isEmpty {
            loadModels()
        }
    }

    private func add(_ preset: ProviderPreset) {
        let item = preset.newProfile()
        do {
            try model.store.saveProfile(item)
            try model.reload()
            selection = item.id
            if model.activeProfile == nil { model.updateSettings { $0.activeProfileID = item.id } }
        } catch { status = (error.localizedDescription, "exclamationmark.circle", .error) }
    }

    private var keyDestinationChanged: Bool {
        guard let draft, !key.isEmpty,
              let saved = model.profiles.first(where: { $0.id == draft.id }) else { return false }
        return saved.baseURL != draft.baseURL
    }

    private func saveWithReview() {
        if keyDestinationChanged { confirmDestination = true }
        else { save() }
    }

    private func testWithReview() {
        if keyDestinationChanged { confirmTestDestination = true }
        else { test() }
    }

    private func save() {
        guard let draft else { return }
        do {
            let previous = try model.secrets.key(for: draft.id)
            try model.secrets.setKey(key.isEmpty ? nil : key, for: draft.id)
            do { try model.store.saveProfile(draft) }
            catch {
                try model.secrets.setKey(previous, for: draft.id)
                throw error
            }
            try model.reload()
            status = ("已保存。", "checkmark.circle.fill", .success)
        } catch { status = (error.localizedDescription, "exclamationmark.circle", .error) }
    }

    private func remove() {
        guard let selection else { return }
        do {
            try model.secrets.setKey(nil, for: selection)
            try model.store.deleteProfile(id: selection)
            try model.reload()
            if model.settings.activeProfileID == selection {
                model.updateSettings { $0.activeProfileID = model.profiles.first?.id }
            }
            self.selection = model.profiles.first?.id
        } catch { status = (error.localizedDescription, "exclamationmark.circle", .error) }
    }

    private func test() {
        guard let draft else { return }
        let key = key
        work = .connection
        status = nil
        Task {
            defer { work = nil }
            do {
                try await model.client.testConnection(profile: draft, apiKey: key)
                status = ("连接成功。", "checkmark.circle.fill", .success)
            } catch { status = (error.localizedDescription, "exclamationmark.circle", .error) }
        }
    }

    private func loadModels() {
        guard let draft else { return }
        let key = key
        work = .models
        status = nil
        Task {
            defer { work = nil }
            do {
                let models = try await model.client.availableModels(profile: draft, apiKey: key)
                localModels = models
                if self.draft?.modelID.isEmpty == true { self.draft?.modelID = models.first ?? "" }
                status = models.isEmpty
                    ? ("未发现本地模型，请先安装或启动模型。", "info.circle", .neutral)
                    : ("找到 \(models.count) 个模型。", "checkmark.circle.fill", .success)
            } catch { status = (error.localizedDescription, "exclamationmark.circle", .error) }
        }
    }
}

// MARK: - Settings Visual Primitives

enum SettingsPalette {
    static func canvas(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(white: 0.125) : Color(white: 0.958)
    }

    static func card(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(white: 0.188) : Color.white
    }

    static func cardBorder(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.095) : Color.black.opacity(0.075)
    }

    static func chromeDivider(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.11) : Color.black.opacity(0.09)
    }

    static func secondaryColumn(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(white: 0.145) : Color(white: 0.942)
    }

    static func footerBar(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.025) : Color.white.opacity(0.55)
    }

    static func activeInk(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.45, green: 0.76, blue: 1.0) : Color.accentColor
    }

    static func greenTint(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.24, green: 0.82, blue: 0.44) : Color(red: 0.17, green: 0.72, blue: 0.35)
    }

    static func greenInk(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.48, green: 0.90, blue: 0.60) : Color(red: 0.10, green: 0.47, blue: 0.23)
    }

    static func amberTint(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 1.0, green: 0.65, blue: 0.16) : Color(red: 0.94, green: 0.54, blue: 0.02)
    }

    static func amberInk(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 1.0, green: 0.77, blue: 0.38) : Color(red: 0.66, green: 0.35, blue: 0.0)
    }

    static func redInk(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 1.0, green: 0.46, blue: 0.43) : Color(red: 0.76, green: 0.17, blue: 0.17)
    }
}

enum SettingsStatusTone {
    case neutral, success, error
}

struct SettingsPageScroll<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 17) {
                content
            }
            .padding(.horizontal, 22)
            .padding(.top, 16)
            .padding(.bottom, 20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct SettingsSection<Content: View>: View {
    let title: String?
    let footer: String?
    @ViewBuilder let content: Content

    @Environment(\.colorScheme) private var colorScheme

    init(_ title: String? = nil, footer: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.footer = footer
        self.content = content()
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        VStack(alignment: .leading, spacing: 7) {
            if let title {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.leading, 4)
            }
            VStack(alignment: .leading, spacing: 0) {
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                shape
                    .fill(SettingsPalette.card(for: colorScheme))
                    .shadow(
                        color: .black.opacity(colorScheme == .dark ? 0.22 : 0.035),
                        radius: colorScheme == .dark ? 4 : 3.5,
                        y: 1.25
                    )
            }
            .overlay {
                shape.strokeBorder(SettingsPalette.cardBorder(for: colorScheme), lineWidth: 0.5)
                    .allowsHitTesting(false)
            }
            if let footer {
                Text(footer)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
            }
        }
    }
}

struct SettingsRow<Trailing: View>: View {
    let title: String
    let subtitle: String?
    @ViewBuilder let trailing: Trailing

    init(_ title: String, subtitle: String? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 2.5) {
                Text(title)
                    .font(.system(size: 13))
                    .foregroundStyle(.primary)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 10)
            trailing
        }
        .padding(.horizontal, 14)
        .padding(.vertical, subtitle == nil ? 9.5 : 10)
        .frame(minHeight: 40)
    }
}

struct SettingsCardDivider: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Divider()
            .opacity(colorScheme == .dark ? 0.36 : 0.52)
            .padding(.leading, 14)
    }
}

struct SettingsInputBox<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        content
            .padding(.horizontal, 9)
            .padding(.vertical, 5.5)
            .background(
                colorScheme == .dark ? Color.black.opacity(0.24) : Color(white: 0.985),
                in: shape
            )
            .overlay {
                shape.strokeBorder(
                    colorScheme == .dark ? Color.white.opacity(0.12) : Color.black.opacity(0.11),
                    lineWidth: 0.5
                )
                .allowsHitTesting(false)
            }
    }
}

struct SettingsSemanticBadge: View {
    enum Tone { case green, amber }

    let text: String
    let symbol: String
    let tone: Tone

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let tint = tone == .green ? SettingsPalette.greenTint(for: colorScheme) : SettingsPalette.amberTint(for: colorScheme)
        let ink = tone == .green ? SettingsPalette.greenInk(for: colorScheme) : SettingsPalette.amberInk(for: colorScheme)
        HStack(spacing: 4.5) {
            Image(systemName: symbol)
                .font(.system(size: 10.5, weight: .semibold))
            Text(text)
                .font(.system(size: 11.5, weight: .medium))
                .lineLimit(1)
        }
        .foregroundStyle(ink)
        .padding(.horizontal, 8)
        .padding(.vertical, 3.5)
        .background(tint.opacity(colorScheme == .dark ? 0.20 : 0.13), in: Capsule())
        .overlay {
            Capsule()
                .strokeBorder(tint.opacity(colorScheme == .dark ? 0.34 : 0.25), lineWidth: 0.5)
                .allowsHitTesting(false)
        }
    }
}

struct SettingsStatusBanner: View {
    let text: String
    let symbol: String
    let tone: SettingsStatusTone

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        let ink: Color = switch tone {
        case .neutral: .secondary
        case .success: SettingsPalette.greenInk(for: colorScheme)
        case .error: SettingsPalette.redInk(for: colorScheme)
        }
        let fill: Color = switch tone {
        case .neutral: Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.04)
        case .success: SettingsPalette.greenTint(for: colorScheme).opacity(colorScheme == .dark ? 0.16 : 0.10)
        case .error: Color.red.opacity(colorScheme == .dark ? 0.16 : 0.08)
        }
        let stroke: Color = switch tone {
        case .neutral: Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.07)
        case .success: SettingsPalette.greenTint(for: colorScheme).opacity(colorScheme == .dark ? 0.30 : 0.22)
        case .error: Color.red.opacity(colorScheme == .dark ? 0.30 : 0.20)
        }

        HStack(alignment: .top, spacing: 7) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(ink)
                .padding(.top, 1.5)
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(tone == .neutral ? Color.secondary : ink)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8.5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(fill, in: shape)
        .overlay {
            shape.strokeBorder(stroke, lineWidth: 0.5).allowsHitTesting(false)
        }
    }
}

struct SettingsDestructiveButton: View {
    let title: String
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    init(_ title: String, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6.5, style: .continuous)
        Button(action: action) {
            Text(title)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(SettingsPalette.redInk(for: colorScheme))
                .padding(.horizontal, 11)
                .padding(.vertical, 4.5)
                .background(
                    Color.red.opacity(
                        isHovered
                            ? (colorScheme == .dark ? 0.22 : 0.13)
                            : (colorScheme == .dark ? 0.13 : 0.07)
                    ),
                    in: shape
                )
                .overlay {
                    shape.strokeBorder(
                        Color.red.opacity(colorScheme == .dark ? 0.30 : 0.22),
                        lineWidth: 0.5
                    )
                    .allowsHitTesting(false)
                }
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .fixedSize()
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
        let activeInk = SettingsPalette.activeInk(for: colorScheme)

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

private struct ServiceProfileRow: View {
    let name: String
    let modelID: String
    let active: Bool
    let isSelected: Bool
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8.5, style: .continuous)
        let green = SettingsPalette.greenTint(for: colorScheme)
        let greenInk = SettingsPalette.greenInk(for: colorScheme)

        Button(action: action) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(name)
                        .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if active {
                        HStack(spacing: 3.5) {
                            Circle()
                                .fill(green)
                                .frame(width: 5.5, height: 5.5)
                            Text("活动")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(greenInk)
                        }
                        .padding(.horizontal, 5.5)
                        .padding(.vertical, 2)
                        .background(green.opacity(colorScheme == .dark ? 0.20 : 0.13), in: Capsule())
                        .fixedSize()
                    }
                }
                Text(modelID.isEmpty ? "尚未填写模型" : modelID)
                    .font(.system(size: 11, design: modelID.isEmpty ? .default : .monospaced))
                    .foregroundStyle(modelID.isEmpty ? .tertiary : .secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                if isSelected {
                    shape
                        .fill(colorScheme == .dark ? Color.white.opacity(0.11) : Color.white)
                        .shadow(
                            color: .black.opacity(colorScheme == .dark ? 0.18 : 0.055),
                            radius: 2, y: 0.75
                        )
                        .overlay {
                            shape.strokeBorder(
                                colorScheme == .dark ? Color.white.opacity(0.12) : Color.black.opacity(0.08),
                                lineWidth: 0.5
                            )
                        }
                } else if isHovered {
                    shape.fill(Color.primary.opacity(colorScheme == .dark ? 0.055 : 0.04))
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(active ? "活动服务：\(name)" : name)
        .accessibilityElement(children: .combine)
        .accessibilityValue(active ? "活动服务" : "")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct ServiceToolbarIconButton: View {
    let symbol: String
    let help: String
    let disabled: Bool
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(disabled ? Color.secondary.opacity(0.38) : (isHovered ? Color.primary : Color.secondary))
                .frame(width: 24, height: 24)
                .background(
                    Color.primary.opacity(!disabled && isHovered ? (colorScheme == .dark ? 0.09 : 0.06) : 0),
                    in: shape
                )
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .onHover { isHovered = $0 }
        .help(help)
        .accessibilityLabel(help)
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
