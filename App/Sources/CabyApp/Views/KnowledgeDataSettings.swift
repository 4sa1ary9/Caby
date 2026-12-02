import AppKit
import CabyCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
struct KnowledgeDataSettings: View {
    let model: CabyModel
    private var store: DataStore { model.store }
    private var settings: DeviceSettings { model.settings }
    @State private var pendingImport: ImportPreview?
    @State private var pendingRestore: BackupList?
    @State private var pendingClear: ClearData?
    @State private var feedback: String?
    @State private var error: String?

    var body: some View {
        SettingsPageScroll {
            SettingsSection("知识库") {
                SettingsRow("导入与导出", subtitle: "导出或合并清单、掌握状态与规则（不含 API Key）") {
                    HStack(spacing: 8) {
                        Button("导出 JSON…", action: export)
                            .buttonStyle(.bordered)
                            .controlSize(.regular)
                        Button("导入 JSON…", action: readImport)
                            .buttonStyle(.bordered)
                            .controlSize(.regular)
                    }
                    .fixedSize()
                }
            }

            SettingsSection("数据库备份") {
                SettingsRow("本地快照", subtitle: "备份或恢复知识库、服务配置与已保存的教学记录") {
                    HStack(spacing: 8) {
                        Button("创建备份") {
                            perform {
                                try store.backup()
                                feedback = "已创建数据库备份。"
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.regular)
                        Button("恢复备份…") {
                            perform { pendingRestore = BackupList(urls: try store.backups()) }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.regular)
                    }
                    .fixedSize()
                }
            }

            SettingsSection("历史与缓存") {
                SettingsRow("保存教学历史", subtitle: "在本地记录已完成的教学会话以便日后回顾") {
                    Toggle("保存教学历史", isOn: setting(\.historyEnabled))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
                SettingsCardDivider()
                SettingsRow("历史保留上限", subtitle: "超出上限后自动移除最早的记录") {
                    HStack(spacing: 8) {
                        Text("最近 \(settings.historyLimit) 条")
                            .font(.system(size: 12.5).monospacedDigit())
                            .foregroundStyle(settings.historyEnabled ? .primary : .tertiary)
                            .frame(minWidth: 68, alignment: .trailing)
                        Stepper("保留最近 \(settings.historyLimit) 条历史", value: setting(\.historyLimit), in: 1...1000)
                            .labelsHidden()
                            .controlSize(.small)
                    }
                    .fixedSize()
                    .disabled(!settings.historyEnabled)
                }
                SettingsCardDivider()
                SettingsRow("缓存教学结果", subtitle: "相同代码与知识状态下优先命中本地缓存，加快响应速度") {
                    Toggle("缓存教学结果", isOn: setting(\.cacheEnabled))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
            }

            SettingsSection("数据清理") {
                SettingsRow("清除本地记录", subtitle: "删除全部教学历史或讲解缓存，不影响知识库与服务配置") {
                    HStack(spacing: 8) {
                        SettingsDestructiveButton("清除历史…") { pendingClear = .history }
                        SettingsDestructiveButton("清除缓存…") { pendingClear = .cache }
                    }
                    .fixedSize()
                }
            }

            if let feedback {
                SettingsStatusBanner(text: feedback, symbol: "checkmark.circle.fill", tone: .success)
            }
        }
        .alert("无法更新数据", isPresented: Binding(
            get: { error != nil }, set: { if !$0 { error = nil } }
        )) {
            Button("好", role: .cancel) { error = nil }
        } message: {
            Text(error ?? "")
        }
        .sheet(item: $pendingImport) { preview in
            ImportKnowledgeSheet(input: preview) { strategy in
                let merged = try KnowledgeTransfer.applying(preview.incoming, to: store.knowledge(), strategy: strategy)
                try store.saveKnowledge(merged)
                model.knowledge = merged
                feedback = "已导入知识库。"
            }
        }
        .sheet(item: $pendingRestore) { list in
            RestoreBackupSheet(backups: list.urls) { url in
                let needsKey = try store.restore(from: url, clearingKeysIn: model.secrets)
                model.historyRevision += 1
                try model.reload()
                feedback = "已恢复数据库备份。"
                if !needsKey.isEmpty {
                    feedback = "已恢复数据库备份。请重新填写以下服务的 API Key：\(needsKey.joined(separator: "、"))。"
                }
            }
        }
        .confirmationDialog(
            pendingClear?.title ?? "清除数据",
            isPresented: Binding(get: { pendingClear != nil }, set: { if !$0 { pendingClear = nil } }),
            titleVisibility: .visible, presenting: pendingClear
        ) { item in
            Button("清除", role: .destructive) {
                perform {
                    switch item {
                    case .history:
                        try store.clearHistory()
                        model.historyRevision += 1
                    case .cache: try store.clearCache()
                    }
                    feedback = item == .history ? "已清除教学历史。" : "已清除教学缓存。"
                }
            }
            Button("取消", role: .cancel) {}
        }
    }

    private func setting<Value>(_ keyPath: WritableKeyPath<DeviceSettings, Value>) -> Binding<Value> {
        Binding(get: { settings[keyPath: keyPath] }, set: { value in
            perform {
                var settings = model.settings
                settings[keyPath: keyPath] = value
                try store.saveDeviceSettings(settings)
                model.settings = settings
            }
        })
    }

    private func export() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "Caby-知识库.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        perform {
            try KnowledgeTransfer.export(store.knowledge()).write(to: url, options: .atomic)
            feedback = "已导出知识库。"
        }
    }

    private func readImport() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        perform {
            let incoming = try KnowledgeTransfer.read(Data(contentsOf: url))
            pendingImport = ImportPreview(
                filename: url.lastPathComponent, incoming: incoming, local: try store.knowledge()
            )
        }
    }

    private func perform(_ action: () throws -> Void) {
        feedback = nil
        do { try action() } catch { self.error = error.localizedDescription }
    }

    private enum ClearData {
        case history
        case cache

        var title: String { self == .history ? "清除所有教学历史？" : "清除所有教学缓存？" }
    }
}

private struct ImportPreview: Identifiable {
    let filename: String
    let incoming: KnowledgeData
    let local: KnowledgeData
    let id = UUID()
}

private struct BackupList: Identifiable {
    let urls: [URL]
    let id = UUID()
}

private struct ImportKnowledgeSheet: View {
    let input: ImportPreview
    let onImport: (KnowledgeTransfer.Strategy) throws -> Void
    @State private var mode: Strategy = .local
    @State private var confirmsReplace = false
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let summary = KnowledgeTransfer.preview(input.incoming, local: input.local)
        let validation = selectedError
        KnowledgeEditor(title: "导入知识库", error: error, saveDisabled: validation != nil, actionTitle: "导入") {
            Section(input.filename) {
                LabeledContent("新增清单", value: "\(summary.newTracks)")
                LabeledContent("新增知识点", value: "\(summary.newTopics)")
                if !summary.conflicts.isEmpty {
                    DisclosureGroup("冲突记录（\(summary.conflicts.count)）") {
                        ForEach(summary.conflicts, id: \.self) { conflict in
                            Text(conflict).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                        }
                    }
                }
            }
            Section("导入方式") {
                Picker("处理方式", selection: $mode) {
                    ForEach(Strategy.allCases) { option in Text(option.rawValue).tag(option) }
                }
                if let validation { Text(validation).foregroundStyle(.red) }
            }
        } onSave: {
            if mode == .replace { confirmsReplace = true }
            else { runImport() }
        }
        .frame(width: 500, height: 370)
        .confirmationDialog("替换当前知识库？", isPresented: $confirmsReplace, titleVisibility: .visible) {
            Button("替换知识库", role: .destructive, action: runImport)
            Button("取消", role: .cancel) {}
        } message: {
            Text("当前清单、掌握状态、继承规则、学习画像及复习记录将替换为导入文件中的内容。")
        }
    }

    private var selectedError: String? {
        do {
            _ = try KnowledgeTransfer.applying(input.incoming, to: input.local, strategy: mode.value)
            return nil
        } catch { return error.localizedDescription }
    }

    private func runImport() {
        do { try onImport(mode.value); dismiss() }
        catch { self.error = error.localizedDescription }
    }

    private enum Strategy: String, CaseIterable, Identifiable {
        case local = "合并，冲突时保留本机"
        case imported = "合并，冲突时采用导入"
        case replace = "替换当前知识库"

        var id: Self { self }
        var value: KnowledgeTransfer.Strategy {
            switch self {
            case .local: .merge()
            case .imported: .merge(preferImported: true)
            case .replace: .replace
            }
        }
    }
}

private struct RestoreBackupSheet: View {
    let backups: [URL]
    let restore: (URL) throws -> Void
    @State private var selection: URL?
    @State private var confirmsRestore = false
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("恢复数据库备份").font(.headline)
            if backups.isEmpty {
                ContentUnavailableView("还没有备份", systemImage: "externaldrive.badge.clock")
            } else {
                List(backups, id: \.self, selection: $selection) { backup in
                    Label(backupLabel(backup), systemImage: "externaldrive").tag(backup)
                }
            }
            if let error { Text(error).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("恢复所选备份…") { confirmsRestore = true }
                    .disabled(selection == nil)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .frame(width: 460, height: 290)
        .confirmationDialog("恢复所选备份？", isPresented: $confirmsRestore, titleVisibility: .visible) {
            Button("恢复备份", role: .destructive) {
                guard let selection else { return }
                do { try restore(selection); dismiss() }
                catch { self.error = error.localizedDescription }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("当前知识库、服务配置和保存的教学记录将替换为备份中的内容。")
        }
    }

    private func backupLabel(_ url: URL) -> String {
        guard let text = url.lastPathComponent.split(separator: "-").dropFirst().first,
              let milliseconds = Double(text)
        else { return url.lastPathComponent }
        return Date(timeIntervalSince1970: milliseconds / 1000).formatted(date: .abbreviated, time: .standard)
    }
}
