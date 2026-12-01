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
    var selectedTopicIDs: [String] = []
    var cardTopicID: String?
    var selectedSpans: [SourceSpan] = []
    var extraLessons: [String: Lesson] = [:]
    var followups: [TeachingFollowUp.Turn] = []
    var errorMessage: String?
    var cacheMessage: String?
    var historyRevision = 0
    var isGenerating = false
    private(set) var isGeneratingTeaching = false
    private(set) var session: ExplanationSession?
    private var requestTask: Task<Void, Never>?
    @ObservationIgnored private var parsedTeaching: TeachingResult?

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
            settings = value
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
        selectedTopicIDs = []
        cardTopicID = nil
        selectedSpans = []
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
        live.lessons.isEmpty ? result.lessons : live.lessons
    }

    func moveLessonCard(by offset: Int) -> Bool {
        guard page == .result, mode.sections.contains(.syntax), settings.lessonLayout == .cards else { return false }
        let lessons = visibleLessons
        let index = lessons.firstIndex { $0.id == cardTopicID } ?? 0
        guard lessons.indices.contains(index) else { return false }
        if lessons.indices.contains(index + offset) { cardTopicID = lessons[index + offset].id }
        return true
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
        if var parsedTeaching {
            if !parsedTeaching.completedSections.contains(.warnings) { parsedTeaching.warnings = nil }
            for partition in TeachingMode.logicAndSyntax.partitions {
                if let completed = parsedTeaching.partition(partition) { result.merge(completed) }
            }
        }
        parsedTeaching = nil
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
            let expanded = try await fetch(
                session, partitions: [.syntax], force: [id], bypassCache: false, publish: false
            )
            try Task.checkCancellation()
            if let lesson = expanded.lessons.first(where: { $0.topicID == id }) {
                extraLessons[id] = lesson
            } else {
                errorMessage = "服务未返回可用的知识点讲解。"
            }
        }
    }

    func selectFamiliarity(_ clicked: MasteryRecord.State, for id: String) {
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
            parsedTeaching = nil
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
            let incoming = try await fetch(session, partitions: missing, bypassCache: bypassCache, publish: true)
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
        let response = try await fetch(session, partitions: [.followup], followUp: followUp, bypassCache: false, publish: true)
        try Task.checkCancellation()
        live = TeachingResult()
        if let answer = response.followup ?? response.markdownFallback, !answer.isEmpty {
            followups.append(.init(question: question, answer: answer))
            if response.status == .partial { errorMessage = "追问只返回了部分内容。" }
        } else {
            errorMessage = "服务未返回可用的追问结果。"
        }
    }

    private func fetch(
        _ session: ExplanationSession, partitions: [TeachingPartition], force: Set<String> = [],
        followUp: TeachingFollowUp? = nil, bypassCache: Bool, publish: Bool
    ) async throws -> TeachingResult {
        try Task.checkCancellation()
        guard let id = settings.activeProfileID,
              let profile = try store.profiles().first(where: { $0.id == id })
        else { throw MissingProfile() }
        let publishesTeaching = publish && force.isEmpty && followUp == nil
        if publishesTeaching { parsedTeaching = nil }
        var combined = TeachingResult()
        var missing: [(TeachingPartition, TeachingCacheKey)] = []
        for partition in partitions {
            let key = try session.cacheKey(
                for: partition, profile: profile, forceExplainTopicIDs: force, followUp: followUp
            )
            if settings.cacheEnabled, !bypassCache {
                do {
                    if let cached = try store.cachedResult(for: key) {
                        combined.merge(cached)
                        if publishesTeaching { result.merge(cached) }
                        continue
                    }
                } catch {
                    cacheMessage = "读取教学缓存失败，已改用活动服务。\(error.localizedDescription)"
                }
            }
            missing.append((partition, key))
        }
        guard !missing.isEmpty else { return combined }
        let sections = missing.reduce(into: Set<TeachingSection>()) { $0.formUnion($1.0.sections) }
        let prompt = try session.prompt(for: sections, forceExplainTopicIDs: force, followUp: followUp)
        var parser = StructuredStreamParser(
            source: session.source.text, requestedSections: prompt.requestedSections,
            depthByTopicID: prompt.depthByTopicID, forceExplainTopicIDs: force
        )
        let key = try secrets.key(for: profile.id)
        var ended = false
        do {
            for try await event in client.stream(profile: profile, apiKey: key, prompt: prompt) {
                try Task.checkCancellation()
                switch event {
                case let .textDelta(delta):
                    let events = parser.append(delta)
                    if publishesTeaching { parsedTeaching = parser.result }
                    if publish { events.forEach(updateLive) }
                case .completed: ended = true
                }
            }
        } catch {
            try Task.checkCancellation()
            let partial = parser.finish(providerCompleted: false)
            if publishesTeaching {
                result.merge(partial)
                live = TeachingResult()
            }
            throw error
        }
        try Task.checkCancellation()
        let received = parser.finish(providerCompleted: ended)
        combined.merge(received)
        if settings.cacheEnabled, received.status == .structured {
            for (partition, key) in missing {
                guard let data = received.partition(partition) else { continue }
                do { try store.cacheResult(data, for: key) }
                catch { cacheMessage = "保存教学缓存失败。\(error.localizedDescription)" }
            }
        }
        return combined
    }

    private func updateLive(_ event: TeachingStreamEvent) {
        switch event {
        case let .lessonStarted(lesson): live.lessons.append(lesson)
        case let .textDelta(section, topicID, text):
            switch section {
            case .overview: live.overview = (live.overview ?? "") + text
            case .followup: live.followup = (live.followup ?? "") + text
            case .warnings: live.warnings = (live.warnings ?? "") + text
            case .topics: break
            case .syntax:
                if let index = live.lessons.firstIndex(where: { $0.topicID == topicID }) {
                    live.lessons[index].body += text
                }
            }
        case .sectionCompleted: break
        }
    }
}
