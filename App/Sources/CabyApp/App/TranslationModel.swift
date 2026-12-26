import AppKit
import CabyCore
import Observation

@MainActor @Observable
final class TranslationModel {
    enum Source: String {
        case selection = "划词翻译"
        case screenshot = "截图翻译"
        case input = "输入翻译"
        case recognition = "截图识字"
        case teaching = "翻译原文"
    }

    /// 一个翻译服务的结果卡片。卡片保留发起请求时的服务快照，生成中改设置不影响本次结果。
    @MainActor @Observable
    final class Lane: Identifiable {
        nonisolated let id: UUID
        fileprivate(set) var profile: APIProfile
        fileprivate(set) var submittedPreset: TranslationPreset?
        fileprivate(set) var result = ""
        fileprivate(set) var failure: RequestFailure?
        fileprivate(set) var waitingSince: Date?
        fileprivate var request: Task<Void, Never>?
        @ObservationIgnored private var flush: Task<Void, Never>?
        @ObservationIgnored private var pending = ""

        init(profile: APIProfile) {
            id = profile.id
            self.profile = profile
        }

        var isGenerating: Bool { request != nil }
        var canRetry: Bool { submittedPreset != nil }

        func finish() {
            request = nil
            waitingSince = nil
            flush?.cancel()
            publish()
            pending = ""
        }

        fileprivate func reset() {
            request?.cancel()
            pending = ""
            finish()
            submittedPreset = nil
            result = ""
            failure = nil
        }

        func append(_ delta: String) {
            guard !delta.isEmpty else { return }
            pending += delta
            guard flush == nil else { return }
            flush = Task {
                try? await Task.sleep(for: .milliseconds(33))
                guard !Task.isCancelled else { return }
                publish()
            }
        }

        private func publish() {
            flush = nil
            // 先保留缩进，收到首个正文字符再一起显示和允许复制。
            guard !pending.isEmpty, !result.isEmpty || pending.contains(where: { !$0.isWhitespace }) else { return }
            waitingSince = nil
            result += pending
            pending = ""
        }
    }

    private let app: CabyModel
    private(set) var source = Source.selection
    private(set) var text = ""
    private(set) var uncertain = false
    private(set) var captureError: String?
    private(set) var recognitionNotice: String?
    private var inputError: String?
    private var settingsError: String?
    var errorMessage: String? { settingsError ?? inputError }
    private(set) var lanes: [Lane] = []
    var pinned = false
    let copyFeedback = CopyFeedback<UUID>()
    /// 补翻和重试沿用已提交的原文与目标语言，避免混入尚未提交的编辑。
    private(set) var submission: (text: String, target: String?, teachingLanguage: String, isMarkdown: Bool)?

    init(app: CabyModel) {
        self.app = app
    }

    var profiles: [APIProfile] { app.profiles }
    var readingSize: DeviceSettings.ReadingSize { app.settings.readingSize }
    var translationProfiles: [APIProfile] { app.translationProfiles }
    var target: String? { app.settings.translationTarget }
    var showsLanguageBar: Bool { app.settings.showsTranslationLanguageBar }
    var hasText: Bool { text.contains { !$0.isWhitespace } }
    var draftChanged: Bool { submission.map { !$0.text.utf8.elementsEqual(text.utf8) } ?? false }

    // 取词失败或原文尚未提交时保留编辑框，不改动用户的显示偏好。
    private var inputSetting: WritableKeyPath<DeviceSettings, Bool>? {
        guard submission != nil else { return nil }
        switch source {
        case .selection, .teaching: return \.showsSelectionTranslationInput
        case .screenshot: return \.showsScreenshotTranslationInput
        case .input, .recognition: return nil
        }
    }

    var canToggleInput: Bool { inputSetting != nil }
    var showsInput: Bool { inputSetting.map { app.settings[keyPath: $0] } ?? true }

    func toggleInput() {
        guard let inputSetting else { return }
        _ = saveSettings { $0[keyPath: inputSetting].toggle() }
    }

    func load(_ source: Source, text: String, uncertain: Bool, error: String?) {
        self.source = source
        if source == .selection || source == .screenshot {
            self.text = TranslationText.prepareCapturedText(text, stripsCommentMarkers: app.settings.stripsCommentMarkers)
        } else {
            self.text = text
        }
        self.uncertain = uncertain
        captureError = error
        if source == .recognition {
            resetResult()
            guard error == nil else { return }
            recognitionNotice = NSPasteboard.general.copyText(text)
                ? "已复制识别文字。按 ↩ 翻译。" : "未能复制识别文字。按 ↩ 翻译。"
        } else {
            translate()
        }
    }

    /// 编辑原文时保留上一次译文，按回车再重新翻译，避免浮窗随输入反复伸缩。
    func edit(_ value: String) {
        text = value
        if inputError != nil, value.count <= PromptBuilder.maximumSourceLength { inputError = nil }
        captureError = nil
        uncertain = false
    }

    func selectTarget(_ language: String?) {
        guard language != target, saveSettings({ $0.translationTarget = language }) else { return }
        retry()
    }

    func resetResult() {
        lanes.forEach { $0.reset() }
        lanes = translationProfiles.map(Lane.init)
        copyFeedback.clear()
        submission = nil
        recognitionNotice = nil
        settingsError = nil
        inputError = nil
    }

    func translate() {
        resetResult()
        guard hasText else { return }
        guard text.count <= PromptBuilder.maximumSourceLength else {
            inputError = "每次最多翻译 \(PromptBuilder.maximumSourceLength) 个字符，请缩短原文。"
            return
        }
        submission = (text, target, app.knowledge.effectiveTeachingLanguage, TranslationText.isMarkdown(text))
        lanes.forEach(start)
    }

    func stop(_ lane: Lane) {
        lane.request?.cancel()
        lane.finish()
    }

    /// ⌘R 只重试参与过本次翻译的卡片。新启用的空卡片等用户单独确认。
    func retry(_ lane: Lane? = nil) {
        guard submission != nil else { return }
        submission?.target = target
        if let lane {
            start(lane)
        } else {
            for lane in lanes where lane.canRetry {
                start(lane)
            }
        }
    }

    func isCollapsed(_ lane: Lane) -> Bool {
        app.settings.collapsedTranslationProfileIDs.contains(lane.id)
    }

    // 设置失败属于窗口提示。卡片内的错误表示该卡片尝试过翻译，可以参与重试。
    private func saveSettings(_ edit: (inout DeviceSettings) -> Void) -> Bool {
        do {
            try app.updateSettings(edit)
            settingsError = nil
            return true
        } catch {
            settingsError = error.localizedDescription
            return false
        }
    }

    /// 折叠的服务不发请求；展开时补翻本次原文。
    func toggleCollapsed(_ lane: Lane) {
        guard currentProfile(for: lane) != nil else { return }
        let collapsed = !isCollapsed(lane)
        guard saveSettings({ $0.setTranslationCollapsed(collapsed, for: lane.id) }) else { return }
        if collapsed {
            if copyFeedback.target == lane.id { copyFeedback.clear() }
            lane.reset()
        } else if submission != nil && lane.result.isEmpty && !lane.isGenerating {
            start(lane)
        }
    }

    /// 换服务时一次保存新列表，保留其他卡片的结果，只为新服务补翻。
    func toggle(_ profile: APIProfile, replacing lane: Lane? = nil) {
        guard profiles.contains(where: { $0.id == profile.id }) else { return }
        var ids = translationProfiles.map(\.id)
        if let lane {
            guard !ids.contains(profile.id), let index = ids.firstIndex(of: lane.id) else { return }
            ids.remove(at: index)
        }
        let enabling = !ids.contains(profile.id)
        guard saveSettings({ $0.setTranslationProfile(profile.id, enabled: enabling, current: ids) }) else { return }
        syncProfiles()
        if enabling, let added = lanes.first(where: { $0.id == profile.id }) { start(added) }
    }

    /// 设置页增加的服务先显示空卡片，等用户在浮窗明确选择要翻译的原文。
    func syncProfiles() {
        var old = Dictionary(uniqueKeysWithValues: lanes.map { ($0.id, $0) })
        lanes = translationProfiles.map { profile in
            let lane = old.removeValue(forKey: profile.id) ?? Lane(profile: profile)
            if isCollapsed(lane) { lane.reset() }
            if !lane.canRetry { lane.profile = profile }
            return lane
        }
        old.values.forEach { $0.reset() }
        if let id = copyFeedback.target, !lanes.contains(where: { $0.id == id && !isCollapsed($0) }) {
            copyFeedback.clear()
        }
    }

    private func currentProfile(for lane: Lane) -> APIProfile? {
        guard lanes.contains(where: { $0 === lane }) else { return nil }
        return translationProfiles.first { $0.id == lane.id }
    }

    var presets: [TranslationPreset] { app.settings.translationPresets }

    func preset(of lane: Lane) -> TranslationPreset {
        app.settings.translationPreset(for: lane.id)
    }

    /// 卡片里切换预设：同步到设置，已有原文时只重新翻译这一张卡片。
    func select(_ preset: TranslationPreset, for lane: Lane) {
        guard currentProfile(for: lane) != nil, presets.contains(where: { $0.id == preset.id }),
              saveSettings({ $0.selectTranslationPreset(preset.id, for: lane.id) }) else { return }
        start(lane)
    }

    var firstExpandedLane: Lane? {
        let first = translationProfiles.first { !app.settings.collapsedTranslationProfileIDs.contains($0.id) }
        return lanes.first { $0.id == first?.id }
    }

    func copy(_ lane: Lane) {
        guard currentProfile(for: lane) != nil, !isCollapsed(lane) else { return }
        copyFeedback.copy(lane.result, for: lane.id)
    }

    private func start(_ lane: Lane) {
        guard let submission, let saved = currentProfile(for: lane), !isCollapsed(lane) else { return }
        let preset = preset(of: lane)
        if copyFeedback.target == lane.id { copyFeedback.clear() }
        lane.reset()
        lane.profile = saved
        lane.submittedPreset = preset
        lane.waitingSince = .now
        lane.request = Task { [weak self, app] in
            guard !Task.isCancelled else { return }
            // 读取凭据前再次确认目标，避免排队期间地址和 Key 一起更换。
            guard self?.currentProfile(for: lane) == saved, self?.isCollapsed(lane) == false else {
                lane.finish()
                lane.failure = .init("服务设置已更新，请重试。")
                return
            }
            do {
                var profile = saved
                let key = try app.profileKey(for: lane.id)
                preset.apply(to: &profile)
                let request = PromptBuilder.translation(
                    preset: preset, source: submission.text, target: submission.target,
                    teachingLanguage: submission.teachingLanguage, isMarkdown: submission.isMarkdown
                )
                for try await event in app.client.stream(
                    profile: profile, apiKey: key, system: request.system, user: request.user
                ) {
                    try Task.checkCancellation()
                    if case let .textDelta(delta) = event { lane.append(delta) }
                }
                try Task.checkCancellation()
            } catch {
                guard !Task.isCancelled else { return }
                lane.failure = .init(error)
            }
            lane.finish()
            guard lane.failure == nil else { return }
            guard !lane.result.isEmpty else {
                lane.failure = .init(LLMClientError.invalidResponse)
                return
            }
            // 只复制服务列表里第一个未折叠服务的译文，其他服务先返回也不抢剪贴板。
            if let self, app.settings.copiesFirstTranslation, firstExpandedLane === lane {
                copy(lane)
            }
        }
    }
}
