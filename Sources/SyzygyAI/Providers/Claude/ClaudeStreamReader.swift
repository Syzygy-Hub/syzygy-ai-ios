import Foundation

/// Turns Messages API stream events into `LLMStreamEvent`s and builds the final response.
struct ClaudeStreamReader: StreamLineReader {
    private enum Block {
        case text(String)
        case thinking(String, signature: String)
        case tool(order: Int, id: String, name: String, input: JSONObject, json: String, ended: Bool)
    }

    private let providerName: String
    private let redact: @Sendable (String) -> String
    private var modelName: String
    private var responseId: String?
    private var blocks: [Int: Block] = [:]
    private var rawFinishReason: String?
    /// Token counts gathered from `message_start` and `message_delta`.
    private var counts: JSONObject = [:]
    private var toolCount = 0
    private var sawEventStream = false
    private(set) var isClosed = false

    init(providerName: String, model: String, redact: @escaping @Sendable (String) -> String) {
        self.providerName = providerName
        modelName = model
        self.redact = redact
    }

    mutating func consume(line: String) throws -> [LLMStreamEvent] {
        if SSELineBuffer.isEventStream(line) { sawEventStream = true }
        guard let payload = SSELineBuffer.payload(line), !payload.isEmpty else { return [] }
        guard let event = (try? JSONValue.parse(payload))?.objectValue else {
            throw AIError(.invalidResponse, "The stream sent a chunk that is not a JSON object")
        }
        return try handle(event)
    }

    private mutating func handle(_ event: JSONObject) throws -> [LLMStreamEvent] {
        let index = event["index"]?.intValue ?? 0
        switch event["type"]?.stringValue {
        case "message_start":
            let message = event["message"]?.objectValue ?? [:]
            modelName = message["model"]?.stringValue ?? modelName
            responseId = message["id"]?.stringValue
            merge(message["usage"])
            return []
        case "content_block_start":
            return start(event["content_block"]?.objectValue ?? [:], at: index)
        case "content_block_delta":
            return delta(event["delta"]?.objectValue ?? [:], at: index)
        case "content_block_stop":
            return end(index)
        case "message_delta":
            rawFinishReason = event["delta"]?.objectValue?["stop_reason"]?.stringValue ?? rawFinishReason
            merge(event["usage"])
            return counts.isEmpty ? [] : [.usage(ClaudeMapper.usage(counts))]
        case "message_stop":
            return stop()
        case "error":
            throw streamError(event["error"]?.objectValue ?? [:])
        default:
            return []
        }
    }

    func endedEarly() -> AIError {
        guard sawEventStream else {
            return AIError(.invalidResponse, "The response was not an event stream", status: 200)
        }
        return AIError(.streamInterrupted, "The stream ended before the response was complete")
    }

    private mutating func merge(_ usage: JSONValue?) {
        for (key, value) in usage?.objectValue ?? [:] where value != .null {
            counts[key] = value
        }
    }

    private mutating func start(_ block: JSONObject, at index: Int) -> [LLMStreamEvent] {
        switch block["type"]?.stringValue {
        case "text":
            let text = block["text"]?.stringValue ?? ""
            blocks[index] = .text(text)
            return text.isEmpty ? [] : [.textDelta(text)]
        case "thinking":
            let text = block["thinking"]?.stringValue ?? ""
            blocks[index] = .thinking(text, signature: block["signature"]?.stringValue ?? "")
            return text.isEmpty ? [] : [.thinkingDelta(text)]
        case "tool_use":
            let order = toolCount
            toolCount += 1
            let id = block["id"]?.stringValue ?? "call_\(order)"
            let name = block["name"]?.stringValue ?? ""
            blocks[index] = .tool(
                order: order, id: id, name: name,
                input: block["input"]?.objectValue ?? [:], json: "", ended: false
            )
            return [.toolCallStart(index: order, id: id, name: name)]
        default:
            return []
        }
    }

    private mutating func delta(_ delta: JSONObject, at index: Int) -> [LLMStreamEvent] {
        let type = delta["type"]?.stringValue
        switch blocks[index] {
        case .text(let text) where type == "text_delta":
            let piece = delta["text"]?.stringValue ?? ""
            blocks[index] = .text(text + piece)
            return piece.isEmpty ? [] : [.textDelta(piece)]
        case .thinking(let text, let signature) where type == "thinking_delta":
            let piece = delta["thinking"]?.stringValue ?? ""
            blocks[index] = .thinking(text + piece, signature: signature)
            return piece.isEmpty ? [] : [.thinkingDelta(piece)]
        case .thinking(let text, let signature) where type == "signature_delta":
            blocks[index] = .thinking(text, signature: signature + (delta["signature"]?.stringValue ?? ""))
            return []
        case .tool(let order, let id, let name, let input, let json, let ended) where type == "input_json_delta":
            let piece = delta["partial_json"]?.stringValue ?? ""
            blocks[index] = .tool(
                order: order, id: id, name: name, input: input, json: json + piece, ended: ended
            )
            return piece.isEmpty ? [] : [.toolCallDelta(index: order, argumentsDelta: piece)]
        default:
            return []
        }
    }

    private mutating func end(_ index: Int) -> [LLMStreamEvent] {
        guard case .tool(let order, let id, let name, let input, let json, false) = blocks[index] else {
            return []
        }
        blocks[index] = .tool(order: order, id: id, name: name, input: input, json: json, ended: true)
        return [.toolCallEnd(index: order, toolCall: Self.call(id: id, name: name, input: input, json: json))]
    }

    private static func call(id: String, name: String, input: JSONObject, json: String) -> ToolCall {
        json.isEmpty
            ? ToolCall(id: id, name: name, arguments: input)
            : ToolCall(id: id, name: name, rawArguments: json)
    }

    private mutating func stop() -> [LLMStreamEvent] {
        isClosed = true
        let indexes = blocks.keys.sorted()
        var events = indexes.flatMap { end($0) }
        var parts: [ContentPart] = []
        var calls: [ToolCall] = []
        for index in indexes {
            switch blocks[index] {
            case .text(let text):
                if !text.isEmpty { parts.append(.text(text)) }
            case .thinking(let text, let signature):
                parts.append(.thinking(text: text, signature: signature.isEmpty ? nil : signature))
            case .tool(_, let id, let name, let input, let json, _):
                calls.append(Self.call(id: id, name: name, input: input, json: json))
            case nil:
                break
            }
        }
        events.append(.done(LLMResponse(
            parts: parts,
            toolCalls: calls,
            finishReason: rawFinishReason.map(ClaudeMapper.finishReason),
            rawFinishReason: rawFinishReason,
            tokenUsage: counts.isEmpty ? nil : ClaudeMapper.usage(counts),
            providerName: providerName,
            modelName: modelName,
            id: responseId
        )))
        return events
    }

    private func streamError(_ error: JSONObject) -> AIError {
        let detail = error["message"]?.stringValue
        let code: AIError.Code
        switch error["type"]?.stringValue {
        case "rate_limit_error": code = .rateLimited
        case "authentication_error": code = .authentication
        case "permission_error", "billing_error": code = .permissionDenied
        case "not_found_error": code = .notFound
        case "timeout_error": code = .timeout
        case "request_too_large": code = .invalidRequest
        case "invalid_request_error":
            code = ClaudeMapper.isPromptTooLong(detail) ? .contextLengthExceeded : .invalidRequest
        default: code = .provider
        }
        return AIError(code, detail.map(redact) ?? "The provider reported an error in the stream")
    }
}
