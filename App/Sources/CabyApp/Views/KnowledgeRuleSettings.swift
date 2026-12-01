import CabyCore
import SwiftUI

let learningRolePresets = [
    "大模型算法 / AI 研究", "Agent / AI 应用开发", "后端开发",
    "前端开发", "系统 / 嵌入式 / 底层开发", "编程初学者 / 学生",
]

struct LearningPreferences: View {
    let catalog: Curriculum
    let onSave: (LearnerProfile, String, Bool, InheritancePolicy) throws -> Void
    @State private var learner: LearnerProfile
    @State private var role: String
    @State private var tags: String
    @State private var teachingLanguage: String
    @State private var retainsEnglish: Bool
    @State private var policy: InheritancePolicy
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss

    init(
        knowledge: KnowledgeData,
        onSave: @escaping (LearnerProfile, String, Bool, InheritancePolicy) throws -> Void
    ) {
        catalog = knowledge.catalog
        self.onSave = onSave
        _learner = State(initialValue: knowledge.learner)
        _role = State(initialValue: knowledge.learner.role ?? "")
        _tags = State(initialValue: knowledge.learner.tags.joined(separator: ", "))
        _teachingLanguage = State(initialValue: knowledge.teachingLanguage)
        _retainsEnglish = State(initialValue: knowledge.keepsEnglishTerms)
        _policy = State(initialValue: knowledge.inheritancePolicy)
    }

    var body: some View {
        KnowledgeEditor(title: "学习画像与教学偏好", error: error) {
            Section("画像") {
                HStack {
                    TextField("主身份", text: $role)
                    Menu("选用预设") {
                        ForEach(learningRolePresets, id: \.self) { preset in Button(preset) { role = preset } }
                    }.fixedSize()
                }
                TextField("领域标签（以逗号分隔）", text: $tags)
                DisclosureGroup("常用语言与工具") {
                    ForEach(catalog.tracks.filter { $0.kind == .language || $0.kind == .tool }) { track in
                        Toggle(track.name, isOn: membership(track.id, in: $learner.primaryTrackIDs))
                    }
                }
                DisclosureGroup("常用框架") {
                    ForEach(catalog.tracks.filter { $0.kind == .framework }) { track in
                        Toggle(track.name, isOn: membership(track.id, in: $learner.enabledFrameworkIDs))
                    }
                }
            }
            Section("教学") {
                TextField("教学语言", text: $teachingLanguage)
                Toggle("保留英文术语", isOn: $retainsEnglish)
                Picker("继承后的教学", selection: $policy) {
                    Text("仅讲当前语言的写法").tag(InheritancePolicy.briefSyntax)
                    Text("完全跳过该知识点").tag(InheritancePolicy.skipAll)
                }
            }
        } onSave: {
            var profile = learner
            let role = role.trimmingCharacters(in: .whitespacesAndNewlines)
            let language = teachingLanguage.trimmingCharacters(in: .whitespacesAndNewlines)
            profile.role = role.isEmpty ? nil : role
            profile.tags = knowledgeList(tags)
            do {
                try onSave(profile, language.isEmpty ? "简体中文" : language, retainsEnglish, policy)
                dismiss()
            } catch { self.error = error.localizedDescription }
        }
        .frame(width: 510, height: 490)
    }

    private func membership(_ id: String, in values: Binding<[String]>) -> Binding<Bool> {
        Binding(
            get: { values.wrappedValue.contains(id) },
            set: { selected in
                if selected {
                    if !values.wrappedValue.contains(id) { values.wrappedValue.append(id) }
                } else {
                    values.wrappedValue.removeAll { $0 == id }
                }
            }
        )
    }
}

struct KnowledgeRuleSettings: View {
    let catalog: Curriculum
    let onSave: (Bool, [ConceptSyncGroup], [InheritanceRule]) throws -> Void
    @State private var syncEnabled: Bool
    @State private var groups: [ConceptSyncGroup]
    @State private var rules: [InheritanceRule]
    @State private var editor: Editor?
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss

    init(
        knowledge: KnowledgeData,
        onSave: @escaping (Bool, [ConceptSyncGroup], [InheritanceRule]) throws -> Void
    ) {
        catalog = knowledge.catalog
        self.onSave = onSave
        _syncEnabled = State(initialValue: knowledge.syncEnabled)
        _groups = State(initialValue: knowledge.syncGroups)
        _rules = State(initialValue: knowledge.catalog.inheritanceRules)
    }

    var body: some View {
        KnowledgeEditor(title: "高级继承规则", error: error) {
            Section("双向通用同步") {
                Toggle("启用通用同步", isOn: $syncEnabled)
                ForEach(groups.indices, id: \.self) { index in
                    Button { editor = .group(index) } label: {
                        LabeledContent(conceptName(groups[index].conceptID)) {
                            Text("\(groups[index].trackIDs.count) 套清单")
                        }
                    }.buttonStyle(.plain)
                }
                Button("添加同步组…") { editor = .group(nil) }
            }
            Section("单向继承") {
                ForEach(rules.indices, id: \.self) { index in
                    HStack {
                        Toggle(isOn: $rules[index].isEnabled) {
                            Text("\(trackName(rules[index].sourceTrackID)) → \(trackName(rules[index].targetTrackID))")
                        }
                        Spacer()
                        Button("编辑…") { editor = .edge(index) }
                    }
                }
                Button("添加继承规则…") { editor = .edge(nil) }
                    .disabled(eligibleTracks.count < 2)
            }
        } onSave: {
            do { try onSave(syncEnabled, groups, rules); dismiss() }
            catch { self.error = error.localizedDescription }
        }
        .frame(width: 580, height: 520)
        .sheet(item: $editor) { item in
            switch item {
            case let .group(index):
                EditSyncGroup(
                    catalog: catalog,
                    group: index.map { groups[$0] },
                    onDelete: index.map { index in { groups.remove(at: index) } }
                ) { group in
                    if let index { groups[index] = group }
                    else { groups.append(group) }
                }
            case let .edge(index):
                EditInheritance(
                    catalog: catalog, trackOptions: eligibleTracks,
                    rule: index.map { rules[$0] },
                    onDelete: index.map { index in { rules.remove(at: index) } }
                ) { rule in
                    let duplicate = rules.enumerated().contains { offset, existing in
                        offset != index && existing.sourceTrackID == rule.sourceTrackID
                            && existing.targetTrackID == rule.targetTrackID
                    }
                    guard !duplicate else { throw DataStoreError.invalidKnowledge("这两套清单已有同方向的继承规则。") }
                    if let index { rules[index] = rule }
                    else { rules.append(rule) }
                }
            }
        }
    }

    private var eligibleTracks: [Track] {
        catalog.tracks.filter { $0.kind != .framework }
    }

    private func trackName(_ id: String) -> String {
        catalog.tracks.first { $0.id == id }?.name ?? id
    }

    private func conceptName(_ id: String) -> String {
        catalog.concepts.first { $0.id == id }?.name ?? id
    }

    private enum Editor: Identifiable {
        case group(Int?)
        case edge(Int?)

        var id: String {
            switch self {
            case let .group(index): "group-\(index ?? -1)"
            case let .edge(index): "edge-\(index ?? -1)"
            }
        }
    }
}

private struct EditSyncGroup: View {
    let catalog: Curriculum
    let onDelete: (() -> Void)?
    let onSave: (ConceptSyncGroup) -> Void
    @State private var conceptID: String
    @State private var trackIDs: Set<String>
    @Environment(\.dismiss) private var dismiss

    init(
        catalog: Curriculum, group: ConceptSyncGroup?, onDelete: (() -> Void)?,
        onSave: @escaping (ConceptSyncGroup) -> Void
    ) {
        self.catalog = catalog
        self.onDelete = onDelete
        self.onSave = onSave
        _conceptID = State(initialValue: group?.conceptID ?? catalog.defaultSyncConceptIDs.sorted().first ?? catalog.concepts.first?.id ?? "")
        _trackIDs = State(initialValue: group?.trackIDs ?? [])
    }

    var body: some View {
        KnowledgeEditor(title: "通用同步组", error: nil, saveDisabled: trackIDs.intersection(eligibleTrackIDs).count < 2) {
            Picker("同步概念", selection: $conceptID) {
                ForEach(catalog.concepts) { concept in
                    Text(concept.name).tag(concept.id)
                }
            }
            Section("勾选至少两套清单") {
                ForEach(catalog.tracks.filter { eligibleTrackIDs.contains($0.id) }) { track in
                    Toggle(track.name, isOn: selection(track.id, in: $trackIDs))
                }
                if eligibleTrackIDs.count < 2 {
                    Text("这个概念的清单不足两套。").foregroundStyle(.secondary)
                }
            }
            if let onDelete {
                Button("移除同步组", role: .destructive) { onDelete(); dismiss() }
            }
        } onSave: {
            onSave(ConceptSyncGroup(conceptID: conceptID, trackIDs: trackIDs.intersection(eligibleTrackIDs)))
            dismiss()
        }
        .onChange(of: conceptID) { _, _ in trackIDs.formIntersection(eligibleTrackIDs) }
        .frame(width: 450, height: 410)
    }

    private var eligibleTrackIDs: Set<String> {
        let mapped = Set(catalog.topics.filter { $0.conceptID == conceptID }.map(\.trackID))
        return Set(catalog.tracks.filter { $0.kind != .framework && mapped.contains($0.id) }.map(\.id))
    }
}

private struct EditInheritance: View {
    let catalog: Curriculum
    let trackOptions: [Track]
    let onDelete: (() -> Void)?
    let onSave: (InheritanceRule) throws -> Void
    @State private var rule: InheritanceRule
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss

    init(
        catalog: Curriculum, trackOptions: [Track], rule: InheritanceRule?, onDelete: (() -> Void)?,
        onSave: @escaping (InheritanceRule) throws -> Void
    ) {
        self.catalog = catalog
        self.trackOptions = trackOptions
        self.onDelete = onDelete
        self.onSave = onSave
        _rule = State(initialValue: rule ?? InheritanceRule(
            sourceTrackID: trackOptions.first?.id ?? "",
            targetTrackID: trackOptions.dropFirst().first?.id ?? ""
        ))
    }

    var body: some View {
        KnowledgeEditor(title: "单向继承规则", error: error, saveDisabled: rule.sourceTrackID == rule.targetTrackID) {
            Picker("来源", selection: $rule.sourceTrackID) {
                ForEach(trackOptions) { Text($0.name).tag($0.id) }
            }
            Picker("目标", selection: $rule.targetTrackID) {
                ForEach(trackOptions) { Text($0.name).tag($0.id) }
            }
            Toggle("启用规则", isOn: $rule.isEnabled)
            Section("允许继承的概念") {
                ForEach(catalog.concepts.filter { sharedConceptIDs.contains($0.id) || rule.allowedConceptIDs.contains($0.id) }) { concept in
                    Toggle(concept.name, isOn: selection(concept.id, in: $rule.allowedConceptIDs))
                }
                if sharedConceptIDs.isEmpty { Text("来源与目标当前没有共同概念。").foregroundStyle(.secondary) }
            }
            if let onDelete {
                Button("移除继承规则", role: .destructive) { onDelete(); dismiss() }
            }
        } onSave: {
            do { try onSave(rule); dismiss() }
            catch { self.error = error.localizedDescription }
        }
        .frame(width: 480, height: 460)
    }

    private var sharedConceptIDs: Set<String> {
        let source = Set(catalog.topics.filter { $0.trackID == rule.sourceTrackID }.compactMap(\.conceptID))
        let target = Set(catalog.topics.filter { $0.trackID == rule.targetTrackID }.compactMap(\.conceptID))
        return source.intersection(target)
    }
}

private func selection(_ id: String, in values: Binding<Set<String>>) -> Binding<Bool> {
    Binding(
        get: { values.wrappedValue.contains(id) },
        set: { selected in
            if selected { values.wrappedValue.insert(id) }
            else { values.wrappedValue.remove(id) }
        }
    )
}
