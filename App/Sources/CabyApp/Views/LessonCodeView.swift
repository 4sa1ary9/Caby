import CabyCore
import Foundation
import SwiftUI

/// 原生苹果风格分段切换器，在非激活浮窗下也保持明快清晰的白色/浅透滑块层次。
@MainActor
struct SegmentedPillControl<Option: Hashable>: View {
    struct Item: Identifiable {
        let value: Option
        let title: String
        let systemImage: String?
        let help: String?

        var id: Option { value }

        init(_ title: String, value: Option, systemImage: String? = nil, help: String? = nil) {
            self.value = value
            self.title = title
            self.systemImage = systemImage
            self.help = help
        }
    }

    let items: [Item]
    let selection: Option
    let fillsWidth: Bool
    let compact: Bool
    let onSelect: (Option) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered: Option?

    init(
        items: [Item], selection: Option, fillsWidth: Bool = false, compact: Bool = false,
        onSelect: @escaping (Option) -> Void
    ) {
        self.items = items
        self.selection = selection
        self.fillsWidth = fillsWidth
        self.compact = compact
        self.onSelect = onSelect
    }

    var body: some View {
        let trackRadius: CGFloat = compact ? 7 : 8
        let thumbRadius: CGFloat = compact ? 5.5 : 6.5
        let trackShape = RoundedRectangle(cornerRadius: trackRadius, style: .continuous)
        let thumbShape = RoundedRectangle(cornerRadius: thumbRadius, style: .continuous)

        HStack(spacing: 2) {
            ForEach(items) { item in
                let isSelected = item.value == selection
                let isHovered = hovered == item.value && !isSelected
                Button {
                    guard item.value != selection else { return }
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                        onSelect(item.value)
                    }
                } label: {
                    HStack(spacing: 4) {
                        if let systemImage = item.systemImage {
                            Image(systemName: systemImage)
                                .font(.system(size: compact ? 10.5 : 11, weight: .medium))
                        }
                        Text(item.title)
                            .font(.system(size: compact ? 11.5 : 12, weight: isSelected ? .medium : .regular))
                            .lineLimit(1)
                    }
                    .foregroundStyle(isSelected ? Color.primary : Color.secondary.opacity(isHovered ? 0.95 : 0.85))
                    .padding(.horizontal, compact ? 8 : 11)
                    .padding(.vertical, compact ? 3.5 : 4.5)
                    .frame(maxWidth: fillsWidth ? .infinity : nil)
                    .background {
                        if isSelected {
                            thumbShape
                                .fill(colorScheme == .dark ? Color.white.opacity(0.16) : Color.white)
                                .shadow(
                                    color: .black.opacity(colorScheme == .dark ? 0.22 : 0.08),
                                    radius: 1.5, y: 0.75
                                )
                                .overlay {
                                    thumbShape.strokeBorder(
                                        colorScheme == .dark ? Color.white.opacity(0.11) : Color.black.opacity(0.055),
                                        lineWidth: 0.5
                                    )
                                }
                        } else if isHovered {
                            thumbShape.fill(Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.04))
                        }
                    }
                    .contentShape(thumbShape)
                }
                .buttonStyle(.plain)
                .onHover { entered in
                    if entered { hovered = item.value }
                    else if hovered == item.value { hovered = nil }
                }
                .help(item.help ?? item.title)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(2.5)
        .background(Color.primary.opacity(colorScheme == .dark ? 0.085 : 0.055), in: trackShape)
        .overlay {
            trackShape.strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.07 : 0.045), lineWidth: 0.5)
                .allowsHitTesting(false)
        }
    }
}

@MainActor
struct LessonCodeView: View {
    let current: LessonCode.Snippet?
    let example: LessonCode.Example?
    let language: SnippetLanguage?

    private enum Page: String {
        case current = "当前代码"
        case example = "最小示例"
    }

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var page: Page? = .current

    private var hasBothPages: Bool { current != nil && example != nil }
    private var selectedPage: Page { hasBothPages ? (page ?? .current) : (current == nil ? .example : .current) }
    private var sourceLanguage: String? { language == .unknown ? nil : language?.rawValue }
    private var exampleLanguage: String? { example?.language ?? sourceLanguage }

    var body: some View {
        if current != nil || example != nil {
            let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
            VStack(alignment: .leading, spacing: 0) {
                header
                Divider().opacity(colorScheme == .dark ? 0.35 : 0.45)
                if let current, let example {
                    ScrollView(.horizontal) {
                        HStack(alignment: .top, spacing: 0) {
                            codePage(current.text, language: sourceLanguage)
                                .containerRelativeFrame(.horizontal)
                                .id(Page.current)
                            codePage(example.text, language: exampleLanguage)
                                .containerRelativeFrame(.horizontal)
                                .id(Page.example)
                        }
                        .scrollTargetLayout()
                    }
                    .scrollTargetBehavior(.paging)
                    .scrollPosition(id: $page)
                    .scrollIndicators(.hidden, axes: .horizontal)
                } else if let current {
                    codePage(current.text, language: sourceLanguage)
                } else if let example {
                    codePage(example.text, language: exampleLanguage)
                }
            }
            .background(
                colorScheme == .dark ? Color.black.opacity(0.24) : Color.primary.opacity(0.032),
                in: shape
            )
            .clipShape(shape)
            .overlay {
                shape.strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.09 : 0.07), lineWidth: 0.5)
                    .allowsHitTesting(false)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            if hasBothPages {
                SegmentedPillControl(
                    items: [
                        .init(Page.current.rawValue, value: Page.current, help: "查看当前代码中的对应片段"),
                        .init(Page.example.rawValue, value: Page.example, help: "查看最小语法示例")
                    ],
                    selection: selectedPage,
                    compact: true,
                    onSelect: select
                )
            } else {
                Text(selectedPage.rawValue)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)
            if let syntax = selectedPage == .current ? sourceLanguage : exampleLanguage {
                Text(syntax)
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
            if hasBothPages {
                HStack(spacing: 2) {
                    CodePageChevron(symbol: "chevron.left", disabled: selectedPage == .current, help: "显示当前代码") {
                        select(.current)
                    }
                    CodePageChevron(symbol: "chevron.right", disabled: selectedPage == .example, help: "显示最小示例") {
                        select(.example)
                    }
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6.5)
    }

    private func codePage(_ code: String, language: String?) -> some View {
        CodeHighlighting.text(code, language: language, colorScheme: colorScheme)
            .font(.system(size: 12, weight: .regular, design: .monospaced))
            .lineSpacing(3.5)
            .lineLimit(nil)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
    }

    private func select(_ target: Page) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
            page = target
        }
    }
}

private struct CodePageChevron: View {
    let symbol: String
    let disabled: Bool
    let help: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(disabled ? Color.secondary.opacity(0.32) : Color.secondary)
                .frame(width: 20, height: 20)
                .background(Color.primary.opacity(!disabled && isHovered ? 0.07 : 0), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .onHover { isHovered = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}
