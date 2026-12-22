import AppKit
import CabyCore
import SwiftUI

struct TeachingView: View {
    let model: CabyModel
    let panelEvent: (TeachingPanelEvent) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var followUpTopic: String?
    @FocusState private var questionFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            TeachingToolbar(model: model, panelEvent: panelEvent)
            Divider().opacity(colorScheme == .dark ? 0.45 : 0.65)
            if model.page == .result {
                results
            } else {
                entry
            }
        }
        .background(AppPalette.panel(for: colorScheme))
        .environment(\.readingSize, model.settings.readingSize)
        .onChange(of: model.settings.showsTopicsInSidebar) { _, _ in
            panelEvent(.reflow(enteringResult: false))
        }
        .onChange(of: model.page == .result) { _, isResult in
            panelEvent(.reflow(enteringResult: isResult))
        }
        .onChange(of: model.mode.sections.contains(.syntax)) { _, hasSyntax in
            if model.page == .result, hasSyntax, model.settings.lessonLayout == .cards {
                panelEvent(.reflow(enteringResult: true))
            }
        }
        .onChange(of: model.session?.explanation?.id) { _, _ in
            followUpTopic = nil
        }
    }

    private var entry: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        let canSubmit = model.input.contains { !$0.isWhitespace }
        return VStack(alignment: .leading, spacing: 11) {
            if model.page == .screenshot {
                Label(
                    model.screenshotUncertain ? "部分字符识别置信度较低，请检查缩进和符号。" : "核对识别文字后开始教学。",
                    systemImage: model.screenshotUncertain ? "exclamationmark.circle" : "text.viewfinder"
                )
                .font(.callout).foregroundStyle(.secondary)
            }
            if let error = model.failure { TeachingFeedback(message: error.message) }
            CodeEntry(text: Bindable(model).input, onSubmit: submitEntry)
                .frame(minHeight: 142)
                .background(
                    colorScheme == .dark ? Color.black.opacity(0.24) : Color.white.opacity(0.9),
                    in: shape
                )
                .overlay {
                    shape.strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.11 : 0.09), lineWidth: 0.5)
                        .allowsHitTesting(false)
                }
            HStack {
                Text("⌘⏎ 或 ⌃⏎ 开始教学")
                    .font(.system(size: 11))
                    .foregroundStyle(colorScheme == .dark ? .secondary : .tertiary)
                Spacer()
                Button("开始教学", action: submitEntry)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.regular)
                    .keyboardShortcut(.return, modifiers: .command)
                    .help("开始教学（⌘⏎ / ⌃⏎）")
                    .foregroundColor(colorScheme == .dark && !canSubmit ? .white : nil)
                    .disabled(!canSubmit)
            }
        }
        .padding(14)
        .onAppear { panelEvent(.inputAppeared) }
    }

    private func submitEntry() {
        guard model.page != .result, model.input.contains(where: { !$0.isWhitespace }) else { return }
        model.start(.init(text: model.input, origin: model.page == .screenshot ? .screenshot : .manual))
    }

    private var results: some View {
        GeometryReader { geometry in
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    SegmentedPillControl(
                        items: TeachingMode.allCases.map { .init($0.displayName, value: $0) },
                        selection: model.mode,
                        fillsWidth: true,
                        onSelect: model.selectMode
                    )
                    .padding(.horizontal, 14)
                    .frame(height: TeachingPanelLayout.barHeight)
                    Divider().opacity(colorScheme == .dark ? 0.4 : 0.6)
                    TeachingResultsView(model: model, panelEvent: panelEvent, openQuestion: openQuestion)
                    if let session = model.session, session.explanation != nil {
                        Divider().opacity(colorScheme == .dark ? 0.4 : 0.6)
                        TeachingActionBar(model: model, session: session, followUpTopic: $followUpTopic,
                                          questionFocused: $questionFocused, openQuestion: openQuestion)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                TeachingSidebar(model: model, windowWidth: geometry.size.width, panelEvent: panelEvent)
                    .id(model.session?.explanation?.id)
            }
        }
    }

    private func openQuestion(for id: String?) {
        followUpTopic = id
        model.isAsking = true
        panelEvent(.focus)
        questionFocused = true
    }
}
