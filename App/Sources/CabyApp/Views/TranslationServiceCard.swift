import CabyCore
import SwiftUI

struct TranslationServiceCard: View {
    let model: TranslationModel
    let lane: TranslationModel.Lane
    let openSettings: (SettingsView.Page) -> Void

    var body: some View {
        let collapsed = model.isCollapsed(lane)
        if model.lanes.count == 1 {
            if collapsed {
                Button { model.toggleCollapsed(lane) } label: {
                    Label("展开并翻译", systemImage: "chevron.right")
                        .font(.system(size: 12, weight: .medium))
                        .frame(maxWidth: .infinity, minHeight: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .panelCardSurface()
            } else if let submission = model.submission {
                result(isMarkdown: submission.isMarkdown, copySpace: CGSize(width: 24, height: 18))
                    .overlay(alignment: .topTrailing) {
                        if !lane.result.isEmpty { copyButton.padding(6) }
                    }
                    .panelCardSurface()
            }
        } else {
            CollapsiblePanelCard(expanded: !collapsed && model.submission != nil) {
                HStack(spacing: 4) {
                    ToolbarIconButton(symbol: collapsed ? "chevron.right" : "chevron.down",
                                      help: collapsed ? "展开并翻译" : "折叠，之后不再自动翻译", inPanel: true) {
                        model.toggleCollapsed(lane)
                    }
                    .accessibilityValue(collapsed ? "已折叠" : "已展开")
                    TranslationServiceControls(model: model, lane: lane, openSettings: openSettings)
                    copyButton.disabled(lane.result.isEmpty || collapsed)
                }
                .padding(.horizontal, 6)
            } content: {
                if let submission = model.submission {
                    result(isMarkdown: submission.isMarkdown, copySpace: .zero)
                }
            }
        }
    }

    private var copyButton: some View {
        let copied = model.copyFeedback.matches(lane.result, for: lane.id)
        return ToolbarIconButton(symbol: copied ? "checkmark" : "doc.on.doc", active: copied,
                                 help: copied ? "已复制" : "复制译文", inPanel: true) { model.copy(lane) }
    }

    private func result(isMarkdown: Bool, copySpace: CGSize) -> some View {
        let size = 14 + model.readingSize.offset
        return VStack(alignment: .leading, spacing: 8) {
            if !lane.result.isEmpty {
                Group {
                    if isMarkdown {
                        LessonMarkdown(content: lane.result, language: nil, topRightExclusion: copySpace)
                    } else {
                        NativeSelectableText(attributedText: .plainProse(lane.result, size: size),
                                             topRightExclusion: copySpace)
                    }
                }
                .opacity(model.draftChanged ? 0.55 : 1)
            } else if let since = lane.waitingSince {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini).accessibilityHidden(true)
                    SlowResponseHint(since: since, forTranslation: true)
                }
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
            } else if lane.failure == nil && !lane.isGenerating {
                if lane.canRetry {
                    Text("已停止").font(.callout).foregroundStyle(.secondary)
                } else {
                    Button("翻译本次原文") { model.retry(lane) }.controlSize(.small)
                }
            }
            if let error = lane.failure {
                TeachingFeedback(message: error.message)
                HStack(spacing: 8) {
                    Button("重试") { model.retry(lane) }
                    if error.needsSettings { Button("服务设置…") { openSettings(.services) } }
                }
                .controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, minHeight: size + 4, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }
}
