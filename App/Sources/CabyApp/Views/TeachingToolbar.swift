import AppKit
import CabyCore
import SwiftUI

struct TeachingToolbar: View {
    let model: CabyModel
    let panelEvent: (TeachingPanelEvent) -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                toolbarTitle.fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 4)
                toolbarActions.fixedSize()
            }
            VStack(alignment: .leading, spacing: 6) {
                toolbarTitle
                HStack {
                    Spacer(minLength: 0)
                    toolbarActions.fixedSize()
                }
            }
        }
        .controlSize(.small)
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }

    private var toolbarTitle: some View {
        let pinned = model.settings.panelPinned
        return HStack(spacing: 7) {
            ToolbarIconButton(
                symbol: pinned ? "pin.fill" : "pin",
                active: pinned,
                help: pinned ? "取消钉住（⌘P）" : "钉住窗口（⌘P）",
                inPanel: true
            ) {
                panelEvent(.pin(!pinned))
            }
            .accessibilityAddTraits(pinned ? .isSelected : [])
            .keyboardShortcut("p", modifiers: .command)

            AppCapsuleButton { panelEvent(.collapse) }

            Text(model.page == .screenshot ? "截图教学" : model.page == .input ? "手动输入" : "Caby")
                .font(.system(size: 13.5, weight: .semibold))
                .fixedSize()
            if let language = model.session?.explanation?.detected.languageLabel {
                Text(language)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.055), in: Capsule())
                    .lineLimit(1)
            }
        }
    }

    private var toolbarActions: some View {
        HStack(spacing: 4) {
            if model.page == .result {
                let readsContext = model.settings.readsContext
                Button {
                    model.showsContext.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: readsContext ? "doc.text.fill" : "doc.text")
                            .font(.system(size: 11, weight: .medium))
                        Text(readsContext ? "上下文已开启" : "上下文关闭")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .foregroundStyle(readsContext ? Color.accentColor : Color.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        readsContext
                            ? Color.accentColor.opacity(colorScheme == .dark ? 0.18 : 0.11)
                            : Color.primary.opacity(colorScheme == .dark ? 0.07 : 0.045),
                        in: Capsule()
                    )
                }
                .buttonStyle(.plain)
                .panelTooltip(readsContext ? "上下文已开启" : "上下文关闭")
                .accessibilityLabel(readsContext ? "上下文已开启" : "上下文关闭")
                .popover(isPresented: Bindable(model).showsContext, arrowEdge: .bottom) { contextPanel }

                ToolbarIconButton(symbol: "translate", help: "翻译原文", inPanel: true, action: { panelEvent(.translateSource) })

                let service = model.activeProfile.map { "\($0.name) · \($0.modelID)" } ?? "设置教学服务"
                ToolbarMenuButton(symbol: "server.rack", help: service) {
                    ForEach(model.profiles) { profile in
                        Button {
                            model.updateSettingsFromPanel { $0.activeProfileID = profile.id }
                        } label: {
                            if profile.id == model.activeProfile?.id { Label(profile.name, systemImage: "checkmark") }
                            else { Text(profile.name) }
                        }
                    }
                    Button("服务设置…") { panelEvent(.serviceSettings) }
                }

                ToolbarIconButton(
                    symbol: "sidebar.right",
                    active: model.settings.showsTopicsInSidebar,
                    help: model.settings.showsTopicsInSidebar ? "收起本次涉及知识点" : "整理本次涉及知识点",
                    inPanel: true
                ) {
                    model.updateSettingsFromPanel { $0.showsTopicsInSidebar.toggle() }
                }
                .accessibilityLabel(model.settings.showsTopicsInSidebar ? "收起本次涉及知识点" : "整理本次涉及知识点")
                .accessibilityAddTraits(model.settings.showsTopicsInSidebar ? .isSelected : [])
            }
            ToolbarIconButton(symbol: "xmark", help: "关闭浮窗（⌘W）", inPanel: true, action: { panelEvent(.close) })
                .keyboardShortcut(.cancelAction)
        }
    }

    private var contextPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle("读取完整上下文", isOn: Binding(get: { model.settings.readsContext }, set: { enabled in
                model.updateSettingsFromPanel { $0.readsContext = enabled }
            }))
            .toggleStyle(.switch)
            let reading = model.settings.readsContext && model.isGeneratingTeaching
            Text(model.session?.context?.label ?? (reading ? "正在读取上下文…" : "当前未读取上下文"))
                .font(.caption).foregroundStyle(.secondary)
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
