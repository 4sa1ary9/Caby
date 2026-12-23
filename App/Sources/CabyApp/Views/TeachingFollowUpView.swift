import AppKit
import CabyCore
import SwiftUI

struct TeachingFollowUpHistory: View {
    let turns: [TeachingFollowUp.Turn]
    let language: String?
    @Environment(\.readingSize) private var readingSize

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(turns.indices, id: \.self) { index in
                let turn = turns[index]
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .top) {
                        Text(turn.question)
                            .font(.system(size: 12.5 + readingSize.offset, weight: .semibold))
                            .foregroundStyle(.primary)
                        Spacer(minLength: 0)
                        CopyTextButton(text: turn.answer, help: "复制回答", inPanel: true)
                            .opacity(turn.answer.isEmpty ? 0 : 1)
                            .disabled(turn.answer.isEmpty)
                            .accessibilityHidden(turn.answer.isEmpty)
                    }
                    if turn.answer.isEmpty {
                        Text("正在回答").font(.callout).foregroundStyle(.secondary)
                    } else {
                        LessonMarkdown(content: turn.answer, language: language)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .panelCardSurface()
            }
        }
    }
}

struct TeachingActionBar: View {
    let model: CabyModel
    let session: TeachingSession
    @Binding var followUpTopic: String?
    @FocusState.Binding var questionFocused: Bool
    let openQuestion: (String?) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.readingSize) private var readingSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if model.isAsking {
                if let id = followUpTopic {
                    HStack(spacing: 4) {
                        Image(systemName: "tag")
                            .font(.system(size: 10, weight: .medium))
                        Text(model.topicName(id))
                            .font(.system(size: 11, weight: .medium))
                        Button { followUpTopic = nil } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 9, weight: .semibold))
                        }
                        .buttonStyle(.plain)
                        .panelTooltip("切换为针对整段代码追问")
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.055), in: Capsule())
                }
                HStack(spacing: 8) {
                    let canSend = !model.isGenerating && model.question.contains { !$0.isWhitespace }
                    TextField("", text: Bindable(model).question, prompt: Text("输入本次代码的问题，按 ↩ 发送").foregroundColor(.secondary))
                        .accessibilityLabel("输入本次代码的问题，按 ↩ 发送")
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5 + readingSize.offset))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(
                            colorScheme == .dark ? Color.black.opacity(0.24) : Color.white.opacity(0.92),
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(
                                    questionFocused
                                        ? Color.accentColor.opacity(0.6)
                                        : Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.10),
                                    lineWidth: questionFocused ? 1 : 0.5
                                )
                                .allowsHitTesting(false)
                        }
                        .focused($questionFocused)
                        .onSubmit(submitQuestion)
                    Button("发送", action: submitQuestion)
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .foregroundColor(colorScheme == .dark && !canSend ? .white : nil)
                        .disabled(!canSend)
                }
            }
            HStack(spacing: 6) {
                FooterTextButton(
                    title: model.isAsking ? "收起追问" : "继续追问",
                    symbol: model.isAsking ? "chevron.down" : "bubble.left",
                    disabled: model.isGenerating
                ) {
                    if model.isAsking { model.isAsking = false }
                    else { openQuestion(model.question.isEmpty ? nil : followUpTopic) }
                }
                .fixedSize()
                if !model.showsServiceNotice {
                    FooterTextButton(
                        title: session.retryTitle(in: model.mode),
                        symbol: "arrow.clockwise",
                        disabled: model.isGenerating,
                        action: model.retry
                    )
                    .fixedSize()
                }
                Spacer(minLength: 8)
                if let message = model.noticeMessage {
                    TeachingNoticePill(
                        message: message,
                        title: model.showsServiceNotice ? session.retryTitle(in: model.mode) : "撤销",
                        action: model.performNoticeAction
                    )
                    .transition(.opacity)
                }
                if model.isGenerating {
                    HStack(spacing: 6) {
                        if model.noticeMessage == nil {
                            ProgressView().controlSize(.mini)
                            Text(model.pendingQuestion == nil ? "正在生成" : "正在回答")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                        }
                        FooterTextButton(title: "取消", symbol: nil, disabled: false) {
                            model.cancel()
                        }
                    }
                } else if model.noticeMessage == nil, !session.followups.isEmpty {
                    FooterTextButton(title: "清空追问", symbol: nil, disabled: false, action: model.clearFollowUps)
                }
            }
            .frame(height: TeachingPanelLayout.actionBarHeight)
            .lineLimit(1)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: model.noticeMessage)
        }
        .padding(.horizontal, 14)
        .padding(.top, model.isAsking ? 8 : 0)
        .background(Color.primary.opacity(colorScheme == .dark ? 0.025 : 0.018))
        .overlay(alignment: .top) { Divider().opacity(colorScheme == .dark ? 0.4 : 0.6) }
    }

    private func submitQuestion() {
        model.ask(model.question, topicID: followUpTopic)
    }
}

private struct TeachingNoticePill: View {
    let message: String
    let title: String
    let action: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 6) {
            Text(message)
                .truncationMode(.middle)
                .panelTooltip(message)
            Button(title, action: action)
                .buttonStyle(.plain)
                .foregroundStyle(AppPalette.activeInk(for: colorScheme))
                .fixedSize()
        }
        .font(.system(size: 11.5))
        .padding(.horizontal, 9)
        .padding(.vertical, 3.5)
        .background(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.055), in: Capsule())
        .overlay { Capsule().strokeBorder(AppPalette.cardBorder(for: colorScheme), lineWidth: 0.5) }
    }
}
