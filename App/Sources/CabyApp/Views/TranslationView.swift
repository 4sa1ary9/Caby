import CabyCore
import SwiftUI

struct TranslationView: View {
    let model: TranslationModel
    let toggleInput: () -> Void
    let close: () -> Void
    let openSettings: (SettingsView.Page) -> Void
    let resize: (CGFloat) -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 0) {
            TranslationToolbar(model: model, toggleInput: toggleInput, close: close, openSettings: openSettings)
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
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
                        TeachingFeedback(message: error)
                    } else if model.uncertain {
                        TeachingFeedback(message: "部分文字识别置信度较低，请核对原文。")
                    }
                    if model.showsLanguageBar { languageBar }
                    if let notice = model.recognitionNotice { TeachingFeedback(message: notice) }
                    if let error = model.errorMessage { TeachingFeedback(message: error) }
                    if model.lanes.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            TeachingFeedback(message: "请先添加一个服务，再在翻译设置中选择用于翻译的服务。")
                            Button("服务设置…") { openSettings(.services) }.controlSize(.small)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .panelCardSurface()
                    } else {
                        ForEach(model.lanes) { lane in
                            TranslationServiceCard(model: model, lane: lane, openSettings: openSettings)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.top, 6)
                .padding(.bottom, 10)
                .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) + TeachingPanelLayout.toolbarHeight }
                    action: { resize($0) }
            }
        }
        .background(AppPalette.panel(for: colorScheme))
        .environment(\.readingSize, model.readingSize)
        .onChange(of: model.translationProfiles) { _, _ in model.syncProfiles() }
        .onChange(of: model.lanes.filter(model.isCollapsed).map(\.id)) { _, _ in model.syncProfiles() }
        .onChange(of: model.target) { _, target in
            if let submission = model.submission, submission.target != target { model.retry() }
        }
        .task(id: model.copiedID) {
            guard model.copiedID != nil, (try? await Task.sleep(for: .seconds(2))) != nil else { return }
            model.copiedID = nil
        }
    }

    /// 与「翻译」按钮同一行，修改原文时浮窗高度不变。
    @ViewBuilder
    private var draftHint: some View {
        if model.draftChanged {
            Text("原文已修改")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .panelTooltip("按 ↩ 重新翻译")
        }
    }

    private var languageBar: some View {
        HStack(spacing: 5) {
            Text("自动检测").foregroundStyle(.secondary)
            Image(systemName: "arrow.right").foregroundStyle(.tertiary)
            TranslationTargetPicker(model: model)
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
}

struct TranslationTargetPicker: View {
    @Binding var selection: String?

    init(selection: Binding<String?>) { _selection = selection }

    init(model: TranslationModel) {
        self.init(selection: Binding(get: { model.target }, set: model.selectTarget))
    }

    var body: some View {
        Picker("目标语言", selection: $selection) {
            Text("自动").tag(nil as String?)
            ForEach(TranslationText.languages, id: \.self) { language in
                Text(language).tag(Optional(language))
            }
        }
        .labelsHidden()
    }
}
