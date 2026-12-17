import AppKit
import CabyCore
import SwiftUI

extension DeviceSettings.AppIcon {
    var title: String {
        switch self {
        case .cabbage: "白菜"
        case .purple: "紫甘蓝"
        case .night: "夜色"
        case .code: "代码"
        }
    }

    /// 由 Scripts/generate_icon.swift 在打包时生成。
    var image: NSImage? { Bundle.main.image(forResource: "AppIcon-\(rawValue)") }
}

extension DeviceSettings.MenuBarIcon {
    var title: String {
        switch self {
        case .cabbage: "白菜"
        case .solid: "实心"
        case .code: "代码"
        }
    }

    var image: NSImage? {
        if self == .code {
            return NSImage(systemSymbolName: "chevron.left.forwardslash.chevron.right", accessibilityDescription: "Caby")
        }
        let solid = self == .solid
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            Self.drawCabbage(solid: solid)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Caby"
        return image
    }

    /// 应用图标里的同一棵白菜（1024 画布坐标），缩放成 18pt 模板图：叶球加外叶，实心款把脸镂空。
    private static func drawCabbage(solid: Bool) {
        guard let context = NSGraphicsContext.current else { return }
        var transform = AffineTransform(translationByX: 9, byY: 9.2)
        transform.scale(15.0 / 560)
        transform.translate(x: -512, y: -500)
        func scaled(_ path: NSBezierPath, lineWidth: CGFloat = 1.4) -> NSBezierPath {
            path.transform(using: transform)
            path.lineWidth = lineWidth
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            return path
        }

        NSColor.black.set()
        let head = scaled(NSBezierPath(ovalIn: NSRect(x: 302, y: 318, width: 420, height: 412)))
        solid ? head.fill() : head.stroke()

        let leaves = NSBezierPath()
        leaves.move(to: NSPoint(x: 256, y: 604))
        leaves.curve(to: NSPoint(x: 512, y: 262), controlPoint1: NSPoint(x: 222, y: 420), controlPoint2: NSPoint(x: 340, y: 262))
        leaves.curve(to: NSPoint(x: 768, y: 604), controlPoint1: NSPoint(x: 684, y: 262), controlPoint2: NSPoint(x: 802, y: 420))
        leaves.curve(to: NSPoint(x: 512, y: 356), controlPoint1: NSPoint(x: 724, y: 474), controlPoint2: NSPoint(x: 622, y: 356))
        leaves.curve(to: NSPoint(x: 256, y: 604), controlPoint1: NSPoint(x: 402, y: 356), controlPoint2: NSPoint(x: 300, y: 474))
        leaves.close()
        let bowl = scaled(leaves)
        if solid {
            // 外叶与叶球之间留一道缝，否则两块实心连成一团。
            context.compositingOperation = .clear
            bowl.lineWidth = 3
            bowl.stroke()
            context.compositingOperation = .sourceOver
            bowl.lineWidth = 1.4
        }
        bowl.fill()
        bowl.stroke()

        if solid { context.compositingOperation = .clear }
        let lift: CGFloat = solid ? 40 : 0
        for x in [446.0, 578] {
            scaled(NSBezierPath(ovalIn: NSRect(x: x - 24, y: 520 + lift, width: 48, height: 56))).fill()
        }
        let smile = NSBezierPath()
        smile.move(to: NSPoint(x: 482, y: 478 + lift))
        smile.curve(to: NSPoint(x: 542, y: 478 + lift),
                    controlPoint1: NSPoint(x: 492, y: 446 + lift), controlPoint2: NSPoint(x: 532, y: 446 + lift))
        scaled(smile, lineWidth: 1.1).stroke()
        context.compositingOperation = .sourceOver
    }
}

/// 设置中的图标选择：一排可点选的图标块，选中项带强调色描边。
struct IconPicker<Option: Hashable, Preview: View>: View {
    let options: [Option]
    let selection: Option
    let title: (Option) -> String
    @ViewBuilder let preview: (Option) -> Preview
    let select: (Option) -> Void

    var body: some View {
        HStack(spacing: 8) {
            ForEach(options, id: \.self) { option in
                let selected = option == selection
                Button { select(option) } label: {
                    VStack(spacing: 3) {
                        preview(option)
                            .frame(width: 44, height: 44)
                            .overlay {
                                RoundedRectangle(cornerRadius: 10.5, style: .continuous)
                                    .strokeBorder(selected ? Color.accentColor : .clear, lineWidth: 2)
                                    .padding(1.5)
                            }
                        Text(title(option))
                            .font(.system(size: 10.5))
                            .foregroundStyle(selected ? .primary : .secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(title(option))
                .accessibilityLabel(title(option))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }
}
