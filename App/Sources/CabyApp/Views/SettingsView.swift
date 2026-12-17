import AppKit
import CabyCore
import KeyboardShortcuts
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    enum Page: String, CaseIterable {
        case general = "通用"
        case shortcuts = "快捷键"
        case services = "服务"
        case teaching = "教学"
        case translation = "翻译"
        case knowledge = "知识库"
        case data = "数据"

        var symbol: String {
            switch self {
            case .general: "gearshape.fill"
            case .shortcuts: "command"
            case .services: "sparkles"
            case .teaching: "graduationcap.fill"
            case .translation: "character.bubble.fill"
            case .knowledge: "books.vertical.fill"
            case .data: "cylinder.split.1x2.fill"
            }
        }

        var tint: Color {
            switch self {
            case .general: .gray
            case .shortcuts: .indigo
            case .services: .blue
            case .teaching: .orange
            case .translation: .teal
            case .knowledge: .purple
            case .data: .green
            }
        }

        var subtitle: String {
            switch self {
            case .general: "启动行为、界面外观与系统权限"
            case .shortcuts: "配置全局快捷键，清除后立即释放系统占用"
            case .services: "管理大模型服务、API Key 与教学使用的服务"
            case .teaching: "设置讲解语言、默认模式、学习画像与继承规则"
            case .translation: "选择翻译服务与预设，设置目标语言、原文处理与浮窗位置"
            case .knowledge: "管理语言与框架清单、知识点熟悉度与复习"
            case .data: "管理知识库导入导出、备份恢复与历史缓存"
            }
        }
    }

    @Observable final class Navigation {
        var page = Page.general
    }

    let model: CabyModel
    let navigation: Navigation
    let onGenerateReview: (Topic) -> Void
    private var page: Page { navigation.page }
    @State private var reports = ""
    @State private var learningSheet: LearningSheet?
    @State private var startsAtLogin = SMAppService.mainApp.status == .enabled
    @Environment(\.colorScheme) private var colorScheme

    private static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0"
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Rectangle()
                .fill(AppPalette.chromeDivider(for: colorScheme))
                .frame(width: 0.5)
            detailPane
        }
        .onChange(of: page) { _, _ in
            reports = ""
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            startsAtLogin = SMAppService.mainApp.status == .enabled
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            identity
                .padding(.bottom, 14)
            ForEach(Page.allCases, id: \.self) { item in
                SettingsSidebarRow(page: item, selected: item == page) { navigation.page = item }
            }
        }
        .padding(.horizontal, 10)
        .padding(.top, 44)
        .frame(width: 188)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(SettingsSidebarBackdrop())
    }

    private var identity: some View {
        HStack(spacing: 10) {
            Image(nsImage: model.settings.appIcon.image ?? NSApp.applicationIconImage)
                .resizable()
                .frame(width: 34, height: 34)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text("Caby")
                    .font(.system(size: 13, weight: .semibold))
                Text("版本 \(Self.appVersion)")
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 6)
    }

    private var detailPane: some View {
        VStack(spacing: 0) {
            pageHeader
            Rectangle()
                .fill(AppPalette.chromeDivider(for: colorScheme))
                .frame(height: 0.5)
            Group {
                switch page {
                case .general: general
                case .shortcuts: shortcuts
                case .services: ServiceSettings(model: model)
                case .teaching: teaching
                case .translation: translation
                case .knowledge: KnowledgeLibrary(model: model, onGenerateReview: onGenerateReview)
                case .data: KnowledgeDataSettings(model: model)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppPalette.canvas(for: colorScheme))
    }

    private var pageHeader: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(page.rawValue)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.primary)
                Text(page.subtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            if page == .services {
                if let active = model.activeProfile {
                    SettingsSemanticBadge(
                        text: "教学：\(active.name)",
                        symbol: "checkmark.circle.fill",
                        tone: .green
                    )
                } else {
                    SettingsSemanticBadge(
                        text: "未启用服务",
                        symbol: "exclamationmark.circle.fill",
                        tone: .amber
                    )
                }
            }
        }
        .padding(.horizontal, 22)
        .frame(height: 58)
    }

    private var general: some View {
        SettingsPageScroll {
            SettingsSection("启动与外观") {
                SettingsRow("登录时启动 Caby", subtitle: "系统登录后自动启动并常驻菜单栏") {
                    Toggle("登录时启动 Caby", isOn: Binding(get: { startsAtLogin }, set: setLogin))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
                SettingsCardDivider()
                SettingsRow("外观", subtitle: "设置教学浮窗与设置窗口的浅色或深色主题") {
                    SegmentedPillControl(
                        items: [
                            .init("跟随系统", value: DeviceSettings.Theme.system),
                            .init("浅色", value: DeviceSettings.Theme.light),
                            .init("深色", value: DeviceSettings.Theme.dark),
                        ],
                        selection: model.settings.theme
                    ) { theme in
                        saveSettings { $0.theme = theme }
                    }
                    .fixedSize()
                }
                SettingsCardDivider()
                SettingsRow("应用图标", subtitle: "程序坞、⌘Tab 切换器与设置窗口中显示的图标") {
                    IconPicker(
                        options: DeviceSettings.AppIcon.allCases, selection: model.settings.appIcon, title: \.title
                    ) { icon in
                        Image(nsImage: icon.image ?? NSApp.applicationIconImage).resizable()
                    } select: { icon in
                        saveSettings { $0.appIcon = icon }
                    }
                }
                SettingsCardDivider()
                SettingsRow("菜单栏图标", subtitle: "常驻菜单栏的入口图标") {
                    IconPicker(
                        options: DeviceSettings.MenuBarIcon.allCases, selection: model.settings.menuBarIcon, title: \.title
                    ) { icon in
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.primary.opacity(colorScheme == .dark ? 0.1 : 0.06))
                            .frame(width: 35, height: 35)
                            .overlay {
                                if let image = icon.image { Image(nsImage: image).foregroundStyle(.primary) }
                            }
                    } select: { icon in
                        saveSettings { $0.menuBarIcon = icon }
                    }
                }
                SettingsCardDivider()
                SettingsRow("拖选完成后显示划词图标", subtitle: "划选代码后在选区旁显示快捷解释按钮，点击后才发起请求") {
                    Toggle("拖选完成后显示划词图标", isOn: device(\.showsSelectionIcon))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
            }

            SystemPermissionsSection(inOnboarding: false)

            feedback
        }
    }

    private var shortcuts: some View {
        SettingsPageScroll {
            SettingsSection(
                "全局快捷键",
                footer: "清除后，组合键会立即释放。各项功能仍可从菜单栏使用。"
            ) {
                recorder("划词解释", purpose: "讲解当前应用中选中的代码", .explainSelection)
                SettingsCardDivider()
                recorder("手动输入", purpose: "打开可输入或粘贴代码的浮窗", .manualInput)
                SettingsCardDivider()
                recorder("截图教学", purpose: "截取屏幕区域并识别代码", .screenshotTeaching)
                SettingsCardDivider()
                recorder("划词翻译", purpose: "翻译当前应用中选中的文字", .translateSelection)
                SettingsCardDivider()
                recorder("截图翻译", purpose: "识别截图中的文字并立即翻译", .translateScreenshot)
                SettingsCardDivider()
                recorder("输入翻译", purpose: "输入或粘贴原文，按回车翻译", .inputTranslation)
                SettingsCardDivider()
                recorder("截图识字", purpose: "识别并复制截图中的文字，默认未设置快捷键", .recognizeScreenshot)
            }

            HStack(alignment: .center, spacing: 12) {
                Text("默认快捷键：⌥C · ⌥⇧C · ⌥⇧S · ⌥D · ⌥S · ⌥A")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.tertiary)
                Spacer(minLength: 8)
                Button("恢复默认快捷键") {
                    save { try CabyShortcuts.restoreDefaults(model: model) }
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
            }
            .padding(.horizontal, 4)

            feedback
        }
    }

    private func recorder(_ title: String, purpose: String, _ name: KeyboardShortcuts.Name) -> some View {
        SettingsRow(title, subtitle: purpose) {
            HStack(spacing: 8) {
                KeyboardShortcuts.Recorder(for: name) { shortcut in
                    saveShortcut(shortcut, for: name)
                }
                .accessibilityLabel("\(title)快捷键")
                Button("清除") { saveShortcut(nil, for: name) }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                    .accessibilityLabel("清除\(title)快捷键")
                    .disabled(model.settings.shortcuts[name.rawValue] == "" || name.shortcut == nil)
            }
            .fixedSize()
        }
    }

    private func saveShortcut(_ shortcut: KeyboardShortcuts.Shortcut?, for name: KeyboardShortcuts.Name) {
        save { try CabyShortcuts.save(shortcut, for: name, model: model) }
    }

    private var translation: some View {
        SettingsPageScroll {
            SettingsSection(
                "翻译服务",
                footer: "每个服务先选翻译预设，再选使用方式。可同时使用多个服务，翻译浮窗按服务列表顺序分别显示译文。「折叠」的服务只显示标题，点开时才翻译；至少保留一个服务。浮窗中的服务菜单、卡片上的预设菜单与折叠操作都和这里同步。"
            ) {
                if model.profiles.isEmpty {
                    SettingsRow("尚未添加服务", subtitle: "先在「服务」页添加大模型服务") {
                        Button("前往服务") { navigation.page = .services }
                            .buttonStyle(.bordered)
                    }
                } else {
                    let enabled = model.translationProfiles.map(\.id)
                    ForEach(Array(model.profiles.enumerated()), id: \.element.id) { index, profile in
                        if index > 0 { SettingsCardDivider() }
                        let usage: TranslationUsage = !enabled.contains(profile.id) ? .off
                            : model.settings.collapsedTranslationProfileIDs.contains(profile.id) ? .collapsed : .auto
                        let detail = profile.modelID.isEmpty ? "尚未填写模型" : profile.modelID
                        SettingsRow(
                            profile.name,
                            subtitle: profile.id == model.settings.activeProfileID ? "\(detail) · 教学服务" : detail
                        ) {
                            HStack(spacing: 8) {
                                Picker("\(profile.name)使用的翻译预设", selection: Binding(
                                    get: { model.settings.translationPreset(for: profile.id).id },
                                    set: { id in saveSettings { $0.translationPresetIDs[profile.id.uuidString] = id } }
                                )) {
                                    ForEach(model.settings.translationPresets) { Text($0.name).tag($0.id) }
                                }
                                .labelsHidden()
                                .pickerStyle(.menu)
                                .frame(width: 112)
                                Picker(profile.name, selection: Binding(get: { usage }, set: { setUsage($0, of: profile.id) })) {
                                    Text("自动翻译").tag(TranslationUsage.auto)
                                    Text("折叠").tag(TranslationUsage.collapsed)
                                    Text("不使用").tag(TranslationUsage.off)
                                }
                                .labelsHidden()
                                .pickerStyle(.menu)
                                .frame(width: 112)
                            }
                        }
                    }
                }
            }

            TranslationPresetSection(model: model) { reports = $0 }

            SettingsSection("语言与处理") {
                SettingsRow("目标语言", subtitle: "「自动」优先译为讲解语言，原文已是讲解语言时译为英语") {
                    Picker("目标语言", selection: device(\.translationTarget)) {
                        Text("自动").tag(nil as String?)
                        ForEach(TranslationText.languages, id: \.self) { Text($0).tag(Optional($0)) }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(width: 132)
                }
                SettingsCardDivider()
                SettingsRow("去掉代码注释符号", subtitle: "划词或截图的内容全是注释时，去掉 //、#、/* */ 等符号再翻译") {
                    Toggle("去掉代码注释符号", isOn: device(\.stripsCommentMarkers))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
                SettingsCardDivider()
                SettingsRow("自动复制首个译文", subtitle: "第一个服务翻译完成后，把译文复制到剪贴板") {
                    Toggle("自动复制首个译文", isOn: device(\.copiesFirstTranslation))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
            }

            SettingsSection(
                "翻译浮窗",
                footer: "「上次位置」沿用上次关闭浮窗时的位置与宽度。浮窗钉住时保持原位；从教学浮窗转去翻译时接在教学浮窗旁。浮窗工具栏的原文框按钮或 ⌘I 可临时显示或隐藏原文框，取词或识别失败时总会显示原文框。"
            ) {
                SettingsRow("划词与截图翻译位置", subtitle: "划词翻译、截图翻译与截图识字的浮窗出现位置") {
                    placementPicker("划词与截图翻译位置", \.translationPlacement)
                }
                SettingsCardDivider()
                SettingsRow("输入翻译位置", subtitle: "输入翻译的浮窗出现位置") {
                    placementPicker("输入翻译位置", \.inputTranslationPlacement)
                }
                SettingsCardDivider()
                SettingsRow("显示语言栏", subtitle: "在原文框下方显示目标语言与「翻译」按钮") {
                    Toggle("显示语言栏", isOn: device(\.showsTranslationLanguageBar))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
                SettingsCardDivider()
                SettingsRow("划词翻译显示原文框", subtitle: "关闭后划词翻译只显示译文") {
                    Toggle("划词翻译显示原文框", isOn: device(\.showsSelectionTranslationInput))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
                SettingsCardDivider()
                SettingsRow("截图翻译显示原文框", subtitle: "关闭后截图翻译只显示译文") {
                    Toggle("截图翻译显示原文框", isOn: device(\.showsScreenshotTranslationInput))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
            }

            feedback
        }
    }

    private enum TranslationUsage { case auto, collapsed, off }

    private func setUsage(_ usage: TranslationUsage, of id: UUID) {
        let enabled = model.translationProfiles.map(\.id)
        saveSettings {
            $0.setTranslationProfile(id, enabled: usage != .off, current: enabled, collapsed: usage == .collapsed)
        }
    }

    private func placementPicker(_ title: String, _ key: WritableKeyPath<DeviceSettings, DeviceSettings.PanelPlacement>) -> some View {
        Picker(title, selection: device(key)) {
            Text("跟随鼠标").tag(DeviceSettings.PanelPlacement.mouse)
            Text("屏幕中央").tag(DeviceSettings.PanelPlacement.center)
            Text("上次位置").tag(DeviceSettings.PanelPlacement.last)
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .frame(width: 132)
    }

    private var teaching: some View {
        SettingsPageScroll {
            SettingsSection("教学语言") {
                SettingsRow("讲解语言", subtitle: "代码解释与语法讲解使用的自然语言") {
                    TextField("简体中文", text: knowledge(\.teachingLanguage))
                        .textFieldStyle(.roundedBorder)
                        .accessibilityLabel("讲解语言")
                        .frame(width: 176)
                }
                SettingsCardDivider()
                SettingsRow("保留英文术语", subtitle: "讲解时保留常见编程概念的英文原词") {
                    Toggle("保留英文术语", isOn: knowledge(\.keepsEnglishTerms))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
            }

            SettingsSection("讲解方式") {
                SettingsRow("默认教学模式", subtitle: "打开教学浮窗时默认展示的讲解结构") {
                    SegmentedPillControl(
                        items: TeachingMode.allCases.map { .init($0.displayName, value: $0) },
                        selection: model.settings.defaultMode
                    ) { mode in
                        saveSettings { $0.defaultMode = mode }
                    }
                    .fixedSize()
                }
                SettingsCardDivider()
                SettingsRow("知识点展示方式", subtitle: "逐张翻看语法知识点，或在一页内按顺序通览") {
                    SegmentedPillControl(
                        items: [.init("逐卡", value: DeviceSettings.LessonLayout.cards),
                                .init("通览", value: DeviceSettings.LessonLayout.overview)],
                        selection: model.settings.lessonLayout
                    ) { layout in
                        saveSettings { $0.lessonLayout = layout }
                    }
                    .fixedSize()
                }
                SettingsCardDivider()
                SettingsRow("继承后的教学", subtitle: "知识点由已掌握语言继承而来时的处理策略") {
                    Picker("继承后的教学", selection: knowledge(\.inheritancePolicy)) {
                        Text("仅讲目标语言写法").tag(InheritancePolicy.briefSyntax)
                        Text("跳过对应知识点").tag(InheritancePolicy.skipAll)
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(width: 164)
                    .accessibilityLabel("继承后的教学")
                }
                SettingsCardDivider()
                SettingsRow("默认展开知识点侧边栏", subtitle: "打开教学浮窗时自动在右侧展开本次涉及知识点") {
                    Toggle("默认展开知识点侧边栏", isOn: device(\.showsTopicsInSidebar))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
            }

            SettingsSection("学习画像与知识规则") {
                SettingsRow("学习画像", subtitle: "主身份、领域标签与常用语言，用于调整讲解深度") {
                    Button("编辑…") { learningSheet = .preferences }
                        .buttonStyle(.bordered)
                        .controlSize(.regular)
                }
                SettingsCardDivider()
                SettingsRow("继承规则", subtitle: "跨语言同步组与继承关系，决定掌握状态如何自动推导") {
                    Button("编辑…") { learningSheet = .rules }
                        .buttonStyle(.bordered)
                        .controlSize(.regular)
                }
            }

            SettingsSection(
                "源码上下文",
                footer: "开启后，发送选区时会附加当前文档中可读取的有限上下文。"
            ) {
                SettingsRow("默认读取完整上下文", subtitle: "划词解释时自动尝试读取当前文件的上下文片段") {
                    Toggle("默认读取完整上下文", isOn: device(\.readsContext))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
            }

            feedback
        }
        .sheet(item: $learningSheet) { item in
            switch item {
            case .preferences:
                LearningPreferences(knowledge: model.knowledge) { learner, language, retainsEnglish, policy in
                    try model.updateKnowledge { knowledge in
                        knowledge.learner = learner
                        knowledge.teachingLanguage = language
                        knowledge.keepsEnglishTerms = retainsEnglish
                        knowledge.inheritancePolicy = policy
                    }
                }
            case .rules:
                KnowledgeRuleSettings(knowledge: model.knowledge) { syncEnabled, syncGroups, rules in
                    try model.updateKnowledge { knowledge in
                        knowledge.syncEnabled = syncEnabled
                        knowledge.syncGroups = syncGroups
                        knowledge.catalog.inheritanceRules = rules
                    }
                }
            }
        }
    }

    private enum LearningSheet: String, Identifiable {
        case preferences, rules
        var id: Self { self }
    }

    @ViewBuilder private var feedback: some View {
        if !reports.isEmpty {
            SettingsStatusBanner(text: reports, symbol: "info.circle", tone: .neutral)
        }
    }

    private func device<T>(_ key: WritableKeyPath<DeviceSettings, T>) -> Binding<T> {
        Binding(get: { model.settings[keyPath: key] }, set: { value in saveSettings { $0[keyPath: key] = value } })
    }

    private func saveSettings(_ edit: (inout DeviceSettings) -> Void) {
        save { try model.updateSettings(edit) }
    }

    private func save(_ operation: () throws -> Void) {
        do {
            try operation()
            reports = ""
        } catch { reports = error.localizedDescription }
    }

    private func knowledge<T>(_ key: WritableKeyPath<KnowledgeData, T>) -> Binding<T> {
        Binding(get: { model.knowledge[keyPath: key] }, set: { value in
            save { try model.updateKnowledge { $0[keyPath: key] = value } }
        })
    }

    private func setLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
            startsAtLogin = SMAppService.mainApp.status == .enabled
            reports = SMAppService.mainApp.status == .requiresApproval ? "需要在系统设置的登录项中确认。" : ""
        } catch {
            reports = error.localizedDescription
        }
    }
}

/// 系统设置式的导航行：彩色图标块，窗口在前台时选中行用强调色。
private struct SettingsSidebarRow: View {
    let page: SettingsView.Page
    let selected: Bool
    let action: () -> Void
    @Environment(\.controlActiveState) private var activeState

    private var emphasized: Bool { selected && activeState == .key }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: page.symbol)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 20, height: 20)
                    .background(page.tint.gradient, in: .rect(cornerRadius: 5, style: .continuous))
                Text(page.rawValue)
                    .font(.system(size: 13))
                    .foregroundStyle(emphasized ? Color.white : Color.primary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 6)
            .frame(height: 30)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(emphasized ? Color.accentColor : Color.primary.opacity(0.08))
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct SettingsSidebarBackdrop: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar
        view.blendingMode = .behindWindow
        view.state = .followsWindowActiveState
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

@MainActor
extension DeviceSettings.Theme {
    var nsAppearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

extension TeachingMode {
    var displayName: String {
        switch self {
        case .logicOnly: "逻辑概览"
        case .logicAndSyntax: "逻辑 + 语法"
        case .syntaxOnly: "仅语法"
        }
    }
}
