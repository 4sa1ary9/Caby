import AppKit
import CabyCore
import KeyboardShortcuts
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    let model: CabyModel
    @State private var reports = ""
    @State private var startsAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        TabView {
            Form {
                Toggle("登录时启动 Caby", isOn: Binding(get: { startsAtLogin }, set: setLogin))
                Picker("外观", selection: device(\.theme)) {
                    Text("跟随系统").tag(DeviceSettings.Theme.system)
                    Text("浅色").tag(DeviceSettings.Theme.light)
                    Text("深色").tag(DeviceSettings.Theme.dark)
                }
                Toggle("拖选完成后显示划词图标", isOn: device(\.showsSelectionIcon))
                Button("打开辅助功能设置") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                        NSWorkspace.shared.open(url)
                    }
                }
                Button("打开屏幕录制设置") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                        NSWorkspace.shared.open(url)
                    }
                }
                if !reports.isEmpty { Text(reports).foregroundStyle(.secondary) }
            }
            .formStyle(.grouped)
            .tabItem { Label("通用", systemImage: "gearshape") }

            Form {
                recorder("划词解释", .explainSelection)
                recorder("手动输入", .manualInput)
                recorder("截图教学", .screenshotTeaching)
            }
            .formStyle(.grouped)
            .tabItem { Label("快捷键", systemImage: "keyboard") }

            ServiceSettings(model: model)
                .tabItem { Label("服务", systemImage: "server.rack") }

            Form {
                TextField("教学语言", text: knowledge(\.teachingLanguage))
                Toggle("保留英文术语", isOn: knowledge(\.keepsEnglishTerms))
                Picker("默认教学模式", selection: device(\.defaultMode)) {
                    ForEach(TeachingMode.allCases, id: \.self) { Text($0.displayName).tag($0) }
                }
                Picker("继承后的教学", selection: knowledge(\.inheritancePolicy)) {
                    Text("仅讲目标语言写法").tag(InheritancePolicy.briefSyntax)
                    Text("跳过对应知识点").tag(InheritancePolicy.skipAll)
                }
                Toggle("读取完整上下文", isOn: device(\.readsContext))
                if !reports.isEmpty { Text(reports).foregroundStyle(.secondary) }
            }
            .formStyle(.grouped)
            .tabItem { Label("教学", systemImage: "book") }

            KnowledgeDataSettings(store: model.store) {
                do { try model.reload() } catch { reports = error.localizedDescription }
            }
            .tabItem { Label("数据", systemImage: "externaldrive") }
        }
        .padding(.top, 5)
    }

    private func recorder(_ title: String, _ name: KeyboardShortcuts.Name) -> some View {
        KeyboardShortcuts.Recorder(title, name: name) { shortcut in
            do {
                let value = try shortcut.map { String(decoding: try JSONEncoder().encode($0), as: UTF8.self) } ?? ""
                model.updateSettings { $0.shortcuts[name.rawValue] = value }
            } catch { reports = error.localizedDescription }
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
    let model: CabyModel
    @State private var selection: UUID?
    @State private var draft: APIProfile?
    @State private var key = ""
    @State private var showsKey = false
    @State private var localModels: [String] = []
    @State private var status: String?
    @State private var working = false
    @State private var confirmRemove = false
    @State private var confirmDestination = false
    @State private var confirmTestDestination = false

    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                List(model.profiles, selection: $selection) { profile in
                    Label(profile.name, systemImage: profile.id == model.settings.activeProfileID ? "checkmark.circle.fill" : "circle")
                        .tag(profile.id)
                }
                .disabled(working)
                Divider()
                HStack {
                    Menu {
                        ForEach(model.presets) { preset in
                            Button(preset.name) { add(preset) }
                        }
                    } label: {
                        Label("添加服务", systemImage: "plus")
                    }
                    .menuStyle(.borderlessButton)
                    .disabled(working)
                    Button { confirmRemove = true } label: {
                        Image(systemName: "minus")
                    }
                    .help("删除选中的服务")
                    .disabled(selection == nil || working)
                }
                .padding(10)
            }
            .frame(minWidth: 170, idealWidth: 192, maxWidth: 235)

            if let id = selection, draft != nil {
                Form {
                    TextField("名称", text: field(\.name))
                    if draft?.requiresKey == true || draft?.presetID == "custom" {
                        LabeledContent("API Key") {
                            HStack {
                                if showsKey { TextField("输入 API Key", text: $key) }
                                else { SecureField("输入 API Key", text: $key) }
                                Button { showsKey.toggle() } label: {
                                    Image(systemName: showsKey ? "eye.slash" : "eye")
                                }
                                .buttonStyle(.plain)
                                .help(showsKey ? "隐藏 API Key" : "显示 API Key")
                            }
                        }
                    }
                    LabeledContent("模型") {
                        HStack {
                            TextField("模型 ID", text: field(\.modelID))
                            let candidates = localModels + (preset?.suggestedModels ?? [])
                            if !candidates.isEmpty {
                                Menu("可用模型") {
                                    ForEach(candidates, id: \.self) { candidate in
                                        Button(candidate) { draft?.modelID = candidate }
                                    }
                                }
                            }
                        }
                    }
                    TextField("Base URL", text: field(\.baseURL))
                    if draft?.requiresKey == false {
                        Button("读取本地模型") { loadModels() }.disabled(working)
                    }
                    DisclosureGroup("高级配置") {
                        if draft?.presetID == "custom" {
                            Picker("接口协议", selection: field(\.protocolKind)) {
                                Text("OpenAI-compatible").tag(ProviderProtocol.openAICompatible)
                                Text("Anthropic").tag(ProviderProtocol.anthropic)
                            }
                            Toggle("需要 API Key", isOn: field(\.requiresKey))
                        }
                        TextField("请求超时（秒）", value: field(\.timeout), format: .number)
                        TextField("最大生成 Token", value: field(\.maxOutputTokens), format: .number)
                    }
                    HStack {
                        Button("保存", action: saveWithReview)
                        Button("测试连接", action: testWithReview).disabled(working)
                        Button("设为活动服务") { model.updateSettings { $0.activeProfileID = id } }
                            .disabled(model.settings.activeProfileID == id)
                        if let preset {
                            Button("恢复默认") {
                                draft?.baseURL = preset.baseURL
                                draft?.modelID = preset.modelID
                            }
                        }
                    }
                    if let status { Text(status).font(.callout).foregroundStyle(.secondary).textSelection(.enabled) }
                }
                .formStyle(.grouped)
                .disabled(working)
            } else {
                ContentUnavailableView("添加服务", systemImage: "server.rack", description: Text("从左侧选一个厂商，配置模型或 API Key。"))
            }
        }
        .onAppear { selection = model.settings.activeProfileID ?? model.profiles.first?.id }
        .onChange(of: selection) { _, id in load(id) }
        .confirmationDialog("删除此服务及其 API Key？", isPresented: $confirmRemove) {
            Button("删除服务", role: .destructive, action: remove)
        }
        .confirmationDialog("服务地址已改变。确认 API Key 应发送到新地址。", isPresented: $confirmDestination) {
            Button("保存新地址", action: save)
        }
        .confirmationDialog("测试会将 API Key 发送到尚未保存的新服务地址。", isPresented: $confirmTestDestination) {
            Button("测试新地址", action: test)
        }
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
        catch { key = ""; status = error.localizedDescription }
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
        } catch { status = error.localizedDescription }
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
            status = "已保存。"
        } catch { status = error.localizedDescription }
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
        } catch { status = error.localizedDescription }
    }

    private func test() {
        guard let draft else { return }
        let key = key
        working = true
        status = "正在测试……"
        Task {
            defer { working = false }
            do {
                try await model.client.testConnection(profile: draft, apiKey: key)
                status = "连接成功。"
            } catch { status = error.localizedDescription }
        }
    }

    private func loadModels() {
        guard let draft else { return }
        let key = key
        working = true
        Task {
            defer { working = false }
            do {
                let models = try await model.client.availableModels(profile: draft, apiKey: key)
                localModels = models
                if self.draft?.modelID.isEmpty == true { self.draft?.modelID = models.first ?? "" }
                status = models.isEmpty ? "未发现本地模型，请先安装或启动模型。" : "找到 \(models.count) 个模型。"
            } catch { status = error.localizedDescription }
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
