import CabyCore
import SwiftUI

struct HistoryView: View {
    let model: CabyModel
    @State var entries: [TeachingHistorySummary]
    let openInPanel: (TeachingHistoryEntry) throws -> Void
    @State private var query = ""
    @State private var selection: UUID?
    @State private var detail: TeachingHistoryEntry?
    @State private var deleting: UUID?
    @State private var errorMessage: String?
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let visible = query.isEmpty ? entries : entries.filter { $0.matches(query, topics: model.topicsByID) }
        HSplitView {
            VStack(spacing: 0) {
                ColumnSearchField(prompt: "搜索代码、语言或知识点", query: Binding(get: { query }, set: { search($0) }))
                    .padding(.horizontal, 10)
                    .frame(height: 44)
                historyList(visible)
            }
            .frame(minWidth: 190, idealWidth: 230, maxWidth: 280, maxHeight: .infinity)
            .background(AppPalette.secondaryColumn(for: colorScheme))
            Group {
                if visible.isEmpty {
                    ContentUnavailableView(entries.isEmpty ? "暂无教学历史" : "未找到匹配记录", systemImage: "clock")
                } else if let detail, detail.id == selection {
                    detailView(detail).id(detail.id)
                } else {
                    ContentUnavailableView("选择一条记录查看讲解", systemImage: "clock")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(AppPalette.canvas(for: colorScheme))
        }
        .onChange(of: visible.map(\.id), initial: true) { _, ids in
            if !ids.contains(where: { $0 == selection }) { selection = ids.first }
        }
        .onChange(of: selection) { _, _ in loadDetail() }
        .onChange(of: model.historyRevision) { _, _ in
            do {
                entries = try model.history(searchable: !query.isEmpty)
                loadDetail()
            } catch { errorMessage = error.localizedDescription }
        }
        .alert("删除这条教学记录？", isPresented: Binding(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }
        ), presenting: deleting) { id in
            Button("取消", role: .cancel) {}.keyboardShortcut(.defaultAction)
            Button("删除", role: .destructive) {
                do { try model.deleteHistory(id: id) }
                catch { errorMessage = error.localizedDescription }
            }
        }
        .alert("无法更新历史记录", isPresented: Binding(
            get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
        )) {
            Button("好") { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func historyList(_ entries: [TeachingHistorySummary]) -> some View {
        let now = Date.now
        let groups = Dictionary(grouping: entries) { $0.period(relativeTo: now) }
        return List(selection: $selection) {
            ForEach(TeachingHistorySummary.Period.allCases, id: \.self) { period in
                if let items = groups[period] {
                    Section(period.title) {
                        ForEach(items) { entry in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(verbatim: entry.preview)
                                    .lineLimit(1)
                                    .font(.system(size: 12 + model.settings.readingSize.offset, design: .monospaced))
                                HStack(spacing: 4) {
                                    Text(entry.language ?? "未知语言").lineLimit(1)
                                    Spacer(minLength: 0)
                                    Text(entry.savedAt, format: .dateTime.month().day().hour().minute())
                                        .fixedSize()
                                }
                                .font(.caption).foregroundStyle(.secondary)
                            }
                            .tag(entry.id)
                            .contextMenu {
                                Button("删除", role: .destructive) { deleting = entry.id }
                            }
                        }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .accessibilityLabel("教学历史")
    }

    private func detailView(_ entry: TeachingHistoryEntry) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button("在浮窗中打开") {
                    do { try openInPanel(entry) }
                    catch { errorMessage = error.localizedDescription }
                }
                CopyTextButton(text: entry.source, help: "复制代码", showsTitle: true)
                Spacer(minLength: 0)
                ToolbarIconButton(symbol: "trash", help: "删除这条教学记录") { deleting = entry.id }
                    .accessibilityLabel("删除这条教学记录")
            }
            .padding(.horizontal, 14)
            .frame(height: 44)
            Divider()
            ScrollView {
                ReadOnlyTeachingView(model: model, entry: entry)
                    .padding(14)
            }
        }
    }

    private func search(_ value: String) {
        do {
            if value.isEmpty != query.isEmpty { entries = try model.history(searchable: !value.isEmpty) }
            query = value
        } catch { errorMessage = error.localizedDescription }
    }

    private func loadDetail() {
        detail = nil
        do { detail = try selection.flatMap { try model.history(id: $0) } }
        catch { errorMessage = error.localizedDescription }
    }
}

private extension TeachingHistorySummary.Period {
    var title: String {
        switch self {
        case .today: "今天"
        case .yesterday: "昨天"
        case .lastWeek: "过去 7 天"
        case .earlier: "更早"
        }
    }
}
