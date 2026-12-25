import Foundation

/// Whether and which tool the model should call.
public enum ToolChoice: Sendable, Equatable {
    case auto
    /// The model must not call a tool (`none` on the wire).
    case disabled
    case required
    case tool(String)
}

/// The shape the model's answer must take.
public enum ResponseFormat: Sendable, Equatable {
    case text
    case jsonObject
    case jsonSchema(name: String, schema: JSONObject, strict: Bool)
}

public struct LLMRequest: Sendable {
    public let messages: [LLMMessage]
    public let model: String
    public let temperature: Double?
    public let maxTokens: Int?
    public let topP: Double?
    public let stopSequences: [String]
    /// Tools the model may call.
    public let tools: [ToolDefinition]
    public let toolChoice: ToolChoice?
    public let responseFormat: ResponseFormat?
    /// Overrides the provider's timeout for this request.
    public let timeoutMs: Int?
    /// Caller-supplied ID for request tracking.
    public let requestId: String?
    /// Trace chain ID for distributed tracing across provider calls.
    public let correlationId: String?

    public init(
        messages: [LLMMessage],
        model: String,
        temperature: Double? = nil,
        maxTokens: Int? = nil,
        topP: Double? = nil,
        stopSequences: [String] = [],
        tools: [ToolDefinition] = [],
        toolChoice: ToolChoice? = nil,
        responseFormat: ResponseFormat? = nil,
        timeoutMs: Int? = nil,
        requestId: String? = nil,
        correlationId: String? = nil
    ) {
        self.messages = messages
        self.model = model
        self.temperature = temperature
        self.maxTokens = maxTokens
        self.topP = topP
        self.stopSequences = stopSequences
        self.tools = tools
        self.toolChoice = toolChoice
        self.responseFormat = responseFormat
        self.timeoutMs = timeoutMs
        self.requestId = requestId
        self.correlationId = correlationId
    }
}
