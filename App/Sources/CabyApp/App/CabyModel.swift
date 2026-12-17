import AppKit
import CabyCore
import Foundation
import Observation

@MainActor @Observable
final class CabyModel {
    enum Page { case input, screenshot, result }

    private struct MissingProfile: LocalizedError {
        var errorDescription: String? { "请先在服务设置中添加并启用一个服务。" }
    }

    private let store: DataStore
    private let secrets: SecretStore
    let presets: [ProviderPreset]
    let client = LLMClient()
    private(set) var settings: DeviceSettings
    private(set) var knowledge: KnowledgeData {
        didSet { refreshKnowledge(previous: oldValue) }
    }
    private(set) var resolvedMastery: [String: ResolvedMastery] = [:]
    private(set) var topicsByID: [String: Topic] = [:]
    private(set) var trackNamesByID: [String: String] = [:]
    private(set) var profiles: [APIProfile]
    var page = Page.input
    var input = ""
    var screenshotUncertain = false
    var mode: TeachingMode { settings.defaultMode }
    private(set) var displayedAnnotation: AnnotationOutput?
    @ObservationIgnored private var pendingPreview: TeachingResult?
    @ObservationIgnored private var previewFlush: Task<Void, Never>?
    var panelLayout = TeachingPanelLayout()
    var errorMessage: String?
    private(set) var historyRevision = 0
    var isGenerating: Bool { requestTask != nil }
    private(set) var isGeneratingTeaching = false {
        didSet {
            if oldValue != isGeneratingTeaching { refreshDisplayedAnnotation() }
        }
    }
    /// 当前教学会话；开始新会话或回到输入页时整体替换。
    var session: TeachingSession? {
        didSet {
            if oldValue?.explanation?.id != session?.explanation?.id || oldValue?.result != session?.result {
                refreshDisplayedAnnotation()
            }
        }
    }
    private var requestTask: Task<Void, Never>?

    init() throws {
        let directory = try DataStore.applicationDirectory()
        store = try DataStore(directory: directory)
        secrets = .applicationDefault(directory: directory)
        presets = try ProviderPreset.bundled()
        let savedSettings = try store.deviceSettings()
        settings = savedSettings
        NSApplication.shared.appearance = savedSettings.theme.nsAppearance
        NSApplication.shared.applicationIconImage = savedSettings.appIcon.image
        knowledge = try store.knowledge()
        profiles = try store.profiles()
        refreshKnowledge()
    }

    var activeProfile: APIProfile? { profiles.first { $0.id == settings.activeProfileID } }

    /// 翻译使用的服务，按服务列表顺序；未单独选择时沿用教学服务。
    var translationProfiles: [APIProfile] {
        let chosen = profiles.filter { settings.translationProfileIDs.contains($0.id) }
        return chosen.isEmpty ? [activeProfile].compactMap(\.self) : chosen
    }

    /// 保存设置；成功后按新旧值差异执行各项设置的联动。
    func updateSettings(_ edit: (inout DeviceSettings) -> Void) throws {
        var value = settings
        edit(&value)
        guard value != settings else { return }
        try store.saveDeviceSettings(value)
        let old = settings
        settings = value
        if old.theme != value.theme { NSApplication.shared.appearance = value.theme.nsAppearance }
        if old.appIcon != value.appIcon { NSApplication.shared.applicationIconImage = value.appIcon.image }
        if old.defaultMode != value.defaultMode {
            refreshDisplayedAnnotation()
            requestMissing()
        }
        if old.readsContext != value.readsContext, let source = session?.source, page == .result { start(source) }
    }

    /// 教学浮窗内发起的设置改动，失败显示在浮窗提示里。
    func updateSettingsFromPanel(_ edit: (inout DeviceSettings) -> Void) {
        do { try updateSettings(edit) } catch { errorMessage = error.localizedDescription }
    }

    func topicName(_ id: String) -> String { topicsByID[id]?.name ?? id }
    func trackName(_ id: String) -> String { trackNamesByID[id] ?? id }

    func updateKnowledge(_ edit: (inout KnowledgeData) throws -> Void) throws {
        var value = knowledge
        try edit(&value)
        guard value != knowledge else { return }
        knowledge = try store.saveKnowledge(value, previous: knowledge)
    }

    func profileKey(for id: UUID) throws -> String? { try secrets.key(for: id) }

    func addProfile(_ profile: APIProfile) throws {
        try store.saveProfile(profile)
        profiles.append(profile)
        if activeProfile == nil { try updateSettings { $0.activeProfileID = profile.id } }
    }

    func saveProfile(_ profile: APIProfile, key: String?) throws {
        if let key {
            try store.saveProfile(profile, key: key.isEmpty ? nil : key, in: secrets)
        } else {
            try store.saveProfile(profile)
        }
        if let index = profiles.firstIndex(where: { $0.id == profile.id }) {
            profiles[index] = profile
        } else {
            profiles.append(profile)
        }
    }

    func deleteProfile(id: UUID) throws {
        // 先改活动服务：设置写入失败时服务仍在，界面不会停在已删除的服务上。
        try updateSettings { settings in
            if settings.activeProfileID == id { settings.activeProfileID = profiles.first { $0.id != id }?.id }
            settings.translationProfileIDs.removeAll { $0 == id }
            settings.setTranslationCollapsed(false, for: id)
        }
        try store.deleteProfile(id: id, clearingKeyIn: secrets)
        profiles.removeAll { $0.id == id }
    }

    func history() throws -> [TeachingHistorySummary] { try store.history() }
    func history(id: UUID) throws -> TeachingHistoryEntry? { try store.history(id: id) }
    func latestHistory(teaching topicID: String) throws -> TeachingHistoryEntry? {
        try store.latestHistory(teaching: topicID)
    }

    func deleteHistory(id: UUID) throws {
        try store.deleteHistory(id: id)
        historyRevision += 1
    }

    func clearHistory() throws {
        try store.clearHistory()
        historyRevision += 1
    }

    func clearCache() throws { try store.clearCache() }
    func createBackup() throws { try store.backup() }
    func backups() throws -> [URL] { try store.backups() }

    func restoreBackup(from url: URL) throws -> [String] {
        let needsKey = try store.restore(from: url, clearingKeysIn: secrets)
        historyRevision += 1
        profiles = try store.profiles()
        knowledge = try store.knowledge()
        return needsKey
    }

    private func refreshKnowledge(previous: KnowledgeData? = nil) {
        if previous?.catalog.topics != knowledge.catalog.topics {
            topicsByID = Dictionary(knowledge.catalog.topics.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        }
        if previous?.catalog.tracks != knowledge.catalog.tracks {
            trackNamesByID = Dictionary(knowledge.catalog.tracks.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        }
        guard previous?.catalog != knowledge.catalog || previous?.mastery != knowledge.mastery
                || previous?.syncGroups != knowledge.syncGroups || previous?.syncEnabled != knowledge.syncEnabled
        else { return }
        do { resolvedMastery = try knowledge.resolver().resolve() }
        catch {
            resolvedMastery = [:]
            errorMessage = error.localizedDescription
        }
    }

    private func refreshDisplayedAnnotation() {
        guard !isGeneratingTeaching, let annotation = session?.annotation(in: mode) else {
            if displayedAnnotation != nil { displayedAnnotation = nil }
            return
        }
        displayedAnnotation = annotation
    }

    func showInput(_ text: String = "", screenshot: Bool = false, uncertain: Bool = false) {
        endSession()
        page = screenshot ? .screenshot : .input
        input = text
        screenshotUncertain = uncertain
        errorMessage = nil
    }

    func start(_ snapshot: SourceSnapshot, review: Topic? = nil) {
        endSession()
        session = TeachingSession(source: snapshot)
        page = .result
        errorMessage = nil
        guard activeProfile != nil else {
            errorMessage = MissingProfile().localizedDescription
            return
        }
        begin(teaching: review == nil) { [self] in
            let captured = await ContextCapture.capture(for: snapshot, enabled: settings.readsContext && review == nil)
            try Task.checkCancellation()
            session?.context = captured
            let explanation = try ExplanationSession(
                source: snapshot, knowledge: knowledge, context: captured.prompt
            )
            session?.explanation = explanation
            if let review {
                let track = trackName(review.trackID)
                let question = "请给出 \(track) 中「\(review.name)」的最小代码示例，并解释关键写法。"
                try await explainFollowUp(question, topicID: nil)
                try Task.checkCancellation()
                if errorMessage == nil, session?.followups.isEmpty == false {
                    try updateKnowledge { $0.recordReview(of: review.id) }
                }
            } else {
                try await completeMode()
            }
        }
    }

    func moveLessonCard(by offset: Int) -> Bool {
        guard page == .result, mode.sections.contains(.syntax), settings.lessonLayout == .cards else { return false }
        return session?.moveCard(by: offset) ?? false
    }

    func retry() {
        guard let session else { return }
        guard session.explanation != nil else { return start(session.source) }
        let regenerate = session.regenerates(in: mode)
        if regenerate { self.session?.discardResult() }
        requestMissing(bypassCache: regenerate)
    }

    func endSession() {
        session = nil
        cancel()
    }

    func cancel() {
        requestTask?.cancel()
        finishRequest()
        clearLive()
    }

    private func finishRequest() {
        requestTask = nil
        isGeneratingTeaching = false
    }

    /// 流式预览按帧合并：模型每秒可推送上百个片段，逐个发布会让整窗重排、Markdown 重解析并挤占渲染缓存。
    private func showPreview(_ preview: TeachingResult) {
        pendingPreview = preview
        guard previewFlush == nil else { return }
        previewFlush = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(33))
            guard let self, !Task.isCancelled else { return }
            previewFlush = nil
            if let pendingPreview { session?.live = pendingPreview }
            pendingPreview = nil
        }
    }

    private func clearLive() {
        previewFlush?.cancel()
        previewFlush = nil
        pendingPreview = nil
        if let live = session?.live, live != TeachingResult() { session?.live = TeachingResult() }
    }

    func ask(_ question: String, topicID: String?) {
        guard !isGenerating else { return }
        begin { [self] in try await explainFollowUp(question, topicID: topicID) }
    }

    func expand(_ id: String) {
        guard !isGenerating, session?.extraLessons[id] == nil, let explanation = session?.explanation else { return }
        begin { [self] in
            let expanded = try await runRequest(.expand(topicID: id), in: explanation)
            try Task.checkCancellation()
            if session?.recordExpansion(of: id, from: expanded) != true {
                errorMessage = "服务未返回可用的知识点讲解。"
            }
        }
    }

    func selectFamiliarity(_ clicked: MasteryRecord.State, for id: String, autoAdvance: Bool = false) {
        do {
            var current: MasteryRecord.State?
            try updateKnowledge { current = try $0.selectFamiliarity(clicked, for: id) }
            if autoAdvance, current != clicked,
               page == .result, mode.sections.contains(.syntax), settings.lessonLayout == .cards {
                session?.advanceAfterFamiliarity(from: id, isGenerating: isGeneratingTeaching)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func collect(_ candidate: DiscoveredTopic, learned: Bool) -> Bool {
        do {
            let catalog = knowledge.catalog
            let track = catalog.track(named: candidate.track)?.id ?? session?.explanation?.detected.trackID ?? "general"
            let existing = ([candidate.name] + candidate.aliases).lazy.compactMap { catalog.topic(named: $0, trackID: track) }.first
            let id = existing?.id ?? "\(track).user.\(UUID().uuidString.lowercased())"
            try updateKnowledge { data in
                if existing == nil {
                    data.catalog.topics.append(.init(id: id, trackID: track, name: candidate.name, aliases: candidate.aliases))
                }
                if learned { data.setMastery(.directMastered, for: [id]) }
            }
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    private func requestMissing(bypassCache: Bool = false) {
        guard !isGenerating, session?.explanation != nil else { return }
        begin(teaching: true) { [self] in try await completeMode(bypassCache: bypassCache) }
    }

    private func begin(teaching: Bool = false, _ operation: @escaping @MainActor () async throws -> Void) {
        errorMessage = nil
        session?.cacheMessage = nil
        isGeneratingTeaching = teaching
        requestTask = Task { @MainActor in
            guard !Task.isCancelled else { return }
            do {
                try await operation()
            } catch {
                if !Task.isCancelled { errorMessage = error.localizedDescription }
            }
            guard !Task.isCancelled else { return }
            clearLive()
            finishRequest()
        }
    }

    private func completeMode(bypassCache: Bool = false) async throws {
        guard let explanation = session?.explanation else { return }
        while let missing = session?.missingPartitions(for: mode), !missing.isEmpty {
            clearLive()
            let incoming = try await runRequest(.teaching(partitions: missing, bypassCache: bypassCache), in: explanation)
            try Task.checkCancellation()
            session?.merge(incoming)
            clearLive()
            if incoming.status != .structured {
                if incoming.status != .unstructured { errorMessage = "教学结果未完整返回，可重试缺失内容。" }
                break
            }
        }
        if settings.historyEnabled, let entry = session?.historyEntry() {
            try store.saveHistory(entry, limit: settings.historyLimit)
            historyRevision += 1
        }
    }

    private func explainFollowUp(_ question: String, topicID: String?) async throws {
        guard let explanation = session?.explanation,
              let followUp = session?.followUp(question, topicID: topicID)
        else { return }
        let response = try await runRequest(.followUp(followUp), in: explanation)
        try Task.checkCancellation()
        clearLive()
        if session?.recordFollowUp(question, response: response) == true {
            if response.status == .partial { errorMessage = "追问只返回了部分内容。" }
        } else {
            errorMessage = "服务未返回可用的追问结果。"
        }
    }

    private func runRequest(
        _ kind: TeachingRequest.Kind, in explanation: ExplanationSession
    ) async throws -> TeachingResult {
        try Task.checkCancellation()
        guard let profile = activeProfile else { throw MissingProfile() }
        let apiKey = try secrets.key(for: profile.id)
        return try await explanation.fulfill(
            kind, profile: profile, apiKey: apiKey, store: store, client: client, cacheEnabled: settings.cacheEnabled
        ) { [weak self] update in
            guard let self, !Task.isCancelled, self.session?.explanation?.id == explanation.id else { return }
            switch update {
            case let .cached(result), let .committed(result):
                self.session?.merge(result)
            case let .preview(preview):
                self.showPreview(preview)
            case let .cacheMessage(message):
                self.session?.cacheMessage = message
            }
        }
    }
}
