import Foundation

/// Builds Messages API requests and reads whole responses.
enum ClaudeMapper {
    static let defaultMaxTokens = 16_000

    static func body(_ request: LLMRequest, stream: Bool) throws -> JSONValue {
        var body: JSONObject = [
            "model": .string(request.model),
            "max_tokens": JSONValue(request.maxTokens ?? defaultMaxTokens),
            "messages": .array(try messages(request.messages))
        ]
        let system = request.messages.filter { $0.role == .system }.map(\.text).filter { !$0.isEmpty }
        if !system.isEmpty { body["system"] = .string(system.joined(separator: "\n\n")) }
        if !request.tools.isEmpty { body["tools"] = .array(request.tools.map(tool)) }
        if let choice = request.toolChoice { body["tool_choice"] = toolChoice(choice) }
        if !request.stopSequences.isEmpty {
            body["stop_sequences"] = .array(request.stopSequences.map { .string($0) })
        }
        switch request.responseFormat {
        case nil, .text:
            break
        case .jsonObject:
            throw AIError(.invalidRequest, "Claude has no plain JSON object format; give a JSON schema")
        case .jsonSchema(_, let schema, _):
            let format: JSONObject = ["type": .string("json_schema"), "schema": .object(schema)]
            body["output_config"] = .object(["format": .object(format)])
        }
        if stream { body["stream"] = .bool(true) }
        return .object(body)
    }

    private static func messages(_ messages: [LLMMessage]) throws -> [JSONValue] {
        var out: [JSONValue] = []
        var results: [JSONValue] = []
        func add(_ role: String, _ content: [JSONValue]) {
            out.append(.object(["role": .string(role), "content": .array(content)]))
        }
        func flushResults() {
            if !results.isEmpty { add("user", results) }
            results = []
        }
        for message in messages where message.role != .system {
            if message.role == .tool {
                guard let result = message.toolCallResult else {
                    throw AIError(.invalidRequest, "A tool message needs a toolCallResult")
                }
                var block: JSONObject = [
                    "type": .string("tool_result"),
                    "tool_use_id": .string(result.toolCallId),
                    "content": .string(result.content)
                ]
                if result.isError { block["is_error"] = .bool(true) }
                results.append(.object(block))
                continue
            }
            flushResults()
            var content = try message.parts.compactMap(block)
            if message.role == .assistant { content += message.toolCalls.map(toolUse) }
            // A turn that held only reasoning has nothing left to send.
            if !content.isEmpty { add(message.role.rawValue, content) }
        }
        flushResults()
        return out
    }

    private static func block(_ part: ContentPart) throws -> JSONValue? {
        switch part {
        case .text(let text):
            return text.isEmpty ? nil : .object(["type": .string("text"), "text": .string(text)])
        case .image(let source):
            let value: JSONObject
            switch source {
            case .url(let url):
                value = ["type": .string("url"), "url": .string(url)]
            case .base64(let data, let mimeType):
                value = ["type": .string("base64"), "media_type": .string(mimeType), "data": .string(data)]
            }
            return .object(["type": .string("image"), "source": .object(value)])
        case .file:
            throw AIError(.invalidRequest, "The Claude connector does not send file parts")
        case .thinking:
            return nil
        }
    }

    private static func toolUse(_ call: ToolCall) -> JSONValue {
        .object([
            "type": .string("tool_use"),
            "id": .string(call.id),
            "name": .string(call.name),
            "input": .object(call.arguments)
        ])
    }

    private static func tool(_ tool: ToolDefinition) -> JSONValue {
        .object([
            "name": .string(tool.name),
            "description": .string(tool.description),
            "input_schema": .object(tool.inputSchema)
        ])
    }

    private static func toolChoice(_ choice: ToolChoice) -> JSONValue {
        switch choice {
        case .auto: return .object(["type": .string("auto")])
        case .disabled: return .object(["type": .string("none")])
        case .required: return .object(["type": .string("any")])
        case .tool(let name): return .object(["type": .string("tool"), "name": .string(name)])
        }
    }

    static func response(
        _ data: Data,
        request: LLMRequest,
        providerName: String,
        redact: (String) -> String
    ) throws -> LLMResponse {
        let object = (try? JSONDecoder().decode(JSONValue.self, from: data))?.objectValue
        if let object, object["type"]?.stringValue == "error" {
            throw error(object["error"]?.objectValue ?? [:], status: 200, redact: redact)
        }
        guard let root = object,
              let content = root["content"]?.arrayValue else {
            throw AIError(.invalidResponse, "The response was not a message", status: 200)
        }
        var parts: [ContentPart] = []
        var calls: [ToolCall] = []
        for block in content.compactMap(\.objectValue) {
            switch block["type"]?.stringValue {
            case "text":
                if let text = block["text"]?.stringValue, !text.isEmpty { parts.append(.text(text)) }
            case "thinking":
                parts.append(.thinking(
                    text: block["thinking"]?.stringValue ?? "",
                    signature: block["signature"]?.stringValue
                ))
            case "tool_use":
                calls.append(ToolCall(
                    id: block["id"]?.stringValue ?? "call_\(calls.count)",
                    name: try toolName(block, status: 200),
                    arguments: block["input"]?.objectValue ?? [:]
                ))
            default:
                break
            }
        }
        let raw = root["stop_reason"]?.stringValue
        return LLMResponse(
            parts: parts,
            toolCalls: calls,
            finishReason: raw.map(finishReason),
            rawFinishReason: raw,
            tokenUsage: root["usage"]?.objectValue.map(usage),
            providerName: providerName,
            modelName: root["model"]?.stringValue ?? request.model,
            id: root["id"]?.stringValue
        )
    }

    static func toolName(_ block: JSONObject, status: Int? = nil) throws -> String {
        guard let name = block["name"]?.stringValue, !name.isEmpty else {
            throw AIError(.invalidResponse, "The response asked for a tool without a name", status: status)
        }
        return name
    }

    /// An `error` object inside a 2xx reply or the stream, mapped by type as HTTP statuses are.
    static func error(_ error: JSONObject, status: Int? = nil, redact: (String) -> String) -> AIError {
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
            code = isPromptTooLong(detail) ? .contextLengthExceeded : .invalidRequest
        default: code = .provider
        }
        return AIError(code, detail.map(redact) ?? "The provider reported an error", status: status)
    }

    static func finishReason(_ raw: String) -> FinishReason {
        switch raw {
        case "end_turn", "stop_sequence": return .stop
        case "max_tokens", "model_context_window_exceeded": return .length
        case "tool_use": return .toolCall
        case "refusal": return .contentFilter
        default: return .unknown
        }
    }

    static func usage(_ usage: JSONObject) -> TokenUsage {
        let cached = usage["cache_read_input_tokens"]?.intValue
        let prompt = (usage["input_tokens"]?.intValue ?? 0) + (cached ?? 0)
            + (usage["cache_creation_input_tokens"]?.intValue ?? 0)
        let completion = usage["output_tokens"]?.intValue ?? 0
        return TokenUsage(
            promptTokens: prompt,
            completionTokens: completion,
            totalTokens: prompt + completion,
            cachedPromptTokens: cached
        )
    }

    static func isPromptTooLong(_ message: String?) -> Bool {
        message?.lowercased().contains("prompt is too long") ?? false
    }
}
