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

    fileprivate static func providerError(code: Int) -> Self? {
        switch code {
        case 400, 422: .providerRejected
        case 401, 403: .unauthorized
        case 404: .modelOrEndpointNotFound
        case 429: .rateLimited
        case 500..<600: .providerUnavailable
        default: nil
        }
    }

    private static let redirectCodes = [301, 302, 303, 307, 308]

    package var isConfigurationError: Bool {
        switch self {
        case .missingAPIKey, .missingModel, .invalidBaseURL, .invalidParameters, .unauthorized, .modelOrEndpointNotFound:
            true
        case .httpStatus(let code): Self.redirectCodes.contains(code)
        default: false
        }
    }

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
        case .httpStatus(let code) where Self.redirectCodes.contains(code):
            "服务要求跳转到其他地址，请核对 Base URL。"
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
    private static let redirects = ProviderRedirects()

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
        probe.maxOutputTokens = profile.protocolKind == .anthropic ? 1_024 : nil
        var gotText = false
        try await requestStream(
            profile: probe, apiKey: apiKey,
            system: "Reply with only the word OK.",
            user: "Caby connectivity check."
        ) { event in
            if case let .textDelta(text) = event, text.contains(where: { !$0.isWhitespace }) {
                gotText = true
            }
        }
        guard gotText else { throw LLMClientError.invalidResponse }
    }

    public func availableModels(profile: APIProfile, apiKey: String?) async throws -> [String] {
        let request = try ProviderRequest.models.make(profile: profile, apiKey: apiKey)
        do {
            let (data, response) = try await session.data(for: request, delegate: Self.redirects)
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
        profile: APIProfile, apiKey: String?, system: String, user: String,
        consume: (LLMEvent) -> Void
    ) async throws {
        let payload = ProviderRequest.stream(system: system, user: user)
        var request = try payload.make(profile: profile, apiKey: apiKey)

        do {
            var (bytes, response) = try await session.bytes(for: request, delegate: Self.redirects)
            if let status = (response as? HTTPURLResponse)?.statusCode, LLMClientError.providerError(code: status) == .providerRejected {
                bytes.task.cancel()
                try Task.checkCancellation()
                request = try payload.make(profile: profile, apiKey: apiKey, compatible: true)
                (bytes, response) = try await session.bytes(for: request, delegate: Self.redirects)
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

    private static func validateHTTP(_ response: URLResponse) throws {
        guard let response = response as? HTTPURLResponse else { throw LLMClientError.invalidResponse }
        switch response.statusCode {
        case 200..<300: break
        case 408: throw LLMClientError.timedOut
        case let code: throw LLMClientError.providerError(code: code) ?? .httpStatus(code)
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

    private struct ModelList: Decodable {
        struct Model: Decodable { let id: String }
        let data: [Model]
    }
}

/// 允许服务内的路径调整，禁止把请求正文或凭据转发到其他源。
private final class ProviderRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        guard let from = response.url, let to = request.url,
              let scheme = from.scheme?.lowercased(), scheme == to.scheme?.lowercased(),
              let host = from.host?.lowercased(), host == to.host?.lowercased() else { return nil }
        let standardPort = scheme == "https" ? 443 : 80
        return (from.port ?? standardPort) == (to.port ?? standardPort) ? request : nil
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
        return numericCode.flatMap(LLMClientError.providerError) ?? .providerRejected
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
