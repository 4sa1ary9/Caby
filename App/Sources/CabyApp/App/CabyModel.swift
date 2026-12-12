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
    private(set) var source: SourceSnapshot? {
        didSet { refreshDisplayedAnnotation() }
    }
    var context: CapturedContext?
    private(set) var mode: TeachingMode {
        didSet { refreshDisplayedAnnotation() }
    }
    private(set) var result = TeachingResult() {
        didSet { refreshDisplayedAnnotation() }
    }
    private(set) var displayedAnnotation: AnnotationOutput?
    private(set) var live = TeachingResult()
    @ObservationIgnored private var pendingPreview: TeachingResult?
    @ObservationIgnored private var previewFlush: Task<Void, Never>?
    var navigation = TeachingNavigation()
    var panelLayout = TeachingPanelLayout()
    var extraLessons: [String: Lesson] = [:]
    var followups: [TeachingFollowUp.Turn] = []
    var errorMessage: String?
    var cacheMessage: String?
    private(set) var historyRevision = 0
    var isGenerating = false
    private(set) var isGeneratingTeaching = false {
        didSet {
            if oldValue != isGeneratingTeaching { refreshDisplayedAnnotation() }
        }
    }
    private(set) var session: ExplanationSession? {
        didSet {
            if oldValue?.id != session?.id {
                panelLayout.resetHeightPolicy()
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
        knowledge = try store.knowledge()
        profiles = try store.profiles()
        mode = savedSettings.defaultMode
        refreshKnowledge()
    }

    var activeProfile: APIProfile? { profiles.first { $0.id == settings.activeProfileID } }

    @discardableResult
    func updateSettings(_ edit: (inout DeviceSettings) -> Void) -> Bool {
        var value = settings
        edit(&value)
        guard value != settings else { return true }
        do {
            try store.saveDeviceSettings(value)
            let profileChanged = settings.activeProfileID != value.activeProfileID
            if settings.lessonLayout != value.lessonLayout { panelLayout.preserveResultHeight() }
            settings = value
            if profileChanged, isGenerating { cancel() }
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func topicName(_ id: String) -> String { topicsByID[id]?.name ?? id }
    func trackName(_ id: String) -> String { trackNamesByID[id] ?? id }

    func updateKnowledge(metadataOnly: Bool = false, _ edit: (inout KnowledgeData) throws -> Void) throws {
        var value = knowledge
        try edit(&value)
        guard value != knowledge else { return }
        if metadataOnly {
            assert(value.catalog == knowledge.catalog && value.mastery == knowledge.mastery
                   && value.syncGroups == knowledge.syncGroups && value.reviews == knowledge.reviews,
                   "元数据更新不能修改清单、掌握状态、同步组或复习记录。")
            try store.saveKnowledgeMetadata(value)
        } else {
            value.mastery.sort { $0.topicID.utf8.lexicographicallyPrecedes($1.topicID.utf8) }
            value.reviews.sort { $0.reviewedAt > $1.reviewedAt }
            try store.saveKnowledge(value)
        }
        knowledge = value
    }

    func setMastery(topicIDs: [String], state: MasteryRecord.State?) throws {
        let ids = Set(topicIDs)
        guard !ids.isEmpty else { return }
        try store.setMastery(topicIDs: Array(ids), state: state)
        var records = knowledge.mastery.filter { !ids.contains($0.topicID) }
        if let state { records += ids.map { MasteryRecord(topicID: $0, state: state) } }
        records.sort { $0.topicID.utf8.lexicographicallyPrecedes($1.topicID.utf8) }
        if records != knowledge.mastery { knowledge.mastery = records }
    }

    func recordReview(for topicID: String) throws {
        let review = ReviewRecord(topicID: topicID)
        try store.recordReview(review)
        knowledge.reviews.insert(review, at: 0)
    }

    func profileKey(for id: UUID) throws -> String? { try secrets.key(for: id) }

    func addProfile(_ profile: APIProfile) throws {
        try store.saveProfile(profile)
        profiles.append(profile)
        if activeProfile == nil { updateSettings { $0.activeProfileID = profile.id } }
    }

    func saveProfile(_ profile: APIProfile, key: String?) throws {
        let previous = try secrets.key(for: profile.id)
        try secrets.setKey(key, for: profile.id)
        do { try store.saveProfile(profile) }
        catch {
            try secrets.setKey(previous, for: profile.id)
            throw error
        }
        if let index = profiles.firstIndex(where: { $0.id == profile.id }) {
            profiles[index] = profile
        } else {
            profiles.append(profile)
        }
    }

    func deleteProfile(id: UUID) throws {
        let previous = try secrets.key(for: id)
        try secrets.setKey(nil, for: id)
        do { try store.deleteProfile(id: id) }
        catch {
            try secrets.setKey(previous, for: id)
            throw error
        }
        profiles.removeAll { $0.id == id }
        if settings.activeProfileID == id { updateSettings { $0.activeProfileID = profiles.first?.id } }
    }

    func history() throws -> [TeachingHistoryEntry] { try store.history() }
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
        guard !isGeneratingTeaching, result.status == .structured,
              mode.sections.isSubset(of: result.completedSections),
              let source, source.text.count <= PromptBuilder.maximumSourceLength,
              let session
        else {
            if displayedAnnotation != nil { displayedAnnotation = nil }
            return
        }
        displayedAnnotation = AnnotationComposer.compose(
            source: source.text, language: session.detected.language, mode: mode, result: result
        )
    }

    func showInput(_ text: String = "", screenshot: Bool = false, uncertain: Bool = false) {
        session = nil
        cancel()
        page = screenshot ? .screenshot : .input
        input = text
        screenshotUncertain = uncertain
        source = nil
        errorMessage = nil
    }

    func start(_ snapshot: SourceSnapshot, review: Topic? = nil) {
        session = nil
        cancel()
        source = snapshot
        page = .result
        result = TeachingResult()
        clearLive()
        navigation = TeachingNavigation()
        extraLessons = [:]
        followups = []
        context = nil
        errorMessage = nil
        cacheMessage = nil
        guard activeProfile != nil else {
            errorMessage = MissingProfile().localizedDescription
            return
        }
        begin(teaching: review == nil) { [self] in
            let captured = await ContextCapture.capture(for: snapshot, enabled: settings.readsContext && review == nil)
            try Task.checkCancellation()
            context = captured
            let session = try ExplanationSession(
                source: snapshot, knowledge: knowledge, context: captured.prompt
            )
            self.session = session
            if let review {
                let track = trackName(review.trackID)
                let question = "请给出 \(track) 中「\(review.name)」的最小代码示例，并解释关键写法。"
                try await explainFollowUp(question, topicID: nil)
                try Task.checkCancellation()
                if errorMessage == nil, !followups.isEmpty {
                    try recordReview(for: review.id)
                }
            } else {
                try await completeMode()
            }
        }
    }

    var visibleLessons: [Lesson] {
        if result.completedSections.contains(.syntax) || live.lessons.isEmpty { return result.lessons }
        return live.lessons
    }

    func unexpandedTopicIDs(in topics: TopicMatches) -> [String] {
        guard let session else { return [] }
        let expandedIDs = Set(result.lessons.map(\.id))
        return topics.matchedIDs.filter { id in
            let familiarity = session.teachingFamiliarity(for: id)
            return !expandedIDs.contains(id) && (familiarity == .understood || familiarity == .familiar)
        }
    }

    func moveLessonCard(by offset: Int) -> Bool {
        guard page == .result, mode.sections.contains(.syntax), settings.lessonLayout == .cards else { return false }
        return navigation.moveCard(by: offset, in: visibleLessons)
    }

    func setMode(_ newMode: TeachingMode) {
        guard mode != newMode else { return }
        mode = newMode
        updateSettings { $0.defaultMode = newMode }
        requestMissing()
    }

    func setContext(_ enabled: Bool) {
        guard settings.readsContext != enabled else { return }
        updateSettings { $0.readsContext = enabled }
        if let source, page == .result { start(source) }
    }

    func retry(regenerate: Bool = false) {
        if session == nil, let source {
            start(source)
        } else {
            if regenerate {
                result = TeachingResult()
                extraLessons = [:]
            }
            requestMissing(bypassCache: regenerate)
        }
    }

    func cancel() {
        requestTask?.cancel()
        requestTask = nil
        isGenerating = false
        isGeneratingTeaching = false
        clearLive()
    }

    /// 流式预览按帧合并：模型每秒可推送上百个片段，逐个发布会让整窗重排、Markdown 重解析并挤占渲染缓存。
    private func showPreview(_ preview: TeachingResult) {
        pendingPreview = preview
        guard previewFlush == nil else { return }
        previewFlush = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(33))
            guard let self, !Task.isCancelled else { return }
            previewFlush = nil
            if let pendingPreview { live = pendingPreview }
            pendingPreview = nil
        }
    }

    private func clearLive() {
        previewFlush?.cancel()
        previewFlush = nil
        pendingPreview = nil
        live = TeachingResult()
    }

    func ask(_ question: String, topicID: String?) {
        guard !isGenerating else { return }
        begin { [self] in try await explainFollowUp(question, topicID: topicID) }
    }

    func clearFollowUps() {
        followups.removeAll()
    }

    func expand(_ id: String) {
        guard !isGenerating, extraLessons[id] == nil, let session else { return }
        begin { [self] in
            let expanded = try await runRequest(.expand(topicID: id), in: session)
            try Task.checkCancellation()
            if let lesson = expanded.lessons.first(where: { $0.topicID == id }) {
                extraLessons[id] = lesson
            } else {
                errorMessage = "服务未返回可用的知识点讲解。"
            }
        }
    }

    func selectFamiliarity(_ clicked: MasteryRecord.State, for id: String, autoAdvance: Bool = false) {
        do {
            let current = resolvedMastery[id]?.selectedFamiliarity(policy: knowledge.inheritancePolicy)
            var hasAutomaticMastery = false
            if clicked == .understood, current == .understood {
                hasAutomaticMastery = try knowledge.resolver().hasAutomaticMastery(for: id)
            }
            try setMastery(topicIDs: [id], state: clicked.afterClick(current: current, hasAutomaticMastery: hasAutomaticMastery))
            if autoAdvance, errorMessage == nil, current != clicked,
               page == .result, mode.sections.contains(.syntax), settings.lessonLayout == .cards {
                navigation.advanceAfterFamiliarity(from: id, in: visibleLessons)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func collect(_ candidate: DiscoveredTopic, learned: Bool) {
        do {
            let catalog = knowledge.catalog
            let track = catalog.track(named: candidate.track)?.id ?? session?.detected.trackID ?? "general"
            if let existing = ([candidate.name] + candidate.aliases).compactMap({ catalog.topic(named: $0, trackID: track) }).first {
                if learned { try setMastery(topicIDs: [existing.id], state: .directMastered) }
                return
            }
            let id = "\(track).user.\(UUID().uuidString.lowercased())"
            try updateKnowledge { data in
                data.catalog.topics.append(.init(id: id, trackID: track, name: candidate.name, aliases: candidate.aliases))
                if learned { data.mastery.append(.init(topicID: id, state: .directMastered)) }
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func requestMissing(bypassCache: Bool = false) {
        guard !isGenerating, session != nil else { return }
        begin(teaching: true) { [self] in try await completeMode(bypassCache: bypassCache) }
    }

    private func begin(teaching: Bool = false, _ operation: @escaping @MainActor () async throws -> Void) {
        errorMessage = nil
        cacheMessage = nil
        isGenerating = true
        isGeneratingTeaching = teaching
        requestTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await operation()
            } catch {
                if !Task.isCancelled { errorMessage = error.localizedDescription }
            }
            guard !Task.isCancelled else { return }
            clearLive()
            isGenerating = false
            isGeneratingTeaching = false
            requestTask = nil
        }
    }

    private func completeMode(bypassCache: Bool = false) async throws {
        guard let session else { return }
        repeat {
            let missing = mode.partitions.filter { !$0.sections.isSubset(of: result.completedSections) }
            guard !missing.isEmpty else { break }
            clearLive()
            let incoming = try await runRequest(.teaching(partitions: missing, bypassCache: bypassCache), in: session)
            try Task.checkCancellation()
            result.merge(incoming)
            clearLive()
            if incoming.status != .structured {
                if incoming.status != .unstructured { errorMessage = "教学结果未完整返回，可重试缺失内容。" }
                break
            }
        } while !mode.sections.isSubset(of: result.completedSections)
        if settings.historyEnabled, result.status == .structured {
            try store.saveHistory(
                .init(id: session.id, source: session.source.text, language: session.detected.languageLabel, result: result),
                limit: settings.historyLimit
            )
            historyRevision += 1
        }
    }

    private func explainFollowUp(_ question: String, topicID: String?) async throws {
        guard let session else { return }
        let related = topicID.flatMap { id in
            result.lessons.first(where: { $0.topicID == id })?.body ?? extraLessons[id]?.body
        } ?? result.overview
        let followUp = TeachingFollowUp(
            question: question, topicID: topicID, relatedExplanation: related, recentTurns: followups
        )
        let response = try await runRequest(.followUp(followUp), in: session)
        try Task.checkCancellation()
        clearLive()
        if let answer = response.followup ?? response.markdownFallback, !answer.isEmpty {
            followups.append(.init(question: question, answer: answer))
            if response.status == .partial { errorMessage = "追问只返回了部分内容。" }
        } else {
            errorMessage = "服务未返回可用的追问结果。"
        }
    }

    private func runRequest(
        _ kind: TeachingRequest.Kind, in session: ExplanationSession
    ) async throws -> TeachingResult {
        try Task.checkCancellation()
        guard let profile = activeProfile else { throw MissingProfile() }
        let apiKey = try secrets.key(for: profile.id)
        let outcome = try await session.fulfill(
            kind, profile: profile, apiKey: apiKey, store: store, client: client, cacheEnabled: settings.cacheEnabled
        ) { [weak self] update in
            guard let self, !Task.isCancelled, self.session?.id == session.id else { return }
            switch update {
            case let .cached(cached):
                self.result.merge(cached)
            case let .preview(preview):
                self.showPreview(preview)
            case let .committed(committed):
                self.result.merge(committed)
            case let .cacheMessage(message):
                self.cacheMessage = message
            }
        }
        return outcome.result
    }
}
