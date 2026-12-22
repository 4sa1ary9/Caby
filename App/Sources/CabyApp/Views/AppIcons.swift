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
        // 由 Scripts/generate_icon.swift 在打包时生成 1x 与 @2x 两份。
        let image = Bundle.main.image(forResource: "MenuBarIcon-\(rawValue)")
        image?.isTemplate = true
        image?.accessibilityDescription = "Caby"
        return image
    }
}

extension View {
    func choiceOutline(selected: Bool, idle: Color = .clear) -> some View {
        overlay {
            RoundedRectangle(cornerRadius: 10.5, style: .continuous)
                .strokeBorder(selected ? Color.accentColor : idle, lineWidth: selected ? 2 : 0.5)
                .padding(1.5)
        }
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
                            .choiceOutline(selected: selected)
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
