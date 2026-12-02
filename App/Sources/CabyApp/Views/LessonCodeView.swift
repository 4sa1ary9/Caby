import CabyCore
import Foundation
import SwiftUI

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
            let shape = RoundedRectangle(cornerRadius: 6)
            VStack(alignment: .leading, spacing: 0) {
                header
                if let current, let example {
                    ScrollView(.horizontal) {
                        HStack(alignment: .top, spacing: 0) {
                            codePage(current.text, language: sourceLanguage, highlights: current.highlightedRanges)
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
                    codePage(current.text, language: sourceLanguage, highlights: current.highlightedRanges)
                } else if let example {
                    codePage(example.text, language: exampleLanguage)
                }
            }
            .background(.quaternary.opacity(0.35), in: shape)
            .overlay { shape.strokeBorder(.quaternary, lineWidth: 0.5).allowsHitTesting(false) }
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            if hasBothPages {
                Picker("代码内容", selection: Binding(get: { selectedPage }, set: select)) {
                    Text(Page.current.rawValue).tag(Page.current)
                    Text(Page.example.rawValue).tag(Page.example)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .controlSize(.small)
                .fixedSize()
            } else {
                Text(selectedPage.rawValue).font(.caption.weight(.semibold))
            }

            Spacer(minLength: 0)
            if let syntax = selectedPage == .current ? sourceLanguage : exampleLanguage {
                Text(syntax)
                    .font(.system(.caption2, design: .monospaced, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            if hasBothPages {
                pageButton(.current, symbol: "chevron.left")
                pageButton(.example, symbol: "chevron.right")
            }
        }
        .padding([.horizontal, .top], 8)
    }

    private func codePage(_ code: String, language: String?, highlights: [NSRange] = []) -> some View {
        CodeHighlighting.text(code, language: language, colorScheme: colorScheme, highlightedRanges: highlights)
            .font(.system(.caption, design: .monospaced))
            .lineLimit(nil)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)
            .padding(8)
    }

    private func pageButton(_ target: Page, symbol: String) -> some View {
        Button { select(target) } label: {
            Image(systemName: symbol)
                .font(.caption2.weight(.semibold))
                .frame(width: 16, height: 18)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .disabled(selectedPage == target)
        .help("显示\(target.rawValue)")
        .accessibilityLabel("显示\(target.rawValue)")
    }

    private func select(_ target: Page) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
            page = target
        }
    }
}
