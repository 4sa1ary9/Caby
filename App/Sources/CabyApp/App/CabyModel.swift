import AppKit
import CabyCore
import Foundation
import Observation

private struct MissingProfile: LocalizedError {
    var errorDescription: String? { "请先在服务设置中添加并启用一个服务。" }
}

struct RequestFailure {
    let message: String
    let needsSettings: Bool
    fileprivate var teachingMode: TeachingMode?

    init(_ message: String, needsSettings: Bool = false) {
        self.message = message
        self.needsSettings = needsSettings
    }

    init(_ error: Error) {
        message = error.localizedDescription
        needsSettings = error is MissingProfile || (error as? LLMClientError)?.isConfigurationError == true
    }
}

@MainActor @Observable
final class CabyModel {
    enum Page { case input, screenshot, result }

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
    private var restoredMode: TeachingMode?
    var mode: TeachingMode { restoredMode ?? settings.defaultMode }
    var showsLessonCards: Bool { page == .result && mode.showsSyntax && settings.lessonLayout == .cards }
    private(set) var fullAnnotation: AnnotationOutput?
    private(set) var displayedAnnotation: AnnotationOutput?
    @ObservationIgnored private var pendingPreview: TeachingResult?
    @ObservationIgnored private var previewFlush: Task<Void, Never>?
    var panelLayout = TeachingPanelLayout()
    var showsContext = false
    var isAsking = false
    var failure: RequestFailure?
    private(set) var waiting: (message: String, since: Date)?
    var question = ""
    private(set) var pendingQuestion: String?
    @ObservationIgnored private var previousTeaching: TeachingSession?
    @ObservationIgnored private var pendingAdvance: Task<Void, Never>?
    @ObservationIgnored private var noticeExpiry: Task<Void, Never>?
    private(set) var lessonScrollRequest = 0
    private var notice: TeachingNotice?

    private enum TeachingNotice {
        case familiarity(id: String, previous: MasteryRecord.State?, selected: MasteryRecord.State?, returnToCard: Bool)
        case followUps([TeachingFollowUp.Turn])
        case service(String)
    }

    var noticeMessage: String? {
        switch notice {
        case .familiarity(_, _, let selected, _): "已标为\(selected?.resolvedState.title ?? "未学")"
        case .followUps: "已清空追问"
        case .service(let name): "已切换到 \(name)"
        case nil: nil
        }
    }
    var showsServiceNotice: Bool {
        if case .service = notice { return true }
        return false
    }

    private(set) var historyRevision = 0
    var isGenerating: Bool { activeRequest != nil }
    var isGeneratingTeaching: Bool { activeRequest?.purpose == .teaching }
    private var activeRequest: (purpose: RequestPurpose, task: Task<Void, Never>)? {
        didSet {
            if (oldValue?.purpose == .teaching) != isGeneratingTeaching { refreshDisplayedAnnotation() }
        }
    }
    /// 当前教学会话；开始新会话或回到输入页时整体替换。
    var session: TeachingSession? {
        didSet {
            if oldValue?.navigation != session?.navigation { pendingAdvance?.cancel() }
            if oldValue?.explanation?.id != session?.explanation?.id || oldValue?.result != session?.result {
                refreshDisplayedAnnotation()
            }
        }
    }
    private enum RequestPurpose { case teaching, review, supplement }
    private struct TeachingSubmission {
        let mode: TeachingMode
        let profile: APIProfile
        let apiKey: String?
        let cacheRevision: Int?
    }

    convenience init() throws {
        let directory = try DataStore.applicationDirectory()
        try self.init(directory: directory, secrets: .applicationDefault(directory: directory))
        NSApplication.shared.appearance = settings.theme.nsAppearance
        NSApplication.shared.applicationIconImage = settings.appIcon.image
    }

    init(directory: URL, secrets: SecretStore) throws {
        store = try DataStore(directory: directory)
        self.secrets = secrets
        presets = try ProviderPreset.bundled()
        settings = try store.deviceSettings()
        knowledge = try store.knowledge()
        profiles = try store.profiles()
        refreshKnowledge()
    }

    var activeProfile: APIProfile? { profiles.first { $0.id == settings.activeProfileID } }

    var translationProfiles: [APIProfile] { settings.translationProfiles(from: profiles) }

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
        if old.lessonLayout != value.lessonLayout { pendingAdvance?.cancel() }
        if old.historyEnabled && !value.historyEnabled { session?.historyMessage = nil }
        if old.readsContext != value.readsContext, page == .result, let session, session.supportsContext {
            start(session.source)
        } else if old.defaultMode != value.defaultMode {
            applyDefaultMode()
        }
    }

    func selectTeachingService(_ profile: APIProfile) {
        guard profile.id != activeProfile?.id else { return }
        updateSettingsFromPanel { $0.activeProfileID = profile.id }
        guard activeProfile?.id == profile.id, let session, !isGenerating else { return }
        // 只自动补齐缺少的内容。已有完整讲解时由用户决定是否重新生成，追问失败也不例外。
        if session.review?.recorded == true || session.regenerates(in: mode) { setNotice(.service(profile.shortModelName)) }
        else { retry() }
    }

    func selectMode(_ mode: TeachingMode) {
        if mode == settings.defaultMode { applyDefaultMode() }
        else { updateSettingsFromPanel { $0.defaultMode = mode } }
    }

    private func applyDefaultMode() {
        restoredMode = nil
        pendingAdvance?.cancel()
        if previousTeaching != nil || (isGeneratingTeaching && session?.verifiedTeaching(in: mode) != nil) {
            cancel()
        }
        if let failedMode = failure?.teachingMode, failedMode != mode { failure = nil }
        refreshDisplayedAnnotation()
        requestMissing()
    }

    /// 教学浮窗内发起的设置改动，失败显示在浮窗提示里。
    func updateSettingsFromPanel(_ edit: (inout DeviceSettings) -> Void) {
        do { try updateSettings(edit) } catch { failure = .init(error) }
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
        settings = try store.updateProfiles(settings: settings) { settings in
            if activeProfile == nil { settings.activeProfileID = profile.id }
        } write: {
            try saveProfile(profile, key: nil)
        }
    }

    func saveProfile(_ profile: APIProfile, key: String?) throws {
        try profile.validateForSaving()
        if let key {
            try store.saveProfile(profile, key: key, in: secrets)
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
        settings = try store.updateProfiles(settings: settings) { settings in
            settings.removeProfile(id, from: profiles)
        } write: {
            try store.deleteProfile(id: id, clearingKeyIn: secrets)
        }
        profiles.removeAll { $0.id == id }
    }

    func history(searchable: Bool = false) throws -> [TeachingHistorySummary] { try store.history(searchable: searchable) }
    func history(id: UUID) throws -> TeachingHistoryEntry? { try store.history(id: id) }

    func reviewHistory(for topicID: String) throws -> (TeachingHistoryEntry, Lesson)? {
        guard let entry = try store.latestHistory(teaching: topicID),
              let lesson = entry.lesson(for: topicID) else { return nil }
        try updateKnowledge { $0.recordReview(of: topicID) }
        return (entry, lesson)
    }

    func deleteHistory(id: UUID) throws {
        try store.deleteHistory(id: id)
        session?.invalidateHistory(id: id)
        historyRevision += 1
    }

    func clearHistory() throws {
        try store.clearHistory()
        session?.invalidateHistory()
        historyRevision += 1
    }

    func clearCache() throws { try store.clearCache() }
    func createBackup() throws { try store.backup() }
    func backups() throws -> [URL] { try store.backups() }

    func restoreBackup(from url: URL) throws -> [String] {
        let needsKey = try store.restore(from: url, clearingKeysIn: secrets)
        cancel()
        session?.invalidateHistory()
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
            failure = .init(error)
        }
    }

    private func refreshDisplayedAnnotation() {
        guard !isGeneratingTeaching, let annotation = session?.annotation(in: mode) else {
            if fullAnnotation != nil { fullAnnotation = nil }
            if displayedAnnotation != nil { displayedAnnotation = nil }
            return
        }
        fullAnnotation = annotation
        // 概览和语法注释可能共用同一插入位置，按语法重新合成才能保留准确的源码映射。
        displayedAnnotation = mode == .logicAndSyntax && !annotation.insertions.isEmpty
            ? session?.annotation(in: .syntaxOnly) : annotation
    }

    func showInput(_ text: String = "", screenshot: Bool = false, uncertain: Bool = false) {
        endSession()
        page = screenshot ? .screenshot : .input
        input = text
        screenshotUncertain = uncertain
        failure = nil
    }

    func openHistory(_ entry: TeachingHistoryEntry) throws {
        let saved = try TeachingSession(history: entry, knowledge: knowledge)
        endSession()
        // 仅展示历史中已有的分区，不改默认模式，也不自动请求缺失内容。
        restoredMode = saved.historyMode
        session = saved
        page = .result
        failure = nil
    }

    func start(_ snapshot: SourceSnapshot, review: Topic? = nil) {
        endSession()
        session = TeachingSession(source: snapshot)
        if let review { session?.review = (review, false) }
        page = .result
        beginSessionRequest()
    }

    private func beginSessionRequest() {
        guard let snapshot = session?.source else { return }
        let review = session?.review
        do { try PromptBuilder.validateSource(snapshot.text) }
        catch { failure = .init(error); return }
        guard activeProfile != nil else {
            failure = .init(MissingProfile())
            return
        }
        begin(review == nil ? .teaching : .review) { [self] submission in
            if session?.explanation == nil {
                let readsContext = settings.readsContext && session?.supportsContext == true
                if readsContext { waiting = ("正在读取上下文…", .now) }
                let captured = await ContextCapture.capture(for: snapshot, enabled: readsContext)
                try Task.checkCancellation()
                session?.context = captured
                session?.explanation = try ExplanationSession(
                    source: snapshot, knowledge: knowledge, context: captured.prompt
                )
            }
            if let review {
                let question = PromptBuilder.reviewQuestion(for: review.topic, trackName: trackName(review.topic.trackID))
                pendingQuestion = question
                try await explainFollowUp(question, topicID: nil, using: submission)
                try Task.checkCancellation()
                if !review.recorded, failure == nil {
                    try updateKnowledge { $0.recordReview(of: review.topic.id) }
                    session?.review?.recorded = true
                }
            } else {
                try await completeMode(using: submission)
            }
        }
    }

    func moveLessonCard(by offset: Int) -> Bool {
        guard showsLessonCards else { return false }
        pendingAdvance?.cancel()
        guard session?.moveCard(by: offset) == true else { return false }
        lessonScrollRequest += 1
        return true
    }

    func showLessonCard(_ id: String) {
        pendingAdvance?.cancel()
        session?.navigation.showCard(id)
        lessonScrollRequest += 1
    }

    func retry() {
        guard let session, !isGenerating else { return }
        if session.explanation == nil || session.review != nil {
            return beginSessionRequest()
        }
        let regenerate = session.regenerates(in: mode)
        if regenerate {
            previousTeaching = session
            self.session?.discardResult()
        }
        requestMissing(bypassCache: regenerate)
    }

    func endSession() {
        pendingAdvance?.cancel()
        setNotice(nil)
        session = nil
        restoredMode = nil
        cancel()
        question = ""
        showsContext = false
        isAsking = false
    }

    func cancel() {
        activeRequest?.task.cancel()
        finishRequest(cancelled: true)
    }

    private func finishRequest(cancelled: Bool = false) {
        waiting = nil
        clearLive()
        if let previousTeaching, cancelled || session?.hasCompleteTeaching != true {
            let restored = session?.restorePreviousResult(from: previousTeaching)
            if restored == true, !cancelled {
                let reason = failure?.message ?? "服务未返回完整的教学分区。"
                failure = .init("重新生成失败，已保留上次讲解。\(reason)", needsSettings: failure?.needsSettings == true)
            }
        }
        previousTeaching = nil
        if isGeneratingTeaching, !cancelled { failure?.teachingMode = mode }
        if let pendingQuestion, activeRequest?.purpose == .supplement, question.isEmpty { question = pendingQuestion }
        pendingQuestion = nil
        activeRequest = nil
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
        guard !isGenerating, session?.explanation != nil, question.contains(where: { !$0.isWhitespace }) else { return }
        if case .followUps = notice { setNotice(nil) }
        pendingQuestion = question
        self.question = ""
        begin(.supplement) { [self] submission in
            try await explainFollowUp(question, topicID: topicID, using: submission)
        }
    }

    func expand(_ id: String) {
        guard !isGenerating, session?.extraLessons[id] == nil, let explanation = session?.explanation else { return }
        begin(.supplement) { [self] submission in
            let expanded = try await runRequest(.expand(topicID: id), in: explanation, using: submission)
            try Task.checkCancellation()
            if session?.recordExpansion(of: id, from: expanded) != true {
                failure = .init("服务未返回可用的知识点讲解。")
            }
        }
    }

    func selectFamiliarity(_ clicked: MasteryRecord.State, for id: String, autoAdvance: Bool = false) {
        pendingAdvance?.cancel()
        let previous = knowledge.mastery.first { $0.topicID == id }?.state
        do {
            var current: MasteryRecord.State?
            try updateKnowledge { current = try $0.selectFamiliarity(clicked, for: id) }
            let selected = knowledge.mastery.first { $0.topicID == id }?.state
            setNotice(.familiarity(id: id, previous: previous, selected: selected, returnToCard: autoAdvance))
            guard autoAdvance, current != clicked, showsLessonCards else { return }
            pendingAdvance = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(250))
                guard let self, !Task.isCancelled else { return }
                let before = session?.navigation
                let generating = isGeneratingTeaching
                session?.advanceAfterFamiliarity(from: id, isGenerating: generating)
                if session?.navigation != before { lessonScrollRequest += 1 }
            }
        } catch {
            failure = .init(error)
        }
    }

    func clearFollowUps() {
        guard let turns = session?.followups, !turns.isEmpty, !isGenerating else { return }
        session?.clearFollowUps()
        setNotice(.followUps(turns))
    }

    private func setNotice(_ action: TeachingNotice?) {
        noticeExpiry?.cancel()
        notice = action
        guard action != nil else { return }
        noticeExpiry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            self?.notice = nil
        }
    }

    func performNoticeAction() {
        guard let notice else { return }
        pendingAdvance?.cancel()
        switch notice {
        case let .familiarity(id, previous, selected, returnToCard):
            if topicsByID[id] != nil, knowledge.mastery.first(where: { $0.topicID == id })?.state == selected {
                do { try updateKnowledge { $0.setMastery(previous, for: [id]) } }
                catch { failure = .init(error); return }
                if returnToCard, session?.visibleLessons.contains(where: { $0.id == id }) == true {
                    showLessonCard(id)
                }
            }
        case .service:
            retry()
        case let .followUps(turns):
            session?.restoreFollowUps(turns)
        }
        setNotice(nil)
    }

    func collect(_ candidate: DiscoveredTopic, learned: Bool) {
        guard session?.pendingDiscoveries.contains(candidate) == true else { return }
        let fallback = session?.explanation?.detected.trackID ?? "general"
        do {
            try updateKnowledge { try $0.collect(candidate, fallbackTrackID: fallback, learned: learned) }
            session?.recordCollection(candidate)
        } catch {
            failure = .init(error)
        }
    }

    private func requestMissing(bypassCache: Bool = false) {
        guard !isGenerating, let session, session.review == nil, session.explanation != nil,
              !session.missingPartitions(for: mode).isEmpty else { return }
        begin(.teaching) { [self] submission in try await completeMode(using: submission, bypassCache: bypassCache) }
    }

    private func teachingSubmission() throws -> TeachingSubmission {
        guard let profile = activeProfile else { throw MissingProfile() }
        return TeachingSubmission(
            mode: mode, profile: profile, apiKey: try profileKey(for: profile.id),
            cacheRevision: settings.cacheEnabled ? store.cacheRevision : nil
        )
    }

    private func begin(
        _ purpose: RequestPurpose, _ operation: @escaping @MainActor (TeachingSubmission) async throws -> Void
    ) {
        pendingAdvance?.cancel()
        if showsServiceNotice { setNotice(nil) }
        failure = nil
        session?.cacheMessage = nil
        let initialMode = mode
        // 提交时一起读取地址和凭据，准备上下文期间切换服务只影响下一次提交。
        let submission = Result(catching: teachingSubmission)
        let task = Task { @MainActor in
            guard !Task.isCancelled else { return }
            do {
                try await operation(submission.get())
            } catch {
                if !Task.isCancelled { failure = .init(error) }
            }
            guard !Task.isCancelled else { return }
            finishRequest()
            // 主教学在 completeMode 中随时补齐。追问和手动展开成功后再检查期间切换的模式。
            if purpose == .supplement, mode != initialMode, failure == nil {
                requestMissing()
            }
        }
        activeRequest = (purpose, task)
    }

    private func completeMode(using submission: TeachingSubmission, bypassCache: Bool = false) async throws {
        guard let explanation = session?.explanation else { return }
        var first: TeachingSubmission? = submission
        while let missing = session?.missingPartitions(for: first?.mode ?? mode), !missing.isEmpty {
            clearLive()
            // 处理中新增的分区属于下一次请求，使用此时选中的服务。
            let incoming = try await runRequest(
                .teaching(partitions: missing, bypassCache: bypassCache), in: explanation,
                using: first ?? teachingSubmission()
            )
            first = nil
            try Task.checkCancellation()
            session?.merge(incoming)
            clearLive()
            if incoming.status != .structured {
                if incoming.status != .unstructured { failure = .init("教学结果未完整返回，可重试缺失内容。") }
                return
            }
            if settings.historyEnabled, let entry = session?.historyEntry() {
                do {
                    try store.saveHistory(entry, limit: settings.historyLimit)
                    historyRevision += 1
                    session?.historyMessage = nil
                } catch {
                    session?.historyMessage = "保存教学历史失败。\(error.localizedDescription)"
                }
            }
        }
    }

    private func explainFollowUp(_ question: String, topicID: String?, using submission: TeachingSubmission) async throws {
        guard let explanation = session?.explanation,
              let followUp = session?.followUp(question, topicID: topicID)
        else { return }
        let response = try await runRequest(.followUp(followUp), in: explanation, using: submission)
        try Task.checkCancellation()
        clearLive()
        if session?.recordFollowUp(question, response: response) == true {
            pendingQuestion = nil
            if response.status == .partial { failure = .init("追问只返回了部分内容。") }
        } else {
            failure = .init("服务未返回可用的追问结果。")
        }
    }

    private func runRequest(
        _ kind: TeachingRequest.Kind, in explanation: ExplanationSession, using submission: TeachingSubmission
    ) async throws -> TeachingResult {
        try Task.checkCancellation()
        let profile = submission.profile
        return try await explanation.fulfill(
            kind, profile: profile, apiKey: submission.apiKey, store: store, client: client,
            cacheEnabled: submission.cacheRevision == store.cacheRevision
        ) { [weak self] update in
            guard let self, !Task.isCancelled, self.session?.explanation?.id == explanation.id else { return }
            switch update {
            case .waitingForResponse:
                self.waiting = ("正在等待 \(profile.modelID) 响应…", self.waiting?.since ?? .now)
            case .responseStarted:
                self.waiting = nil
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
