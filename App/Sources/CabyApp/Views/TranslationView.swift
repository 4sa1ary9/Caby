import AppKit
import SwiftUI

struct TranslationView: View {
    private static let languages = [
        "简体中文", "繁體中文", "English", "日本語", "한국어", "Français", "Deutsch", "Español", "Русский"
    ]

    let model: TranslationModel
    let close: () -> Void
    let serviceSettings: () -> Void
    let explainSource: () -> Void
    let resize: (CGFloat) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var copied = false

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider().frame(height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    CodeEntry(text: Binding(get: { model.text }, set: model.edit),
                              forTranslation: true, onSubmit: model.translate)
                        .teachingCardSurface()
                    if let error = model.captureError {
                        feedback(error)
                    } else if model.uncertain {
                        feedback("部分文字识别置信度较低，请核对原文。")
                    }
                    languageBar
                    resultCard
                }
                .padding(12)
                .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) + 43 } action: { resize($0) }
            }
        }
        .background(AppPalette.panel(for: colorScheme))
        .onChange(of: model.result.isEmpty) { _, _ in copied = false }
        .task(id: copied) {
            guard copied, (try? await Task.sleep(for: .seconds(2))) != nil else { return }
            copied = false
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
            ToolbarIconButton(symbol: "chevron.left.forwardslash.chevron.right", help: "讲解代码",
                              inPanel: true, action: explainSource)
                .disabled(!model.text.contains { !$0.isWhitespace })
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
                ForEach(Self.languages, id: \.self) { language in
                    Text(language).tag(Optional(language))
                }
            }
            .labelsHidden()
            .fixedSize()
            Spacer()
            Button("翻译", action: model.translate)
                .buttonStyle(.borderedProminent)
                .disabled(!model.text.contains { !$0.isWhitespace })
                .panelTooltip("回车翻译，⇧↩ 换行，⌘R 重试")
        }
        .controlSize(.small)
        .font(.system(size: 12))
    }

    private var resultCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(model.resultProfileName ?? "未启用服务")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if model.isGenerating {
                    ProgressView().controlSize(.small).accessibilityLabel("翻译中")
                }
                Spacer(minLength: 0)
                FooterTextButton(
                    title: copied ? "已复制" : "复制", symbol: copied ? "checkmark" : "doc.on.doc",
                    tint: copied ? .accentColor : nil, disabled: model.result.isEmpty, help: "复制译文"
                ) {
                    NSPasteboard.general.clearContents()
                    copied = NSPasteboard.general.setString(model.result, forType: .string)
                }
                .fixedSize()
            }
            if let notice = model.recognitionNotice { feedback(notice) }
            if !model.result.isEmpty {
                Text(verbatim: model.result)
                    .font(.system(size: 14))
                    .lineSpacing(3)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let error = model.errorMessage {
                feedback(error)
                Button("重试", action: model.translate).controlSize(.small)
            }
            if model.profile == nil || model.needsSettings {
                if model.profile == nil { feedback("请先添加并启用一个翻译服务。") }
                Button("服务设置…", action: serviceSettings).controlSize(.small)
            }
        }
        .padding(12)
        .teachingCardSurface()
    }

    private func feedback(_ message: String) -> some View {
        Label(message, systemImage: "info.circle")
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
    }
}
