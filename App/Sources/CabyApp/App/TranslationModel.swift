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

    private let app: CabyModel
    private(set) var source = Source.selection
    private(set) var text = ""
    private(set) var uncertain = false
    private(set) var captureError: String?
    private(set) var recognitionNotice: String?
    private(set) var result = ""
    private(set) var errorMessage: String?
    private(set) var needsSettings = false
    var pinned = false
    private var request: Task<Void, Never>?
    private var requestProfileName: String?
    @ObservationIgnored private var flush: Task<Void, Never>?
    @ObservationIgnored private var pending = ""

    init(app: CabyModel) {
        self.app = app
    }

    var isGenerating: Bool { request != nil }
    var profile: APIProfile? { app.activeProfile }
    var resultProfileName: String? { result.isEmpty ? profile?.name : requestProfileName }
    var target: String? { app.settings.translationTarget }

    func load(_ source: Source, text: String, uncertain: Bool, error: String?) {
        self.source = source
        self.text = source == .selection || source == .screenshot ? TranslationText.joinSoftWraps(text) : text
        self.uncertain = uncertain
        captureError = error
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
        request?.cancel()
        request = nil
        requestProfileName = nil
        recognitionNotice = nil
        flush?.cancel()
        flush = nil
        pending = ""
        result = ""
        errorMessage = nil
        needsSettings = false
    }

    func translate() {
        resetResult()
        guard text.contains(where: { !$0.isWhitespace }) else { return }
        guard text.count <= PromptBuilder.maximumSourceLength else {
            errorMessage = "每次最多翻译 \(PromptBuilder.maximumSourceLength) 个字符，请缩短原文。"
            return
        }
        guard var profile else { return }
        requestProfileName = profile.name
        profile.thinkingEffort = .off
        let system = PromptBuilder.translation(source: text, target: target, teachingLanguage: app.knowledge.teachingLanguage)
        request = Task { [text] in
            guard !Task.isCancelled else { return }
            do {
                let key = try app.profileKey(for: profile.id)
                for try await event in app.client.stream(profile: profile, apiKey: key, system: system, user: text) {
                    try Task.checkCancellation()
                    if case let .textDelta(delta) = event { append(delta) }
                }
                try Task.checkCancellation()
                if result.isEmpty && pending.isEmpty { throw LLMClientError.invalidResponse }
            } catch {
                guard !Task.isCancelled else { return }
                errorMessage = error.localizedDescription
                if let failure = error as? LLMClientError {
                    needsSettings = [.missingAPIKey, .missingModel, .invalidBaseURL, .unauthorized].contains(failure)
                }
            }
            flush?.cancel()
            publish()
            request = nil
        }
    }

    private func append(_ delta: String) {
        pending += delta
        guard flush == nil else { return }
        flush = Task {
            try? await Task.sleep(for: .milliseconds(33))
            guard !Task.isCancelled else { return }
            publish()
        }
    }

    private func publish() {
        result += pending
        pending = ""
        flush = nil
    }
}
