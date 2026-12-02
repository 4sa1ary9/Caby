import CabyCore
import Foundation
import Observation

@MainActor @Observable
final class CabyModel {
    enum Page { case input, screenshot, result }

    private struct MissingProfile: LocalizedError {
        var errorDescription: String? { "请先在服务设置中添加并启用一个服务。" }
    }

    let store: DataStore
    let secrets: SecretStore
    let presets: [ProviderPreset]
    let client = LLMClient()
    var settings: DeviceSettings
    var knowledge: KnowledgeData
    var profiles: [APIProfile]
    var page = Page.input
    var input = ""
    var screenshotUncertain = false
    var source: SourceSnapshot?
    var context: CapturedContext?
    var mode: TeachingMode
    var result = TeachingResult()
    var live = TeachingResult()
    var navigation = TeachingNavigation()
    var panelLayout = TeachingPanelLayout()
    var extraLessons: [String: Lesson] = [:]
    var followups: [TeachingFollowUp.Turn] = []
    var errorMessage: String?
    var cacheMessage: String?
    var historyRevision = 0
    var isGenerating = false
    private(set) var isGeneratingTeaching = false
    private(set) var session: ExplanationSession? {
        didSet {
            if oldValue?.id != session?.id { panelLayout.resetHeightPolicy() }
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
    }

    var activeProfile: APIProfile? { profiles.first { $0.id == settings.activeProfileID } }

    func reload() throws {
        knowledge = try store.knowledge()
        profiles = try store.profiles()
        settings = try store.deviceSettings()
    }

    func updateSettings(_ edit: (inout DeviceSettings) -> Void) {
        var value = settings
        edit(&value)
        do {
            try store.saveDeviceSettings(value)
            let profileChanged = settings.activeProfileID != value.activeProfileID
            if settings.lessonLayout != value.lessonLayout { panelLayout.preserveResultHeight() }
            settings = value
            if profileChanged, isGenerating { cancel() }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func showInput(_ text: String = "", screenshot: Bool = false, uncertain: Bool = false) {
        cancel()
        page = screenshot ? .screenshot : .input
        input = text
        screenshotUncertain = uncertain
        source = nil
        session = nil
        errorMessage = nil
    }

    func start(_ snapshot: SourceSnapshot, review: Topic? = nil) {
        cancel()
        source = snapshot
        page = .result
        result = TeachingResult()
        live = TeachingResult()
        navigation = TeachingNavigation()
        extraLessons = [:]
        followups = []
        context = nil
        session = nil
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
            let currentKnowledge = try store.knowledge()
            knowledge = currentKnowledge
            let session = try ExplanationSession(
                source: snapshot, knowledge: currentKnowledge, context: captured.prompt
            )
            self.session = session
            if let review {
                let track = session.catalog.tracks.first(where: { $0.id == review.trackID })?.name ?? review.trackID
                let question = "请给出 \(track) 中「\(review.name)」的最小代码示例，并解释关键写法。"
                try await explainFollowUp(question, topicID: nil)
                try Task.checkCancellation()
                if errorMessage == nil, !followups.isEmpty {
                    try store.recordReview(.init(topicID: review.id))
                    knowledge = try store.knowledge()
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
            let latest = try store.knowledge()
            let resolved = try latest.resolver().resolve()[id]
            let current = resolved?.selectedFamiliarity(policy: latest.inheritancePolicy)
            var hasAutomaticMastery = false
            if clicked == .understood, current == .understood {
                var unmarked = latest
                unmarked.mastery.removeAll { $0.topicID == id }
                let automatic = try unmarked.resolver().resolve()[id]
                hasAutomaticMastery = automatic?.sources.isEmpty == false
            }
            mark(id, state: clicked.afterClick(current: current, hasAutomaticMastery: hasAutomaticMastery))
            if autoAdvance, errorMessage == nil, current != clicked,
               page == .result, mode.sections.contains(.syntax), settings.lessonLayout == .cards {
                navigation.advanceAfterFamiliarity(from: id, in: visibleLessons)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func mark(_ id: String, state: MasteryRecord.State?) {
        do {
            try store.setMastery(topicIDs: [id], state: state)
            knowledge = try store.knowledge()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func collect(_ candidate: DiscoveredTopic, learned: Bool) {
        do {
            var data = try store.knowledge()
            let track = data.catalog.track(named: candidate.track)?.id ?? session?.detected.trackID ?? "general"
            if let existing = ([candidate.name] + candidate.aliases).compactMap({ data.catalog.topic(named: $0, trackID: track) }).first {
                if learned { mark(existing.id, state: .directMastered) }
                return
            }
            let id = "\(track).user.\(UUID().uuidString.lowercased())"
            data.catalog.topics.append(.init(id: id, trackID: track, name: candidate.name, aliases: candidate.aliases))
            if learned { data.mastery.append(.init(topicID: id, state: .directMastered)) }
            try store.saveKnowledge(data)
            knowledge = data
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
            live = TeachingResult()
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
            live = TeachingResult()
            let incoming = try await runRequest(.teaching(partitions: missing, bypassCache: bypassCache), in: session)
            try Task.checkCancellation()
            result.merge(incoming)
            live = TeachingResult()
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
        live = TeachingResult()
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
        guard let id = settings.activeProfileID,
              let profile = try store.profiles().first(where: { $0.id == id })
        else { throw MissingProfile() }
        let apiKey = try secrets.key(for: profile.id)
        let outcome = try await session.fulfill(
            kind, profile: profile, apiKey: apiKey, store: store, client: client, cacheEnabled: settings.cacheEnabled
        ) { [weak self] update in
            guard let self, !Task.isCancelled, self.session?.id == session.id else { return }
            switch update {
            case let .cached(cached):
                self.result.merge(cached)
            case let .preview(preview):
                self.live = preview
            case let .committed(committed):
                self.result.merge(committed)
            case let .cacheMessage(message):
                self.cacheMessage = message
            }
        }
        return outcome.result
    }
}
