import AppKit
import ApplicationServices
import CabyCore
import KeyboardShortcuts
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    private enum Page: String, CaseIterable {
        case general = "通用"
        case shortcuts = "快捷键"
        case services = "服务"
        case teaching = "教学"
        case data = "数据"

        var icon: (name: String, color: Color) {
            switch self {
            case .general: ("gearshape.fill", .gray)
            case .shortcuts: ("keyboard.fill", .indigo)
            case .services: ("server.rack", .blue)
            case .teaching: ("book.fill", .orange)
            case .data: ("externaldrive.fill", .teal)
            }
        }
    }

    let model: CabyModel
    @State private var page: Page? = .general
    @State private var reports = ""
    @State private var startsAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        NavigationSplitView {
            List(Page.allCases, id: \.self, selection: $page) { page in
                Label {
                    Text(page.rawValue)
                } icon: {
                    Image(systemName: page.icon.name)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 25, height: 25)
                        .background(page.icon.color, in: RoundedRectangle(cornerRadius: 6))
                }
                .padding(.vertical, 2)
                .tag(page)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 140, ideal: 158, max: 186)
        } detail: {
            Group {
                switch page ?? .general {
                case .general: general
                case .shortcuts: shortcuts
                case .services: ServiceSettings(model: model)
                case .teaching: teaching
                case .data:
                    VStack(spacing: 0) {
                        KnowledgeDataSettings(store: model.store) {
                            do { try model.reload() }
                            catch { reports = error.localizedDescription }
                        }
                        feedback
                    }
                }
            }
            .navigationTitle((page ?? .general).rawValue)
        }
    }

    private var general: some View {
        Form {
            Section("启动与外观") {
                Toggle("登录时启动 Caby", isOn: Binding(get: { startsAtLogin }, set: setLogin))
                Picker("外观", selection: device(\.theme)) {
                    Text("跟随系统").tag(DeviceSettings.Theme.system)
                    Text("浅色").tag(DeviceSettings.Theme.light)
                    Text("深色").tag(DeviceSettings.Theme.dark)
                }
                .pickerStyle(.segmented)
                Toggle("拖选完成后显示划词图标", isOn: device(\.showsSelectionIcon))
            }
            Section {
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    permission(
                        "辅助功能", granted: AXIsProcessTrusted(),
                        pane: "Privacy_Accessibility"
                    )
                }
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    permission(
                        "屏幕录制", granted: CGPreflightScreenCaptureAccess(),
                        pane: "Privacy_ScreenCapture"
                    )
                }
            } header: {
                Text("系统权限")
            } footer: {
                Text("划词解释使用辅助功能权限，截图教学使用屏幕录制权限。")
            }
            feedback
        }
        .formStyle(.grouped)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            startsAtLogin = SMAppService.mainApp.status == .enabled
        }
    }

    private func permission(_ title: String, granted: Bool, pane: String) -> some View {
        LabeledContent(title) {
            HStack(spacing: 12) {
                Label(granted ? "已授权" : "未授权", systemImage: granted ? "checkmark.circle.fill" : "exclamationmark.circle")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background((granted ? Color.green : Color.secondary).opacity(0.12), in: Capsule())
                Button("前往设置") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
                        NSWorkspace.shared.open(url)
                    }
                }
                .accessibilityLabel("前往\(title)设置")
            }
        }
    }

    private var shortcuts: some View {
        Form {
            Section {
                recorder("划词解释", purpose: "讲解当前应用中选中的代码", .explainSelection)
                recorder("手动输入", purpose: "打开可输入或粘贴代码的浮窗", .manualInput)
                recorder("截图教学", purpose: "截取屏幕区域并识别代码", .screenshotTeaching)
            } header: {
                Text("全局快捷键")
            } footer: {
                Text("清除后，组合键会立即释放。也可以从菜单栏使用这三项功能。")
            }
            Button("恢复默认快捷键", action: restoreShortcuts)
            feedback
        }
        .formStyle(.grouped)
    }

    private func recorder(_ title: String, purpose: String, _ name: KeyboardShortcuts.Name) -> some View {
        LabeledContent {
            HStack(spacing: 10) {
                KeyboardShortcuts.Recorder(for: name) { shortcut in
                    saveShortcut(shortcut, for: name)
                }
                .accessibilityLabel("\(title)快捷键")
                Button("清除") { saveShortcut(nil, for: name) }
                    .accessibilityLabel("清除\(title)快捷键")
                    .disabled(model.settings.shortcuts[name.rawValue] == "" || name.shortcut == nil)
            }
        } label: {
            Text(title)
            Text(purpose)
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
        Form {
            Section("教学语言") {
                TextField("讲解语言", text: knowledge(\.teachingLanguage))
                Toggle("保留英文术语", isOn: knowledge(\.keepsEnglishTerms))
            }
            Section("讲解方式") {
                Picker("默认教学模式", selection: device(\.defaultMode)) {
                    ForEach(TeachingMode.allCases, id: \.self) { Text($0.displayName).tag($0) }
                }
                Picker("继承后的教学", selection: knowledge(\.inheritancePolicy)) {
                    Text("仅讲目标语言写法").tag(InheritancePolicy.briefSyntax)
                    Text("跳过对应知识点").tag(InheritancePolicy.skipAll)
                }
                Toggle("在浮窗右侧显示知识点", isOn: device(\.showsTopicsInSidebar))
            }
            Section {
                Toggle("默认读取完整上下文", isOn: device(\.readsContext))
            } header: {
                Text("源码上下文")
            } footer: {
                Text("开启后，发送选区时会附加当前文档中可读取的有限上下文。")
            }
            feedback
        }
        .formStyle(.grouped)
    }

    @ViewBuilder private var feedback: some View {
        if !reports.isEmpty { Text(reports).foregroundStyle(.secondary) }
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
    @State private var localModels: [String] = []
    @State private var status: (text: String, symbol: String)?
    @State private var work: Work?
    @State private var confirmRemove = false
    @State private var confirmDestination = false
    @State private var confirmTestDestination = false

    var body: some View {
        HStack(spacing: 0) {
            profileList
            Divider()
            if let id = selection, draft != nil {
                profileForm(id)
            } else {
                ContentUnavailableView("添加服务", systemImage: "server.rack", description: Text("从列表下方选择服务商，再填写 API Key 或选择本地模型。"))
            }
        }
        .onAppear { selection = model.activeProfile?.id ?? model.profiles.first?.id }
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

    private var profileList: some View {
        VStack(spacing: 0) {
            List(model.profiles, selection: $selection) { profile in
                let active = profile.id == model.settings.activeProfileID
                HStack(spacing: 8) {
                    Circle()
                        .fill(active ? Color.green : Color.secondary.opacity(0.35))
                        .frame(width: 7, height: 7)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(profile.name)
                            .lineLimit(1)
                        Text(profile.modelID.isEmpty ? "尚未填写模型" : profile.modelID)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .padding(.vertical, 3)
                .help(active ? "活动服务" : profile.name)
                .accessibilityElement(children: .combine)
                .accessibilityValue(active ? "活动服务" : "")
                .tag(profile.id)
            }
            .listStyle(.inset)
            .disabled(work != nil)
            Divider()
            HStack(spacing: 8) {
                Menu {
                    ForEach(model.presets) { preset in
                        Button(preset.name) { add(preset) }
                    }
                } label: {
                    Label("添加服务", systemImage: "plus")
                }
                .menuStyle(.borderlessButton)
                Spacer(minLength: 0)
                Button { confirmRemove = true } label: {
                    Image(systemName: "minus")
                }
                .buttonStyle(.borderless)
                .help("删除所选服务")
                .accessibilityLabel("删除所选服务")
                .disabled(selection == nil)
            }
            .padding(10)
            .disabled(work != nil)
            if draft == nil, let status {
                Label(status.text, systemImage: status.symbol)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 8)
            }
        }
        .frame(width: 157)
    }

    private func profileForm(_ id: UUID) -> some View {
        Form {
            Section("连接配置") {
                TextField("名称", text: field(\.name))
                if draft?.requiresKey == true || draft?.presetID == "custom" {
                    LabeledContent("API Key") {
                        HStack {
                            if showsKey { TextField("输入 API Key", text: $key) }
                            else { SecureField("输入 API Key", text: $key) }
                            Button { showsKey.toggle() } label: {
                                Image(systemName: showsKey ? "eye.slash" : "eye")
                            }
                            .buttonStyle(.borderless)
                            .help(showsKey ? "隐藏 API Key" : "显示 API Key")
                            .accessibilityLabel(showsKey ? "隐藏 API Key" : "显示 API Key")
                        }
                    }
                }
                LabeledContent("模型") {
                    HStack {
                        TextField("模型 ID", text: field(\.modelID))
                            .accessibilityLabel("模型 ID")
                        let suggested = preset?.suggestedModels ?? []
                        let candidates = suggested + localModels.filter { !suggested.contains($0) }
                        if !candidates.isEmpty {
                            Menu("可用模型") {
                                ForEach(candidates, id: \.self) { candidate in
                                    Button(candidate) { draft?.modelID = candidate }
                                }
                            }
                            .fixedSize()
                        }
                    }
                }
                TextField("Base URL", text: field(\.baseURL))
                if draft?.requiresKey == false {
                    Button("读取本地模型", action: loadModels)
                }
            }
            Section {
                Picker("思考强度", selection: field(\.thinkingEffort)) {
                    Text("不思考").tag(ThinkingEffort.off)
                    Text("低").tag(ThinkingEffort.low)
                    Text("中").tag(ThinkingEffort.medium)
                }
                .pickerStyle(.segmented)
            } header: {
                Text("模型行为")
            } footer: {
                Text("代码教学建议选「不思考」或「低」，以缩短响应时间。")
            }
            Section {
                DisclosureGroup("高级选项") {
                    if draft?.presetID == "custom" {
                        Picker("接口协议", selection: field(\.protocolKind)) {
                            Text("OpenAI-compatible").tag(ProviderProtocol.openAICompatible)
                            Text("Anthropic").tag(ProviderProtocol.anthropic)
                        }
                        Toggle("需要 API Key", isOn: field(\.requiresKey))
                    }
                    TextField("请求超时（秒）", value: field(\.timeout), format: .number)
                }
            }
            Section {
                HStack(spacing: 8) {
                    Button("保存", action: saveWithReview)
                        .buttonStyle(.borderedProminent)
                    Button("测试连接", action: testWithReview)
                    if work == .connection {
                        ProgressView().controlSize(.small)
                            .accessibilityLabel("正在测试连接")
                    }
                }
                HStack(spacing: 8) {
                    Button("设为活动服务") { model.updateSettings { $0.activeProfileID = id } }
                        .disabled(model.settings.activeProfileID == id)
                    if let preset {
                        Button("恢复默认") { restoreDefaults(from: preset) }
                    }
                }
                if work == .models {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("正在读取本地模型……")
                    }
                    .font(.callout)
                }
                if let status {
                    Label(status.text, systemImage: status.symbol)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            } footer: {
                Text("测试连接使用固定测试文本。")
            }
        }
        .formStyle(.grouped)
        .disabled(work != nil)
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
        catch { key = ""; status = (error.localizedDescription, "exclamationmark.circle") }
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
        } catch { status = (error.localizedDescription, "exclamationmark.circle") }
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
            status = ("已保存。", "checkmark.circle.fill")
        } catch { status = (error.localizedDescription, "exclamationmark.circle") }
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
        } catch { status = (error.localizedDescription, "exclamationmark.circle") }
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
                status = ("连接成功。", "checkmark.circle.fill")
            } catch { status = (error.localizedDescription, "exclamationmark.circle") }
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
                    ? ("未发现本地模型，请先安装或启动模型。", "info.circle")
                    : ("找到 \(models.count) 个模型。", "checkmark.circle.fill")
            } catch { status = (error.localizedDescription, "exclamationmark.circle") }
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
