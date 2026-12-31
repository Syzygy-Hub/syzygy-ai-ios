import Foundation
import Testing
@testable import SyzygyAI

private func ask(_ text: String) -> LLMRequest {
    LLMRequest(messages: [LLMMessage(role: .user, content: text)], model: "any")
}

@Suite("Fake provider")
struct FakeProviderTests {
    private let provider = FakeLLMProvider(delayMs: 0)
    private let demo = "This is a demo reply. No AI service is connected."

    @Test(arguments: [
        ("Please turn on DARK Mode", "Switching to dark mode.", "dark"),
        ("light mode, please", "Switching to light mode.", "light")
    ])
    func themeIntents(input: String, reply: String, theme: String) async throws {
        let response = try await provider.complete(ask(input))
        #expect(response.content == reply)
        #expect(response.toolCalls == [
            ToolCall(id: "fake-call-1", name: "set_theme", arguments: ["theme": .string(theme)])
        ])
        #expect(response.finishReason == .toolCall)
    }

    @Test func anythingElseIsTheDemoReply() async throws {
        let response = try await provider.complete(ask("hello there"))
        #expect(response.content == demo)
        #expect(response.toolCalls.isEmpty)
        #expect(response.finishReason == .stop)
        #expect(response.id == "fake-1")
        #expect(response.modelName == "fake")
        #expect(response.providerName == "fake")
        #expect(response.tokenUsage == TokenUsage(promptTokens: 2, completionTokens: 10, totalTokens: 12))
        #expect(try await provider.complete(ask("hello there")) == response)
    }

    @Test func toolResultIsDoneAndOnlyTheLastMessageCounts() async throws {
        let request = LLMRequest(messages: [
            LLMMessage(role: .user, content: "dark mode"),
            LLMMessage(toolResult: ToolCallResult(toolCallId: "fake-call-1", content: "dark mode"))
        ], model: "m")
        let response = try await provider.complete(request)
        #expect(response.content == "Done.")
        #expect(response.finishReason == .stop)

        let assistant = LLMRequest(messages: [LLMMessage(role: .assistant, content: "dark mode")], model: "m")
        #expect(try await provider.complete(assistant).content == demo)
    }

    @Test func streamsWordsThenToolCallUsageAndDone() async throws {
        let events = try await Fixture.collect(provider.stream(ask("dark mode")))
        let response = try await provider.complete(ask("dark mode"))
        let call = response.toolCalls[0]
        let usage = try #require(response.tokenUsage)
        #expect(events == [
            .textDelta("Switching "), .textDelta("to "), .textDelta("dark "), .textDelta("mode."),
            .toolCallStart(index: 0, id: "fake-call-1", name: "set_theme"),
            .toolCallDelta(index: 0, argumentsDelta: #"{"theme":"dark"}"#),
            .toolCallEnd(index: 0, toolCall: call),
            .usage(usage),
            .done(response)
        ])
    }

    @Test(arguments: AIError.Code.allCases)
    func failsBothCallsWithTheChosenCode(code: AIError.Code) async {
        let failing = FakeLLMProvider(delayMs: 0, failWith: code)
        let complete = await Fixture.errorCode { _ = try await failing.complete(ask("x")) }
        let stream = await Fixture.errorCode { _ = try await Fixture.collect(failing.stream(ask("x"))) }
        #expect(complete?.code == code)
        #expect(stream?.code == code)
    }

    @Test func cancellingStopsTheStream() async throws {
        let slow = FakeLLMProvider(delayMs: 200)
        let received = Box<[LLMStreamEvent]>([])
        let task = Task {
            for try await event in slow.stream(ask("hi")) { received.update { $0.append(event) } }
        }
        while received.value.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        task.cancel()
        try await task.value
        #expect(received.value.count < 3)

        let waiting = Task { try await FakeLLMProvider(delayMs: 60_000).complete(ask("hi")) }
        waiting.cancel()
        let error = await Fixture.errorCode { _ = try await waiting.value }
        #expect(error?.code == .cancelled)
    }

    @Test func worksWithTheAgent() async throws {
        let themes = Box<[String]>([])
        let tool = AgentTool(name: "set_theme", description: "d", inputSchema: [:]) { input in
            themes.update { $0.append(input["theme"]?.stringValue ?? "") }
            return ToolResult(output: "ok")
        }
        let result = try await Agent(provider: provider, model: "fake")
            .run(AgentRequest(input: "dark mode", tools: [tool]))
        #expect(themes.value == ["dark"])
        #expect(result.finalAnswer == "Done.")
    }
}
