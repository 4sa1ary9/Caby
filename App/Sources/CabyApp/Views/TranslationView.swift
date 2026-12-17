import AppKit
import CabyCore
import SwiftUI

struct TranslationView: View {
    let model: TranslationModel
    let close: () -> Void
    let openSettings: (SettingsView.Page) -> Void
    let explainSource: () -> Void
    let resize: (CGFloat) -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider().frame(height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if model.showsInput {
                        CodeEntry(text: Binding(get: { model.text }, set: model.edit),
                                  forTranslation: true, onSubmit: model.translate)
                            .teachingCardSurface()
                    }
                    if let error = model.captureError {
                        feedback(error)
                    } else if model.uncertain {
                        feedback("部分文字识别置信度较低，请核对原文。")
                    }
                    if model.showsLanguageBar { languageBar }
                    if let notice = model.recognitionNotice { feedback(notice) }
                    if let error = model.errorMessage { feedback(error) }
                    if model.lanes.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            feedback("请先添加一个服务，再在翻译设置中选择用于翻译的服务。")
                            Button("服务设置…") { openSettings(.services) }.controlSize(.small)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .teachingCardSurface()
                    } else if let submission = model.submission {
                        ForEach(model.lanes) { lane in laneCard(lane, isMarkdown: submission.isMarkdown) }
                    }
                }
                .padding(12)
                .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) + 43 } action: { resize($0) }
            }
        }
        .background(AppPalette.panel(for: colorScheme))
        .task(id: model.copiedID) {
            guard model.copiedID != nil, (try? await Task.sleep(for: .seconds(2))) != nil else { return }
            model.copiedID = nil
        }
    }

    private var toolbar: some View {
        HStack(spacing: 7) {
            ToolbarIconButton(symbol: model.pinned ? "pin.fill" : "pin", active: model.pinned,
                              help: model.pinned ? "取消钉住（⌘P）" : "钉住窗口（⌘P）", inPanel: true) {
                model.pinned.toggle()
            }
            .accessibilityAddTraits(model.pinned ? .isSelected : [])
            Text(model.source.rawValue).font(.system(size: 13.5, weight: .semibold))
            Spacer()
            ToolbarIconButton(symbol: "character.cursor.ibeam", active: model.showsInput,
                              help: model.showsInput ? "隐藏原文框（⌘I）" : "显示原文框（⌘I）", inPanel: true) {
                model.showsInput.toggle()
            }
            .accessibilityAddTraits(model.showsInput ? .isSelected : [])
            ToolbarMenuButton(symbol: "server.rack", help: "翻译服务") {
                let ids = model.translationProfiles.map(\.id)
                ForEach(model.profiles) { profile in
                    let enabled = ids.contains(profile.id)
                    Button {
                        model.toggle(profile)
                    } label: {
                        if enabled { Label(profile.name, systemImage: "checkmark") } else { Text(profile.name) }
                    }
                    .disabled(enabled && ids.count == 1)
                }
                Divider()
                Button("翻译设置…") { openSettings(.translation) }
            }
            ToolbarIconButton(symbol: "chevron.left.forwardslash.chevron.right", help: "讲解代码",
                              inPanel: true, action: explainSource)
                .disabled(!model.hasText)
            ToolbarIconButton(symbol: "xmark", help: "关闭浮窗（⌘W）", inPanel: true, action: close)
        }
        .padding(.horizontal, 12)
        .frame(height: 42)
    }

    private var languageBar: some View {
        HStack(spacing: 8) {
            Text("自动检测").foregroundStyle(.secondary)
            Image(systemName: "arrow.right").foregroundStyle(.tertiary)
            Picker("目标语言", selection: Binding(get: { model.target }, set: model.selectTarget)) {
                Text("自动").tag(nil as String?)
                ForEach(TranslationText.languages, id: \.self) { language in
                    Text(language).tag(Optional(language))
                }
            }
            .labelsHidden()
            .fixedSize()
            Spacer()
            Button("翻译", action: model.translate)
                .buttonStyle(.borderedProminent)
                .disabled(!model.hasText)
                .panelTooltip("回车翻译，⇧↩ 换行，⌘R 重试")
        }
        .controlSize(.small)
        .font(.system(size: 12))
    }

    private func laneCard(_ lane: TranslationModel.Lane, isMarkdown: Bool) -> some View {
        let collapsed = model.isCollapsed(lane)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Button { model.toggleCollapsed(lane) } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.tertiary)
                            .rotationEffect(.degrees(collapsed ? 0 : 90))
                        Text(lane.profile.name)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                        if !lane.profile.modelID.isEmpty {
                            Text(lane.profile.modelID)
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .lineLimit(1)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .panelTooltip(collapsed ? "展开并翻译" : "折叠，之后不再自动翻译")
                .accessibilityLabel("\(lane.profile.name)，\(collapsed ? "已折叠" : "已展开")")
                presetMenu(lane)
                if lane.isGenerating {
                    ProgressView().controlSize(.small).accessibilityLabel("翻译中")
                }
                Spacer(minLength: 0)
                if !collapsed {
                    let copied = model.copiedID == lane.id
                    FooterTextButton(
                        title: copied ? "已复制" : "复制", symbol: copied ? "checkmark" : "doc.on.doc",
                        tint: copied ? .accentColor : nil, disabled: lane.result.isEmpty, help: "复制译文"
                    ) {
                        model.copy(lane)
                    }
                    .fixedSize()
                }
            }
            if !collapsed {
                if !lane.result.isEmpty {
                    if isMarkdown {
                        LessonMarkdown(content: lane.result, language: nil)
                    } else {
                        Text(verbatim: lane.result)
                            .font(.system(size: 14))
                            .lineSpacing(3)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if let error = lane.errorMessage {
                    feedback(error)
                    HStack(spacing: 8) {
                        Button("重试") { model.retry(lane) }
                        if lane.needsSettings { Button("服务设置…") { openSettings(.services) } }
                    }
                    .controlSize(.small)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, collapsed ? 9 : 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .teachingCardSurface()
    }

    private func presetMenu(_ lane: TranslationModel.Lane) -> some View {
        let current = model.preset(of: lane)
        return Menu {
            ForEach(model.presets) { preset in
                Button { model.select(preset, for: lane) } label: {
                    if preset.id == current.id { Label(preset.name, systemImage: "checkmark") } else { Text(preset.name) }
                }
            }
            Divider()
            Button("翻译预设设置…") { openSettings(.translation) }
        } label: {
            Text(current.name)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.visible)
        .fixedSize()
        .panelTooltip("切换翻译预设")
        .accessibilityLabel("翻译预设：\(current.name)")
    }

    private func feedback(_ message: String) -> some View {
        Label(message, systemImage: "info.circle")
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
    }
}
