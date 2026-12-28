import Foundation

/// The request a `CustomLLMSpec` wants sent. It is always a `POST`.
public struct CustomHTTPRequest: Sendable {
    /// HTTPS, or plain HTTP to this device only.
    public let url: String
    public let headers: [String: String]
    public let body: Data

    public init(url: String, headers: [String: String] = [:], body: Data) {
        self.url = url
        self.headers = headers
        self.body = body
    }
}

/// What the app supplies to talk to a server no built-in provider covers.
public struct CustomLLMSpec: Sendable {
    /// Builds the HTTP request. `stream` is `true` for `stream(_:)`.
    public let buildRequest: @Sendable (_ request: LLMRequest, _ stream: Bool) async throws -> CustomHTTPRequest
    /// Reads a whole successful reply.
    public let parseResponse: @Sendable (_ body: Data) throws -> LLMResponse
    /// Reads one non-empty line of a streamed reply; return `[]` for lines to skip.
    ///
    /// Return `.done` when the reply is complete. A `done` response with no parts and no tool calls
    /// is filled in from the text, thinking, tool call and usage events returned before it.
    public let parseStreamLine: @Sendable (_ line: String) throws -> [LLMStreamEvent]
    public let providerName: String
    /// Limit for a whole `complete` call, and for each wait while streaming.
    public let timeoutMs: Int

    public init(
        providerName: String = "custom",
        timeoutMs: Int = 60_000,
        buildRequest: @escaping @Sendable (LLMRequest, Bool) async throws -> CustomHTTPRequest,
        parseResponse: @escaping @Sendable (Data) throws -> LLMResponse,
        parseStreamLine: @escaping @Sendable (String) throws -> [LLMStreamEvent]
    ) {
        self.providerName = providerName
        self.timeoutMs = timeoutMs
        self.buildRequest = buildRequest
        self.parseResponse = parseResponse
        self.parseStreamLine = parseStreamLine
    }
}

/// An `LLMProvider` built from a `CustomLLMSpec`. The library does the transport, the HTTPS rule,
/// timeouts, cancellation, HTTP errors and the "stream ended early" error.
public struct CustomLLMProvider: LLMProvider {
    private let spec: CustomLLMSpec
    private let transport: any AITransport

    public init(spec: CustomLLMSpec, transport: any AITransport = URLSessionTransport()) {
        self.spec = spec
        self.transport = transport
    }

    public func complete(_ request: LLMRequest) async throws -> LLMResponse {
        do {
            return try await withDeadline(
                milliseconds: request.timeoutMs ?? spec.timeoutMs,
                onTimeout: AIError(.timeout, "The request timed out")
            ) {
                let prepared = try await prepare(request, stream: false)
                let response = try await transport.send(prepared.request)
                let body = try await HTTPSupport.collect(response.body)
                try check(response, body: body, redact: prepared.redact)
                return try Self.parsing { try spec.parseResponse(body) }
            }
        } catch {
            throw ErrorMapper.transport(error)
        }
    }

    public func stream(_ request: LLMRequest) -> AsyncThrowingStream<LLMStreamEvent, Error> {
        HTTPSupport.events { continuation in
            let prepared = try await prepare(request, stream: true)
            let response = try await transport.send(prepared.request)
            if !(200..<300).contains(response.status) {
                let body = try await HTTPSupport.collect(response.body)
                try check(response, body: body, redact: prepared.redact)
            }
            var reader = Reader(parse: spec.parseStreamLine)
            try await HTTPSupport.read(response.body, into: continuation, with: &reader)
        }
    }

    private struct Prepared {
        let request: AITransportRequest
        let redact: @Sendable (String) -> String
    }

    private func prepare(_ request: LLMRequest, stream: Bool) async throws -> Prepared {
        let built: CustomHTTPRequest
        do {
            built = try await spec.buildRequest(request, stream)
        } catch {
            if error is CancellationError || error is AIError { throw error }
            throw AIError(.invalidRequest, "The request could not be built", cause: error)
        }
        return Prepared(
            request: AITransportRequest(
                url: try HTTPSupport.url(built.url),
                method: "POST",
                headers: built.headers,
                body: built.body,
                timeoutMs: request.timeoutMs ?? spec.timeoutMs
            ),
            redact: HTTPSupport.redactor(secrets: Array(built.headers.values))
        )
    }

    private func check(_ response: AITransportResponse, body: Data, redact: (String) -> String) throws {
        if (200..<300).contains(response.status) { return }
        throw ErrorMapper.http(status: response.status, headers: response.headers, body: body, redact: redact)
    }

    /// Anything the app's parser throws, other than an `AIError`, means the reply was not understood.
    private static func parsing<T>(_ parse: () throws -> T) throws -> T {
        do {
            return try parse()
        } catch let error as AIError {
            throw error
        } catch {
            throw AIError(.invalidResponse, "The response could not be read", status: 200, cause: error)
        }
    }

    private struct Reader: StreamLineReader {
        let parse: @Sendable (String) throws -> [LLMStreamEvent]
        private(set) var isClosed = false
        private var text = ""
        private var thinking = ""
        private var calls: [Int: ToolCall] = [:]
        private var usage: TokenUsage?

        init(parse: @escaping @Sendable (String) throws -> [LLMStreamEvent]) {
            self.parse = parse
        }

        mutating func consume(line: String) throws -> [LLMStreamEvent] {
            guard !line.isEmpty else { return [] }
            var events: [LLMStreamEvent] = []
            for event in try CustomLLMProvider.parsing({ try parse(line) }) {
                switch event {
                case .textDelta(let piece): text += piece
                case .thinkingDelta(let piece): thinking += piece
                case .toolCallEnd(let index, let call): calls[index] = call
                case .usage(let latest): usage = latest
                case .toolCallStart, .toolCallDelta: break
                case .done(let response):
                    isClosed = true
                    events.append(.done(filled(response)))
                    return events
                }
                events.append(event)
            }
            return events
        }

        func endedEarly() -> AIError {
            AIError(.streamInterrupted, "The stream ended before the response was complete")
        }

        private func filled(_ response: LLMResponse) -> LLMResponse {
            guard response.parts.isEmpty, response.toolCalls.isEmpty else { return response }
            var parts: [ContentPart] = []
            if !thinking.isEmpty { parts.append(.thinking(text: thinking)) }
            if !text.isEmpty { parts.append(.text(text)) }
            return LLMResponse(
                parts: parts,
                toolCalls: calls.keys.sorted().compactMap { calls[$0] },
                finishReason: response.finishReason,
                rawFinishReason: response.rawFinishReason,
                tokenUsage: response.tokenUsage ?? usage,
                providerName: response.providerName,
                modelName: response.modelName,
                id: response.id
            )
        }
    }
}
