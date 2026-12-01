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
    #expect(events == [.reasoningDelta("思考"), .textDelta("你好 🌿"), .completed])
}

@Test func anthropicStreamUsesItsOwnMessagesAndTextThinkingEvents() async throws {
    let client = LLMClient(session: providerFixtureSession())
    let profile = providerFixtureProfile("claude", kind: .anthropic, endpoint: "/v1/messages/")
    let prompt = try providerFixturePrompt()
    var events: [LLMEvent] = []
    for try await event in client.stream(profile: profile, apiKey: "fixture-key", prompt: prompt) {
        events.append(event)
    }
    #expect(events == [.reasoningDelta("thinking"), .textDelta("解释"), .completed])
}

private struct ProviderFailureFixture: Sendable {
    let path: String
    let expected: LLMClientError
    var kind = ProviderProtocol.openAICompatible
}

@Test(arguments: [
    ProviderFailureFixture(path: "missing-done", expected: .truncated),
    ProviderFailureFixture(path: "missing-stop", expected: .truncated),
    ProviderFailureFixture(path: "length", expected: .truncated),
    ProviderFailureFixture(path: "auth", expected: .unauthorized),
    ProviderFailureFixture(path: "rate", expected: .rateLimited),
    ProviderFailureFixture(path: "timeout", expected: .timedOut),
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

@Test func connectionProbeUsesFixedPromptAndLocalModelsDoNotRequireKey() async throws {
    let client = LLMClient(session: providerFixtureSession())
    try await client.testConnection(profile: providerFixtureProfile("probe"), apiKey: "fixture-key")
    var local = providerFixtureProfile("models", endpoint: "/v1/chat/completions")
    local.requiresKey = false
    local.modelID = ""
    #expect(try await client.availableModels(profile: local, apiKey: nil) == ["alpha", "beta"])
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
            guard isOpenAIRequest(path: "/openai/v1/chat/completions") else { respond(status: 400); return }
            let stream = [
                "\u{FEFF}: ping", "", "data: {\"choices\":[",
                #"data: {"index":0,"delta":{"reasoning_content":"思考","content":"你好 🌿"}}]}"#,
                "", #"data: {"choices":[{"index":0,"delta":{},"finish_reason":"stop"}]}"#, "",
                #"data: {"choices":[]}"#, "", "data: [DONE]", "", ""
            ]
            respond(body: stream.joined(separator: "\r\n"))
        case "claude":
            guard request.url?.path == "/claude/v1/messages",
                  request.value(forHTTPHeaderField: "x-api-key") == "fixture-key",
                  request.value(forHTTPHeaderField: "anthropic-version") == "2023-06-01",
                  request.value(forHTTPHeaderField: "Authorization") == nil,
                  requestBody?["system"] is String,
                  (requestBody?["messages"] as? [[String: String]])?.map({ $0["role"] }) == ["user"]
            else { respond(status: 400); return }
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
        case "length":
            respond(body: #"data: {"choices":[{"delta":{"content":"part"},"finish_reason":"length"}]}"# + "\n\ndata: [DONE]\n\n")
        case "auth":
            respond(status: 401)
        case "rate":
            respond(status: 429)
        case "timeout":
            client?.urlProtocol(self, didFailWithError: URLError(.timedOut))
        case "json-error":
            respond(mime: "application/json", body: #"{"error":{"type":"invalid_request_error","message":"fixture"}}"#)
        case "claude-error":
            respond(body: """
            event: error
            data: {"type":"error","error":{"type":"overloaded_error","message":"fixture"}}


            """)
        case "probe":
            guard isOpenAIRequest(path: "/probe/v1/chat/completions"),
                  requestBody?["max_tokens"] as? Int == 128,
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
            && requestBody?["stream"] as? Bool == true
    }

    private func respond(
        status: Int = 200, mime: String = "text/event-stream", body: String = "", finish: Bool = true
    ) {
        guard let url = request.url, let response = HTTPURLResponse(
            url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": mime]
        ) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        let data = Data(body.utf8)
        for index in stride(from: 0, to: data.count, by: 13) {
            client?.urlProtocol(self, didLoad: data[index..<min(index + 13, data.count)])
        }
        if finish { client?.urlProtocolDidFinishLoading(self) }
    }

    private enum OpenAIResponse {
        static let delta = #"data: {"choices":[{"delta":{"content":"OK"}}]}"# + "\n\n"
        static let stop = #"data: {"choices":[{"delta":{},"finish_reason":"stop"}]}"# + "\n\ndata: [DONE]\n\n"
    }
}
