import AppKit
import CabyCore
import SwiftUI

struct TeachingToolbar: View {
    let model: CabyModel
    let panelEvent: (TeachingPanelEvent) -> Void

    var body: some View {
        PanelToolbar(pinned: model.settings.panelPinned,
                     togglePin: { panelEvent(.pin(!model.settings.panelPinned)) },
                     close: { panelEvent(.close) }) {
            AppCapsuleButton { panelEvent(.collapse) }.padding(.horizontal, 4)
            if model.page == .result {
                modeControl.layoutPriority(1)
                Spacer(minLength: 0)
                let readsContext = model.settings.readsContext
                ToolbarIconButton(symbol: readsContext ? "doc.text.fill" : "doc.text", active: readsContext,
                                  help: readsContext ? "上下文已开启" : "上下文关闭", inPanel: true) {
                    model.showsContext.toggle()
                }
                .accessibilityAddTraits(readsContext ? .isSelected : [])
                .popover(isPresented: Bindable(model).showsContext, arrowEdge: .bottom) { contextPanel }

                ToolbarIconButton(symbol: "translate", help: "翻译原文", inPanel: true) { panelEvent(.translateSource) }
                serviceMenu
                ToolbarIconButton(
                    symbol: "sidebar.right",
                    active: model.settings.showsTopicsInSidebar,
                    help: model.settings.showsTopicsInSidebar ? "收起本次涉及知识点" : "整理本次涉及知识点",
                    inPanel: true
                ) {
                    model.updateSettingsFromPanel { $0.showsTopicsInSidebar.toggle() }
                }
                .accessibilityAddTraits(model.settings.showsTopicsInSidebar ? .isSelected : [])
            } else {
                Text(model.page == .screenshot ? "截图教学" : "手动输入")
                    .font(.system(size: 13.5, weight: .semibold))
                Spacer()
            }
        }
        .controlSize(.small)
    }

    private var modeControl: some View {
        ViewThatFits(in: .horizontal) {
            SegmentedPillControl(
                items: TeachingMode.allCases.map { .init($0.displayName, value: $0) },
                selection: model.mode, compact: true, onSelect: model.selectMode
            )
            .fixedSize()
            PanelTextMenu(title: model.mode.displayName) {
                ForEach(TeachingMode.allCases, id: \.self) { mode in
                    Button { model.selectMode(mode) } label: {
                        if mode == model.mode { Label(mode.displayName, systemImage: "checkmark") }
                        else { Text(mode.displayName) }
                    }
                }
            }
            .fixedSize()
            .panelTooltip("切换教学模式")
            .accessibilityLabel("教学模式，\(model.mode.displayName)")
        }
        .frame(height: 26)
    }

    private var serviceMenu: some View {
        let service = model.activeProfile.map { "\($0.name) · \($0.modelID)" } ?? "设置教学服务"
        return ToolbarMenuButton(symbol: "server.rack", help: service) {
            ForEach(model.profiles) { profile in
                let title = "\(profile.name) · \(profile.modelID)"
                Button { model.selectTeachingService(profile) } label: {
                    if profile.id == model.activeProfile?.id { Label(title, systemImage: "checkmark") }
                    else { Text(title) }
                }
            }
            Button("服务设置…") { panelEvent(.serviceSettings) }
        }
    }

    private var contextPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle("读取完整上下文", isOn: Binding(get: { model.settings.readsContext }, set: { enabled in
                model.updateSettingsFromPanel { $0.readsContext = enabled }
            }))
            .toggleStyle(.switch)
            let reading = model.settings.readsContext && model.session?.supportsContext == true && model.isGeneratingTeaching
            Text(model.session?.context?.label ?? (reading ? "正在读取上下文…" : "当前未读取上下文"))
                .font(.caption).foregroundStyle(.secondary)
            if let session = model.session {
                if !session.supportsContext {
                    Text("手动输入与截图没有可读取的上下文")
                        .font(.caption).foregroundStyle(.secondary)
                } else if session.explanation != nil {
                    Text(session.followups.isEmpty && model.pendingQuestion == nil
                         ? "切换后会重新生成本次讲解" : "切换后会重新生成本次讲解，并清空追问")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if let context = model.session?.context?.prompt {
                if let title = context.fileOrWindowName {
                    Text(title).font(.caption.weight(.medium)).textSelection(.enabled)
                }
                if !context.text.isEmpty {
                    ScrollView {
                        Text(context.text).font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: 190)
                }
            }
        }
        .padding(14)
        .frame(width: 300)
    }
}
