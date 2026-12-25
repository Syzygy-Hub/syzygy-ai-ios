import Foundation

/// Turns stream chunks into events and builds the final response.
struct StreamAssembler {
    private struct PartialCall {
        var id = ""
        var name = ""
        var arguments = ""
        var started = false
    }

    let providerName: String
    private var modelName: String
    private var responseId: String?
    private var text = ""
    private var thinking = ""
    private var calls: [Int: PartialCall] = [:]
    private var rawFinishReason: String?
    private var usage: TokenUsage?
    /// Set once `[DONE]` arrives.
    private(set) var isClosed = false
    private var sawEventStream = false

    var hasFinishReason: Bool { rawFinishReason != nil }

    init(providerName: String, model: String) {
        self.providerName = providerName
        modelName = model
    }

    mutating func consume(line: String, redact: (String) -> String) throws -> [LLMStreamEvent] {
        if SSELineBuffer.isEventStream(line) { sawEventStream = true }
        guard let payload = SSELineBuffer.payload(line), !payload.isEmpty else { return [] }
        if payload == "[DONE]" {
            isClosed = true
            return []
        }
        guard let chunk = (try? JSONValue.parse(payload))?.objectValue else {
            throw AIError(.invalidResponse, "The stream sent a chunk that is not a JSON object")
        }
        if let error = chunk["error"], error != .null {
            let detail = error.objectValue?["message"]?.stringValue ?? error.stringValue
            throw AIError(.provider, detail.map(redact) ?? "The provider reported an error in the stream")
        }
        modelName = chunk["model"]?.stringValue ?? modelName
        responseId = chunk["id"]?.stringValue ?? responseId

        var events: [LLMStreamEvent] = []
        if let choice = chunk["choices"]?.arrayValue?.first?.objectValue {
            events += consume(choice: choice)
        }
        if let latest = ResponseMapper.usage(chunk["usage"]) {
            usage = latest
            events.append(.usage(latest))
        }
        return events
    }

    private mutating func consume(choice: JSONObject) -> [LLMStreamEvent] {
        // Nothing after the finish reason changes the answer.
        guard !hasFinishReason else { return [] }
        var events: [LLMStreamEvent] = []
        let delta = choice["delta"]?.objectValue ?? [:]
        if let piece = ResponseMapper.reasoning(delta), !piece.isEmpty {
            thinking += piece
            events.append(.thinkingDelta(piece))
        }
        let piece = ResponseMapper.text(delta["content"])
        if !piece.isEmpty {
            text += piece
            events.append(.textDelta(piece))
        }
        for value in delta["tool_calls"]?.arrayValue ?? [] {
            events += consume(toolCall: value.objectValue ?? [:])
        }
        if let reason = choice["finish_reason"]?.stringValue {
            rawFinishReason = reason
            events += endToolCalls()
        }
        return events
    }

    private mutating func consume(toolCall: JSONObject) -> [LLMStreamEvent] {
        let index = toolCall["index"]?.intValue ?? fallbackIndex(id: toolCall["id"]?.stringValue)
        let function = toolCall["function"]?.objectValue ?? [:]
        var call = calls[index] ?? PartialCall()
        if let id = toolCall["id"]?.stringValue, !id.isEmpty { call.id = id }
        if let name = function["name"]?.stringValue, !name.isEmpty { call.name = name }
        let piece = function["arguments"]?.stringValue ?? ""
        call.arguments += piece

        var events: [LLMStreamEvent] = []
        if call.started {
            if !piece.isEmpty { events.append(.toolCallDelta(index: index, argumentsDelta: piece)) }
        } else if !call.name.isEmpty {
            events += start(&call, index: index)
        }
        calls[index] = call
        return events
    }

    /// For servers that omit `index`: a new id starts a new call.
    private func fallbackIndex(id: String?) -> Int {
        guard let last = calls.keys.max() else { return 0 }
        guard let id, !id.isEmpty else { return last }
        return calls.first { $0.value.id == id }?.key ?? last + 1
    }

    private func start(_ call: inout PartialCall, index: Int) -> [LLMStreamEvent] {
        call.started = true
        if call.id.isEmpty { call.id = "call_\(index)" }
        var events: [LLMStreamEvent] = [.toolCallStart(index: index, id: call.id, name: call.name)]
        if !call.arguments.isEmpty {
            events.append(.toolCallDelta(index: index, argumentsDelta: call.arguments))
        }
        return events
    }

    private mutating func endToolCalls() -> [LLMStreamEvent] {
        var events: [LLMStreamEvent] = []
        for index in calls.keys.sorted() {
            var call = calls[index] ?? PartialCall()
            if !call.started { events += start(&call, index: index) }
            calls[index] = call
            events.append(.toolCallEnd(index: index, toolCall: finished(call)))
        }
        return events
    }

    private func finished(_ call: PartialCall) -> ToolCall {
        ToolCall(id: call.id, name: call.name, rawArguments: call.arguments)
    }

    /// The `done` event. Without a finish reason this throws `streamInterrupted`, or
    /// `invalidResponse` if the body was never an event stream.
    func done() throws -> LLMStreamEvent {
        guard let raw = rawFinishReason else {
            guard sawEventStream else {
                throw AIError(.invalidResponse, "The response was not an event stream", status: 200)
            }
            throw AIError(.streamInterrupted, "The stream ended before the response was complete")
        }
        var parts: [ContentPart] = []
        if !thinking.isEmpty { parts.append(.thinking(text: thinking)) }
        if !text.isEmpty { parts.append(.text(text)) }
        return .done(LLMResponse(
            parts: parts,
            toolCalls: calls.keys.sorted().compactMap { calls[$0].map(finished) },
            finishReason: ResponseMapper.finishReason(raw),
            rawFinishReason: raw,
            tokenUsage: usage,
            providerName: providerName,
            modelName: modelName,
            id: responseId
        ))
    }
}
