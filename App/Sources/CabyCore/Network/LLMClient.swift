import Foundation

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
                throw LLMClientError.providerError(body: body)
            }

            var decoder = ProviderStreamDecoder(protocolKind: profile.protocolKind)
            for try await byte in bytes {
                if try decoder.append(byte, consume: consume) {
                    consume(.completed)
                    return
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
