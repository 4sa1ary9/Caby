import Foundation

public struct DeviceSettings: Codable, Equatable, Sendable {
    public static let defaultSidebarWidth = 325.0

    public var onboardingCompleted = false
    public var defaultMode: TeachingMode = .logicAndSyntax
    public var lessonLayout: LessonLayout = .cards
    public var resultHeight: Double?
    public var readingSize: ReadingSize = .standard
    public var showsTopicsInSidebar = false
    public var sidebarWidth = defaultSidebarWidth
    public var panelPinned = false
    public var activeProfileID: UUID?
    /// 同时用于翻译的服务；为空时沿用教学服务。
    public var translationProfileIDs: [UUID] = []
    public var collapsedTranslationProfileIDs: [UUID] = []
    public var translationTarget: String?
    public var showsTranslationLanguageBar = true
    public var showsSelectionTranslationInput = true
    public var showsScreenshotTranslationInput = true
    /// 划词、截图与截图识字的翻译浮窗位置。
    public var translationPlacement: PanelPlacement = .mouse
    public var inputTranslationPlacement: PanelPlacement = .mouse
    public var translationPanelFrame: String?
    public var stripsCommentMarkers = true
    public var translationPresets: [TranslationPreset] = [.translate, .polish]
    /// 各翻译服务使用的预设，键为服务 ID；未指定或预设已删除时用「翻译」。
    public var translationPresetIDs: [String: UUID] = [:]
    public var copiesFirstTranslation = false
    public var readsContext = false
    public var showsSelectionIcon = false
    public var historyEnabled = true
    public var historyLimit = 100
    public var cacheEnabled = true
    public var theme: Theme = .system
    public var appIcon: AppIcon = .cabbage
    public var menuBarIcon: MenuBarIcon = .cabbage
    public var windowFrame: String?
    public var shortcuts: [String: String] = [:]

    /// 按服务列表顺序返回可用的翻译服务。旧选择都已删除时沿用教学服务。
    public func translationProfiles(from profiles: [APIProfile]) -> [APIProfile] {
        let selected = profiles.filter { translationProfileIDs.contains($0.id) }
        return selected.isEmpty ? profiles.filter { $0.id == activeProfileID } : selected
    }

    package mutating func removeProfile(_ id: UUID, from profiles: [APIProfile]) {
        if activeProfileID == id { activeProfileID = profiles.first { $0.id != id }?.id }
        translationProfileIDs.removeAll { $0 == id }
        setTranslationCollapsed(false, for: id)
        translationPresetIDs[id.uuidString] = nil
    }

    /// 浮窗菜单只改启用状态，设置页同时指定折叠状态。
    public mutating func setTranslationProfile(_ id: UUID, enabled: Bool, current: [UUID], collapsed: Bool? = nil) {
        guard enabled || current != [id] else { return }
        translationProfileIDs = enabled ? (current.contains(id) ? current : current + [id]) : current.filter { $0 != id }
        if let collapsed { setTranslationCollapsed(collapsed, for: id) }
    }

    public func translationPreset(for profileID: UUID) -> TranslationPreset {
        if let selected = translationPresetIDs[profileID.uuidString],
           let preset = translationPresets.first(where: { $0.id == selected }) { return preset }
        return translationPresets.first { $0.mode == .translate } ?? .translate
    }

    public mutating func setTranslationCollapsed(_ collapsed: Bool, for id: UUID) {
        collapsedTranslationProfileIDs.removeAll { $0 == id }
        if collapsed { collapsedTranslationProfileIDs.append(id) }
    }

    public mutating func selectTranslationPreset(_ id: UUID, for profileID: UUID) {
        translationPresetIDs[profileID.uuidString] = id
    }

    public mutating func saveTranslationPreset(_ preset: TranslationPreset) {
        if let index = translationPresets.firstIndex(where: { $0.id == preset.id }) {
            translationPresets[index] = preset
        } else {
            translationPresets.append(preset)
        }
    }

    public mutating func removeTranslationPreset(_ id: UUID) {
        guard let index = translationPresets.firstIndex(where: { $0.id == id && $0.mode == .custom }) else { return }
        translationPresets.remove(at: index)
        translationPresetIDs = translationPresetIDs.filter { $0.value != id }
    }

    public enum LessonLayout: String, Codable, Sendable {
        case overview, cards
    }

    public enum ReadingSize: Int, Codable, CaseIterable, Sendable {
        case small, standard, large, extraLarge
    }

    public enum Theme: String, Codable, CaseIterable, Sendable {
        case system, light, dark
    }

    public enum PanelPlacement: String, Codable, CaseIterable, Sendable {
        case mouse, center, last
    }

    /// 程序坞图标；rawValue 对应打包生成的 AppIcon-<rawValue>.icns。
    public enum AppIcon: String, Codable, CaseIterable, Sendable {
        case cabbage, purple, night, code
    }

    public enum MenuBarIcon: String, Codable, CaseIterable, Sendable {
        case cabbage, solid, code
    }

    public init() {}

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        onboardingCompleted = try values.decode(Bool.self, forKey: .onboardingCompleted)
        defaultMode = try values.decode(TeachingMode.self, forKey: .defaultMode)
        lessonLayout = try values.decodeIfPresent(LessonLayout.self, forKey: .lessonLayout) ?? lessonLayout
        resultHeight = try values.decodeIfPresent(Double.self, forKey: .resultHeight)
        readingSize = try values.decodeIfPresent(ReadingSize.self, forKey: .readingSize) ?? readingSize
        showsTopicsInSidebar = try values.decodeIfPresent(Bool.self, forKey: .showsTopicsInSidebar) ?? showsTopicsInSidebar
        sidebarWidth = try values.decodeIfPresent(Double.self, forKey: .sidebarWidth) ?? sidebarWidth
        panelPinned = try values.decodeIfPresent(Bool.self, forKey: .panelPinned) ?? panelPinned
        activeProfileID = try values.decodeIfPresent(UUID.self, forKey: .activeProfileID)
        translationProfileIDs = try values.decodeIfPresent([UUID].self, forKey: .translationProfileIDs) ?? translationProfileIDs
        collapsedTranslationProfileIDs = try values.decodeIfPresent([UUID].self, forKey: .collapsedTranslationProfileIDs) ?? collapsedTranslationProfileIDs
        translationTarget = try values.decodeIfPresent(String.self, forKey: .translationTarget)
        showsTranslationLanguageBar = try values.decodeIfPresent(Bool.self, forKey: .showsTranslationLanguageBar) ?? showsTranslationLanguageBar
        showsSelectionTranslationInput = try values.decodeIfPresent(Bool.self, forKey: .showsSelectionTranslationInput) ?? showsSelectionTranslationInput
        showsScreenshotTranslationInput = try values.decodeIfPresent(Bool.self, forKey: .showsScreenshotTranslationInput) ?? showsScreenshotTranslationInput
        translationPlacement = try values.decodeIfPresent(PanelPlacement.self, forKey: .translationPlacement) ?? translationPlacement
        inputTranslationPlacement = try values.decodeIfPresent(PanelPlacement.self, forKey: .inputTranslationPlacement) ?? inputTranslationPlacement
        translationPanelFrame = try values.decodeIfPresent(String.self, forKey: .translationPanelFrame)
        stripsCommentMarkers = try values.decodeIfPresent(Bool.self, forKey: .stripsCommentMarkers) ?? stripsCommentMarkers
        translationPresets = try values.decodeIfPresent([TranslationPreset].self, forKey: .translationPresets) ?? translationPresets
        translationPresetIDs = try values.decodeIfPresent([String: UUID].self, forKey: .translationPresetIDs) ?? translationPresetIDs
        copiesFirstTranslation = try values.decodeIfPresent(Bool.self, forKey: .copiesFirstTranslation) ?? copiesFirstTranslation
        readsContext = try values.decode(Bool.self, forKey: .readsContext)
        showsSelectionIcon = try values.decode(Bool.self, forKey: .showsSelectionIcon)
        historyEnabled = try values.decode(Bool.self, forKey: .historyEnabled)
        historyLimit = try values.decode(Int.self, forKey: .historyLimit)
        cacheEnabled = try values.decode(Bool.self, forKey: .cacheEnabled)
        theme = try values.decode(Theme.self, forKey: .theme)
        appIcon = try values.decodeIfPresent(AppIcon.self, forKey: .appIcon) ?? appIcon
        menuBarIcon = try values.decodeIfPresent(MenuBarIcon.self, forKey: .menuBarIcon) ?? menuBarIcon
        windowFrame = try values.decodeIfPresent(String.self, forKey: .windowFrame)
        shortcuts = try values.decode([String: String].self, forKey: .shortcuts)
    }
}
