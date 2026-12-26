import Foundation
import KeyboardShortcuts

@MainActor
struct CabyShortcut {
    // 原始值是 device-settings.json 和 KeyboardShortcuts 共用的持久化键。
    enum Action: String {
        case explainSelection = "selection", manualInput = "manual", screenshotTeaching = "screenshot"
        case translateSelection, translateScreenshot, inputTranslation, recognizeScreenshot
    }

    let action: Action
    let title: String
    let purpose: String
    let defaultShortcut: KeyboardShortcuts.Shortcut?
    // 构造 Name 会写 UserDefaults 并注册默认键，只有接入系统时才构造。
    var name: KeyboardShortcuts.Name { .init(action.rawValue, default: defaultShortcut) }

    private init(_ action: Action, _ title: String, _ purpose: String, _ shortcut: KeyboardShortcuts.Shortcut? = nil) {
        self.action = action
        self.title = title
        self.purpose = purpose
        defaultShortcut = shortcut
    }

    static let groups: [[Self]] = [
        [
            .init(.explainSelection, "划词解释", "讲解当前应用中选中的代码", .init(.c, modifiers: [.option])),
            .init(.manualInput, "手动输入", "打开可输入或粘贴代码的浮窗", .init(.c, modifiers: [.option, .shift])),
            .init(.screenshotTeaching, "截图教学", "截取屏幕区域并识别代码", .init(.s, modifiers: [.option, .shift])),
        ],
        [
            .init(.translateSelection, "划词翻译", "翻译当前应用中选中的文字", .init(.d, modifiers: [.option])),
            .init(.translateScreenshot, "截图翻译", "识别截图中的文字并立即翻译", .init(.s, modifiers: [.option])),
            .init(.inputTranslation, "输入翻译", "输入或粘贴原文，按回车翻译", .init(.a, modifiers: [.option])),
            .init(.recognizeScreenshot, "截图识字", "识别并复制截图中的文字"),
        ],
    ]
    static let all = groups.flatMap { $0 }
    static let names = all.map(\.name)

    static func install(_ shortcuts: [String: String], run: @escaping (Action) -> Void) {
        for shortcut in all {
            let name = shortcut.name
            let current = name.shortcut
            let saved = shortcut.savedShortcut(in: shortcuts, fallback: current)
            if current != saved { name.shortcut = saved }
        }
        for shortcut in all {
            KeyboardShortcuts.onKeyUp(for: shortcut.name) { run(shortcut.action) }
        }
    }

    func savedShortcut(
        in shortcuts: [String: String], fallback: KeyboardShortcuts.Shortcut?
    ) -> KeyboardShortcuts.Shortcut? {
        guard let saved = shortcuts[action.rawValue] else { return fallback }
        if saved.isEmpty { return nil }
        return (try? JSONDecoder().decode(KeyboardShortcuts.Shortcut.self, from: Data(saved.utf8))) ?? fallback
    }

    private struct Conflict: LocalizedError {
        let title: String
        var errorDescription: String? { "快捷键已用于「\(title)」，请换一个组合。" }
    }

    func saveRecording(
        _ shortcut: KeyboardShortcuts.Shortcut?, initial: KeyboardShortcuts.Shortcut?, model: CabyModel
    ) throws {
        do {
            if let shortcut, let other = Self.all.first(where: { $0.action != action && $0.name.shortcut == shortcut }) {
                throw Conflict(title: other.title)
            }
            let saved = try Self.encoded(shortcut)
            try model.updateSettings { $0.shortcuts[action.rawValue] = saved }
        } catch {
            // Recorder 先改系统注册再回调，回滚还会注销占用同一组合的原动作。
            name.shortcut = savedShortcut(in: model.settings.shortcuts, fallback: initial)
            KeyboardShortcuts.enable(Self.names)
            throw error
        }
    }

    static func restoreDefaults(model: CabyModel) throws {
        var shortcuts = model.settings.shortcuts
        for name in names { shortcuts[name.rawValue] = try encoded(name.defaultShortcut) }
        try model.updateSettings { $0.shortcuts = shortcuts }
        // 清除旧注册，避免交换过的按键在逐项恢复时互相注销。
        for name in names { KeyboardShortcuts.setShortcut(nil, for: name) }
        for name in names { KeyboardShortcuts.setShortcut(name.defaultShortcut, for: name) }
    }

    private static func encoded(_ shortcut: KeyboardShortcuts.Shortcut?) throws -> String {
        try shortcut.map { String(decoding: try JSONEncoder().encode($0), as: UTF8.self) } ?? ""
    }
}
