import CabyCore
import SwiftUI

struct OnboardingView: View {
    let model: CabyModel
    let finish: () -> Void

    @State private var step = 1
    @State private var draft: OnboardingDraft
    @State private var newLanguage = ""
    @State private var errorMessage: String?
    @Environment(\.colorScheme) private var colorScheme

    init(model: CabyModel, finish: @escaping () -> Void) {
        self.model = model
        self.finish = finish
        _draft = State(initialValue: OnboardingDraft(model.knowledge))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 4) {
                    ForEach(1...4, id: \.self) { index in
                        Capsule().fill(index <= step ? Color.accentColor : Color.primary.opacity(0.12))
                    }
                }
                .frame(height: 3)
                .accessibilityHidden(true)
                Text("第 \(step) 步，共 4 步").font(.caption).foregroundStyle(.secondary)
                Text(title).font(.system(size: 20, weight: .semibold))
            }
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
        VStack(alignment: .leading, spacing: 8) {
            Text("主身份").font(.headline)
            TextField("主身份，也可自定义", text: $draft.role)
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel("主身份")
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 4) {
                ForEach(learningRolePresets, id: \.self) { preset in
                    let selected = draft.role == preset
                    Button { draft.role = preset } label: {
                        HStack {
                            Text(preset)
                            Spacer()
                            if selected {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(AppPalette.activeInk(for: colorScheme))
                                    .accessibilityHidden(true)
                            }
                        }
                        .padding(.horizontal, 12)
                        .frame(minHeight: 34)
                        .background(
                            AppPalette.card(for: colorScheme),
                            in: RoundedRectangle(cornerRadius: 10.5, style: .continuous).inset(by: 1.5)
                        )
                        .choiceOutline(selected: selected, idle: AppPalette.cardBorder(for: colorScheme))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(preset)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            Text("领域标签").font(.headline).padding(.top, 8)
            TextField("标签，可用逗号或顿号分隔", text: $draft.tags)
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel("领域标签")
            Text("用于调整讲解视角，可随时在「设置 → 教学」修改。").font(.callout).foregroundStyle(.secondary)
        }
    }

    private var tracks: some View {
        VStack(alignment: .leading, spacing: 16) {
            let catalog = draft.knowledge.catalog
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 144), alignment: .leading)], alignment: .leading) {
                ForEach(catalog.tracks.filter { $0.kind == .language || $0.kind == .tool }) { track in
                    Toggle(track.name, isOn: $draft.trackIDs.membership(of: track.id)).toggleStyle(.checkbox)
                }
            }
            HStack {
                TextField("添加自定义语言", text: $newLanguage)
                Button("添加", action: addLanguage).disabled(newLanguage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            Divider()
            ForEach(catalog.tracks.filter { $0.kind == .framework }) { track in
                Toggle(track.name, isOn: $draft.frameworkIDs.membership(of: track.id)).toggleStyle(.checkbox)
            }
            let suggestions = catalog.inheritanceRules.filter { $0.isEnabled && draft.trackIDs.contains($0.sourceTrackID) }
            if !suggestions.isEmpty {
                Divider()
                Text("建议的继承规则").font(.headline)
                ForEach(suggestions) { rule in
                    Toggle(
                        "\(catalog.tracks.first { $0.id == rule.sourceTrackID }?.name ?? rule.sourceTrackID) → \(catalog.tracks.first { $0.id == rule.targetTrackID }?.name ?? rule.targetTrackID)",
                        isOn: Binding(
                            get: { !draft.disabledRules.contains(OnboardingDraft.ruleID(rule)) },
                            set: { value in
                                if value { draft.disabledRules.remove(OnboardingDraft.ruleID(rule)) }
                                else { draft.disabledRules.insert(OnboardingDraft.ruleID(rule)) }
                            }
                        )
                    )
                    .toggleStyle(.checkbox)
                }
            }
        }
    }

    @ViewBuilder private var checklist: some View {
        let catalog = draft.knowledge.catalog
        let selected = draft.trackIDs.union(draft.frameworkIDs)
        let savedStates = Dictionary(uniqueKeysWithValues: draft.knowledge.mastery.map { ($0.topicID, $0.state) })
        if selected.isEmpty {
            ContentUnavailableView {
                Label("尚未选择语言或框架", systemImage: "list.bullet")
            } actions: {
                Button("返回选择语言") { step = 3 }
            }
            .frame(maxWidth: .infinity)
        } else {
            ForEach(catalog.tracks.filter { selected.contains($0.id) }) { track in
                let topics = catalog.topicsForBatch(trackID: track.id)
                let hasSelection = topics.contains { draft.masteredIDs.contains($0.id) }
                VStack(alignment: .leading, spacing: 7) {
                    HStack {
                        Text(track.name).font(.headline)
                        Spacer()
                        if hasSelection || topics.contains(where: \.isBasic) {
                            Button(hasSelection ? "清空已选择" : "勾选基础知识点") {
                                if hasSelection {
                                    draft.masteredIDs.subtract(topics.map(\.id))
                                } else {
                                    draft.masteredIDs.formUnion(topics.filter(\.isBasic).map(\.id))
                                }
                            }
                            .controlSize(.small)
                            .fixedSize()
                        }
                    }
                    .frame(minHeight: 22)
                    let expected = catalog.inheritanceRules.filter {
                        $0.sourceTrackID == track.id && $0.isEnabled && !draft.disabledRules.contains(OnboardingDraft.ruleID($0))
                    }
                    if !expected.isEmpty, hasSelection {
                        let names = expected.compactMap { rule in catalog.tracks.first(where: { $0.id == rule.targetTrackID })?.name }
                        Text("可能影响 \(names.joined(separator: "、")) 中的对应概念。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 215), alignment: .leading)], alignment: .leading) {
                        ForEach(topics) { topic in
                            Toggle(isOn: $draft.masteredIDs.membership(of: topic.id)) {
                                Text(topic.name)
                                if !draft.masteredIDs.contains(topic.id), let mark = savedStates[topic.id],
                                   mark == .understood || mark == .familiar {
                                    Text(mark.resolvedState.title).font(.caption).foregroundStyle(.secondary)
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

    private func addLanguage() {
        do {
            try draft.addLanguage(named: newLanguage)
            newLanguage = ""
        } catch { errorMessage = error.localizedDescription }
    }

    private func complete(saveChoices: Bool) {
        do {
            if saveChoices { try model.updateKnowledge { $0.applyOnboarding(draft) } }
            try model.updateSettings { $0.onboardingCompleted = true }
            finish()
        } catch { errorMessage = error.localizedDescription }
    }
}
