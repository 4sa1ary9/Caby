import AppKit
import CabyCore
import SwiftUI

struct TeachingSidebar: View {
    let model: CabyModel
    let windowWidth: CGFloat
    let panelEvent: (TeachingPanelEvent) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var showsLearned = false
    @State private var showsUnexpanded = false

    var body: some View {
        if model.settings.showsTopicsInSidebar {
            let width = model.panelLayout.displayedSidebarWidth(
                preferredWidth: CGFloat(model.settings.sidebarWidth), in: windowWidth
            )
            HStack(spacing: 0) {
                Divider()
                    .opacity(colorScheme == .dark ? 0.4 : 0.65)
                    .frame(width: TeachingPanelLayout.sidebarHandleWidth)
                    .overlay {
                        SidebarResizeHandle { translation, ended in
                            panelEvent(.sidebarDragged(translation: translation, ended: ended, windowWidth: windowWidth))
                        }
                    }
                content.frame(width: width)
            }
        }
    }

    private var content: some View {
        let showsSyntax = model.mode.sections.contains(.syntax)
        return VStack(spacing: 0) {
            HStack {
                Text("本次涉及知识点")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .frame(height: TeachingPanelLayout.barHeight)
            .overlay(alignment: .bottom) {
                Divider().opacity(colorScheme == .dark ? 0.4 : 0.6)
            }
            GeometryReader { sidebarArea in
                let topics = showsSyntax ? model.session?.result.topics : nil
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        VStack(alignment: .leading, spacing: 6) {
                            if let topics {
                                topicsContent(topics, mastery: model.resolvedMastery)
                            } else {
                                Text(showsSyntax ? "语法教学返回知识点后将在这里显示。" : "切换到包含语法教学的模式即可查看知识点。")
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(.secondary)
                                    .padding(.top, 4)
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 12)
                        .frame(maxWidth: .infinity, alignment: .leading)

                        if let topics, !topics.matchedIDs.isEmpty || model.session?.pendingDiscoveries.isEmpty == false {
                            LessonWhitespaceSpacer()
                        }
                    }
                    .frame(minHeight: sidebarArea.size.height, alignment: .top)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .background(Color.primary.opacity(colorScheme == .dark ? 0.025 : 0.022))
    }

    @ViewBuilder
    private func topicsContent(_ topics: TopicMatches, mastery: [String: ResolvedMastery]) -> some View {
        let learned = topics.matchedIDs.filter { model.session?.explanation?.teachingDepth(for: $0) == .skip }
        let unexpanded = model.session?.unexpandedTopicIDs(in: topics) ?? []
        let pending = model.session?.pendingDiscoveries ?? []
        let grouped = Set(learned).union(unexpanded)
        let actionable = topics.matchedIDs.filter { !grouped.contains($0) }
        let skippedStillMastered = learned.allSatisfy {
            model.knowledge.selectedFamiliarity(mastery[$0]) == .directMastered
        }
        if !topics.matchedIDs.isEmpty {
            Text("点击标记进度，再次点击退回上一档")
                .font(.system(size: 11.5))
                .foregroundStyle(.tertiary)
                .padding(.bottom, 2)
        }
        if actionable.isEmpty && unexpanded.isEmpty && pending.isEmpty && skippedStillMastered {
            let message = if !topics.discovered.isEmpty {
                "本次新发现的知识点均已收录。"
            } else if learned.isEmpty {
                "本次未识别到清单中的知识点。"
            } else {
                "本次涉及的知识点均已掌握。"
            }
            Text(message)
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
        }
        VStack(alignment: .leading, spacing: 2) {
            ForEach(actionable, id: \.self) { id in
                sidebarTopicRow(id, mastery: mastery[id])
            }
        }
        ForEach(pending) { candidate in
            HStack(spacing: 6) {
                Text(candidate.name)
                    .font(.system(size: 12.5))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .panelTooltip(candidate.name)
                Spacer(minLength: 4)
                Menu("收录") {
                    Button("收录知识点") { model.collect(candidate, learned: false) }
                    Button("收录并标为已掌握") { model.collect(candidate, learned: true) }
                }
                .menuStyle(.borderlessButton)
                .font(.caption)
                .fixedSize()
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
        }
        expandableTopics(unexpanded, title: "本次未展开的知识点", expanded: $showsUnexpanded, mastery: mastery)
        expandableTopics(
            learned, title: skippedStillMastered ? "已掌握的知识点" : "本次跳过的知识点",
            expanded: $showsLearned, mastery: mastery
        )
    }

    @ViewBuilder
    private func expandableTopics(
        _ ids: [String], title: String, expanded: Binding<Bool>, mastery: [String: ResolvedMastery]
    ) -> some View {
        if !ids.isEmpty {
            DisclosureGroup(isExpanded: expanded) {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(ids, id: \.self) { id in
                        VStack(alignment: .leading, spacing: 5) {
                            sidebarTopicRow(id, mastery: mastery[id])
                            HStack {
                                if let source = mastery[id]?.sources.first(where: { $0.kind != .direct })?.topicIDs.first {
                                    Text("来自 \(model.topicName(source))")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                }
                                Spacer(minLength: 4)
                                if model.session?.extraLessons[id] == nil {
                                    Button("展开讲解") { model.expand(id) }
                                        .buttonStyle(.link)
                                        .font(.caption)
                                        .disabled(model.isGenerating)
                                        .fixedSize()
                                }
                            }
                            .padding(.horizontal, 6)
                            if let lesson = model.session?.extraLessons[id] { LessonMarkdown(content: lesson.body, language: model.session?.explanation?.detected.language.rawValue) }
                        }
                    }
                }
                .padding(.top, 4)
            } label: {
                Text("\(title)（\(ids.count)）")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .padding(.top, 4)
        }
    }

    private func sidebarTopicRow(_ id: String, mastery: ResolvedMastery?) -> some View {
        SidebarTopicRow(
            name: model.topicName(id),
            selection: model.knowledge.selectedFamiliarity(mastery)
        ) { mark in
            model.selectFamiliarity(mark, for: id, autoAdvance: false)
        }
    }
}
