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

    static func providerError(code: Int) -> Self? {
        switch code {
        case 400, 422: .providerRejected
        case 401, 403: .unauthorized
        case 404: .modelOrEndpointNotFound
        case 429: .rateLimited
        case 500..<600: .providerUnavailable
        default: nil
        }
    }

    static func providerError(body: Data) -> Self {
        struct Envelope: Decodable { let error: ProviderFailure }
        let failure = try? JSONDecoder().decode(Envelope.self, from: body)
        return failure?.error.classified ?? .invalidResponse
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

struct ProviderStreamDecoder {
    private let protocolKind: ProviderProtocol
    private var frames = SSEFrameReader()
    private var outputBytes = 0
    private let decoder = JSONDecoder()
    private var canComplete = false

    init(protocolKind: ProviderProtocol) {
        self.protocolKind = protocolKind
    }

    /// 仅在服务端正常结束时返回 true。
    mutating func append(_ byte: UInt8, consume: (LLMEvent) -> Void) throws -> Bool {
        guard let frame = try frames.append(byte) else { return false }
        try Task.checkCancellation()
        guard !frame.data.isEmpty else { return false }
        switch protocolKind {
        case .openAICompatible: return try decodeOpenAI(frame, consume: consume)
        case .anthropic: return try decodeAnthropic(frame, consume: consume)
        }
    }

    private mutating func emit(_ text: String?, to consume: (LLMEvent) -> Void) throws {
        guard let text, !text.isEmpty else { return }
        guard !canComplete else { throw LLMClientError.invalidStream }
        outputBytes += text.utf8.count
        guard outputBytes <= ProviderProtocol.maximumOutputBytes else { throw LLMClientError.responseTooLarge }
        consume(.textDelta(text))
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
        try emit(choice.delta?.content, to: consume)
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
            if let block = chunk.contentBlock, block.type == "text" { try emit(block.text, to: consume) }
        case "content_block_delta":
            if let delta = chunk.delta, delta.type == "text_delta" { try emit(delta.text, to: consume) }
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
