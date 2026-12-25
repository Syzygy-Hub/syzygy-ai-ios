import Foundation

/// Reads chat completions responses.
enum ResponseMapper {
    static func response(_ data: Data, request: LLMRequest, providerName: String) throws -> LLMResponse {
        guard let root = (try? JSONDecoder().decode(JSONValue.self, from: data))?.objectValue,
              let choice = root["choices"]?.arrayValue?.first?.objectValue,
              let message = choice["message"]?.objectValue else {
            throw AIError(.invalidResponse, "The response was not a chat completion", status: 200)
        }
        var parts: [ContentPart] = []
        if let thinking = reasoning(message), !thinking.isEmpty { parts.append(.thinking(text: thinking)) }
        let content = text(message["content"])
        if !content.isEmpty { parts.append(.text(content)) }
        let calls = (message["tool_calls"]?.arrayValue ?? []).enumerated().map { index, value in
            toolCall(value.objectValue ?? [:], index: index)
        }
        let raw = choice["finish_reason"]?.stringValue
        return LLMResponse(
            parts: parts,
            toolCalls: calls,
            finishReason: raw.map(finishReason),
            rawFinishReason: raw,
            tokenUsage: usage(root["usage"]),
            providerName: providerName,
            modelName: root["model"]?.stringValue ?? request.model,
            id: root["id"]?.stringValue
        )
    }

    static func reasoning(_ message: JSONObject) -> String? {
        message["reasoning_content"]?.stringValue ?? message["reasoning"]?.stringValue
    }

    /// Content is usually a string; some servers send a list of text parts.
    static func text(_ content: JSONValue?) -> String {
        if let text = content?.stringValue { return text }
        return (content?.arrayValue ?? []).compactMap { $0.objectValue?["text"]?.stringValue }.joined()
    }

    static func finishReason(_ raw: String) -> FinishReason {
        switch raw {
        case "stop": return .stop
        case "length": return .length
        case "tool_calls", "function_call": return .toolCall
        case "content_filter": return .contentFilter
        default: return .unknown
        }
    }

    static func usage(_ value: JSONValue?) -> TokenUsage? {
        guard let usage = value?.objectValue else { return nil }
        let prompt = usage["prompt_tokens"]?.intValue ?? 0
        let completion = usage["completion_tokens"]?.intValue ?? 0
        return TokenUsage(
            promptTokens: prompt,
            completionTokens: completion,
            totalTokens: usage["total_tokens"]?.intValue ?? prompt + completion,
            cachedPromptTokens: usage["prompt_tokens_details"]?.objectValue?["cached_tokens"]?.intValue,
            reasoningTokens: usage["completion_tokens_details"]?.objectValue?["reasoning_tokens"]?.intValue
        )
    }

    private static func toolCall(_ call: JSONObject, index: Int) -> ToolCall {
        let function = call["function"]?.objectValue ?? [:]
        let id = call["id"]?.stringValue ?? "call_\(index)"
        let name = function["name"]?.stringValue ?? ""
        if let object = function["arguments"]?.objectValue {
            return ToolCall(id: id, name: name, arguments: object)
        }
        return ToolCall(id: id, name: name, rawArguments: function["arguments"]?.stringValue ?? "")
    }
}
