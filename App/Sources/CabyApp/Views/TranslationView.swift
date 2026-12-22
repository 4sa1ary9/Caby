import AppKit
import CabyCore
import SwiftUI

struct TranslationView: View {
    let model: TranslationModel
    let close: () -> Void
    let openSettings: (SettingsView.Page) -> Void
    let resize: (CGFloat) -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider().frame(height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if model.showsInput {
                        VStack(alignment: .trailing, spacing: 0) {
                            CodeEntry(text: Binding(get: { model.text }, set: model.edit),
                                      forTranslation: true, onSubmit: model.translate)
                            if !model.showsLanguageBar {
                                HStack(spacing: 8) {
                                    draftHint
                                    Button("翻译 ↩", action: model.translate)
                                        .foregroundColor(colorScheme == .dark && !model.hasText ? .white : nil)
                                        .disabled(!model.hasText)
                                        .accessibilityLabel("翻译")
                                }
                                .controlSize(.small)
                                .padding([.horizontal, .bottom], 8)
                            }
                        }
                        .panelCardSurface()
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
                        .panelCardSurface()
                    } else {
                        ForEach(model.lanes) { lane in laneCard(lane) }
                    }
                }
                .padding([.horizontal, .bottom], 12)
                .padding(.top, 8)
                .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) + 43 } action: { resize($0) }
            }
        }
        .background(AppPalette.panel(for: colorScheme))
        .environment(\.readingSize, model.readingSize)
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
            let title = Text(model.source.rawValue).font(.system(size: 13.5, weight: .semibold))
            if model.canToggleInput {
                let action = model.showsInput ? "隐藏原文框" : "显示原文框"
                Button(action: model.toggleInput) {
                    HStack(spacing: 5) {
                        title
                        Image(systemName: model.showsInput ? "chevron.up" : "chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .frame(height: 24)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .panelTooltip("\(action)（⌘I）")
                .accessibilityLabel("\(model.source.rawValue)，\(action)")
            } else {
                title
            }
            Spacer()
            ToolbarIconButton(symbol: "xmark", help: "关闭浮窗（⌘W）", inPanel: true, action: close)
        }
        .padding(.horizontal, 12)
        .frame(height: 42)
    }

    /// 与「翻译」按钮同一行，修改原文时浮窗高度不变。
    @ViewBuilder
    private var draftHint: some View {
        if model.draftChanged {
            Button("原文已修改，按 ↩ 重新翻译", action: model.translate)
                .buttonStyle(.link)
                .font(.system(size: 11.5))
                .lineLimit(1)
                .disabled(!model.hasText)
        }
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
            Spacer(minLength: 0)
            draftHint
            Button("翻译", action: model.translate)
                .buttonStyle(.borderedProminent)
                .foregroundColor(colorScheme == .dark && !model.hasText ? .white : nil)
                .disabled(!model.hasText)
                .panelTooltip("回车翻译，⇧↩ 换行，⌘R 重试")
        }
        .controlSize(.small)
        .font(.system(size: 12))
    }

    private func laneCard(_ lane: TranslationModel.Lane) -> some View {
        let collapsed = model.isCollapsed(lane)
        return VStack(alignment: .leading, spacing: lane.waitingSince == nil ? 6 : 0) {
            HStack(spacing: 7) {
                Button { model.toggleCollapsed(lane) } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(collapsed ? 0 : 90))
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .panelTooltip(collapsed ? "展开并翻译" : "折叠，之后不再自动翻译")
                .accessibilityLabel("\(collapsed ? "展开" : "折叠") \(lane.profile.translationModelName)")
                ViewThatFits(in: .horizontal) {
                    serviceMenu(lane).fixedSize()
                    serviceMenu(lane)
                }
                presetMenu(lane)
                Spacer(minLength: 16)
                    .overlay(alignment: .trailing) {
                        if lane.isGenerating {
                            ProgressView().controlSize(.small).accessibilityLabel("翻译中")
                        }
                    }
            }
            if !collapsed, let submission = model.submission {
                if let since = lane.waitingSince {
                    SlowResponseHint(since: since)
                }
                if !lane.result.isEmpty || lane.failure != nil {
                    resultCard(lane, isMarkdown: submission.isMarkdown)
                }
            }
        }
    }

    private func resultCard(_ lane: TranslationModel.Lane, isMarkdown: Bool) -> some View {
        // 24 pt 按钮距卡片边缘 6 pt，正文内边距 12 pt，左侧再留 6 pt 间隔。
        let copySpace = CGSize(width: 24, height: 18)
        return VStack(alignment: .leading, spacing: 8) {
            if !lane.result.isEmpty {
                Group {
                    if isMarkdown {
                        LessonMarkdown(content: lane.result, language: nil, topRightExclusion: copySpace)
                    } else {
                        NativeSelectableText(attributedText: .plainProse(lane.result, size: 14 + model.readingSize.offset),
                                             topRightExclusion: copySpace)
                    }
                }
                .opacity(model.draftChanged ? 0.55 : 1)
            }
            if let error = lane.failure {
                feedback(error.message)
                HStack(spacing: 8) {
                    Button("重试") { model.retry(lane) }
                    if error.needsSettings { Button("服务设置…") { openSettings(.services) } }
                }
                .controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .overlay(alignment: .topTrailing) {
            if !lane.result.isEmpty {
                let copied = model.copiedID == lane.id
                ToolbarIconButton(symbol: copied ? "checkmark" : "doc.on.doc", active: copied,
                                  help: copied ? "已复制" : "复制译文", inPanel: true) {
                    model.copy(lane)
                }
                .background(AppPalette.card(for: colorScheme), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .padding(6)
            }
        }
        .panelCardSurface()
    }

    private func serviceMenu(_ lane: TranslationModel.Lane) -> some View {
        let available = model.profiles.filter { profile in !model.lanes.contains { $0.id == profile.id } }
        let name = lane.profile.translationModelName
        return Menu {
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
            if model.lanes.count > 1 {
                Button("停用此服务") { model.toggle(lane.profile) }
            }
            Button("翻译设置…") { openSettings(.translation) }
        } label: {
            Text(verbatim: name)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.visible)
        .lineLimit(1)
        .truncationMode(.middle)
        .panelTooltip("\(name) · 切换翻译服务")
        .accessibilityLabel("切换翻译服务，当前为 \(name)")
    }

    private func serviceTitle(_ profile: APIProfile) -> String {
        let name = profile.translationModelName
        let duplicate = model.profiles.contains { $0.id != profile.id && $0.translationModelName == name }
        return duplicate ? "\(name) · \(profile.name)" : name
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
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.visible)
        .lineLimit(1)
        .frame(maxWidth: 108)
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

private extension APIProfile {
    var translationModelName: String {
        modelID.split(separator: "/").last.map(String.init) ?? "未设置模型"
    }
}
