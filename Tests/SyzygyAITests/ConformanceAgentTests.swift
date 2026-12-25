import Foundation
import Testing
@testable import SyzygyAI

private func callingTool(
    _ name: String = "add",
    finish: FinishReason = .toolCall,
    rawArguments: String = "{}"
) -> LLMResponse {
    LLMResponse(
        content: "",
        toolCalls: [ToolCall(id: "c1", name: name, rawArguments: rawArguments)],
        finishReason: finish,
        tokenUsage: TokenUsage(promptTokens: 1, completionTokens: 1, totalTokens: 2)
    )
}

private let answer = LLMResponse(
    content: "done",
    finishReason: .stop,
    tokenUsage: TokenUsage(promptTokens: 2, completionTokens: 1, totalTokens: 3)
)

private func tool(
    runs: Box<Int> = Box(0),
    requiresApproval: Bool = false,
    timeoutMs: Int = 30_000,
    body: @escaping @Sendable () async throws -> Void = {}
) -> AgentTool {
    AgentTool(
        name: "add",
        description: "Adds",
        inputSchema: ["type": .string("object")],
        requiresApproval: requiresApproval,
        timeoutMs: timeoutMs
    ) { _ in
        runs.update { $0 += 1 }
        try await body()
        return ToolResult(output: "3")
    }
}

private struct SecretError: Error, CustomStringConvertible {
    let description = "secret detail"
}

@Suite("Conformance: agent")
struct ConformanceAgentTests {
    @Test("round-trip") func roundTrip() async throws {
        let provider = ScriptedProvider([callingTool(), answer])
        let agent = Agent(provider: provider, model: "m", systemPrompt: "be brief")
        let result = try await agent.run(AgentRequest(
            input: "1+2",
            tools: [tool()],
            history: [LLMMessage(role: .user, content: "earlier")]
        ))
        #expect(result.stopReason == .completed)
        #expect(result.steps.map(\.status) == [.ok])
        #expect(result.finalAnswer == "done")
        #expect(result.tokenUsage == TokenUsage(promptTokens: 3, completionTokens: 2, totalTokens: 5))
        #expect(result.messages.map(\.role) == [.user, .user, .assistant, .tool, .assistant])
        let second = provider.requests.value[1]
        #expect(second.messages.first?.role == .system)
        #expect(second.messages.last?.toolCallResult == ToolCallResult(toolCallId: "c1", content: "3"))
        #expect(second.tools.map(\.name) == ["add"])
    }

    @Test("max-steps") func maxSteps() async throws {
        let runs = Box(0)
        let agent = Agent(provider: ScriptedProvider([callingTool()]), model: "m")
        let result = try await agent.run(AgentRequest(input: "x", tools: [tool(runs: runs)], maxSteps: 1))
        #expect(result.stopReason == .maxSteps)
        #expect(runs.value == 0)
        #expect(result.steps.map(\.status) == [.skipped])
        #expect(result.messages.last?.toolCallResult?.isError == true)
    }

    @Test("token-limit") func tokenLimit() async throws {
        let runs = Box(0)
        let agent = Agent(provider: ScriptedProvider([callingTool()]), model: "m")
        let result = try await agent.run(AgentRequest(input: "x", tools: [tool(runs: runs)], maxTotalTokens: 1))
        #expect(result.stopReason == .tokenLimit)
        #expect(runs.value == 0)
        #expect(result.messages.last?.role == .tool)
    }

    @Test("denied") func denied() async throws {
        let approvers: [(@Sendable (ToolCall) async -> Bool)?] = [{ _ in false }, nil]
        for approve in approvers {
            let runs = Box(0)
            let provider = ScriptedProvider([callingTool(), answer])
            let agent = Agent(provider: provider, model: "m", approve: approve)
            let result = try await agent.run(AgentRequest(
                input: "x",
                tools: [tool(runs: runs, requiresApproval: true)]
            ))
            #expect(result.steps.map(\.status) == [.denied])
            #expect(runs.value == 0)
            #expect(provider.requests.value.count == 2)
        }
    }

    @Test("unknown-tool") func unknownTool() async throws {
        let provider = ScriptedProvider([callingTool("missing"), answer])
        let result = try await Agent(provider: provider, model: "m").run(AgentRequest(input: "x", tools: [tool()]))
        #expect(result.steps.map(\.status) == [.notFound])
        #expect(result.stopReason == .completed)
    }

    @Test("tool-throws") func toolThrows() async throws {
        let provider = ScriptedProvider([callingTool(), answer])
        let failing = tool { throw SecretError() }
        let result = try await Agent(provider: provider, model: "m")
            .run(AgentRequest(input: "x", tools: [failing]))
        #expect(result.steps.map(\.status) == [.error])
        #expect(provider.requests.value[1].messages.last?.toolCallResult?.content == "Tool execution failed")
    }

    @Test("tool-timeout") func toolTimeout() async throws {
        let provider = ScriptedProvider([callingTool(), answer])
        // Ignores cancellation, so the agent must not wait for it.
        let slow = tool(timeoutMs: 10) {
            await withCheckedContinuation { continuation in
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) { continuation.resume() }
            }
        }
        let clock = ContinuousClock()
        let start = clock.now
        let result = try await Agent(provider: provider, model: "m").run(AgentRequest(input: "x", tools: [slow]))
        #expect(clock.now - start < .milliseconds(400))
        #expect(result.steps.map(\.status) == [.timeout])
        #expect(result.finalAnswer == "done")
    }

    @Test("cancel") func cancel() async {
        let started = Box(false)
        let agent = Agent(provider: ScriptedProvider([callingTool()]), model: "m")
        let slow = tool {
            started.update { $0 = true }
            try await Task.sleep(for: .seconds(30))
        }
        let task = Task { try await agent.run(AgentRequest(input: "x", tools: [slow])) }
        while !started.value { await Task.yield() }
        task.cancel()
        let error = await Fixture.errorCode { _ = try await task.value }
        #expect(error?.code == .cancelled)
    }
}

@Suite("Agent edge cases")
struct AgentEdgeTests {
    private func run(_ script: [LLMResponse], _ request: AgentRequest) async throws -> AgentResult {
        try await Agent(provider: ScriptedProvider(script), model: "m").run(request)
    }

    @Test func invalidArgumentsAreReportedWithoutRunningTheTool() async throws {
        let runs = Box(0)
        let result = try await run(
            [callingTool(rawArguments: "{oops"), answer],
            AgentRequest(input: "x", tools: [tool(runs: runs)])
        )
        #expect(result.steps.map(\.status) == [.invalidArguments])
        #expect(result.steps.first?.result.output == "Invalid tool arguments")
        #expect(runs.value == 0)
    }

    @Test(arguments: [FinishReason.length, .contentFilter])
    func truncatedResponsesDoNotRunTools(finish: FinishReason) async throws {
        let runs = Box(0)
        let result = try await run(
            [callingTool(finish: finish)],
            AgentRequest(input: "x", tools: [tool(runs: runs)])
        )
        #expect(result.stopReason.rawValue == finish.rawValue)
        #expect(result.steps.map(\.status) == [.skipped])
        #expect(runs.value == 0)
    }

    @Test func runTimeoutThrowsTimeout() async {
        let slow = tool { try await Task.sleep(for: .seconds(30)) }
        let error = await Fixture.errorCode {
            _ = try await run([callingTool()], AgentRequest(input: "x", tools: [slow], timeoutMs: 20))
        }
        #expect(error?.code == .timeout)
    }

    @Test func providerErrorsPropagate() async {
        let provider = Fixture.provider(FakeTransport(status: 401))
        let error = await Fixture.errorCode {
            _ = try await Agent(provider: provider, model: "m").run(AgentRequest(input: "x"))
        }
        #expect(error?.code == .authentication)
    }
}
