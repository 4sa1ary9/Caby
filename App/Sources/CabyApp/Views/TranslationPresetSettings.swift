import CabyCore
import SwiftUI

/// 设置 → 翻译中的「翻译预设」：查看、添加、编辑和删除预设。内置「翻译」「润色」只能改参数。
struct TranslationPresetSection: View {
    let model: CabyModel
    let report: (String) -> Void
    @State private var editing: TranslationPreset?
    @State private var removing: TranslationPreset?

    var body: some View {
        SettingsSection(
            "翻译预设",
            footer: "「翻译」把原文译为目标语言，「润色」只改进原文、不翻译。自定义预设可写角色设定和用户指令，用 $query.text 等变量代入原文与语言。温度、最大输出 token 数选「默认」时不向服务传该参数。"
        ) {
            ForEach(Array(model.settings.translationPresets.enumerated()), id: \.element.id) { index, preset in
                if index > 0 { SettingsCardDivider() }
                SettingsRow(preset.name, subtitle: summary(preset)) {
                    HStack(spacing: 6) {
                        Button("编辑") { editing = preset }
                            .buttonStyle(.bordered)
                        if preset.mode == .custom {
                            Button("删除", role: .destructive) { removing = preset }
                                .buttonStyle(.bordered)
                        }
                    }
                    .controlSize(.small)
                }
            }
            SettingsCardDivider()
            SettingsRow("添加预设", subtitle: "新建一个自定义 Prompt 预设") {
                Button("添加…") {
                    let count = model.settings.translationPresets.filter { $0.mode == .custom }.count
                    editing = .custom(named: count == 0 ? "自定义预设" : "自定义预设 \(count + 1)")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .sheet(item: $editing) { preset in
            TranslationPresetEditor(preset: preset) { saved in
                save { settings in
                    if let index = settings.translationPresets.firstIndex(where: { $0.id == saved.id }) {
                        settings.translationPresets[index] = saved
                    } else {
                        settings.translationPresets.append(saved)
                    }
                }
            }
        }
        .confirmationDialog(
            "删除预设「\(removing?.name ?? "")」？", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })
        ) {
            Button("删除预设", role: .destructive) {
                guard let id = removing?.id else { return }
                save { settings in
                    settings.translationPresets.removeAll { $0.id == id }
                    settings.translationPresetIDs = settings.translationPresetIDs.filter { $0.value != id }
                }
            }
        } message: {
            Text("正在使用它的服务会改用「翻译」。")
        }
    }

    private func summary(_ preset: TranslationPreset) -> String {
        let kind = switch preset.mode {
        case .translate: "内置 · 译为目标语言"
        case .polish: "内置 · 润色原文，不翻译"
        case .custom: "自定义 Prompt"
        }
        var parts = [kind]
        if let temperature = preset.temperature { parts.append("温度 \(temperature.formatted())") }
        if let tokens = preset.maxOutputTokens { parts.append("最多 \(tokens) token") }
        if preset.thinkingEffort != .off { parts.append("深度思考") }
        return parts.joined(separator: " · ")
    }

    private func save(_ edit: (inout DeviceSettings) -> Void) {
        do {
            try model.updateSettings(edit)
            report("")
        } catch { report(error.localizedDescription) }
    }
}

private struct TranslationPresetEditor: View {
    @State var preset: TranslationPreset
    let onSave: (TranslationPreset) -> Void
    @Environment(\.dismiss) private var dismiss

    private static let temperatures: [Double] = [0, 0.3, 0.5, 0.7, 1, 1.3]
    private static let tokenLimits = [1_024, 2_048, 4_096, 8_192, 16_384]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(preset.mode == .custom ? "编辑自定义预设" : "编辑「\(preset.name)」预设").font(.headline)

            if preset.mode == .custom {
                LabeledContent("名称") {
                    TextField("名称", text: $preset.name).labelsHidden().textFieldStyle(.roundedBorder)
                }
                promptField("角色设定", note: "system，可留空", text: $preset.systemPrompt, height: 96)
                promptField("用户指令", note: "user，留空时只发原文", text: $preset.userPrompt, height: 44)
                if !preset.userPrompt.contains("$query.text") && !preset.userPrompt.allSatisfy(\.isWhitespace) {
                    Label("用户指令里没有 $query.text，原文不会发送给模型。", systemImage: "exclamationmark.triangle")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.orange)
                }
            } else {
                Text(preset.mode == .translate
                     ? "内置翻译 Prompt：译为目标语言，单个单词给出词典式释义，Markdown 保持结构。只能调整下面的参数。"
                     : "内置润色 Prompt：保持原文语言，修正语法与用词，格式和代码不变。只能调整下面的参数。")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Divider()
            HStack(spacing: 18) {
                Picker("温度", selection: $preset.temperature) {
                    Text("默认").tag(nil as Double?)
                    ForEach(Self.temperatures, id: \.self) { Text($0.formatted()).tag(Optional($0)) }
                }
                Picker("最大输出", selection: $preset.maxOutputTokens) {
                    Text("默认").tag(nil as Int?)
                    ForEach(Self.tokenLimits, id: \.self) { Text("\($0) token").tag(Optional($0)) }
                }
                Picker("深度思考", selection: $preset.thinkingEffort) {
                    Text("关闭").tag(ThinkingEffort.off)
                    Text("低").tag(ThinkingEffort.low)
                    Text("中").tag(ThinkingEffort.medium)
                }
            }
            .fixedSize()
            Text("选「默认」时不向服务传该参数。温度越低译文越稳定；深度思考会明显变慢，只有部分模型支持。")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存") {
                    preset.name = preset.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    onSave(preset)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(preset.name.allSatisfy(\.isWhitespace))
            }
        }
        .padding(18)
        .frame(width: 540)
    }

    /// 标题右侧的变量按钮把变量追加到这一栏末尾。
    private func promptField(_ title: String, note: String, text: Binding<String>, height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Text(title)
                Text(note).font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer()
                ForEach(TranslationPreset.variables, id: \.name) { variable in
                    Button("+ \(variable.meaning)") { text.wrappedValue += variable.name }
                        .buttonStyle(.borderless)
                        .font(.system(size: 11))
                        .help("插入 \(variable.name)")
                }
            }
            TextEditor(text: text)
                .font(.system(size: 12, design: .monospaced))
                .scrollContentBackground(.hidden)
                .padding(5)
                .frame(height: height)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.primary.opacity(0.12)))
        }
    }
}
