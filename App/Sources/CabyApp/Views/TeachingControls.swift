import AppKit
import CabyCore
import SwiftUI

struct AppCapsuleButton: View {
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button {
            isHovered = false
            action()
        } label: {
            Image(systemName: "chevron.left.forwardslash.chevron.right")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.accentColor.opacity(isHovered ? 0.62 : 1.0))
                .padding(.vertical, 3)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .panelTooltip("点击收起为悬浮胶囊") { isHovered = $0 }
        .accessibilityLabel("点击收起为悬浮胶囊")
    }
}

@MainActor
struct FloatingCapsuleView: View {
    let expand: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var iconHovered = false
    @State private var iconPressed = false

    var body: some View {
        let pill = Capsule()
        HStack(spacing: 7) {
            Image(systemName: "chevron.left.forwardslash.chevron.right")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.accentColor.opacity(iconPressed ? 0.45 : (iconHovered ? 0.62 : 1.0)))
                .padding(.vertical, 4)
                .padding(.horizontal, 2)
                .contentShape(Rectangle())
                .panelTooltip("点击展开教学窗口") { iconHovered = $0 }
                .overlay {
                    CapsuleDragArea(
                        onPressChange: { iconPressed = $0 },
                        onClick: {
                            iconHovered = false
                            expand()
                        }
                    )
                }
                .accessibilityLabel("点击展开教学窗口")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction(named: "展开") { expand() }

            Text("Caby")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(.primary)
                .fixedSize()
                .allowsHitTesting(false)
        }
        .padding(.leading, 11)
        .padding(.trailing, 13)
        .frame(height: 34)
        .fixedSize(horizontal: true, vertical: false)
        .background {
            ZStack {
                pill.fill(colorScheme == .dark ? Color(white: 0.16).opacity(0.92) : Color.white.opacity(0.94))
                    .allowsHitTesting(false)
                pill.fill(.ultraThinMaterial).opacity(0.45)
                    .allowsHitTesting(false)
                CapsuleDragArea()
            }
        }
        .overlay {
            pill.strokeBorder(
                colorScheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.10),
                lineWidth: 0.5
            )
            .allowsHitTesting(false)
        }
        .clipShape(pill)
    }
}

private struct CapsuleDragArea: NSViewRepresentable {
    var onPressChange: ((Bool) -> Void)? = nil
    var onClick: (() -> Void)? = nil

    func makeNSView(context: Context) -> DragView {
        let view = DragView()
        view.onPressChange = onPressChange
        view.onClick = onClick
        return view
    }

    func updateNSView(_ view: DragView, context: Context) {
        view.onPressChange = onPressChange
        view.onClick = onClick
    }

    final class DragView: NSView {
        var onPressChange: ((Bool) -> Void)?
        var onClick: (() -> Void)?

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }

        override func mouseDown(with event: NSEvent) {
            guard let window else { return }
            let startMouse = NSEvent.mouseLocation
            let startOrigin = window.frame.origin
            var dragged = false
            var lastEvent = event
            onPressChange?(true)
            defer { onPressChange?(false) }

            while let next = NSApp.nextEvent(
                matching: [.leftMouseDragged, .leftMouseUp],
                until: .distantFuture,
                inMode: .eventTracking,
                dequeue: true
            ) {
                lastEvent = next
                if next.type == .leftMouseDragged {
                    let current = NSEvent.mouseLocation
                    let dx = current.x - startMouse.x
                    let dy = current.y - startMouse.y
                    if !dragged, onClick == nil || hypot(dx, dy) > 3 {
                        dragged = true
                        onPressChange?(false)
                        PanelTooltipPresenter.shared.dismiss()
                    }
                    if dragged {
                        window.setFrameOrigin(NSPoint(x: startOrigin.x + dx, y: startOrigin.y + dy))
                    }
                } else {
                    break
                }
            }

            if !dragged, let onClick {
                let point = convert(lastEvent.locationInWindow, from: nil)
                if bounds.insetBy(dx: -4, dy: -4).contains(point) {
                    onClick()
                }
            }
        }
    }
}

struct FooterTextButton: View {
    let title: String
    let symbol: String?
    var tint: Color? = nil
    let disabled: Bool
    var help: String? = nil
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        Button(action: action) {
            HStack(spacing: 4) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 11, weight: .medium))
                }
                Text(title)
                    .font(.system(size: 12, weight: .medium))
            }
            .foregroundStyle(
                disabled
                    ? Color.secondary.opacity(colorScheme == .dark ? 0.85 : 0.4)
                    : (tint ?? (isHovered ? Color.primary : Color.secondary))
            )
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(
                !disabled && isHovered ? AppPalette.toolbarHover(for: colorScheme) : Color.clear,
                in: shape
            )
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .panelTooltip(help ?? "") { isHovered = $0 }
        .accessibilityHint(help ?? "")
    }
}

struct SidebarResizeHandle: NSViewRepresentable {
    let onDrag: (_ translation: CGFloat, _ ended: Bool) -> Void

    func makeNSView(context: Context) -> ResizeView { ResizeView() }

    func updateNSView(_ view: ResizeView, context: Context) { view.onDrag = onDrag }

    final class ResizeView: NSView {
        var onDrag: ((CGFloat, Bool) -> Void)?
        private var startX: CGFloat = 0

        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }

        override func mouseDown(with event: NSEvent) { startX = event.locationInWindow.x }

        override func mouseDragged(with event: NSEvent) { onDrag?(event.locationInWindow.x - startX, false) }

        override func mouseUp(with event: NSEvent) { onDrag?(event.locationInWindow.x - startX, true) }
    }
}

struct LessonActionButton: View {
    let symbol: String
    let title: String
    let hint: String
    let unavailable: Bool
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        ZStack {
            Button(action: action) {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(
                        unavailable
                            ? Color.secondary.opacity(colorScheme == .dark ? 0.85 : 0.38)
                            : (isHovered ? Color.primary : Color.secondary)
                    )
                    .frame(width: 24, height: 22)
                    .background(
                        Color.primary.opacity(!unavailable && isHovered ? (colorScheme == .dark ? 0.09 : 0.06) : 0),
                        in: shape
                    )
                    .contentShape(shape)
            }
            .buttonStyle(.plain)
            .disabled(unavailable)
            .accessibilityLabel(title)
            .accessibilityHint(hint == title ? "" : hint)
        }
        .contentShape(Rectangle())
        .panelTooltip(hint) { isHovered = $0 }
    }
}

private struct LessonWhitespaceWave: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let center = rect.midX
        let count = max(1, Int((rect.height / 28).rounded()))
        let step = rect.height / CGFloat(count)
        path.move(to: CGPoint(x: center, y: rect.minY))
        for index in 0..<count {
            let y = rect.minY + CGFloat(index) * step
            path.addCurve(
                to: CGPoint(x: center, y: y + step),
                control1: CGPoint(x: center + 9, y: y + step / 3),
                control2: CGPoint(x: center - 9, y: y + step * 2 / 3)
            )
        }
        return path
    }
}

struct LessonPageButton: View {
    let back: Bool
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if back { Image(systemName: "chevron.left").accessibilityHidden(true) }
                Text(back ? "上一张" : "下一张")
                if !back { Image(systemName: "chevron.right").accessibilityHidden(true) }
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(isEnabled ? Color.primary : Color.secondary.opacity(colorScheme == .dark ? 0.85 : 0.6))
            .padding(.horizontal, 11)
            .frame(minHeight: 28)
            .background(.primary.opacity(isEnabled && isHovered ? 0.08 : 0), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .panelTooltip(back ? "上一张（←）" : "下一张（→）") { isHovered = $0 }
        .fixedSize()
    }
}

struct LessonWhitespaceSpacer: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Spacer(minLength: 0)
            .frame(maxWidth: .infinity)
            .overlay {
                GeometryReader { space in
                    if space.size.height >= 48 {
                        let tint = Color.primary.opacity(colorScheme == .dark ? 0.18 : 0.13)
                        LessonWhitespaceWave()
                            .stroke(
                                LinearGradient(
                                    stops: [.init(color: .clear, location: 0), .init(color: tint, location: 0.2),
                                            .init(color: tint, location: 0.8), .init(color: .clear, location: 1)],
                                    startPoint: .top, endPoint: .bottom
                                ),
                                style: StrokeStyle(lineWidth: 1.25, lineCap: .round)
                            )
                            .frame(width: 22)
                            .padding(.vertical, 10)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
            .accessibilityHidden(true)
            .allowsHitTesting(false)
    }
}

struct SidebarTopicRow: View {
    let name: String
    let selection: MasteryRecord.State?
    let onSelect: (MasteryRecord.State) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 8) {
            Text(name)
                .font(.system(size: 12.5))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
                .panelTooltip(name)
            FamiliarityControls(topicName: name, selection: selection, onSelect: onSelect)
                .fixedSize()
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(
            Color.primary.opacity(isHovered ? (colorScheme == .dark ? 0.06 : 0.04) : 0),
            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
        )
        .onHover { isHovered = $0 }
    }
}

extension ResolvedMastery.State {
    var title: String {
        switch self {
        case .unknown: "未学"
        case .overrideUnmastered: "未掌握"
        case .understood: "已读懂"
        case .familiar: "已熟悉"
        case .directMastered: "已掌握"
        case .inherited: "继承掌握"
        case .synchronized: "同步掌握"
        }
    }

    func colors(for colorScheme: ColorScheme) -> (tint: Color, ink: Color) {
        switch self {
        case .unknown, .overrideUnmastered:
            (Color.primary.opacity(0.5), Color.secondary)
        case .understood:
            (AppPalette.blueTint(for: colorScheme), AppPalette.blueInk(for: colorScheme))
        case .familiar:
            (AppPalette.amberTint(for: colorScheme), AppPalette.amberInk(for: colorScheme))
        case .directMastered, .inherited, .synchronized:
            (AppPalette.greenTint(for: colorScheme), AppPalette.greenInk(for: colorScheme))
        }
    }
}

struct FamiliarityControls: View {
    let topicName: String
    let selection: MasteryRecord.State?
    let onSelect: (MasteryRecord.State) -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 4) {
            button(
                .understood,
                actionHelp: "标记为「已读懂」。看懂当前代码里的用法，下次仍保留完整讲解。",
                selectedHelp: "当前为「已读懂」。再次点击退回初始未学状态。"
            )
            button(
                .familiar,
                actionHelp: "标记为「已熟悉」。已有印象，下次遇到只做精简提示。",
                selectedHelp: "当前为「已熟悉」。再次点击退回「已读懂」，下次恢复完整讲解。"
            )
            button(
                .directMastered,
                actionHelp: "标记为「已掌握」。已完全掌握，以后跳过该知识点的语法教学。",
                selectedHelp: "当前为「已掌握」。再次点击退回「已熟悉」，下次恢复精简提示。"
            )
        }
    }

    private func button(
        _ mark: MasteryRecord.State,
        actionHelp: String, selectedHelp: String
    ) -> some View {
        let selected = selection == mark
        let (tint, ink) = mark.resolvedState.colors(for: colorScheme)
        return FamiliarityButton(
            title: mark.resolvedState.title, topicName: topicName, selected: selected, tint: tint, ink: ink,
            help: selected ? selectedHelp : actionHelp
        ) { onSelect(mark) }
    }
}

private struct FamiliarityButton: View {
    let title: String
    let topicName: String
    let selected: Bool
    let tint: Color
    let ink: Color
    let help: String
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    var body: some View {
        let fillOpacity: Double = colorScheme == .dark ? (isHovered ? 0.28 : 0.20) : (isHovered ? 0.19 : 0.13)
        let strokeOpacity: Double = colorScheme == .dark ? (isHovered ? 0.46 : 0.34) : (isHovered ? 0.36 : 0.26)
        let neutralOpacity: Double = colorScheme == .dark ? (isHovered ? 0.12 : 0.07) : (isHovered ? 0.085 : 0.045)
        return Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? ink : (isHovered ? Color.primary.opacity(0.85) : Color.secondary))
                .padding(.horizontal, 7.5)
                .padding(.vertical, 3.5)
                .background(selected ? tint.opacity(fillOpacity) : Color.primary.opacity(neutralOpacity), in: Capsule())
                .overlay {
                    if selected {
                        Capsule().strokeBorder(tint.opacity(strokeOpacity), lineWidth: 0.5)
                            .allowsHitTesting(false)
                    }
                }
        }
        .buttonStyle(.plain)
        .fixedSize()
        .panelTooltip(help) { isHovered = $0 }
        .accessibilityLabel("\(topicName)，\(title)")
        .accessibilityHint(help)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct TeachingFeedback: View {
    let message: String

    var body: some View {
        Label(message, systemImage: "info.circle")
            .font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
    }
}

struct TeachingSectionHeader<Controls: View>: View {
    let title: String
    @Binding var expanded: Bool
    @ViewBuilder let controls: Controls

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        return HStack(spacing: 8) {
            disclosure
            controls
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, minHeight: 39, alignment: .leading)
        .background {
            shape.fill(
                colorScheme == .dark
                    ? Color(white: 0.195).opacity(0.94)
                    : Color(white: 0.985).opacity(0.94)
            )
        }
        .overlay {
            shape.strokeBorder(
                colorScheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.065),
                lineWidth: 0.5
            )
            .allowsHitTesting(false)
        }
    }

    private var disclosure: some View {
        Button {
            expanded.toggle()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(expanded ? 90 : 0))
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: expanded)
                    .frame(width: 10)
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.primary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .panelTooltip((expanded ? "折叠" : "展开") + title)
        .accessibilityValue(expanded ? "已展开" : "已折叠")
    }
}
