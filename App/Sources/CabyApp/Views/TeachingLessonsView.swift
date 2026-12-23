import AppKit
import CabyCore
import SwiftUI

struct TeachingLessonsView: View {
    private static let headerHeight: CGFloat = 26
    private static let headerSpacing: CGFloat = 8

    let model: CabyModel
    let viewportHeight: CGFloat
    @Binding var showsSyntaxLessons: Bool
    @Binding var collapsedLessonIDs: Set<String>
    let openQuestion: (String?) -> Void
    let locate: (String) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.readingSize) private var readingSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let lessons = model.session?.visibleLessons ?? []
        if !lessons.isEmpty {
            let isCards = model.settings.lessonLayout == .cards
            let cardIndex = isCards ? model.session?.navigation.cardIndex(in: lessons) : nil
            VStack(alignment: .leading, spacing: Self.headerSpacing) {
                TeachingSectionHeader(title: "语法教学", expanded: $showsSyntaxLessons) {
                    Spacer(minLength: 6)
                    if !isCards {
                        let allCollapsed = lessons.allSatisfy { collapsedLessonIDs.contains($0.id) }
                        ToolbarIconButton(
                            symbol: allCollapsed ? "rectangle.expand.vertical" : "rectangle.compress.vertical",
                            help: allCollapsed ? "展开所有知识点" : "折叠所有知识点",
                            inPanel: true
                        ) {
                            if allCollapsed { collapsedLessonIDs.removeAll() }
                            else { collapsedLessonIDs.formUnion(lessons.map(\.id)) }
                        }
                        .disabled(!showsSyntaxLessons)
                    }
                    SegmentedPillControl(
                        items: [
                            .init("逐卡", value: DeviceSettings.LessonLayout.cards, help: "逐张查看知识点，使用左右方向键翻页"),
                            .init("通览", value: DeviceSettings.LessonLayout.overview, help: "按顺序查看全部知识点")
                        ],
                        selection: model.settings.lessonLayout,
                        compact: true
                    ) { layout in
                        guard layout != model.settings.lessonLayout else { return }
                        model.updateSettingsFromPanel { $0.lessonLayout = layout }
                    }
                    .fixedSize()
                }
                .frame(height: Self.headerHeight)
                if showsSyntaxLessons {
                    if isCards, model.session?.navigation.showsCompletionCard == true {
                        lessonCompletionCard(deck: lessons, viewportHeight: viewportHeight)
                    } else if let index = cardIndex {
                        let lesson = lessons[index]
                        lessonCard(
                            lesson, index: index, mastery: model.resolvedMastery[lesson.id],
                            deck: lessons
                        )
                    } else {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(Array(lessons.enumerated()), id: \.element.id) { index, lesson in
                                lessonCard(lesson, index: index, mastery: model.resolvedMastery[lesson.id]).id(lesson.id)
                            }
                        }
                    }
                }
            }
        }
    }

    private static func deckCardHeight(viewportHeight: CGFloat) -> CGFloat {
        let insets = 2 * TeachingResultsView.verticalInset
        // 窗口过矮时仍给卡片标题、正文和翻页栏保留操作空间。
        let minimumCardHeight: CGFloat = 190
        return max(minimumCardHeight, viewportHeight - headerHeight - headerSpacing - insets)
    }

    private func lessonCompletionCard(deck: [Lesson], viewportHeight: CGFloat) -> some View {
        let deckCardHeight = Self.deckCardHeight(viewportHeight: viewportHeight)
        let greenTint = AppPalette.greenTint(for: colorScheme)
        let greenInk = AppPalette.greenInk(for: colorScheme)

        return VStack(spacing: 0) {
            VStack(spacing: 8) {
                Spacer(minLength: 0)
                ZStack {
                    Circle()
                        .fill(greenTint.opacity(colorScheme == .dark ? 0.20 : 0.13))
                        .overlay {
                            Circle().strokeBorder(greenTint.opacity(colorScheme == .dark ? 0.36 : 0.25), lineWidth: 0.5)
                        }
                    Image(systemName: "checkmark")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(greenInk)
                }
                .frame(width: 42, height: 42)
                .accessibilityHidden(true)

                VStack(spacing: 5) {
                    Text("已学完本次知识点")
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(.primary)
                    familiaritySummary(deck)
                    Text(
                        model.settings.showsTopicsInSidebar
                            ? "可在右侧侧边栏整理和调整本次涉及的知识点。"
                            : "点击右上角侧边栏，可整理本次涉及的知识点。"
                    )
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 340)
                }

                HStack(spacing: 8) {
                    if !model.settings.showsTopicsInSidebar {
                        Button {
                            model.updateSettingsFromPanel { $0.showsTopicsInSidebar = true }
                        } label: {
                            Label("整理本次知识点", systemImage: "sidebar.right")
                                .font(.system(size: 12, weight: .medium))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.regular)
                    }
                    if let first = deck.first {
                        Button {
                            model.showLessonCard(first.id)
                        } label: {
                            Label("回到第一张", systemImage: "arrow.counterclockwise")
                                .font(.system(size: 12, weight: .medium))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.regular)
                    }
                }
                .padding(.top, 2)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20)
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if deck.count > 1 { lessonPager(deck, index: nil) }
        }
        .frame(height: deckCardHeight)
        .panelCardSurface()
    }

    private func familiarity(_ lesson: Lesson) -> ResolvedMastery.State? {
        model.knowledge.selectedFamiliarity(model.resolvedMastery[lesson.id])?.resolvedState
    }

    @ViewBuilder
    private func familiaritySummary(_ lessons: [Lesson]) -> some View {
        let marks = lessons.compactMap(familiarity)
        let states: [ResolvedMastery.State] = [.directMastered, .familiar, .understood]
        let counts = states.map { state in (state, marks.filter { $0 == state }.count) }.filter { $0.1 > 0 }
        if !marks.isEmpty {
            HStack(spacing: 2) {
                ForEach(counts, id: \.0) { state, count in
                    Capsule().fill(state.colors(for: colorScheme).tint)
                        .frame(width: (220 - 2 * CGFloat(counts.count - 1)) * CGFloat(count) / CGFloat(marks.count))
                }
            }
            .frame(width: 220, height: 6)
            .padding(.top, 4)
            .accessibilityHidden(true)
        }
        Text(marks.isEmpty ? "本次尚未标记熟悉度" : counts.map { "\($0.0.title) \($0.1)" }.joined(separator: " · "))
            .font(.system(size: 11.5).monospacedDigit())
            .foregroundStyle(.secondary)
    }

    private func lessonCard(
        _ lesson: Lesson, index: Int, mastery: ResolvedMastery?,
        deck: [Lesson]? = nil
    ) -> some View {
        let selected = model.session?.navigation.selectedTopicIDs == [lesson.id]
        let canCollapse = deck == nil
        let collapsed = canCollapse && collapsedLessonIDs.contains(lesson.id)

        let header = responsiveRow {
            if canCollapse {
                Button {
                    if collapsed { collapsedLessonIDs.remove(lesson.id) }
                    else { collapsedLessonIDs.insert(lesson.id) }
                } label: {
                    lessonTitle(lesson, index: index, collapsed: collapsed, selected: selected)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .panelTooltip(collapsed ? "展开讲解" : "折叠讲解")
                .accessibilityValue(collapsed ? "已折叠" : "已展开")
            } else {
                lessonTitle(lesson, index: index, collapsed: nil, selected: selected)
            }
        } controls: {
            HStack(spacing: 5) {
                if let mastery {
                    FamiliarityControls(
                        topicName: model.topicName(lesson.id),
                        selection: model.knowledge.selectedFamiliarity(mastery)
                    ) { mark in
                        model.selectFamiliarity(mark, for: lesson.id, autoAdvance: model.settings.lessonLayout == .cards)
                    }
                }
                LessonActionButton(
                    symbol: "text.magnifyingglass", title: "定位代码",
                    hint: lesson.spans.isEmpty ? "未在原文中唯一匹配到该位置" : "定位代码",
                    unavailable: lesson.spans.isEmpty
                ) {
                    locate(lesson.id)
                }
                LessonActionButton(
                    symbol: "bubble.left", title: "追问此知识点",
                    hint: "追问此知识点", unavailable: model.isGenerating
                ) {
                    openQuestion(lesson.id)
                }
            }
        }
        .zIndex(2)

        let deckCardHeight = deck == nil ? nil : Self.deckCardHeight(viewportHeight: viewportHeight)
        return VStack(spacing: 0) {
            if let deck {
                header
                    .padding(.horizontal, 14)
                    .padding(.top, 12)
                    .padding(.bottom, 10)
                Divider().opacity(colorScheme == .dark ? 0.32 : 0.45)
                GeometryReader { bodyArea in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            VStack(alignment: .leading, spacing: 10) {
                                lessonDetails(lesson)
                            }
                            .padding(.horizontal, 14)
                            .padding(.top, 11)
                            .padding(.bottom, 12)
                            .frame(maxWidth: .infinity, alignment: .leading)

                            LessonWhitespaceSpacer()
                        }
                        .frame(minHeight: bodyArea.size.height)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .id(lesson.id)
                }
                .frame(maxHeight: .infinity)
                if deck.count > 1 { lessonPager(deck, index: index) }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    header
                    if !collapsed { lessonDetails(lesson) }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 13)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(height: deckCardHeight)
        .panelCardSurface(selected: selected)
    }

    private func lessonDetails(_ lesson: Lesson) -> some View {
        LessonDetails(
            lesson: lesson, source: model.session?.source.text ?? "", language: model.session?.explanation?.detected.language,
            complete: !model.isGeneratingTeaching || model.session?.result.completedSections.contains(.syntax) == true
        )
    }

    private func lessonTitle(_ lesson: Lesson, index: Int, collapsed: Bool?, selected: Bool) -> some View {
        HStack(spacing: 7) {
            if let collapsed {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(collapsed ? 0 : 90))
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: collapsed)
                    .frame(width: 10)
                    .accessibilityHidden(true)
            }
            Text(String(format: "%02d", index + 1))
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2.5)
                .background(
                    selected
                        ? Color.accentColor.opacity(colorScheme == .dark ? 0.18 : 0.11)
                        : Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.055),
                    in: RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                )
                .fixedSize()
            Text(lesson.title ?? model.topicName(lesson.id))
                .font(.system(size: 13.5 + readingSize.offset, weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            if lesson.depth == .brief {
                Text("速览")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05), in: Capsule())
                    .fixedSize()
            }
        }
    }

    @ViewBuilder
    private func lessonPager(_ lessons: [Lesson], index: Int?) -> some View {
        let isCompleted = index == nil
        HStack(spacing: lessons.count > 12 ? 1 : 2) {
            ForEach(lessons.indices, id: \.self) { position in
                let tint = familiarity(lessons[position])?.colors(for: colorScheme).tint
                Capsule().fill(position == index ? Color.accentColor : tint ?? Color.primary.opacity(0.24))
                    .opacity(isCompleted || position == index ? 1 : 0.5) // 「已读懂」与强调色相近，其余页减淡才能看出当前页。
            }
        }
        .frame(height: 3)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
        HStack(spacing: 8) {
            LessonPageButton(back: true) { _ = model.moveLessonCard(by: -1) }
                .disabled(!isCompleted && index == 0)
                .frame(maxWidth: .infinity, alignment: .leading)
            Menu {
                ForEach(Array(lessons.enumerated()), id: \.element.id) { position, lesson in
                    let suffix = familiarity(lesson).map { " · \($0.title)" } ?? ""
                    let title = "\(position + 1). \(lesson.title ?? model.topicName(lesson.id))\(suffix)"
                    Button { model.showLessonCard(lesson.id) } label: {
                        if position == index { Label(title, systemImage: "checkmark") }
                        else { Text(title) }
                    }
                }
            } label: {
                Text(isCompleted ? "已完成" : "\((index ?? 0) + 1) / \(lessons.count)")
                    .font(.caption.monospacedDigit().weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(.primary.opacity(0.05), in: Capsule())
                    .overlay { Capsule().strokeBorder(.primary.opacity(0.09), lineWidth: 0.5) }
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .panelTooltip("跳转到指定卡片")
            .accessibilityLabel(index.map { "第 \($0 + 1) 张，共 \(lessons.count) 张" } ?? "已完成全部 \(lessons.count) 张卡片")
            LessonPageButton(back: false) { _ = model.moveLessonCard(by: 1) }
                .disabled(isCompleted || index == lessons.count - 1)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }

    private func responsiveRow<Title: View, Controls: View>(
        @ViewBuilder title: () -> Title, @ViewBuilder controls: () -> Controls
    ) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                title().fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 6)
                controls().fixedSize()
            }
            VStack(alignment: .leading, spacing: 6) {
                title().fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer(minLength: 0)
                    controls().fixedSize()
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
