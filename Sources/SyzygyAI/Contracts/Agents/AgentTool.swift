import Foundation

public typealias ToolSchema = JSONObject
public typealias ToolInput = JSONObject

/// A tool an agent can run: its definition plus the code behind it.
public struct AgentTool: Sendable {
    public let definition: ToolDefinition
    /// When `true` the agent runs the tool only if its approver says yes.
    public let requiresApproval: Bool
    public let timeoutMs: Int
    public let execute: @Sendable (ToolInput) async throws -> ToolResult

    public var name: String { definition.name }
    public var description: String { definition.description }
    public var inputSchema: ToolSchema { definition.inputSchema }

    public init(
        definition: ToolDefinition,
        requiresApproval: Bool = false,
        timeoutMs: Int = 30_000,
        execute: @escaping @Sendable (ToolInput) async throws -> ToolResult
    ) {
        self.definition = definition
        self.requiresApproval = requiresApproval
        self.timeoutMs = timeoutMs
        self.execute = execute
    }

    public init(
        name: String,
        description: String,
        inputSchema: ToolSchema,
        requiresApproval: Bool = false,
        timeoutMs: Int = 30_000,
        execute: @escaping @Sendable (ToolInput) async throws -> ToolResult
    ) {
        self.init(
            definition: ToolDefinition(name: name, description: description, inputSchema: inputSchema),
            requiresApproval: requiresApproval,
            timeoutMs: timeoutMs,
            execute: execute
        )
    }
}
