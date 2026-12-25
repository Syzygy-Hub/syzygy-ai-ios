import Foundation

public struct AgentRequest: Sendable {
    public let input: String
    public let tools: [AgentTool]
    /// Earlier messages of the conversation, placed before `input`.
    public let history: [LLMMessage]
    /// Maximum number of model calls. Default 10; values below 1 are clamped to 1.
    public let maxSteps: Int
    /// Once the summed total tokens reach this, no further tools are run.
    public let maxTotalTokens: Int?
    /// Time limit for the whole run.
    public let timeoutMs: Int?
    public let metadata: [String: String]

    public init(
        input: String,
        tools: [AgentTool] = [],
        history: [LLMMessage] = [],
        maxSteps: Int = 10,
        maxTotalTokens: Int? = nil,
        timeoutMs: Int? = nil,
        metadata: [String: String] = [:]
    ) {
        self.input = input
        self.tools = tools
        self.history = history
        self.maxSteps = max(1, maxSteps)
        self.maxTotalTokens = maxTotalTokens
        self.timeoutMs = timeoutMs
        self.metadata = metadata
    }
}
