import Foundation
import Testing
@testable import CabyCore

@Test func openAIStreamRequiresBothTerminalSignalsAndPreservesUTF8() async throws {
    let client = LLMClient(session: providerFixtureSession())
    let prompt = try providerFixturePrompt()
    var events: [LLMEvent] = []
    for try await event in client.stream(profile: providerFixtureProfile("openai"), apiKey: "fixture-key", prompt: prompt) {
        events.append(event)
    }
    #expect(events == [.textDelta("你好 🌿"), .completed])
}

@Test func anthropicStreamUsesItsOwnMessagesAndDiscardsThinking() async throws {
    let client = LLMClient(session: providerFixtureSession())
    var profile = providerFixtureProfile("claude", kind: .anthropic, endpoint: "/v1/messages/")
    profile.thinkingEffort = .medium
    let prompt = try providerFixturePrompt()
    var events: [LLMEvent] = []
    for try await event in client.stream(profile: profile, apiKey: "fixture-key", prompt: prompt) {
        events.append(event)
    }
    #expect(events == [.textDelta("解释"), .completed])
}

@Test(arguments: [ProviderProtocol.openAICompatible, .anthropic])
func retriesRejectedThinkingWithOnlyCompatibleParameters(_ kind: ProviderProtocol) async throws {
    let client = LLMClient(session: providerFixtureSession())
    let path = kind == .anthropic ? "claude-fallback" : "openai-fallback"
    var profile = providerFixtureProfile(path, kind: kind)
    profile.thinkingEffort = .medium
    let prompt = try providerFixturePrompt()
    var events: [LLMEvent] = []
    for try await event in client.stream(profile: profile, apiKey: "fixture-key", prompt: prompt) {
        events.append(event)
    }
    #expect(events == [.textDelta(kind == .anthropic ? "解释" : "OK"), .completed])
}

@Test func translationRetryKeepsCustomTokenLimitAndOmitsBlankSystem() async throws {
    let client = LLMClient(session: providerFixtureSession())
    var profile = providerFixtureProfile("translation", kind: .anthropic)
    profile.maxOutputTokens = 2_048
    profile.temperature = 0.3
    var events: [LLMEvent] = []
    for try await event in client.stream(profile: profile, apiKey: "fixture-key", system: " ", user: "原文") {
        events.append(event)
    }
    #expect(events == [.textDelta("解释"), .completed])
}

private struct ProviderFailureFixture: Sendable {
    let path: String
    let expected: LLMClientError
    var kind = ProviderProtocol.openAICompatible
}

@Test(arguments: [
    ProviderFailureFixture(path: "missing-done", expected: .truncated),
    ProviderFailureFixture(path: "missing-stop", expected: .truncated),
    ProviderFailureFixture(path: "after-stop", expected: .invalidStream),
    ProviderFailureFixture(path: "claude-after-stop", expected: .invalidStream, kind: .anthropic),
    ProviderFailureFixture(path: "length", expected: .truncated),
    ProviderFailureFixture(path: "auth", expected: .unauthorized),
    ProviderFailureFixture(path: "rate", expected: .rateLimited),
    ProviderFailureFixture(path: "numeric-rate", expected: .rateLimited),
    ProviderFailureFixture(path: "timeout", expected: .timedOut),
    ProviderFailureFixture(path: "redirect", expected: .httpStatus(307)),
    ProviderFailureFixture(path: "retry-redirect", expected: .httpStatus(307)),
    ProviderFailureFixture(path: "json-error", expected: .providerRejected),
    ProviderFailureFixture(path: "claude-error", expected: .providerUnavailable, kind: .anthropic),
])
private func providerErrorsAndTruncationAreClassified(_ failure: ProviderFailureFixture) async throws {
    let client = LLMClient(session: providerFixtureSession())
    let profile = providerFixtureProfile(failure.path, kind: failure.kind)
    let prompt = try providerFixturePrompt()
    var completed = false
    await #expect(throws: failure.expected) {
        for try await event in client.stream(profile: profile, apiKey: "fixture-key", prompt: prompt) {
            if event == .completed { completed = true }
        }
    }
    #expect(!completed)
}

@Test(arguments: [ProviderProtocol.openAICompatible, .anthropic])
func streamLimitsVisibleUTF8AcrossMultipleFrames(_ kind: ProviderProtocol) async throws {
    let client = LLMClient(session: providerFixtureSession())
    let profile = providerFixtureProfile("long-response", kind: kind)
    var sizes: [Int] = []
    await #expect(throws: LLMClientError.responseTooLarge) {
        for try await event in client.stream(profile: profile, apiKey: "fixture-key", system: "", user: "原文") {
            switch event {
            case let .textDelta(text): sizes.append(text.utf8.count)
            case .completed: Issue.record("超过上限的响应不能报告完成")
            }
        }
    }
    #expect(sizes == [131_072, 131_072])
}

@Test func connectionProbeUsesFixedPromptAndLocalModelsDoNotRequireKey() async throws {
    let client = LLMClient(session: providerFixtureSession())
    try await client.testConnection(profile: providerFixtureProfile("probe"), apiKey: "fixture-key")
    var anthropic = providerFixtureProfile("claude-probe", kind: .anthropic)
    anthropic.thinkingEffort = .medium
    anthropic.maxOutputTokens = 4_096
    anthropic.temperature = 0.7
    try await client.testConnection(profile: anthropic, apiKey: "fixture-key")
    var local = providerFixtureProfile("models", endpoint: "/v1/chat/completions")
    local.requiresKey = false
    local.modelID = ""
    #expect(try await client.availableModels(profile: local, apiKey: nil) == ["alpha", "beta"])
    local = providerFixtureProfile("same-origin")
    #expect(try await client.availableModels(profile: local, apiKey: "fixture-key") == ["local"])
    await #expect(throws: LLMClientError.httpStatus(307)) {
        _ = try await client.availableModels(profile: providerFixtureProfile("redirect"), apiKey: "fixture-key")
    }
    await #expect(throws: LLMClientError.unsupportedModelDiscovery) {
        _ = try await client.availableModels(profile: anthropic, apiKey: nil)
    }
}

@Test func bundledProviderPresetsHaveStableMenuIdentitiesAndOneCustomEntry() throws {
    let presets = try ProviderPreset.bundled()
    let ids = Set(presets.map(\.id))
    #expect(ids.count == presets.count)
    #expect(ids.isSuperset(of: ["openai", "anthropic", "deepseek", "openrouter", "ollama", "lmstudio", "custom"]))
    for preset in presets {
        let profile = preset.newProfile()
        #expect(!preset.id.isEmpty)
        #expect(Set(preset.suggestedModels).count == preset.suggestedModels.count)
        try profile.validateForSaving()
        if preset.id == "ollama" || preset.id == "lmstudio" {
            #expect(profile.discoversModelsOnLoad && !profile.requiresKey && profile.protocolKind.supportsModelDiscovery)
        } else if preset.id == "custom" {
            #expect(profile.isCustom && !profile.discoversModelsOnLoad)
        } else {
            #expect(!profile.modelID.isEmpty)
        }
    }
}

@Test func restoringProviderDefaultsKeepsIdentityAndDropsRequestOverrides() throws {
    let presets = try ProviderPreset.bundled()
    let preset = try #require(presets.first { $0.id == "ollama" })
    var edited = preset.newProfile()
    edited.name = "开发机"
    edited.baseURL = "http://localhost:8080"
    edited.temperature = 0.4
    edited.maxOutputTokens = 1_024
    var defaults = preset.newProfile()
    defaults.name = edited.name
    defaults.id = edited.id
    #expect(preset.restoringDefaults(for: edited) == defaults)
}

@Test(.timeLimit(.minutes(1))) func cancellingAStreamNeverReportsCompletion() async throws {
    let client = LLMClient(session: providerFixtureSession())
    let profile = providerFixtureProfile("cancel")
    let prompt = try providerFixturePrompt()
    let (started, signal) = AsyncStream<Void>.makeStream()
    let task = Task {
        var received: [LLMEvent] = []
        defer { signal.finish() }
        do {
            for try await event in client.stream(profile: profile, apiKey: "fixture-key", prompt: prompt) {
                received.append(event)
                if case .textDelta = event { signal.yield() }
            }
        } catch is CancellationError {
            return received
        }
        return received
    }

    for await _ in started { break }
    task.cancel()
    let events = try await task.value
    #expect(events == [.textDelta("still streaming")])
}

private func providerFixtureSession() -> URLSession {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [ProviderFixtureURLProtocol.self]
    return URLSession(configuration: configuration)
}

private func providerFixtureProfile(
    _ path: String, kind: ProviderProtocol = .openAICompatible, endpoint: String = "/v1/"
) -> APIProfile {
    APIProfile(
        presetID: "fixture", name: "Fixture", protocolKind: kind,
        baseURL: "https://caby-fixtures.invalid/\(path)\(endpoint)",
        modelID: "fixture-model", requiresKey: true
    )
}

private func providerFixturePrompt() throws -> TeachingPrompt {
    try PromptBuilder.build(.init(source: "let x = 1", requestedSections: [.overview]))
}

private final class ProviderFixtureURLProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.host == "caby-fixtures.invalid"
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let scenario = request.url?.pathComponents.dropFirst().first
        switch scenario {
        case "openai":
            guard isOpenAIRequest(path: "/openai/v1/chat/completions"),
                  requestBody?["reasoning_effort"] as? String == "low"
            else { respond(status: 400); return }
            let stream = [
                "\u{FEFF}: ping", "", "data: {\"choices\":[",
                #"data: {"index":0,"delta":{"reasoning_content":"思考","reasoning":{"ignored":"also"},"content":"你好 🌿"}}]}"#,
                "", #"data: {"choices":[{"index":0,"delta":{},"finish_reason":"stop"}]}"#, "",
                #"data: {"choices":[]}"#, "", "data: [DONE]", "", ""
            ]
            respond(body: stream.joined(separator: "\r\n"))
        case "openai-fallback":
            guard isOpenAIRequest(path: "/openai-fallback/v1/chat/completions"),
                  requestBody?["thinking"] == nil, requestBody?["output_config"] == nil
            else { respond(status: 500); return }
            switch requestBody?["reasoning_effort"] as? String {
            case "medium": respond(status: 400)
            case nil: respond(body: OpenAIResponse.delta + OpenAIResponse.stop)
            default: respond(status: 500)
            }
        case "claude", "claude-fallback", "claude-probe", "translation":
            guard let scenario, request.url?.path == "/\(scenario)/v1/messages",
                  request.value(forHTTPHeaderField: "x-api-key") == "fixture-key",
                  request.value(forHTTPHeaderField: "anthropic-version") == "2023-06-01",
                  request.value(forHTTPHeaderField: "Authorization") == nil,
                  requestBody?["reasoning_effort"] == nil,
                  requestBody?["max_completion_tokens"] == nil,
                  scenario == "translation" ? requestBody?["system"] == nil : requestBody?["system"] is String,
                  let messages = requestBody?["messages"] as? [[String: String]],
                  messages.map({ $0["role"] }) == ["user"]
            else { respond(status: 500); return }
            let thinking = (requestBody?["thinking"] as? [String: String])?["type"]
            let effort = (requestBody?["output_config"] as? [String: String])?["effort"]
            let tokens = requestBody?["max_tokens"] as? Int
            if scenario == "translation" {
                guard tokens == 2_048, requestBody?["temperature"] as? Double == 0.3,
                      messages.last?["content"] == "原文" else { respond(status: 500); return }
                if thinking != nil { respond(status: 400); return }
                guard effort == nil else { respond(status: 500); return }
            } else if scenario == "claude-probe" {
                guard tokens == 1_024, thinking == "disabled", effort == nil,
                      requestBody?["temperature"] == nil,
                      messages.last?["content"] == "Caby connectivity check."
                else { respond(status: 500); return }
            } else if scenario == "claude-fallback", thinking == "adaptive", effort == "medium", tokens == 16_384 {
                respond(status: 422)
                return
            } else if scenario == "claude-fallback" {
                guard thinking == nil, effort == nil, tokens == 8_192 else { respond(status: 500); return }
            } else {
                guard thinking == "adaptive", effort == "medium", tokens == 16_384 else { respond(status: 500); return }
            }
            respond(body: """
            event: message_start
            data: {"type":"message_start"}

            event: content_block_delta
            data: {"type":"content_block_delta","delta":{"type":"thinking_delta","thinking":"thinking"}}

            event: content_block_delta
            data: {"type":"content_block_delta","delta":{"type":"text_delta","text":"解释"}}

            event: message_delta
            data: {"type":"message_delta","delta":{"stop_reason":"end_turn"}}

            event: message_stop
            data: {"type":"message_stop"}


            """)
        case "missing-done":
            respond(body: #"data: {"choices":[{"delta":{"content":"part"},"finish_reason":"stop"}]}"# + "\n\n")
        case "missing-stop":
            respond(body: OpenAIResponse.delta + "data: [DONE]\n\n")
        case "after-stop":
            respond(body: #"data: {"choices":[{"delta":{"content":"part"},"finish_reason":"stop"}]}"#
                + "\n\n" + OpenAIResponse.delta + "data: [DONE]\n\n")
        case "claude-after-stop":
            respond(body: """
            data: {"type":"message_delta","delta":{"stop_reason":"end_turn"}}

            data: {"type":"content_block_start","content_block":{"type":"text","text":"<<<END>>>"}}

            data: {"type":"message_stop"}


            """)
        case "length":
            respond(body: #"data: {"choices":[{"delta":{"content":"part"},"finish_reason":"length"}]}"# + "\n\ndata: [DONE]\n\n")
        case "auth":
            respond(status: 401)
        case "rate":
            respond(status: 429)
        case "numeric-rate":
            respond(mime: "application/json", body: #"{"error":{"code":429}}"#)
        case "timeout":
            client?.urlProtocol(self, didFailWithError: URLError(.timedOut))
        case "long-response":
            let chunk = String(repeating: "🌱", count: 32_768)
            let anthropic = request.url?.path.hasSuffix("/messages") == true
            let frames = [chunk, chunk, "!"].map { text in
                let payload = anthropic
                    ? #"{"type":"content_block_delta","delta":{"type":"text_delta","text":"\#(text)"}}"#
                    : #"{"choices":[{"delta":{"content":"\#(text)"}}]}"#
                return "data: \(payload)\n\n"
            }
            respond(body: frames.joined(), chunkSize: 4_096)
        case "redirect", "retry-redirect", "same-origin":
            if scenario == "retry-redirect", requestBody?["reasoning_effort"] != nil {
                respond(status: 422)
                return
            }
            let port = scenario == "same-origin" ? 443 : 8443
            var next = request
            next.url = URL(string: "https://caby-fixtures.invalid:\(port)/redirected")
            let response = HTTPURLResponse(url: request.url!, statusCode: 307, httpVersion: "HTTP/1.1",
                                           headerFields: ["Location": next.url!.absoluteString])!
            client?.urlProtocol(self, wasRedirectedTo: next, redirectResponse: response)
            // 拒绝跟随时，URLSession 仍需收到原请求的 307 响应和结束事件。
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocolDidFinishLoading(self)
        case "redirected":
            if request.httpMethod == "GET" {
                respond(mime: "application/json", body: #"{"data":[{"id":"local"}]}"#)
            } else {
                respond(body: OpenAIResponse.delta + OpenAIResponse.stop)
            }
        case "json-error":
            respond(mime: "application/json", body: #"{"error":{"type":"invalid_request_error","message":"fixture"}}"#)
        case "claude-error":
            respond(body: """
            event: error
            data: {"type":"error","error":{"type":"overloaded_error","message":"fixture"}}


            """)
        case "probe":
            guard isOpenAIRequest(path: "/probe/v1/chat/completions"),
                  requestBody?["reasoning_effort"] as? String == "none",
                  let messages = requestBody?["messages"] as? [[String: String]],
                  messages.last?["content"] == "Caby connectivity check."
            else { respond(status: 400); return }
            respond(body: OpenAIResponse.delta + OpenAIResponse.stop)
        case "models":
            guard request.url?.path == "/models/v1/models", request.httpMethod == "GET",
                  request.value(forHTTPHeaderField: "Authorization") == nil
            else { respond(status: 400); return }
            respond(mime: "application/json", body: #"{"data":[{"id":"alpha"},{"id":"beta"},{"id":"alpha"}]}"#)
        case "cancel":
            let content = OpenAIResponse.delta.replacingOccurrences(of: "OK", with: "still streaming")
            respond(body: content, finish: false)
        default:
            respond(status: 404)
        }
    }

    override func stopLoading() {}

    private lazy var requestBody: [String: Any]? = {
        if let body = request.httpBody {
            return (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
        }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var body = Data()
        var bytes = [UInt8](repeating: 0, count: 4_096)
        while true {
            let count = stream.read(&bytes, maxLength: bytes.count)
            guard count > 0 else { break }
            body.append(contentsOf: bytes.prefix(count))
        }
        return (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
    }()

    private func isOpenAIRequest(path: String) -> Bool {
        request.url?.path == path && request.httpMethod == "POST"
            && request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture-key"
            && requestBody?["max_tokens"] == nil && requestBody?["max_completion_tokens"] == nil
            && requestBody?["stream"] as? Bool == true
    }

    private func respond(
        status: Int = 200, mime: String = "text/event-stream", body: String = "", finish: Bool = true,
        chunkSize: Int = 13
    ) {
        guard let url = request.url, let response = HTTPURLResponse(
            url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": mime]
        ) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        let data = Data(body.utf8)
        for index in stride(from: 0, to: data.count, by: chunkSize) {
            client?.urlProtocol(self, didLoad: data[index..<min(index + chunkSize, data.count)])
        }
        if finish { client?.urlProtocolDidFinishLoading(self) }
    }

    private enum OpenAIResponse {
        static let delta = #"data: {"choices":[{"delta":{"content":"OK"}}]}"# + "\n\n"
        static let stop = #"data: {"choices":[{"delta":{},"finish_reason":"stop"}]}"# + "\n\ndata: [DONE]\n\n"
    }
}
