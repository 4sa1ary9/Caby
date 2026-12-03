import CabyCore
import SwiftUI

struct ServiceSettings: View {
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
                .fill(AppPalette.chromeDivider(for: colorScheme))
                .frame(width: 0.5)
            if let draft, draft.id == selection {
                profileForm(draft)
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
                .fill(AppPalette.chromeDivider(for: colorScheme))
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

                ToolbarIconButton(symbol: "minus", help: "删除所选服务") {
                    confirmRemove = true
                }
                .disabled(selection == nil || work != nil)
            }
            .padding(.horizontal, 12)
            .frame(height: 46)
            .disabled(work != nil)
        }
        .frame(width: 188)
        .frame(maxHeight: .infinity)
        .background(AppPalette.secondaryColumn(for: colorScheme))
    }

    private func profileForm(_ profile: APIProfile) -> some View {
        let isActive = model.settings.activeProfileID == profile.id
        let suggested = preset?.suggestedModels ?? []
        let candidates = suggested + localModels.filter { !suggested.contains($0) }

        return VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    SettingsSection("连接配置") {
                        formFieldRow("名称") {
                            SettingsInputBox {
                                TextField("服务名称", text: field(\.name, in: profile))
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
                                        TextField("模型 ID", text: field(\.modelID, in: profile))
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
                                TextField("https://api.example.com/v1", text: field(\.baseURL, in: profile))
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
                                    Picker("接口协议", selection: field(\.protocolKind, in: profile)) {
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
                                    Toggle("需要 API Key", isOn: field(\.requiresKey, in: profile))
                                        .labelsHidden()
                                        .toggleStyle(.switch)
                                        .controlSize(.small)
                                }
                            }
                            SettingsCardDivider()
                            SettingsRow("请求超时") {
                                HStack(spacing: 6) {
                                    SettingsInputBox {
                                        TextField("45", value: field(\.timeout, in: profile), format: .number)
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
                .fill(AppPalette.chromeDivider(for: colorScheme))
                .frame(height: 0.5)

            HStack(spacing: 8) {
                Button("设为活动服务") { model.updateSettings { $0.activeProfileID = profile.id } }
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
            .background(AppPalette.footerBar(for: colorScheme))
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

    private func field<T>(_ path: WritableKeyPath<APIProfile, T>, in profile: APIProfile) -> Binding<T> {
        Binding(
            get: {
                guard let draft, draft.id == profile.id else { return profile[keyPath: path] }
                return draft[keyPath: path]
            },
            set: { value in
                guard draft?.id == profile.id else { return }
                draft?[keyPath: path] = value
            }
        )
    }

    private func load(_ id: UUID?) {
        draft = model.profiles.first { $0.id == id }
        showsKey = false
        localModels = []
        status = nil
        do { key = try id.flatMap { try model.profileKey(for: $0) } ?? "" }
        catch { key = ""; status = (error.localizedDescription, "exclamationmark.circle", .error) }
        if let draft, ["ollama", "lmstudio"].contains(draft.presetID), draft.modelID.isEmpty {
            loadModels()
        }
    }

    private func add(_ preset: ProviderPreset) {
        let item = preset.newProfile()
        do {
            try model.addProfile(item)
            selection = item.id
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
            try model.saveProfile(draft, key: key.isEmpty ? nil : key)
            status = ("已保存。", "checkmark.circle.fill", .success)
        } catch { status = (error.localizedDescription, "exclamationmark.circle", .error) }
    }

    private func remove() {
        guard let selection else { return }
        do {
            try model.deleteProfile(id: selection)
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
        let green = AppPalette.greenTint(for: colorScheme)
        let greenInk = AppPalette.greenInk(for: colorScheme)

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
