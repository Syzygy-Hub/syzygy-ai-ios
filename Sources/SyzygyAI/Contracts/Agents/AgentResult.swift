import Foundation

/// Why an agent run ended.
public enum AgentStopReason: String, Sendable {
    case completed, maxSteps, tokenLimit, length, contentFilter
}

public struct AgentResult: Sendable {
    /// Text of the last model response.
    public let finalAnswer: String
    public let steps: [AgentStep]
    /// Summed over all model calls; `nil` if the provider reported none.
    public let tokenUsage: TokenUsage?
    public let stopReason: AgentStopReason
    /// The full transcript, without the agent's system prompt. Pass it as `history` to continue.
    public let messages: [LLMMessage]

    public init(
        finalAnswer: String,
        steps: [AgentStep] = [],
        tokenUsage: TokenUsage? = nil,
        stopReason: AgentStopReason = .completed,
        messages: [LLMMessage] = []
    ) {
        self.finalAnswer = finalAnswer
        self.steps = steps
        self.tokenUsage = tokenUsage
        self.stopReason = stopReason
        self.messages = messages
    }
}
