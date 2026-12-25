import Foundation

/// Builds the chat completions request body.
enum RequestMapper {
    static func body(
        _ request: LLMRequest,
        config: OpenAICompatibleConfig,
        stream: Bool
    ) throws -> JSONValue {
        var body: JSONObject = [
            "model": .string(request.model),
            "messages": .array(try request.messages.map(message))
        ]
        if let temperature = request.temperature { body["temperature"] = .number(temperature) }
        if let topP = request.topP { body["top_p"] = .number(topP) }
        if !request.stopSequences.isEmpty { body["stop"] = .array(request.stopSequences.map { .string($0) }) }
        if let maxTokens = request.maxTokens { body[config.maxTokensField] = JSONValue(maxTokens) }
        if !request.tools.isEmpty { body["tools"] = .array(request.tools.map(tool)) }
        if let choice = request.toolChoice { body["tool_choice"] = toolChoice(choice) }
        if let format = request.responseFormat.flatMap(responseFormat) { body["response_format"] = format }
        if stream {
            body["stream"] = .bool(true)
            if config.includeUsageInStream {
                body["stream_options"] = .object(["include_usage": .bool(true)])
            }
        }
        return .object(body)
    }

    private static func message(_ message: LLMMessage) throws -> JSONValue {
        var out: JSONObject = ["role": .string(message.role.rawValue)]
        if message.role == .tool {
            guard let result = message.toolCallResult else {
                throw AIError(.invalidRequest, "A tool message needs a toolCallResult")
            }
            out["tool_call_id"] = .string(result.toolCallId)
            out["content"] = .string(result.content)
            return .object(out)
        }
        out["content"] = content(message)
        if message.role == .assistant && !message.toolCalls.isEmpty {
            out["tool_calls"] = .array(message.toolCalls.map(toolCall))
        }
        return .object(out)
    }

    private static func content(_ message: LLMMessage) -> JSONValue {
        let parts = message.parts.compactMap(part)
        if parts.isEmpty {
            return message.toolCalls.isEmpty ? .string("") : .null
        }
        if parts.count == 1, let text = parts[0].objectValue?["text"] { return text }
        return .array(parts)
    }

    private static func part(_ part: ContentPart) -> JSONValue? {
        switch part {
        case .text(let text):
            return .object(["type": .string("text"), "text": .string(text)])
        case .image(let source):
            let url: String
            switch source {
            case .url(let value): url = value
            case .base64(let data, let mimeType): url = "data:\(mimeType);base64,\(data)"
            }
            return .object(["type": .string("image_url"), "image_url": .object(["url": .string(url)])])
        case .file(let data, let mimeType, let filename):
            var file: JSONObject = ["file_data": .string("data:\(mimeType);base64,\(data)")]
            if let filename { file["filename"] = .string(filename) }
            return .object(["type": .string("file"), "file": .object(file)])
        case .thinking:
            return nil
        }
    }

    private static func toolCall(_ call: ToolCall) -> JSONValue {
        let function: JSONObject = [
            "name": .string(call.name),
            "arguments": .string(JSONValue.object(call.arguments).stringify())
        ]
        return .object(["id": .string(call.id), "type": .string("function"), "function": .object(function)])
    }

    private static func tool(_ tool: ToolDefinition) -> JSONValue {
        let function: JSONObject = [
            "name": .string(tool.name),
            "description": .string(tool.description),
            "parameters": .object(tool.inputSchema)
        ]
        return .object(["type": .string("function"), "function": .object(function)])
    }

    private static func toolChoice(_ choice: ToolChoice) -> JSONValue {
        switch choice {
        case .auto: return .string("auto")
        case .disabled: return .string("none")
        case .required: return .string("required")
        case .tool(let name):
            return .object(["type": .string("function"), "function": .object(["name": .string(name)])])
        }
    }

    private static func responseFormat(_ format: ResponseFormat) -> JSONValue? {
        switch format {
        case .text:
            return nil
        case .jsonObject:
            return .object(["type": .string("json_object")])
        case .jsonSchema(let name, let schema, let strict):
            let jsonSchema: JSONObject = ["name": .string(name), "schema": .object(schema), "strict": .bool(strict)]
            return .object(["type": .string("json_schema"), "json_schema": .object(jsonSchema)])
        }
    }
}
