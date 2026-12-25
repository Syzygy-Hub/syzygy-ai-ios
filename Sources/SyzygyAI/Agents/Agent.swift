import Foundation

/// A tool-calling loop over an `LLMProvider`.
///
/// Each step asks the model once, then runs the requested tools one at a time and sends the
/// results back, until the model answers without a tool call or a limit is reached.
public struct Agent: AgentProtocol {
    private let provider: any LLMProvider
    private let model: String
    private let systemPrompt: String?
    private let approve: (@Sendable (ToolCall) async -> Bool)?

    /// - Parameter approve: asked before running a tool that `requiresApproval`.
    ///   Without it such tools are denied.
    public init(
        provider: any LLMProvider,
        model: String,
        systemPrompt: String? = nil,
        approve: (@Sendable (ToolCall) async -> Bool)? = nil
    ) {
        self.provider = provider
        self.model = model
        self.systemPrompt = systemPrompt
        self.approve = approve
    }

    public func run(_ request: AgentRequest) async throws -> AgentResult {
        do {
            return try await withDeadline(
                milliseconds: request.timeoutMs,
                onTimeout: AIError(.timeout, "The agent run timed out")
            ) {
                try await loop(request)
            }
        } catch {
            if Task.isCancelled || error is CancellationError {
                throw AIError(.cancelled, "The agent run was cancelled", cause: error)
            }
            if let error = error as? AIError { throw error }
            throw AIError(.provider, "The provider failed", cause: error)
        }
    }

    private func loop(_ request: AgentRequest) async throws -> AgentResult {
        var messages = request.history + [LLMMessage(role: .user, content: request.input)]
        let system = systemPrompt.map { [LLMMessage(role: .system, content: $0)] } ?? []
        let definitions = request.tools.map(\.definition)
        var steps: [AgentStep] = []
        var usage: TokenUsage?
        var call = 0

        while true {
            try Task.checkCancellation()
            call += 1
            let response = try await provider.complete(
                LLMRequest(messages: system + messages, model: model, tools: definitions)
            )
            try Task.checkCancellation()
            if let latest = response.tokenUsage { usage = usage.map { $0 + latest } ?? latest }
            messages.append(LLMMessage(role: .assistant, parts: response.parts, toolCalls: response.toolCalls))

            let stop = stopReason(for: response, call: call, usage: usage, request: request)
            for toolCall in response.toolCalls {
                let step = stop == nil
                    ? try await run(toolCall, tools: request.tools)
                    : failure(toolCall, .skipped, "Tool was not run")
                steps.append(step)
                messages.append(LLMMessage(toolResult: ToolCallResult(
                    toolCallId: toolCall.id, content: step.result.output, isError: step.result.isError
                )))
            }
            if let stop {
                return AgentResult(
                    finalAnswer: response.content,
                    steps: steps,
                    tokenUsage: usage,
                    stopReason: stop,
                    messages: messages
                )
            }
        }
    }

    /// `nil` means: run the tool calls and continue.
    private func stopReason(
        for response: LLMResponse,
        call: Int,
        usage: TokenUsage?,
        request: AgentRequest
    ) -> AgentStopReason? {
        if response.finishReason == .length { return .length }
        if response.finishReason == .contentFilter { return .contentFilter }
        if response.toolCalls.isEmpty { return .completed }
        if call >= request.maxSteps { return .maxSteps }
        if let limit = request.maxTotalTokens, (usage?.totalTokens ?? 0) >= limit { return .tokenLimit }
        return nil
    }

    private func run(_ call: ToolCall, tools: [AgentTool]) async throws -> AgentStep {
        try Task.checkCancellation()
        guard let tool = tools.first(where: { $0.name == call.name }) else {
            return failure(call, .notFound, "Unknown tool: \(call.name)")
        }
        if call.invalidArguments != nil {
            return failure(call, .invalidArguments, "Invalid tool arguments")
        }
        if tool.requiresApproval {
            let approved = await approve?(call) ?? false
            try Task.checkCancellation()
            if !approved { return failure(call, .denied, "Tool call was denied") }
        }
        let timedOut = AIError(.timeout, "Tool execution timed out")
        do {
            let result = try await withDeadline(milliseconds: tool.timeoutMs, onTimeout: timedOut) {
                do {
                    return try await tool.execute(call.arguments)
                } catch {
                    // Exception text stays on the device; it is never sent to the model.
                    return ToolResult(output: "Tool execution failed", isError: true)
                }
            }
            return AgentStep(toolCall: call, result: result, status: result.isError ? .error : .ok)
        } catch is AIError {
            return failure(call, .timeout, timedOut.message)
        }
    }

    private func failure(_ call: ToolCall, _ status: AgentStepStatus, _ text: String) -> AgentStep {
        AgentStep(toolCall: call, result: ToolResult(output: text, isError: true), status: status)
    }
}
