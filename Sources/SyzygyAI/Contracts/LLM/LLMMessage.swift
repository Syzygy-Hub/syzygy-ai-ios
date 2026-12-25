import Foundation

/// A message in a conversation.
public struct LLMMessage: Sendable, Equatable {
    public enum Role: String, Sendable {
        case system, user, assistant, tool
    }

    public let role: Role
    public let parts: [ContentPart]
    /// Tool calls requested by the assistant (role `.assistant`).
    public let toolCalls: [ToolCall]
    /// The result of a tool invocation (role `.tool`).
    public let toolCallResult: ToolCallResult?

    /// The text parts joined together.
    public var text: String { ContentPart.joinedText(parts) }

    public init(
        role: Role,
        parts: [ContentPart],
        toolCalls: [ToolCall] = [],
        toolCallResult: ToolCallResult? = nil
    ) {
        self.role = role
        self.parts = parts
        self.toolCalls = toolCalls
        self.toolCallResult = toolCallResult
    }

    /// Creates a message from a plain string.
    public init(
        role: Role,
        content: String,
        toolCalls: [ToolCall] = [],
        toolCallResult: ToolCallResult? = nil
    ) {
        self.init(
            role: role,
            parts: content.isEmpty ? [] : [.text(content)],
            toolCalls: toolCalls,
            toolCallResult: toolCallResult
        )
    }

    /// Creates the `.tool` message that answers a tool call.
    public init(toolResult: ToolCallResult) {
        self.init(role: .tool, content: toolResult.content, toolCallResult: toolResult)
    }
}
