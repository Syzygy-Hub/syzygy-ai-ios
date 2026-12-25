import Foundation

/// An `LLMProvider` for any server that speaks the OpenAI chat completions API.
///
/// It never logs bodies or keys and never retries.
public struct OpenAICompatibleProvider: LLMProvider {
    private let config: OpenAICompatibleConfig
    private let transport: any AITransport

    public init(config: OpenAICompatibleConfig, transport: any AITransport = URLSessionTransport()) {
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
                let body = try await collect(response.body)
                try check(response, body: body, redact: prepared.redact)
                return try ResponseMapper.response(body, request: request, providerName: config.providerName)
            }
        } catch {
            throw ErrorMapper.transport(error)
        }
    }

    public func stream(_ request: LLMRequest) -> AsyncThrowingStream<LLMStreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await run(request, into: continuation)
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: ErrorMapper.transport(error))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func run(
        _ request: LLMRequest,
        into continuation: AsyncThrowingStream<LLMStreamEvent, Error>.Continuation
    ) async throws {
        let prepared = try await prepare(request, stream: true)
        let response = try await transport.send(prepared.request)
        if !(200..<300).contains(response.status) {
            try check(response, body: try await collect(response.body), redact: prepared.redact)
        }
        var assembler = StreamAssembler(providerName: config.providerName, model: request.model)
        var buffer = SSELineBuffer()
        var chunks = response.body.makeAsyncIterator()
        reading: while true {
            let chunk: Data
            do {
                guard let next = try await chunks.next() else { break }
                chunk = next
            } catch {
                // Once the finish reason has arrived the answer is complete, so a dropped or
                // idle connection is harmless. Errors in the data itself still throw.
                let failure = ErrorMapper.transport(error, fallback: .streamInterrupted)
                if failure.code == .cancelled || !assembler.hasFinishReason { throw failure }
                break
            }
            for line in buffer.append(chunk) {
                try assembler.consume(line: line, redact: prepared.redact).forEach { continuation.yield($0) }
                if assembler.isClosed { break reading }
            }
        }
        try Task.checkCancellation()
        if !assembler.isClosed, let rest = buffer.remainder {
            // A cut-off last line is reported as an interruption by `done()`, not as bad data.
            do {
                try assembler.consume(line: rest, redact: prepared.redact).forEach { continuation.yield($0) }
            } catch let error as AIError where error.code == .invalidResponse {}
        }
        continuation.yield(try assembler.done())
    }

    private struct Prepared {
        let request: AITransportRequest
        /// Removes the key and header values from text the server sent back.
        let redact: @Sendable (String) -> String
    }

    private func prepare(_ request: LLMRequest, stream: Bool) async throws -> Prepared {
        let url = try config.endpoint()
        let body = try RequestMapper.body(request, config: config, stream: stream)
        let key: String?
        do {
            key = try await config.apiKey()
        } catch {
            if error is CancellationError || error is AIError { throw error }
            throw AIError(.authentication, "The API key could not be read", cause: error)
        }
        var headers = config.headers
        headers["Content-Type"] = "application/json"
        headers["Accept"] = stream ? "text/event-stream" : "application/json"
        if let key, !key.isEmpty {
            headers = headers.filter { $0.key.lowercased() != "authorization" }
            headers["Authorization"] = "Bearer \(key)"
        }
        let secrets = Self.secrets(key: key, headers: config.headers)
        return Prepared(
            request: AITransportRequest(
                url: url,
                method: "POST",
                headers: headers,
                body: Data(body.stringify().utf8),
                timeoutMs: request.timeoutMs ?? config.timeoutMs
            ),
            redact: { text in
                secrets.reduce(text) { $0.replacingOccurrences(of: $1, with: "[redacted]") }
            }
        )
    }

    private static func secrets(key: String?, headers: [String: String]) -> [String] {
        let pieces = headers.values.flatMap { [$0] + $0.split(separator: " ").map(String.init) }
        return ([key ?? ""].filter { !$0.isEmpty } + pieces.filter { $0.count >= 8 })
            .sorted { $0.count > $1.count }
    }

    private func check(_ response: AITransportResponse, body: Data, redact: (String) -> String) throws {
        if (200..<300).contains(response.status) { return }
        throw ErrorMapper.http(status: response.status, headers: response.headers, body: body, redact: redact)
    }

    private func collect(_ body: AsyncThrowingStream<Data, Error>) async throws -> Data {
        var data = Data()
        for try await chunk in body {
            data.append(chunk)
        }
        // A cancelled iteration ends quietly; do not mistake a partial body for a whole one.
        try Task.checkCancellation()
        return data
    }
}
