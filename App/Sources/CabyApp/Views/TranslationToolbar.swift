import CabyCore
import SwiftUI

struct TranslationToolbar: View {
    let model: TranslationModel
    let toggleInput: () -> Void
    let close: () -> Void
    let openSettings: (SettingsView.Page) -> Void

    var body: some View {
        PanelToolbar(pinned: model.pinned, togglePin: { model.pinned.toggle() }, close: close) {
            if model.lanes.count == 1, let lane = model.lanes.first {
                TranslationServiceControls(model: model, lane: lane, openSettings: openSettings)
            } else {
                Text(model.source.rawValue).font(.system(size: 13.5, weight: .semibold))
                Spacer(minLength: 0)
            }
            if model.canToggleInput {
                let source = model.source == .screenshot ? "截图" : model.source == .teaching ? "教学" : "划词"
                ToolbarIconButton(symbol: "text.quote", active: model.showsInput,
                                  help: "\(model.showsInput ? "隐藏" : "显示")\(source)原文（⌘I）",
                                  inPanel: true, action: toggleInput)
                    .accessibilityAddTraits(model.showsInput ? .isSelected : [])
            }
        }
    }
}

struct TranslationServiceControls: View {
    let model: TranslationModel
    let lane: TranslationModel.Lane
    let openSettings: (SettingsView.Page) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ViewThatFits(in: .horizontal) {
                serviceMenu.fixedSize()
                serviceMenu
            }
            .layoutPriority(1)
            presetMenu
            Spacer(minLength: 0)
            Group {
                if lane.isGenerating {
                    ToolbarIconButton(symbol: "stop.fill", help: "停止", inPanel: true) { model.stop(lane) }
                } else if lane.canRetry && !model.isCollapsed(lane) {
                    ToolbarIconButton(symbol: "arrow.clockwise", help: "重新翻译（⌘R）", inPanel: true) {
                        model.retry(lane)
                    }
                } else {
                    Color.clear.accessibilityHidden(true).allowsHitTesting(false)
                }
            }
            .frame(width: 24, height: 24)
        }
    }

    private var serviceMenu: some View {
        let available = model.profiles.filter { profile in !model.lanes.contains { $0.id == profile.id } }
        let name = lane.profile.shortModelName
        return PanelTextMenu(title: name) {
            Label(serviceTitle(lane.profile), systemImage: "checkmark")
            ForEach(available) { profile in
                Button(serviceTitle(profile)) { model.toggle(profile, replacing: lane) }
            }
            Divider()
            if !available.isEmpty {
                Menu("添加对照") {
                    ForEach(available) { profile in
                        Button(serviceTitle(profile)) { model.toggle(profile) }
                    }
                }
            }
            if model.lanes.count == 1 {
                Button(model.isCollapsed(lane) ? "展开并翻译" : "折叠") { model.toggleCollapsed(lane) }
            } else {
                Button("停用此服务") { model.toggle(lane.profile) }
            }
            Button("翻译设置…") { openSettings(.translation) }
        }
        .panelTooltip("\(name) · 切换翻译服务")
        .accessibilityLabel("切换翻译服务，当前为 \(name)")
    }

    private func serviceTitle(_ profile: APIProfile) -> String {
        let name = profile.shortModelName
        let duplicate = model.profiles.contains { $0.id != profile.id && $0.shortModelName == name }
        return duplicate ? "\(name) · \(profile.name)" : name
    }

    private var presetMenu: some View {
        let current = model.preset(of: lane)
        let hint = if let used = lane.submittedPreset, used != current {
            "本次使用「\(used.name)」，下次使用「\(current.name)」"
        } else { "切换翻译预设" }
        return PanelTextMenu(title: current.name) {
            ForEach(model.presets) { preset in
                Button { model.select(preset, for: lane) } label: {
                    if preset.id == current.id { Label(preset.name, systemImage: "checkmark") } else { Text(preset.name) }
                }
            }
            Divider()
            Button("翻译预设设置…") { openSettings(.translation) }
            if !model.showsLanguageBar {
                Divider()
                Menu("译为：\(model.target ?? "自动")") {
                    TranslationTargetPicker(model: model).pickerStyle(.inline)
                }
            }
        }
        .frame(maxWidth: 76)
        .fixedSize()
        .panelTooltip(hint)
        .accessibilityLabel("翻译预设：\(current.name)")
    }
}

extension APIProfile {
    var shortModelName: String {
        modelID.split(separator: "/").last.map(String.init) ?? "未设置模型"
    }
}
