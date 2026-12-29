import Foundation

/// An `LLMProvider` for the Claude Messages API (`anthropic-version: 2026-10-21`).
///
/// - `temperature` and `topP` are never sent: this API version rejects them.
/// - `ResponseFormat.jsonSchema` is supported; `.jsonObject` and file parts fail with `invalidRequest`.
/// - Without `maxTokens`, 16000 is sent.
///
/// It never logs bodies or keys, never retries, and the default transport follows no redirect.
public struct ClaudeProvider: LLMProvider {
    private let config: ClaudeConfig
    private let transport: any AITransport

    public init(config: ClaudeConfig, transport: any AITransport = URLSessionTransport()) {
        self.config = config
        self.transport = transport
    }

    public func complete(_ request: LLMRequest) async throws -> LLMResponse {
        do {
            return try await withDeadline(
                milliseconds: request.timeoutMs ?? config.timeoutMs,
                onTimeout: AIError(.timeout, "The request timed out")
            ) {
                let prepared = try await prepare(request, stream: false)
                let response = try await transport.send(prepared.request)
                let body = try await HTTPSupport.collect(response.body)
                guard (200..<300).contains(response.status) else {
                    throw Self.httpError(response, body: body, redact: prepared.redact)
                }
                return try ClaudeMapper.response(
                    body, request: request, providerName: config.providerName, redact: prepared.redact
                )
            }
        } catch {
            throw ErrorMapper.transport(error)
        }
    }

    public func stream(_ request: LLMRequest) -> AsyncThrowingStream<LLMStreamEvent, Error> {
        HTTPSupport.events { continuation in
            let prepared = try await prepare(request, stream: true)
            let response = try await transport.send(prepared.request)
            guard (200..<300).contains(response.status) else {
                let body = try await HTTPSupport.collect(response.body)
                throw Self.httpError(response, body: body, redact: prepared.redact)
            }
            var reader = ClaudeStreamReader(
                providerName: config.providerName,
                model: request.model,
                redact: prepared.redact
            )
            try await HTTPSupport.read(response.body, into: continuation, with: &reader)
        }
    }

    private struct Prepared {
        let request: AITransportRequest
        let redact: @Sendable (String) -> String
    }

    private func prepare(_ request: LLMRequest, stream: Bool) async throws -> Prepared {
        let url = try config.endpoint()
        let body = try ClaudeMapper.body(request, stream: stream)
        let key: String?
        do {
            key = try await config.apiKey()
        } catch {
            if error is CancellationError || error is AIError { throw error }
            throw AIError(.authentication, "The API key could not be read", cause: error)
        }
        var fixed = ["anthropic-version": "2026-10-21", "content-type": "application/json"]
        if let key, !key.isEmpty { fixed["x-api-key"] = key }
        let headers = config.headers
            // Only the key function may set the key.
            .filter { fixed[$0.key.lowercased()] == nil && $0.key.lowercased() != "x-api-key" }
            .merging(fixed) { _, new in new }
        return Prepared(
            request: AITransportRequest(
                url: url,
                method: "POST",
                headers: headers,
                body: Data(body.stringify().utf8),
                timeoutMs: request.timeoutMs ?? config.timeoutMs
            ),
            redact: HTTPSupport.redactor(key: key, headers: config.headers)
        )
    }

    private static func httpError(
        _ response: AITransportResponse,
        body: Data,
        redact: (String) -> String
    ) -> AIError {
        let detail = (try? JSONDecoder().decode(JSONValue.self, from: body))?
            .objectValue?["error"]?.objectValue?["message"]?.stringValue
        let status = response.status
        let code: AIError.Code
        switch status {
        case 401: code = .authentication
        case 402, 403: code = .permissionDenied
        case 404: code = .notFound
        case 408, 504: code = .timeout
        case 429: code = .rateLimited
        case 400 where ClaudeMapper.isPromptTooLong(detail): code = .contextLengthExceeded
        case 400..<500: code = .invalidRequest
        default: code = .provider
        }
        var message = "The provider answered with HTTP \(status)"
        if let detail { message += ": " + String(redact(detail).prefix(500)) }
        let retryAfter = response.headers.first { $0.key.lowercased() == "retry-after" }?.value
        return AIError(
            code,
            message,
            status: status,
            retryAfterMs: retryAfter.flatMap { ErrorMapper.retryAfterMs($0) }
        )
    }
}
