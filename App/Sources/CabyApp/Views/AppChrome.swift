import CabyCore
import SwiftUI

enum AppPalette {
    static let codeShape = RoundedRectangle(cornerRadius: 9, style: .continuous)

    static func panel(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(white: 0.12).opacity(0.84) : Color(white: 0.955).opacity(0.86)
    }

    static func canvas(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(white: 0.125) : Color(white: 0.958)
    }

    static func card(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(white: 0.188) : Color.white
    }

    static func cardBorder(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.095) : Color.black.opacity(0.075)
    }

    static func chromeDivider(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.11) : Color.black.opacity(0.09)
    }

    static func secondaryColumn(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(white: 0.145) : Color(white: 0.942)
    }

    static func footerBar(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.025) : Color.white.opacity(0.55)
    }

    static func activeInk(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.45, green: 0.76, blue: 1.0) : Color.accentColor
    }

    static func blueTint(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.28, green: 0.63, blue: 1.0) : Color(red: 0.0, green: 0.48, blue: 1.0)
    }

    static func blueInk(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.56, green: 0.79, blue: 1.0) : Color(red: 0.0, green: 0.37, blue: 0.80)
    }

    static func greenTint(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.24, green: 0.82, blue: 0.44) : Color(red: 0.17, green: 0.72, blue: 0.35)
    }

    static func greenInk(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.48, green: 0.90, blue: 0.60) : Color(red: 0.10, green: 0.47, blue: 0.23)
    }

    static func amberTint(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 1.0, green: 0.65, blue: 0.16) : Color(red: 0.94, green: 0.54, blue: 0.02)
    }

    static func amberInk(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 1.0, green: 0.77, blue: 0.38) : Color(red: 0.66, green: 0.35, blue: 0.0)
    }

    static func redInk(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 1.0, green: 0.46, blue: 0.43) : Color(red: 0.76, green: 0.17, blue: 0.17)
    }

    static func toolbarHover(for scheme: ColorScheme) -> Color {
        Color.primary.opacity(scheme == .dark ? 0.09 : 0.06)
    }
}

private struct PanelCardSurface: ViewModifier {
    let selected: Bool
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                shape
                    .fill(colorScheme == .dark ? Color(white: 0.195) : Color.white)
                    .shadow(
                        color: .black.opacity(colorScheme == .dark ? 0.24 : 0.045),
                        radius: colorScheme == .dark ? 4 : 5,
                        y: 1.5
                    )
            }
            .overlay {
                shape.strokeBorder(
                    selected
                        ? Color.accentColor.opacity(0.6)
                        : AppPalette.cardBorder(for: colorScheme),
                    lineWidth: selected ? 1 : 0.5
                )
                .allowsHitTesting(false)
            }
    }
}

extension View {
    func panelCardSurface(selected: Bool = false) -> some View {
        modifier(PanelCardSurface(selected: selected))
    }

    func codeSurface(for scheme: ColorScheme, shape: RoundedRectangle = AppPalette.codeShape) -> some View {
        background(scheme == .dark ? Color.black.opacity(0.24) : Color.primary.opacity(0.032), in: shape)
            .overlay {
                shape.strokeBorder(Color.primary.opacity(scheme == .dark ? 0.09 : 0.07), lineWidth: 0.5)
                    .allowsHitTesting(false)
            }
    }
}

struct PanelToolbar<Content: View>: View {
    let pinned: Bool
    let togglePin: () -> Void
    let close: () -> Void
    @ViewBuilder let content: Content
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 4) {
            ToolbarIconButton(symbol: pinned ? "pin.fill" : "pin", active: pinned,
                              help: pinned ? "取消钉住（⌘P）" : "钉住窗口（⌘P）", inPanel: true, action: togglePin)
                .accessibilityAddTraits(pinned ? .isSelected : [])
                .keyboardShortcut("p", modifiers: .command)
            content
            ToolbarIconButton(symbol: "xmark", help: "关闭浮窗（⌘W）", inPanel: true, action: close)
                .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 10)
        .frame(height: TeachingPanelLayout.toolbarHeight)
        .overlay(alignment: .bottom) { Divider().opacity(colorScheme == .dark ? 0.45 : 0.65) }
    }
}

struct CollapsiblePanelCard<Header: View, Content: View>: View {
    let expanded: Bool
    @ViewBuilder let header: Header
    @ViewBuilder let content: () -> Content
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 0) {
            header.frame(height: 30)
            if expanded {
                Divider().opacity(colorScheme == .dark ? 0.28 : 0.42)
                content()
            }
        }
        .panelCardSurface()
    }
}

struct SlowResponseHint: View {
    let since: Date
    var forTranslation = false

    var body: some View {
        let deadline = since.addingTimeInterval(8)
        TimelineView(.explicit([since, deadline])) { context in
            if forTranslation {
                Text(context.date >= deadline ? "响应较慢，可继续等待或停止" : "正在翻译…")
            } else if context.date >= deadline {
                Text("响应较慢，可继续等待或取消")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .padding(.top, 4)
            }
        }
        .id(since)
    }
}

struct ToolbarIconButton: View {
    let symbol: String
    var active = false
    let help: String
    var inPanel = false
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        let ink = active ? AppPalette.activeInk(for: colorScheme) : (isHovered ? Color.primary : Color.secondary)
        let background = active
            ? Color.accentColor.opacity(colorScheme == .dark ? 0.24 : 0.11)
            : (isEnabled && isHovered ? AppPalette.toolbarHover(for: colorScheme) : .clear)
        return Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: inPanel ? 12.5 : 12, weight: .medium))
                .foregroundStyle(isEnabled ? ink : Color.secondary.opacity(colorScheme == .dark ? 0.85 : (inPanel ? 0.4 : 0.38)))
                .frame(width: 24, height: 24)
                .background(background, in: shape)
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .modifier(ToolbarTooltip(help: help, inPanel: inPanel, isHovered: $isHovered))
    }
}

struct ColumnSearchField: View {
    let prompt: String
    @Binding var query: String
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            TextField(prompt, text: $query)
                .textFieldStyle(.plain)
                .accessibilityLabel(prompt)
                .font(.system(size: 12))
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.tertiary)
                .help("清除搜索")
                .accessibilityLabel("清除搜索")
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 24)
        .background(
            Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.055),
            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
        )
    }
}

struct CopyTextButton: View {
    let text: String
    let help: String
    var inPanel = false
    var showsTitle = false
    @State private var copied = false

    private func copy() {
        NSPasteboard.general.clearContents()
        copied = NSPasteboard.general.setString(text, forType: .string)
    }

    var body: some View {
        let symbol = copied ? "checkmark" : "doc.on.doc"
        Group {
            if showsTitle {
                Button(copied ? "已复制" : help, systemImage: symbol, action: copy)
            } else {
                ToolbarIconButton(symbol: symbol, active: copied, help: copied ? "已复制" : help, inPanel: inPanel, action: copy)
                    .accessibilityLabel(copied ? "已复制" : help)
            }
        }
        .task(id: copied) {
            guard copied, (try? await Task.sleep(for: .seconds(2))) != nil else { return }
            copied = false
        }
    }
}

/// 顶栏和卡片表头里的文字菜单。系统无边框菜单只会截断末尾，自绘标签让长名称保留首尾。
struct PanelTextMenu<Items: View>: View {
    let title: String
    @ViewBuilder let items: Items

    var body: some View {
        Menu {
            items
        } label: {
            HStack(spacing: 4) {
                Text(verbatim: title)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .bold))
                    .accessibilityHidden(true)
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 4)
            .frame(height: 24)
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
    }
}

struct ToolbarMenuButton<Items: View>: View {
    let symbol: String
    let help: String
    var inPanel = true
    @ViewBuilder let items: Items

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    var body: some View {
        Menu {
            items
        } label: {
            Image(systemName: symbol)
                .accessibilityLabel(help)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(isHovered ? Color.primary : Color.secondary)
                .frame(width: 24, height: 24)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .background(
            isHovered ? AppPalette.toolbarHover(for: colorScheme) : .clear,
            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
        )
        .modifier(ToolbarTooltip(help: help, inPanel: inPanel, isHovered: $isHovered))
    }
}

/// 浮窗内用自绘提示（非激活面板收不到系统 tooltip），普通窗口用系统 `.help`。
private struct ToolbarTooltip: ViewModifier {
    let help: String
    let inPanel: Bool
    @Binding var isHovered: Bool

    func body(content: Content) -> some View {
        Group {
            if inPanel {
                content.panelTooltip(help) { isHovered = $0 }
            } else {
                content.onHover { isHovered = $0 }.help(help)
            }
        }
        .accessibilityLabel(help)
    }
}

enum SettingsStatusTone {
    case neutral, success, error
}

struct SettingsPageScroll<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 17) {
                content
            }
            .padding(.horizontal, 22)
            .padding(.top, 16)
            .padding(.bottom, 20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct SettingsSection<Content: View>: View {
    let title: String?
    let footer: String?
    @ViewBuilder let content: Content

    @Environment(\.colorScheme) private var colorScheme

    init(_ title: String? = nil, footer: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.footer = footer
        self.content = content()
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        VStack(alignment: .leading, spacing: 7) {
            if let title {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.leading, 4)
            }
            VStack(alignment: .leading, spacing: 0) {
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                shape
                    .fill(AppPalette.card(for: colorScheme))
                    .shadow(
                        color: .black.opacity(colorScheme == .dark ? 0.22 : 0.035),
                        radius: colorScheme == .dark ? 4 : 3.5,
                        y: 1.25
                    )
            }
            .overlay {
                shape.strokeBorder(AppPalette.cardBorder(for: colorScheme), lineWidth: 0.5)
                    .allowsHitTesting(false)
            }
            if let footer {
                Text(footer)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
            }
        }
    }
}

struct SettingsRow<Trailing: View>: View {
    let title: String
    let subtitle: String?
    @ViewBuilder let trailing: Trailing

    init(_ title: String, subtitle: String? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 2.5) {
                Text(title)
                    .font(.system(size: 13))
                    .foregroundStyle(.primary)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 10)
            trailing
        }
        .padding(.horizontal, 14)
        .padding(.vertical, subtitle == nil ? 9.5 : 10)
        .frame(minHeight: 40)
    }
}

/// 设置页中栏列表行的背景：选中时为浮起的卡片，悬停时为浅灰。
struct SettingsColumnRowBackground: View {
    let isSelected: Bool
    let isHovered: Bool

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8.5, style: .continuous)
        if isSelected {
            shape
                .fill(colorScheme == .dark ? Color.white.opacity(0.11) : Color.white)
                .shadow(color: .black.opacity(colorScheme == .dark ? 0.18 : 0.055), radius: 2, y: 0.75)
                .overlay {
                    shape.strokeBorder(
                        colorScheme == .dark ? Color.white.opacity(0.12) : Color.black.opacity(0.08),
                        lineWidth: 0.5
                    )
                }
        } else if isHovered {
            shape.fill(Color.primary.opacity(colorScheme == .dark ? 0.055 : 0.04))
        }
    }
}

struct SettingsCardDivider: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Divider()
            .opacity(colorScheme == .dark ? 0.36 : 0.52)
            .padding(.leading, 14)
    }
}

struct SettingsSemanticBadge: View {
    enum Tone { case green, amber }

    let text: String
    let symbol: String
    let tone: Tone

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let tint = tone == .green ? AppPalette.greenTint(for: colorScheme) : AppPalette.amberTint(for: colorScheme)
        let ink = tone == .green ? AppPalette.greenInk(for: colorScheme) : AppPalette.amberInk(for: colorScheme)
        HStack(spacing: 4.5) {
            Image(systemName: symbol)
                .font(.system(size: 10.5, weight: .semibold))
            Text(text)
                .font(.system(size: 11.5, weight: .medium))
                .lineLimit(1)
        }
        .foregroundStyle(ink)
        .padding(.horizontal, 8)
        .padding(.vertical, 3.5)
        .background(tint.opacity(colorScheme == .dark ? 0.20 : 0.13), in: Capsule())
        .overlay {
            Capsule()
                .strokeBorder(tint.opacity(colorScheme == .dark ? 0.34 : 0.25), lineWidth: 0.5)
                .allowsHitTesting(false)
        }
    }
}

struct SettingsStatusBanner: View {
    let text: String
    let symbol: String
    let tone: SettingsStatusTone

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        let ink: Color = switch tone {
        case .neutral: .secondary
        case .success: AppPalette.greenInk(for: colorScheme)
        case .error: AppPalette.redInk(for: colorScheme)
        }
        let fill: Color = switch tone {
        case .neutral: Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.04)
        case .success: AppPalette.greenTint(for: colorScheme).opacity(colorScheme == .dark ? 0.16 : 0.10)
        case .error: Color.red.opacity(colorScheme == .dark ? 0.16 : 0.08)
        }
        let stroke: Color = switch tone {
        case .neutral: Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.07)
        case .success: AppPalette.greenTint(for: colorScheme).opacity(colorScheme == .dark ? 0.30 : 0.22)
        case .error: Color.red.opacity(colorScheme == .dark ? 0.30 : 0.20)
        }

        HStack(alignment: .top, spacing: 7) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(ink)
                .padding(.top, 1.5)
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(tone == .neutral ? Color.secondary : ink)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8.5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(fill, in: shape)
        .overlay {
            shape.strokeBorder(stroke, lineWidth: 0.5).allowsHitTesting(false)
        }
    }
}

struct SettingsDestructiveButton: View {
    let title: String
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    init(_ title: String, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6.5, style: .continuous)
        Button(action: action) {
            Text(title)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(AppPalette.redInk(for: colorScheme))
                .padding(.horizontal, 11)
                .padding(.vertical, 4.5)
                .background(
                    Color.red.opacity(
                        isHovered
                            ? (colorScheme == .dark ? 0.22 : 0.13)
                            : (colorScheme == .dark ? 0.13 : 0.07)
                    ),
                    in: shape
                )
                .overlay {
                    shape.strokeBorder(
                        Color.red.opacity(colorScheme == .dark ? 0.30 : 0.22),
                        lineWidth: 0.5
                    )
                    .allowsHitTesting(false)
                }
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .fixedSize()
    }
}
