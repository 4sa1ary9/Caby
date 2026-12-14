import CabyCore
import SwiftUI

struct OnboardingView: View {
    let model: CabyModel
    let finish: () -> Void

    @State private var step = 1
    @State private var role = ""
    @State private var tags = ""
    @State private var trackIDs: Set<String> = []
    @State private var frameworkIDs: Set<String> = []
    @State private var knownIDs: Set<String> = []
    @State private var disabledSuggestions: Set<String> = []
    @State private var learning: KnowledgeData?
    @State private var addedTrackIDs: Set<String> = []
    @State private var newLanguage = ""
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            Text("第 \(step) 步，共 4 步").font(.caption).foregroundStyle(.secondary)
            Text(title).font(.largeTitle.weight(.semibold))
            ScrollView {
                VStack(alignment: .leading, spacing: 15) {
                    switch step {
                    case 1: permissions
                    case 2: profile
                    case 3: tracks
                    default: checklist
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let errorMessage { Text(errorMessage).font(.callout).foregroundStyle(.secondary) }
            Divider()
            HStack {
                Button("跳过引导") { complete(saveChoices: false) }.buttonStyle(.link)
                Spacer()
                if step > 1 { Button("上一步") { step -= 1 } }
                Button(step < 4 ? "下一步" : "完成") {
                    if step < 4 { step += 1 }
                    else { complete(saveChoices: true) }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(28)
        .onAppear {
            guard learning == nil else { return }
            learning = model.knowledge
            role = model.knowledge.learner.role ?? ""
            tags = model.knowledge.learner.tags.joined(separator: "、")
            trackIDs = Set(model.knowledge.learner.primaryTrackIDs)
            frameworkIDs = Set(model.knowledge.learner.enabledFrameworkIDs)
            knownIDs = Set(model.knowledge.mastery.filter { $0.state == .directMastered }.map(\.topicID))
        }
    }

    private var title: String {
        switch step {
        case 1: "授予系统权限"
        case 2: "你的开发背景"
        case 3: "常用语言与框架"
        default: "已经掌握的写法"
        }
    }

    private var permissions: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("划词讲解需要「辅助功能」权限；截图识别需要「屏幕录制」权限，不用截图可以先不开。")
            Text("授权后回到这里，状态会自动更新。暂时不授权也可以直接点「下一步」，以后在「设置 → 通用」中授权。")
                .font(.callout)
                .foregroundStyle(.secondary)
            SystemPermissionsSection(inOnboarding: true)
        }
    }

    private var profile: some View {
        VStack(alignment: .leading, spacing: 11) {
            TextField("主身份，也可自定义", text: $role)
                .textFieldStyle(.roundedBorder)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 205), alignment: .leading)], alignment: .leading) {
                ForEach(learningRolePresets, id: \.self) { preset in
                    Button { role = preset } label: {
                        Label(preset, systemImage: role == preset ? "largecircle.fill.circle" : "circle")
                    }
                    .buttonStyle(.borderless)
                }
            }
            TextField("标签，可用逗号或顿号分隔", text: $tags)
                .textFieldStyle(.roundedBorder)
            Text("画像用于调整讲解视角。").font(.callout).foregroundStyle(.secondary)
        }
    }

    private var tracks: some View {
        VStack(alignment: .leading, spacing: 16) {
            let catalog = learning?.catalog ?? model.knowledge.catalog
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 144), alignment: .leading)], alignment: .leading) {
                ForEach(catalog.tracks.filter { $0.kind == .language || $0.kind == .tool }) { track in
                    Toggle(track.name, isOn: $trackIDs.membership(of: track.id)).toggleStyle(.checkbox)
                }
            }
            HStack {
                TextField("添加自定义语言", text: $newLanguage)
                Button("添加", action: addLanguage).disabled(newLanguage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            Divider()
            ForEach(catalog.tracks.filter { $0.kind == .framework }) { track in
                Toggle(track.name, isOn: $frameworkIDs.membership(of: track.id)).toggleStyle(.checkbox)
            }
            let suggestions = catalog.inheritanceRules.filter { $0.isEnabled && trackIDs.contains($0.sourceTrackID) }
            if !suggestions.isEmpty {
                Divider()
                Text("建议的继承规则").font(.headline)
                ForEach(Array(suggestions.enumerated()), id: \.offset) { _, rule in
                    Toggle(
                        "\(catalog.tracks.first { $0.id == rule.sourceTrackID }?.name ?? rule.sourceTrackID) → \(catalog.tracks.first { $0.id == rule.targetTrackID }?.name ?? rule.targetTrackID)",
                        isOn: Binding(
                            get: { !disabledSuggestions.contains(ruleID(rule)) },
                            set: { value in
                                if value { disabledSuggestions.remove(ruleID(rule)) }
                                else { disabledSuggestions.insert(ruleID(rule)) }
                            }
                        )
                    )
                    .toggleStyle(.checkbox)
                }
            }
        }
    }

    @ViewBuilder private var checklist: some View {
        let catalog = learning?.catalog ?? model.knowledge.catalog
        let selected = trackIDs.union(frameworkIDs)
        let savedStates = Dictionary(uniqueKeysWithValues: (learning?.mastery ?? []).map { ($0.topicID, $0.state) })
        if selected.isEmpty {
            ContentUnavailableView("尚未选择清单", systemImage: "list.bullet", description: Text("可返回选择常用语言，或直接完成。"))
        } else {
            ForEach(catalog.tracks.filter { selected.contains($0.id) }) { track in
                let topics = catalog.topicsForBatch(trackID: track.id)
                let hasSelection = topics.contains { knownIDs.contains($0.id) }
                VStack(alignment: .leading, spacing: 7) {
                    HStack {
                        Text(track.name).font(.headline)
                        Spacer()
                        if hasSelection || topics.contains(where: \.isBasic) {
                            Button(hasSelection ? "清空已选择" : "勾选基础知识点") {
                                if hasSelection {
                                    knownIDs.subtract(topics.map(\.id))
                                } else {
                                    knownIDs.formUnion(topics.filter(\.isBasic).map(\.id))
                                }
                            }
                            .controlSize(.small)
                            .fixedSize()
                        }
                    }
                    .frame(minHeight: 22)
                    let expected = catalog.inheritanceRules.filter {
                        $0.sourceTrackID == track.id && $0.isEnabled && !disabledSuggestions.contains(ruleID($0))
                    }
                    if !expected.isEmpty, hasSelection {
                        let names = expected.compactMap { rule in catalog.tracks.first(where: { $0.id == rule.targetTrackID })?.name }
                        Text("可能影响 \(names.joined(separator: "、")) 中的对应概念。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 215), alignment: .leading)], alignment: .leading) {
                        ForEach(topics) { topic in
                            Toggle(isOn: $knownIDs.membership(of: topic.id)) {
                                Text(topic.name)
                                if !knownIDs.contains(topic.id) {
                                    switch savedStates[topic.id] {
                                    case .understood:
                                        Text("已读懂").font(.caption).foregroundStyle(.secondary)
                                    case .familiar:
                                        Text("已熟悉").font(.caption).foregroundStyle(.secondary)
                                    default: EmptyView()
                                    }
                                }
                            }
                            .toggleStyle(.checkbox)
                        }
                    }
                }
                Divider()
            }
        }
    }

    private func ruleID(_ rule: InheritanceRule) -> String {
        rule.sourceTrackID + "/" + rule.targetTrackID
    }

    private func addLanguage() {
        guard var data = learning else { return }
        let name = newLanguage.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        if let existing = data.catalog.track(named: name) {
            trackIDs.insert(existing.id)
        } else {
            let id = "language.\(UUID().uuidString.lowercased())"
            data.catalog.tracks.append(Track(id: id, name: name))
            data.catalog.topics += data.catalog.templateTopics(for: id)
            addedTrackIDs.insert(id)
            trackIDs.insert(id)
        }
        learning = data
        newLanguage = ""
    }

    private func complete(saveChoices: Bool) {
        do {
            if saveChoices, let learning {
                var choices = learning.learner
                choices.role = role.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : role
                choices.tags = tags.split { "、，,".contains($0) }
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                choices.primaryTrackIDs = learning.catalog.tracks.filter { trackIDs.contains($0.id) }.map(\.id)
                choices.enabledFrameworkIDs = learning.catalog.tracks.filter { frameworkIDs.contains($0.id) }.map(\.id)
                try model.updateKnowledge { data in
                    let newTracks = addedTrackIDs.subtracting(data.catalog.tracks.map(\.id))
                    data.catalog.tracks += learning.catalog.tracks.filter { newTracks.contains($0.id) }
                    data.catalog.topics += learning.catalog.topics.filter { newTracks.contains($0.trackID) }
                    data.applyOnboardingChoices(choices, mastered: knownIDs, from: learning)
                    for index in data.catalog.inheritanceRules.indices where disabledSuggestions.contains(ruleID(data.catalog.inheritanceRules[index])) {
                        data.catalog.inheritanceRules[index].isEnabled = false
                    }
                }
            }
            model.updateSettings { $0.onboardingCompleted = true }
            if model.settings.onboardingCompleted { finish() }
            else { errorMessage = model.errorMessage }
        } catch { errorMessage = error.localizedDescription }
    }
}

struct HistoryView: View {
    let model: CabyModel
    @State var entries: [TeachingHistoryEntry]
    @State private var selection: UUID?
    @State private var errorMessage: String?
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        NavigationSplitView {
            List(entries, selection: $selection) { entry in
                VStack(alignment: .leading, spacing: 4) {
                    Text(entry.source.trimmingCharacters(in: .whitespacesAndNewlines))
                        .lineLimit(1)
                        .font(.system(.callout, design: .monospaced))
                    Text(entry.savedAt, format: .dateTime.month().day().hour().minute())
                        .font(.caption).foregroundStyle(.secondary)
                }
                .tag(entry.id)
                .contextMenu {
                    Button("删除", role: .destructive) { remove(entry) }
                }
            }
            .navigationSplitViewColumnWidth(min: 150, ideal: 215)
        } detail: {
            if let entry = entries.first(where: { $0.id == selection }) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
                        NativeSelectableText(
                            attributedText: CodeHighlighting.attributedCodeText(
                                entry.source, language: entry.language, colorScheme: colorScheme
                            ),
                            inset: NSSize(width: 12, height: 10)
                        )
                        .background(
                            colorScheme == .dark ? Color.black.opacity(0.24) : Color.primary.opacity(0.032), in: shape
                        )
                        .overlay {
                            shape.strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.09 : 0.07), lineWidth: 0.5)
                                .allowsHitTesting(false)
                        }
                        if let overview = entry.result.overview {
                            LessonMarkdown(content: overview, language: entry.language)
                        }
                        ForEach(entry.result.lessons) { lesson in
                            if let title = lesson.title { Text(title).font(.headline) }
                            LessonMarkdown(content: lesson.body, language: entry.language)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(18)
                }
            } else {
                ContentUnavailableView(entries.isEmpty ? "暂无教学历史" : "选择一条记录", systemImage: "clock")
            }
        }
        .alert("无法更新历史记录", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("好") { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
        .onAppear { selection = entries.first?.id }
        .onChange(of: model.historyRevision) { _, _ in
            do {
                entries = try model.history()
                if !entries.contains(where: { $0.id == selection }) { selection = entries.first?.id }
            } catch { errorMessage = error.localizedDescription }
        }
    }

    private func remove(_ entry: TeachingHistoryEntry) {
        do { try model.deleteHistory(id: entry.id) }
        catch { errorMessage = error.localizedDescription }
    }
}
