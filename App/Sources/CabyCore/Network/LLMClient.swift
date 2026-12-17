import Foundation

public enum LLMEvent: Equatable, Sendable {
    case textDelta(String)
    case completed
}

public enum LLMClientError: LocalizedError, Equatable, Sendable {
    case missingAPIKey
    case missingModel
    case invalidBaseURL
    case invalidParameters
    case unsupportedModelDiscovery
    case unauthorized
    case rateLimited
    case modelOrEndpointNotFound
    case providerUnavailable
    case providerRejected
    case contentFiltered
    case timedOut
    case connectionFailed
    case httpStatus(Int)
    case invalidResponse
    case invalidStream
    case truncated
    case responseTooLarge

    public var errorDescription: String? {
        switch self {
        case .missingAPIKey: "请填写此服务的 API Key。"
        case .missingModel: "请填写模型 ID，或从本地服务选择已安装的模型。"
        case .invalidBaseURL: "请输入有效的 HTTP 或 HTTPS Base URL。"
        case .invalidParameters: "请检查请求参数和超时设置。"
        case .unsupportedModelDiscovery: "此服务不支持在 Caby 内列出模型，请填写模型 ID。"
        case .unauthorized: "服务拒绝了认证，请检查 API Key 和模型访问权限。"
        case .rateLimited: "服务达到用量或请求频率限制，请检查额度并稍后重试。"
        case .modelOrEndpointNotFound: "服务找不到模型或请求地址，请检查 Model ID 和 Base URL。"
        case .providerUnavailable: "服务暂时不可用，请稍后重试。"
        case .providerRejected: "服务拒绝了请求，请检查模型和高级参数。"
        case .contentFiltered: "服务限制了本次输出。"
        case .timedOut: "连接服务超时，请检查网络或延长超时设置。"
        case .connectionFailed: "无法连接服务，请检查网络、Base URL 或本地服务是否已启动。"
        case let .httpStatus(status): "服务返回 HTTP \(status)。"
        case .invalidResponse: "服务返回了无法识别的响应，请检查 Base URL 和协议。"
        case .invalidStream: "服务返回了无法识别的流式数据。"
        case .truncated: "服务的输出中途中断，请重试。"
        case .responseTooLarge: "服务发送的流式数据超过大小限制。"
        }
    }
}

public struct LLMClient: Sendable {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func stream(
        profile: APIProfile, apiKey: String?, prompt: TeachingPrompt
    ) -> AsyncThrowingStream<LLMEvent, Error> {
        stream(profile: profile, apiKey: apiKey, system: prompt.system, user: prompt.user)
    }

    public func stream(
        profile: APIProfile, apiKey: String?, system: String, user: String
    ) -> AsyncThrowingStream<LLMEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await requestStream(profile: profile, apiKey: apiKey, system: system, user: user) { event in
                        continuation.yield(event)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public func testConnection(profile: APIProfile, apiKey: String?) async throws {
        var probe = profile
        probe.thinkingEffort = .off
        probe.temperature = nil
        probe.maxOutputTokens = nil
        var gotText = false
        try await requestStream(
            profile: probe, apiKey: apiKey,
            system: "Reply with only the word OK.",
            user: "Caby connectivity check.", isProbe: true
        ) { event in
            if case let .textDelta(text) = event, text.contains(where: { !$0.isWhitespace }) {
                gotText = true
            }
        }
        guard gotText else { throw LLMClientError.invalidResponse }
    }

    public func availableModels(profile: APIProfile, apiKey: String?) async throws -> [String] {
        guard profile.protocolKind == .openAICompatible else {
            throw LLMClientError.unsupportedModelDiscovery
        }
        let request = try makeRequest(profile: profile, apiKey: apiKey, endpoint: .models)
        do {
            let (data, response) = try await session.data(for: request)
            try Self.validateHTTP(response)
            guard let payload = try? JSONDecoder().decode(ModelList.self, from: data) else {
                throw LLMClientError.invalidResponse
            }
            var seen: Set<String> = []
            return payload.data.map(\.id).filter { !$0.isEmpty && seen.insert($0).inserted }
        } catch {
            throw Self.classified(error)
        }
    }

    private func requestStream(
        profile: APIProfile, apiKey: String?, system: String, user: String, isProbe: Bool = false,
        consume: (LLMEvent) -> Void
    ) async throws {
        var request = try makeRequest(profile: profile, apiKey: apiKey, endpoint: .stream)
        let model = profile.modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty else { throw LLMClientError.missingModel }
        guard profile.temperature.map(\.isFinite) ?? true else {
            throw LLMClientError.invalidParameters
        }

        let userMessage = Message(role: "user", content: user)
        let systemMessage = Message(role: "system", content: system)
        let isAnthropic = profile.protocolKind == .anthropic
        let effort = profile.thinkingEffort
        let thinkingEnabled = effort != .off
        // 自定义翻译预设可以不写角色设定，此时只发 user 消息。
        let hasSystem = system.contains { !$0.isWhitespace }
        var body = RequestBody(
            model: model,
            messages: isAnthropic || !hasSystem ? [userMessage] : [systemMessage, userMessage],
            system: isAnthropic && hasSystem ? system : nil,
            maxTokens: profile.maxOutputTokens ?? (isAnthropic ? (isProbe ? 1_024 : 16_384) : nil),
            reasoningEffort: isAnthropic ? nil : (thinkingEnabled ? effort.rawValue : "none"),
            thinking: isAnthropic ? ["type": thinkingEnabled ? "adaptive" : "disabled"] : nil,
            outputConfig: isAnthropic && thinkingEnabled ? ["effort": effort.rawValue] : nil,
            temperature: profile.temperature
        )
        let encoder = JSONEncoder()
        request.httpBody = try encoder.encode(body)

        do {
            var (bytes, response) = try await session.bytes(for: request)
            if let status = (response as? HTTPURLResponse)?.statusCode, status == 400 || status == 422 {
                bytes.task.cancel()
                try Task.checkCancellation()
                body.reasoningEffort = nil
                body.thinking = nil
                body.outputConfig = nil
                if isAnthropic && !isProbe && profile.maxOutputTokens == nil { body.maxTokens = 8_192 }
                request.httpBody = try encoder.encode(body)
                (bytes, response) = try await session.bytes(for: request)
            }
            defer { bytes.task.cancel() }
            try Self.validateHTTP(response)

            if response.mimeType == "application/json" {
                var body = Data()
                for try await byte in bytes {
                    guard body.count < 64 * 1_024 else { throw LLMClientError.invalidResponse }
                    body.append(byte)
                }
                if let failure = try? JSONDecoder().decode(ProviderFailureEnvelope.self, from: body), let error = failure.error {
                    throw error.classified
                }
                throw LLMClientError.invalidResponse
            }

            var frames = SSEFrameReader()
            var decoder = ProviderStreamDecoder(protocolKind: profile.protocolKind)
            for try await byte in bytes {
                if let frame = try frames.append(byte) {
                    try Task.checkCancellation()
                    if try decoder.decode(frame, consume: consume) {
                        consume(.completed)
                        return
                    }
                }
            }
            try Task.checkCancellation()
            throw LLMClientError.truncated
        } catch {
            throw Self.classified(error)
        }
    }

    private func makeRequest(
        profile: APIProfile, apiKey: String?, endpoint: Endpoint
    ) throws -> URLRequest {
        let key = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines)
        if profile.requiresKey, key?.isEmpty ?? true { throw LLMClientError.missingAPIKey }
        guard profile.timeout.isFinite, profile.timeout > 0 else { throw LLMClientError.invalidParameters }

        let address = profile.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var components = URLComponents(string: address),
              let scheme = components.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = components.host, !host.isEmpty
        else { throw LLMClientError.invalidBaseURL }

        var path = components.percentEncodedPath
        while path.hasSuffix("/") { path.removeLast() }
        switch endpoint {
        case .models:
            if path.hasSuffix("/chat/completions") { path.removeLast("/chat/completions".count) }
            if !path.hasSuffix("/models") { path += "/models" }
        case .stream:
            switch profile.protocolKind {
            case .openAICompatible:
                if !path.hasSuffix("/chat/completions") { path += "/chat/completions" }
            case .anthropic:
                if !path.hasSuffix("/v1/messages") {
                    path += path.hasSuffix("/v1") ? "/messages" : "/v1/messages"
                }
            }
        }
        components.percentEncodedPath = path
        components.fragment = nil
        guard let url = components.url else { throw LLMClientError.invalidBaseURL }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: profile.timeout)
        if endpoint == .stream {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        } else {
            request.setValue("application/json", forHTTPHeaderField: "Accept")
        }
        switch profile.protocolKind {
        case .openAICompatible:
            if let key, !key.isEmpty { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        case .anthropic:
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            if let key, !key.isEmpty { request.setValue(key, forHTTPHeaderField: "x-api-key") }
        }
        return request
    }

    private static func validateHTTP(_ response: URLResponse) throws {
        guard let response = response as? HTTPURLResponse else { throw LLMClientError.invalidResponse }
        switch response.statusCode {
        case 200..<300: break
        case 401, 403: throw LLMClientError.unauthorized
        case 404: throw LLMClientError.modelOrEndpointNotFound
        case 408: throw LLMClientError.timedOut
        case 400, 422: throw LLMClientError.providerRejected
        case 429: throw LLMClientError.rateLimited
        case 500..<600: throw LLMClientError.providerUnavailable
        default: throw LLMClientError.httpStatus(response.statusCode)
        }
    }

    private static func classified(_ error: Error) -> Error {
        if Task.isCancelled || error is CancellationError { return CancellationError() }
        if let error = error as? URLError {
            switch error.code {
            case .cancelled: return CancellationError()
            case .timedOut: return LLMClientError.timedOut
            default: return LLMClientError.connectionFailed
            }
        }
        return error
    }

    private enum Endpoint { case stream, models }

    private struct Message: Encodable {
        let role: String
        let content: String
    }

    private struct RequestBody: Encodable {
        let model: String
        let messages: [Message]
        let system: String?
        var maxTokens: Int?
        var reasoningEffort: String?
        var thinking: [String: String]?
        var outputConfig: [String: String]?
        let temperature: Double?
        let stream = true

        enum CodingKeys: String, CodingKey {
            case model, messages, system, thinking, temperature, stream
            case maxTokens = "max_tokens"
            case reasoningEffort = "reasoning_effort"
            case outputConfig = "output_config"
        }
    }

    private struct ModelList: Decodable {
        struct Model: Decodable { let id: String }
        let data: [Model]
    }
}

private struct SSEFrame {
    let event: String?
    let data: String
}

private struct SSEFrameReader {
    private static let maximumFrameBytes = 256 * 1_024
    private var line = Data()
    private var dataLines: [String] = []
    private var event: String?
    private var frameBytes = 0
    private var consumedFirstLine = false
    private var skipLineFeed = false

    mutating func append(_ byte: UInt8) throws -> SSEFrame? {
        if skipLineFeed {
            skipLineFeed = false
            if byte == 0x0A { return nil }
        }
        frameBytes += 1
        guard frameBytes <= Self.maximumFrameBytes else { throw LLMClientError.responseTooLarge }
        guard byte == 0x0A || byte == 0x0D else {
            line.append(byte)
            return nil
        }
        skipLineFeed = byte == 0x0D
        defer { line.removeAll(keepingCapacity: true) }
        guard var text = String(data: line, encoding: .utf8) else { throw LLMClientError.invalidStream }
        if !consumedFirstLine {
            consumedFirstLine = true
            if text.first == "\u{FEFF}" { text.removeFirst() }
        }
        if text.isEmpty {
            defer {
                dataLines.removeAll(keepingCapacity: true)
                event = nil
                frameBytes = 0
            }
            guard !dataLines.isEmpty else { return nil }
            return SSEFrame(event: event, data: dataLines.joined(separator: "\n"))
        }
        let parts = text.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        let value = parts.count == 2 ? parts[1] : ""
        let field = value.first == " " ? value.dropFirst() : value
        switch parts[0] {
        case "event": event = String(field)
        case "data": dataLines.append(String(field))
        default: break
        }
        return nil
    }
}

private struct ProviderStreamDecoder {
    let protocolKind: ProviderProtocol
    private let decoder = JSONDecoder()
    private var canComplete = false

    init(protocolKind: ProviderProtocol) {
        self.protocolKind = protocolKind
    }

    mutating func decode(_ frame: SSEFrame, consume: (LLMEvent) -> Void) throws -> Bool {
        if frame.data.isEmpty { return false }
        switch protocolKind {
        case .openAICompatible: return try decodeOpenAI(frame, consume: consume)
        case .anthropic: return try decodeAnthropic(frame, consume: consume)
        }
    }

    private mutating func decodeOpenAI(_ frame: SSEFrame, consume: (LLMEvent) -> Void) throws -> Bool {
        if frame.data.trimmingCharacters(in: .whitespacesAndNewlines) == "[DONE]" {
            guard canComplete else { throw LLMClientError.truncated }
            return true
        }
        guard let chunk = try? decoder.decode(OpenAIChunk.self, from: Data(frame.data.utf8)) else {
            throw LLMClientError.invalidStream
        }
        if let error = chunk.error { throw error.classified }
        guard let choices = chunk.choices else { throw LLMClientError.invalidStream }
        guard let choice = choices.first(where: { ($0.index ?? 0) == 0 }) else { return false }
        if choice.delta?.refusal?.isEmpty == false || choice.finishReason == "content_filter" {
            throw LLMClientError.contentFiltered
        }
        if let text = choice.delta?.content, !text.isEmpty { consume(.textDelta(text)) }
        if let reason = choice.finishReason {
            switch reason {
            case "stop": canComplete = true
            case "length": throw LLMClientError.truncated
            default: throw LLMClientError.invalidStream
            }
        }
        return false
    }

    private mutating func decodeAnthropic(_ frame: SSEFrame, consume: (LLMEvent) -> Void) throws -> Bool {
        guard let chunk = try? decoder.decode(AnthropicChunk.self, from: Data(frame.data.utf8)) else {
            throw LLMClientError.invalidStream
        }
        let type = chunk.type ?? frame.event
        if type == "error" { throw chunk.error?.classified ?? LLMClientError.providerRejected }
        switch type {
        case "content_block_start":
            if let block = chunk.contentBlock, block.type == "text", let text = block.text, !text.isEmpty {
                consume(.textDelta(text))
            }
        case "content_block_delta":
            if let delta = chunk.delta, delta.type == "text_delta", let text = delta.text, !text.isEmpty {
                consume(.textDelta(text))
            }
        case "message_delta":
            if let reason = chunk.delta?.stopReason {
                switch reason {
                case "end_turn", "stop_sequence": canComplete = true
                case "max_tokens", "model_context_window_exceeded": throw LLMClientError.truncated
                case "refusal": throw LLMClientError.contentFiltered
                default: throw LLMClientError.invalidStream
                }
            }
        case "message_stop":
            guard canComplete else { throw LLMClientError.truncated }
            return true
        default:
            break
        }
        return false
    }
}

private struct ProviderFailureEnvelope: Decodable {
    let error: ProviderFailure?
}

private struct ProviderFailure: Decodable {
    let type: String?
    let code: String?
    let numericCode: Int?

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        type = try? fields.decode(String.self, forKey: .type)
        code = try? fields.decode(String.self, forKey: .code)
        numericCode = try? fields.decode(Int.self, forKey: .code)
    }

    private enum CodingKeys: CodingKey { case type, code }

    var classified: LLMClientError {
        switch code ?? type {
        case "invalid_api_key", "authentication_error", "permission_error": return .unauthorized
        case "rate_limit_exceeded", "rate_limit_error", "insufficient_quota": return .rateLimited
        case "model_not_found", "not_found_error": return .modelOrEndpointNotFound
        case "overloaded_error", "api_error", "server_error": return .providerUnavailable
        case "content_filter": return .contentFiltered
        default: break
        }
        guard let numericCode else { return .providerRejected }
        switch numericCode {
        case 401, 403: return .unauthorized
        case 404: return .modelOrEndpointNotFound
        case 429: return .rateLimited
        case 500..<600: return .providerUnavailable
        default: return .providerRejected
        }
    }
}

private struct OpenAIChunk: Decodable {
    struct Choice: Decodable {
        struct Delta: Decodable {
            let content: String?
            let refusal: String?
        }
        let index: Int?
        let delta: Delta?
        let finishReason: String?
        enum CodingKeys: String, CodingKey {
            case index, delta
            case finishReason = "finish_reason"
        }
    }
    let choices: [Choice]?
    let error: ProviderFailure?
}

private struct AnthropicChunk: Decodable {
    struct Payload: Decodable {
        let type: String?
        let text: String?
        let stopReason: String?

        enum CodingKeys: String, CodingKey {
            case type, text
            case stopReason = "stop_reason"
        }
    }
    let type: String?
    let error: ProviderFailure?
    let delta: Payload?
    let contentBlock: Payload?

    enum CodingKeys: String, CodingKey {
        case type, error, delta
        case contentBlock = "content_block"
    }
}
