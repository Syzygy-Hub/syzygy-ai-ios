import Foundation

/// What happened to one tool call.
public enum AgentStepStatus: String, Sendable {
    case ok, error, denied, timeout, notFound, invalidArguments, skipped
}

/// One tool call of an agent run.
public struct AgentStep: Sendable, Equatable {
    public let toolCall: ToolCall
    /// What was sent back to the model.
    public let result: ToolResult
    public let status: AgentStepStatus

    public init(toolCall: ToolCall, result: ToolResult, status: AgentStepStatus) {
        self.toolCall = toolCall
        self.result = result
        self.status = status
    }
}
