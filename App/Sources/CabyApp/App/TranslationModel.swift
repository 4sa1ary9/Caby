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
        let profile: APIProfile
        fileprivate(set) var result = ""
        fileprivate(set) var errorMessage: String?
        fileprivate(set) var needsSettings = false
        fileprivate var request: Task<Void, Never>?
        @ObservationIgnored fileprivate var flush: Task<Void, Never>?
        @ObservationIgnored fileprivate var pending = ""

        init(profile: APIProfile) { self.profile = profile }

        nonisolated var id: UUID { profile.id }
        var isGenerating: Bool { request != nil }

        fileprivate func reset() {
            request?.cancel()
            request = nil
            flush?.cancel()
            flush = nil
            pending = ""
            result = ""
            errorMessage = nil
            needsSettings = false
        }

        fileprivate func append(_ delta: String) {
            pending += delta
            guard flush == nil else { return }
            flush = Task {
                try? await Task.sleep(for: .milliseconds(33))
                guard !Task.isCancelled else { return }
                publish()
            }
        }

        fileprivate func publish() {
            result += pending
            pending = ""
            flush = nil
        }
    }

    private let app: CabyModel
    private(set) var source = Source.selection
    private(set) var text = ""
    private(set) var uncertain = false
    private(set) var captureError: String?
    private(set) var recognitionNotice: String?
    private(set) var errorMessage: String?
    private(set) var lanes: [Lane] = []
    var showsInput = true
    var pinned = false
    var copiedID: UUID?
    /// 补翻和重试沿用已提交的原文与目标语言，避免混入尚未提交的编辑。
    private(set) var submission: (text: String, target: String?, isMarkdown: Bool)?

    init(app: CabyModel) {
        self.app = app
    }

    var profiles: [APIProfile] { app.profiles }
    var translationProfiles: [APIProfile] { app.translationProfiles }
    var target: String? { app.settings.translationTarget }
    var showsLanguageBar: Bool { app.settings.showsTranslationLanguageBar }
    var hasText: Bool { text.contains { !$0.isWhitespace } }

    func load(_ source: Source, text: String, uncertain: Bool, error: String?) {
        self.source = source
        if source == .selection || source == .screenshot {
            self.text = TranslationText.prepareCapturedText(text, stripsCommentMarkers: app.settings.stripsCommentMarkers)
        } else {
            self.text = text
        }
        self.uncertain = uncertain
        captureError = error
        showsInput = switch source {
        case .selection, .teaching: app.settings.showsSelectionTranslationInput || error != nil
        case .screenshot: app.settings.showsScreenshotTranslationInput || error != nil
        case .input, .recognition: true
        }
        if source == .recognition {
            resetResult()
            guard error == nil else { return }
            NSPasteboard.general.clearContents()
            recognitionNotice = NSPasteboard.general.setString(text, forType: .string)
                ? "已复制识别文字。按 ↩ 翻译。" : "未能复制识别文字。按 ↩ 翻译。"
        } else {
            translate()
        }
    }

    /// 编辑原文时保留上一次译文，按回车再重新翻译，避免浮窗随输入反复伸缩。
    func edit(_ value: String) {
        text = value
        captureError = nil
        uncertain = false
    }

    func selectTarget(_ language: String?) {
        guard language != target else { return }
        do {
            try app.updateSettings { $0.translationTarget = language }
            if recognitionNotice == nil { translate() }
        } catch {
            resetResult()
            errorMessage = error.localizedDescription
        }
    }

    func resetResult() {
        lanes.forEach { $0.reset() }
        lanes = translationProfiles.map(Lane.init)
        copiedID = nil
        submission = nil
        recognitionNotice = nil
        errorMessage = nil
    }

    func translate() {
        resetResult()
        guard hasText else { return }
        guard text.count <= PromptBuilder.maximumSourceLength else {
            errorMessage = "每次最多翻译 \(PromptBuilder.maximumSourceLength) 个字符，请缩短原文。"
            return
        }
        submission = (text, target, TranslationText.isMarkdown(text))
        lanes.filter { !isCollapsed($0) }.forEach(start)
    }

    func retry(_ lane: Lane) {
        guard submission != nil else { return translate() }
        start(lane)
    }

    func isCollapsed(_ lane: Lane) -> Bool {
        app.settings.collapsedTranslationProfileIDs.contains(lane.id)
    }

    /// 折叠的服务不发请求；展开时补翻本次原文。
    func toggleCollapsed(_ lane: Lane) {
        let collapsed = !isCollapsed(lane)
        do {
            try app.updateSettings { $0.setTranslationCollapsed(collapsed, for: lane.id) }
        } catch {
            lane.errorMessage = error.localizedDescription
            return
        }
        if collapsed {
            lane.reset()
        } else if submission != nil && lane.result.isEmpty && !lane.isGenerating {
            start(lane)
        }
    }

    /// 浮窗内开关翻译服务：保留其余服务的结果，只为新开启的服务补翻。至少保留一个服务。
    func toggle(_ profile: APIProfile) {
        let ids = translationProfiles.map(\.id)
        do {
            try app.updateSettings { $0.setTranslationProfile(profile.id, enabled: !ids.contains(profile.id), current: ids) }
        } catch {
            errorMessage = error.localizedDescription
            return
        }
        let kept = translationProfiles.map { profile in lanes.first { $0.id == profile.id } ?? Lane(profile: profile) }
        lanes.filter { lane in !kept.contains { $0 === lane } }.forEach { $0.reset() }
        lanes = kept
        if submission != nil {
            lanes.filter { $0.result.isEmpty && !$0.isGenerating && $0.errorMessage == nil && !isCollapsed($0) }
                .forEach(start)
        }
    }

    var presets: [TranslationPreset] { app.settings.translationPresets }

    func preset(of lane: Lane) -> TranslationPreset { app.settings.translationPreset(for: lane.id) }

    /// 卡片里切换预设：同步到设置，已有原文时只重新翻译这一张卡片。
    func select(_ preset: TranslationPreset, for lane: Lane) {
        do {
            try app.updateSettings { $0.translationPresetIDs[lane.id.uuidString] = preset.id }
        } catch {
            lane.errorMessage = error.localizedDescription
            return
        }
        if submission != nil && !isCollapsed(lane) { start(lane) }
    }

    func copy(_ lane: Lane) {
        NSPasteboard.general.clearContents()
        if NSPasteboard.general.setString(lane.result, forType: .string) { copiedID = lane.id }
    }

    private func start(_ lane: Lane) {
        guard let submission else { return }
        lane.reset()
        lane.request = Task { [weak self, app] in
            guard !Task.isCancelled else { return }
            var finished = false
            do {
                var profile = app.profiles.first { $0.id == lane.id } ?? lane.profile
                let key = try app.profileKey(for: lane.id)
                let preset = app.settings.translationPreset(for: lane.id)
                profile.thinkingEffort = preset.thinkingEffort
                profile.temperature = preset.temperature ?? profile.temperature
                profile.maxOutputTokens = preset.maxOutputTokens
                let request = PromptBuilder.translation(
                    preset: preset, source: submission.text, target: submission.target,
                    teachingLanguage: app.knowledge.teachingLanguage, isMarkdown: submission.isMarkdown
                )
                for try await event in app.client.stream(
                    profile: profile, apiKey: key, system: request.system, user: request.user
                ) {
                    try Task.checkCancellation()
                    if case let .textDelta(delta) = event { lane.append(delta) }
                }
                try Task.checkCancellation()
                if lane.result.isEmpty && lane.pending.isEmpty { throw LLMClientError.invalidResponse }
                finished = true
            } catch {
                guard !Task.isCancelled else { return }
                lane.errorMessage = error.localizedDescription
                if let failure = error as? LLMClientError {
                    lane.needsSettings = [.missingAPIKey, .missingModel, .invalidBaseURL, .unauthorized].contains(failure)
                }
            }
            lane.flush?.cancel()
            lane.publish()
            lane.request = nil
            // 只复制服务列表里第一个未折叠服务的译文，其他服务先返回也不抢剪贴板。
            if finished, let self, app.settings.copiesFirstTranslation,
               lanes.first(where: { !isCollapsed($0) }) === lane {
                copy(lane)
            }
        }
    }
}
