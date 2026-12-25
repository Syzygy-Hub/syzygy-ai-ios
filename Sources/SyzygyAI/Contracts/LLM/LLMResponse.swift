import Foundation

public struct TokenUsage: Sendable, Equatable {
    public let promptTokens: Int
    public let completionTokens: Int
    public let totalTokens: Int
    public let cachedPromptTokens: Int?
    public let reasoningTokens: Int?

    public init(
        promptTokens: Int,
        completionTokens: Int,
        totalTokens: Int,
        cachedPromptTokens: Int? = nil,
        reasoningTokens: Int? = nil
    ) {
        self.promptTokens = promptTokens
        self.completionTokens = completionTokens
        self.totalTokens = totalTokens
        self.cachedPromptTokens = cachedPromptTokens
        self.reasoningTokens = reasoningTokens
    }

    static func + (lhs: TokenUsage, rhs: TokenUsage) -> TokenUsage {
        func sum(_ first: Int?, _ second: Int?) -> Int? {
            if first == nil && second == nil { return nil }
            return (first ?? 0) + (second ?? 0)
        }
        return TokenUsage(
            promptTokens: lhs.promptTokens + rhs.promptTokens,
            completionTokens: lhs.completionTokens + rhs.completionTokens,
            totalTokens: lhs.totalTokens + rhs.totalTokens,
            cachedPromptTokens: sum(lhs.cachedPromptTokens, rhs.cachedPromptTokens),
            reasoningTokens: sum(lhs.reasoningTokens, rhs.reasoningTokens)
        )
    }
}

public enum FinishReason: String, Sendable {
    case stop, length, toolCall, contentFilter, error, unknown
}

public struct LLMResponse: Sendable, Equatable {
    /// The text parts joined together.
    public let content: String
    public let parts: [ContentPart]
    /// Tool calls requested by the model; empty when there are none.
    public let toolCalls: [ToolCall]
    public let finishReason: FinishReason?
    /// The finish reason exactly as the provider sent it.
    public let rawFinishReason: String?
    public let tokenUsage: TokenUsage?
    public let providerName: String?
    public let modelName: String?
    public let id: String?

    public init(
        parts: [ContentPart],
        toolCalls: [ToolCall] = [],
        finishReason: FinishReason? = nil,
        rawFinishReason: String? = nil,
        tokenUsage: TokenUsage? = nil,
        providerName: String? = nil,
        modelName: String? = nil,
        id: String? = nil
    ) {
        self.content = ContentPart.joinedText(parts)
        self.parts = parts
        self.toolCalls = toolCalls
        self.finishReason = finishReason
        self.rawFinishReason = rawFinishReason
        self.tokenUsage = tokenUsage
        self.providerName = providerName
        self.modelName = modelName
        self.id = id
    }

    /// Creates a text-only response.
    public init(
        content: String,
        toolCalls: [ToolCall] = [],
        finishReason: FinishReason? = nil,
        tokenUsage: TokenUsage? = nil,
        providerName: String? = nil,
        modelName: String? = nil
    ) {
        self.init(
            parts: content.isEmpty ? [] : [.text(content)],
            toolCalls: toolCalls,
            finishReason: finishReason,
            tokenUsage: tokenUsage,
            providerName: providerName,
            modelName: modelName
        )
    }
}
