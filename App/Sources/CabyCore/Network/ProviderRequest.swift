import Foundation

/// 流式请求与模型列表共用地址、认证和超时处理。兼容重试从相同的 Profile 快照重新编码。
enum ProviderRequest {
    case models
    case stream(system: String, user: String)

    func make(profile: APIProfile, apiKey: String?, compatible: Bool = false) throws -> URLRequest {
        if case .models = self, !profile.protocolKind.supportsModelDiscovery {
            throw LLMClientError.unsupportedModelDiscovery
        }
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
        switch self {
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
        if case let .stream(system, user) = self {
            let body = try RequestBody(profile: profile, system: system, user: user, compatible: compatible)
            request.httpBody = try JSONEncoder().encode(body)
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

    private struct Message: Encodable {
        let role: String
        let content: String
    }

    private struct RequestBody: Encodable {
        let model: String
        var messages: [Message]
        var system: String?
        var maxTokens: Int?
        var reasoningEffort: String?
        var thinking: [String: String]?
        var outputConfig: [String: String]?
        let temperature: Double?
        let stream = true

        init(profile: APIProfile, system: String, user: String, compatible: Bool) throws {
            model = profile.modelID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !model.isEmpty else { throw LLMClientError.missingModel }
            guard profile.temperature.map(\.isFinite) ?? true else { throw LLMClientError.invalidParameters }
            temperature = profile.temperature
            maxTokens = profile.maxOutputTokens
            messages = [Message(role: "user", content: user)]
            let hasSystem = system.contains { !$0.isWhitespace }
            let effort = profile.thinkingEffort
            switch profile.protocolKind {
            case .openAICompatible:
                if hasSystem { messages.insert(Message(role: "system", content: system), at: 0) }
                if !compatible { reasoningEffort = effort == .off ? "none" : effort.rawValue }
            case .anthropic:
                if hasSystem { self.system = system }
                if maxTokens == nil { maxTokens = compatible ? 8_192 : 16_384 }
                if !compatible {
                    thinking = ["type": effort == .off ? "disabled" : "adaptive"]
                    if effort != .off { outputConfig = ["effort": effort.rawValue] }
                }
            }
        }

        enum CodingKeys: String, CodingKey {
            case model, messages, system, thinking, temperature, stream
            case maxTokens = "max_tokens"
            case reasoningEffort = "reasoning_effort"
            case outputConfig = "output_config"
        }
    }
}
