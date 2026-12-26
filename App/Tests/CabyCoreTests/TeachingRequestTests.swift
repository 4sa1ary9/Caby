import Foundation
import Testing
@testable import CabyCore

@Test func partialCacheHitFetchesOnlyMissingPartitionAndCachesIt() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: "caby-req-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try DataStore(directory: directory, catalog: fixtureCatalog())
    let knowledge = try store.knowledge()
    let session = try ExplanationSession(source: .init(text: "x = [i for i in items]", origin: .manual), knowledge: knowledge)
    let profile = requestProfile("syntax-only")

    let cachedOverview = TeachingResult(overview: "构造列表。", status: .structured, completedSections: [.overview])
    let overviewKey = try session.cacheKey(for: .overview, profile: profile)
    try store.cacheResult(cachedOverview, for: overviewKey)

    let client = LLMClient(session: requestFixtureSession())
    var updates: [TeachingRequest.Update] = []
    let outcome = try await session.fulfill(
        .teaching(partitions: [.overview, .syntax]),
        profile: profile, apiKey: "fixture-key", store: store, client: client, cacheEnabled: true
    ) { updates.append($0) }

    #expect(!updates.contains { if case .cacheMessage = $0 { return true }; return false })
    #expect(outcome.status == .structured)
    #expect(outcome.overview == "构造列表。")
    #expect(outcome.lessons.map(\.topicID) == ["py.comp"])
    #expect(updates.contains(.cached(cachedOverview)))
    #expect(updates.contains { if case .preview = $0 { return true }; return false })

    let syntaxKey = try session.cacheKey(for: .syntax, profile: profile)
    let persistedSyntax = try store.cachedResult(for: syntaxKey)
    #expect(persistedSyntax?.lessons.map(\.topicID) == ["py.comp"])
}

@MainActor
@Test(.timeLimit(.minutes(1))) func midStreamCancellationCommitsValidatedPartitionWithoutCaching() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: "caby-req-cancel-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try DataStore(directory: directory, catalog: fixtureCatalog())
    let knowledge = try store.knowledge()
    let session = try ExplanationSession(source: .init(text: "x = [i for i in items]", origin: .manual), knowledge: knowledge)
    let profile = requestProfile("cancel-after-overview")
    let client = LLMClient(session: requestFixtureSession())

    let (committedOverview, signal) = AsyncStream<Void>.makeStream()
    var committed: [TeachingResult] = []
    let task = Task {
        defer { signal.finish() }
        _ = try await session.fulfill(
            .teaching(partitions: [.overview, .syntax]),
            profile: profile, apiKey: "fixture-key", store: store, client: client, cacheEnabled: true
        ) { update in
            if case let .committed(part) = update {
                committed.append(part)
                signal.yield()
            }
        }
    }

    for await _ in committedOverview { break }
    task.cancel()
    await #expect(throws: CancellationError.self) {
        try await task.value
    }

    #expect(committed.count == 1)
    #expect(committed[0].overview == "筛选并构建新列表。")
    #expect(committed[0].completedSections == [.overview])
    #expect(committed[0].warnings == nil)

    let overviewKey = try session.cacheKey(for: .overview, profile: profile)
    #expect(try store.cachedResult(for: overviewKey) == nil)
}

private enum CacheChange: CaseIterable { case clear, disable, restore }

@Test(arguments: CacheChange.allCases)
private func cacheChangesDuringARequestKeepTheResultButPreventLateWrites(_ change: CacheChange) async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try DataStore(directory: directory, catalog: fixtureCatalog())
    let session = try ExplanationSession(source: .init(text: "print(1)", origin: .manual), knowledge: store.knowledge())
    let profile = requestProfile("overview-only")
    let result = try await session.fulfill(
        .teaching(partitions: [.overview]), profile: profile, apiKey: "fixture-key",
        store: store, client: LLMClient(session: requestFixtureSession()), cacheEnabled: true
    ) { update in
        guard update == .waitingForResponse else { return }
        do {
            switch change {
            case .clear: try store.clearCache()
            case .disable:
                var settings = try store.deviceSettings()
                settings.cacheEnabled = false
                try store.saveDeviceSettings(settings)
            case .restore:
                _ = try store.restore(from: store.backup(), clearingKeysIn: .debugFile(directory))
            }
        } catch { Issue.record(error) }
    }
    #expect(result.overview == "实时恢复的概览。")
    let key = try session.cacheKey(for: .overview, profile: profile)
    #expect(try store.cachedResult(for: key) == nil)
}

@Test func followUpAndExpandStayIsolatedFromMainTeachingUpdates() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: "caby-req-isolated-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try DataStore(directory: directory, catalog: fixtureCatalog())
    var knowledge = try store.knowledge()
    knowledge.mastery = [.init(topicID: "py.comp", state: .directMastered)]
    try store.saveKnowledge(knowledge)
    let session = try ExplanationSession(source: .init(text: "x = [i for i in items]", origin: .manual), knowledge: knowledge)
    let client = LLMClient(session: requestFixtureSession())

    let profile = requestProfile("expand-comp")
    let key = try session.cacheKey(for: .syntax, profile: profile, forceExplainTopicIDs: ["py.comp"])
    let empty = TeachingResult(topics: .init(matchedIDs: []), status: .structured, completedSections: [.syntax, .topics])
    try store.cacheResult(empty, for: key)
    #expect(try store.sqlite.integer("SELECT count(*) FROM explanation_cache") == 0)
    try store.store(empty, "INSERT OR REPLACE INTO explanation_cache VALUES (?, 0, 9999999999, ?)", [.blob(try key.data())])

    var expandUpdates: [TeachingRequest.Update] = []
    let expanded = try await session.fulfill(
        .expand(topicID: "py.comp"),
        profile: profile, apiKey: "fixture-key",
        store: store, client: client, cacheEnabled: true
    ) { expandUpdates.append($0) }
    #expect(expanded.lessons.map(\.topicID) == ["py.comp"])
    #expect(try store.cachedResult(for: key)?.lessons == expanded.lessons)
    #expect(expandUpdates.isEmpty)

    var followUpUpdates: [TeachingRequest.Update] = []
    let followUp = try await session.fulfill(
        .followUp(.init(question: "为什么不用 map？")),
        profile: requestProfile("followup-answer"), apiKey: "fixture-key",
        store: store, client: client, cacheEnabled: true
    ) { followUpUpdates.append($0) }
    #expect(followUp.followup == "列表推导式在这里更直观。")
    #expect(followUpUpdates.allSatisfy {
        if case .preview = $0 { return true }
        return false
    })
}

@Test func combinedTeachingWithoutCacheRequestsBothPartitionsAndStoresNeither() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try DataStore(directory: directory, catalog: fixtureCatalog())
    let session = try ExplanationSession(
        source: .init(text: "x = [i for i in items]", origin: .manual), knowledge: store.knowledge()
    )
    let profile = requestProfile("combined")
    let partitions = TeachingMode.logicAndSyntax.partitions
    let outcome = try await session.fulfill(
        .teaching(partitions: partitions), profile: profile, apiKey: "fixture-key",
        store: store, client: LLMClient(session: requestFixtureSession()), cacheEnabled: false
    )
    #expect(outcome.status == .structured)
    for partition in partitions {
        #expect(outcome.partition(partition) != nil)
        let key = try session.cacheKey(for: partition, profile: profile)
        #expect(try store.cachedResult(for: key) == nil)
    }
}

@Test func corruptedCacheFallsBackToLiveProviderWithNonBlockingNotice() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: "caby-req-corrupt-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try DataStore(directory: directory, catalog: fixtureCatalog())
    let knowledge = try store.knowledge()
    let session = try ExplanationSession(source: .init(text: "x = [i for i in items]", origin: .manual), knowledge: knowledge)
    let profile = requestProfile("overview-only")
    let key = try session.cacheKey(for: .overview, profile: profile)
    try store.sqlite.execute(
        "INSERT INTO explanation_cache(key, last_used_at, expires_at, payload) VALUES (?, ?, ?, ?)",
        [.blob(try key.data()), .real(Date.now.timeIntervalSince1970), .real(Date.now.timeIntervalSince1970 + 3600), .blob(Data("bad-json".utf8))]
    )

    let client = LLMClient(session: requestFixtureSession())
    var messages: [String] = []
    let outcome = try await session.fulfill(
        .teaching(partitions: [.overview]),
        profile: profile, apiKey: "fixture-key", store: store, client: client, cacheEnabled: true
    ) { if case let .cacheMessage(message) = $0 { messages.append(message) } }
    #expect(outcome.overview == "实时恢复的概览。")
    #expect(messages.count == 1 && messages[0].contains("读取教学缓存失败"))
}

private func fixtureCatalog() -> Curriculum {
    Curriculum(
        version: 1,
        tracks: [.init(id: "python", name: "Python", aliases: ["py"])],
        topics: [.init(id: "py.comp", trackID: "python", name: "列表推导式", aliases: ["list comprehension"])],
        concepts: [],
        defaultSyncConceptIDs: []
    )
}

private func requestProfile(_ route: String) -> APIProfile {
    APIProfile(
        presetID: "fixture", name: "Fixture", protocolKind: .openAICompatible,
        baseURL: "https://caby-request-fixtures.invalid/\(route)/v1",
        modelID: "fixture-model", requiresKey: true
    )
}

private func requestFixtureSession() -> URLSession {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [TeachingRequestFixtureURLProtocol.self]
    return URLSession(configuration: configuration)
}

private final class TeachingRequestFixtureURLProtocol: URLProtocol, @unchecked Sendable {
    private var cancelled = false

    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.host == "caby-request-fixtures.invalid"
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }
        let route = url.pathComponents.dropFirst().first ?? ""
        let response = HTTPURLResponse(
            url: url, statusCode: 200, httpVersion: nil,
            headerFields: ["Content-Type": "text/event-stream"]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)

        switch route {
        case "syntax-only", "combined":
            let overview = route == "combined" ? "<<<OVERVIEW>>>\n构造列表。\n" : ""
            let payload = """
            <<<SYNTAX>>>
            <<<LESSON>>>
            {"topic_id":"py.comp","depth":"full","source_refs":[{"quote":"[i for i in items]"}]}
            <<<BODY>>>
            遍历 `items` 构造列表。
            <<<END_LESSON>>>
            <<<TOPICS>>>
            {"matched_ids":["py.comp"],"discovered":[]}
            <<<END>>>
            """
            sendOpenAIStream([overview + payload], finish: true)
        case "expand-comp":
            let payload = """
            <<<SYNTAX>>>
            <<<LESSON>>>
            {"topic_id":"py.comp","depth":"full","source_refs":[{"quote":"[i for i in items]"}]}
            <<<BODY>>>
            展开讲解列表推导式。
            <<<END_LESSON>>>
            <<<TOPICS>>>
            {"matched_ids":["py.comp"],"discovered":[]}
            <<<END>>>
            """
            sendOpenAIStream([payload], finish: true)
        case "followup-answer":
            sendOpenAIStream(["<<<FOLLOWUP>>>\n列表推导式在这里更直观。\n<<<END>>>"], finish: true)
        case "overview-only":
            sendOpenAIStream(["<<<OVERVIEW>>>\n实时恢复的概览。\n<<<END>>>"], finish: true)
        case "cancel-after-overview":
            sendOpenAIStream([
                "<<<OVERVIEW>>>\n筛选并构建新列表。\n<<<SYNTAX>>>\n<<<LESSON>>>\n{\"topic_id\":\"py.comp\",\"depth\":\"full\"}\n<<<BODY>>>\n正在流式"
            ], finish: false)
        default:
            sendOpenAIStream(["<<<OVERVIEW>>>\nok\n<<<END>>>"], finish: true)
        }
    }

    override func stopLoading() {
        cancelled = true
    }

    private func sendOpenAIStream(_ deltas: [String], finish: Bool) {
        let encoder = JSONEncoder()
        for delta in deltas where !cancelled {
            let chunk = ["choices": [["index": 0, "delta": ["content": delta]]]]
            if let data = try? JSONSerialization.data(withJSONObject: chunk),
               let json = String(data: data, encoding: .utf8) {
                client?.urlProtocol(self, didLoad: Data("data: \(json)\n\n".utf8))
            }
        }
        guard finish, !cancelled else { return }
        _ = encoder
        client?.urlProtocol(self, didLoad: Data("data: {\"choices\":[{\"index\":0,\"delta\":{},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}
