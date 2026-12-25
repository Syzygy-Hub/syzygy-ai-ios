import Foundation
import Testing
@testable import SyzygyAI

@Suite("Default transport against a local server")
struct TransportTests {
    private func withServer(
        _ handler: @escaping @Sendable (LocalServer.Request) -> LocalServer.Response,
        run: (LocalServer, OpenAICompatibleProvider) async throws -> Void
    ) async throws {
        let server = try LocalServer(handler: handler)
        defer { server.stop() }
        try await run(server, Fixture.provider(URLSessionTransport(), baseURL: server.baseURL))
    }

    /// Cuts the body into small pieces so lines and characters straddle chunks.
    private static func pieces(_ text: String) -> [Data] {
        let data = Data(text.utf8)
        return stride(from: 0, to: data.count, by: 7).map { start in
            Data(data.dropFirst(start).prefix(7))
        }
    }

    @Test func complete() async throws {
        try await withServer({ _ in .json(Fixture.completion()) }, run: { server, provider in
            let response = try await provider.complete(Fixture.request)
            #expect(response.content == "ok")
            #expect(response.modelName == "m1")
            #expect(response.id == "r1")
            #expect(response.tokenUsage?.cachedPromptTokens == 1)
            #expect(response.tokenUsage?.reasoningTokens == 1)
            let request = server.requests.value[0]
            #expect(request.head.hasPrefix("POST /v1/chat/completions "))
            #expect(request.head.contains("Authorization: Bearer test-key-000"))
            #expect(request.body == #"{"messages":[{"content":"hi","role":"user"}],"model":"m"}"#)
        })
    }

    @Test func streamingWithSplitChunks() async throws {
        let body = Fixture.event(delta: #"{"content":"héllo "}"#)
            + Fixture.event(delta: #"{"content":"wörld 👋"}"#, finish: "stop") + Fixture.done
        try await withServer({ _ in .events(Self.pieces(body)) }, run: { _, provider in
            let events = try await Fixture.collect(provider.stream(Fixture.request))
            #expect(events.text == "héllo wörld 👋")
            #expect(events.responses.count == 1)
        })
    }

    @Test func parallelToolCalls() async throws {
        let body = Fixture.toolDelta(0, id: "a", name: "add", arguments: "{")
            + Fixture.toolDelta(1, id: "b", name: "add", arguments: "{}")
            + Fixture.toolDelta(0, arguments: "}")
            + Fixture.event(delta: "{}", finish: "tool_calls") + Fixture.done
        try await withServer({ _ in .events(Self.pieces(body)) }, run: { _, provider in
            let events = try await Fixture.collect(provider.stream(Fixture.request))
            #expect(events.responses.first?.toolCalls.map(\.id) == ["a", "b"])
        })
    }

    @Test func toolRoundTripThroughTheAgent() async throws {
        let call = #"{"content":null,"tool_calls":[{"id":"c1","type":"function","#
            + #""function":{"name":"add","arguments":"{\"a\":1}"}}]}"#
        try await withServer({ request in
            request.body.contains("\"tool_call_id\"")
                ? .json(Fixture.completion(#"{"content":"2"}"#))
                : .json(Fixture.completion(call, finish: "tool_calls"))
        }, run: { server, provider in
            let add = AgentTool(name: "add", description: "d", inputSchema: [:]) { arguments in
                ToolResult(output: JSONValue((arguments["a"]?.intValue ?? 0) + 1).stringify())
            }
            let result = try await Agent(provider: provider, model: "m")
                .run(AgentRequest(input: "x", tools: [add]))
            #expect(result.finalAnswer == "2")
            #expect(result.steps.map(\.status) == [.ok])
            #expect(server.requests.value[1].body.contains(
                #"{"content":"2","role":"tool","tool_call_id":"c1"}"#
            ))
            #expect(server.requests.value[1].body.contains(#""arguments":"{\"a\":1}""#))
        })
    }

    @Test func httpError() async throws {
        try await withServer({ _ in
            LocalServer.Response(status: 429, headers: ["Retry-After": "2"])
        }, run: { _, provider in
            let error = await Fixture.errorCode { _ = try await provider.complete(Fixture.request) }
            #expect(error?.code == .rateLimited)
            #expect(error?.retryAfterMs == 2000)
        })
    }

    @Test func closedStreamWithoutFinishReason() async throws {
        let body = Fixture.event(delta: #"{"content":"a"}"#)
        try await withServer({ _ in .events([Data(body.utf8)]) }, run: { _, provider in
            let error = await Fixture.errorCode { _ = try await Fixture.collect(provider.stream(Fixture.request)) }
            #expect(error?.code == .streamInterrupted)
        })
    }

    @Test func cancellingTheStreamConsumerAbortsTheRequest() async throws {
        let body = Fixture.event(delta: #"{"content":"a"}"#)
        try await withServer({ _ in .events([Data(body.utf8)], hang: true) }, run: { server, provider in
            let received = Box(false)
            let task = Task {
                for try await _ in provider.stream(Fixture.request) { received.update { $0 = true } }
            }
            try await waitUntil { received.value }
            task.cancel()
            try await waitUntil { server.clientClosed.value }
        })
    }

    @Test func cancellingCompleteThrowsCancelledAndAborts() async throws {
        try await withServer({ _ in .events([], hang: true) }, run: { server, provider in
            let task = Task { try await provider.complete(Fixture.request) }
            try await waitUntil { !server.requests.value.isEmpty }
            task.cancel()
            let error = await Fixture.errorCode { _ = try await task.value }
            #expect(error?.code == .cancelled)
            try await waitUntil { server.clientClosed.value }
        })
    }

    @Test func idleTimeoutAfterFinishReasonStillCompletes() async throws {
        let body = Fixture.event(delta: #"{"content":"a"}"#, finish: "stop")
        try await withServer({ _ in .events([Data(body.utf8)], hang: true) }, run: { _, provider in
            let request = LLMRequest(messages: Fixture.request.messages, model: "m", timeoutMs: 200)
            let events = try await Fixture.collect(provider.stream(request))
            #expect(events.responses.first?.content == "a")
        })
    }

    @Test func requestTimeout() async throws {
        try await withServer({ _ in .events([], hang: true) }, run: { server, provider in
            let request = LLMRequest(messages: Fixture.request.messages, model: "m", timeoutMs: 200)
            let complete = await Fixture.errorCode { _ = try await provider.complete(request) }
            #expect(complete?.code == .timeout)
            let stream = await Fixture.errorCode { _ = try await Fixture.collect(provider.stream(request)) }
            #expect(stream?.code == .timeout)
            try await waitUntil { server.clientClosed.value }
        })
    }

    @Test func alreadyCancelledTaskSendsNothing() async throws {
        try await withServer({ _ in .json(Fixture.completion()) }, run: { server, _ in
            let url = try #require(URL(string: server.baseURL))
            let request = AITransportRequest(url: url, method: "POST", headers: [:], body: Data(), timeoutMs: 1000)
            let task = Task {
                while !Task.isCancelled { await Task.yield() }
                _ = try await URLSessionTransport().send(request)
            }
            task.cancel()
            await #expect(throws: CancellationError.self) { try await task.value }
            #expect(server.requests.value.isEmpty)
        })
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<500 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("Condition was not met within 5 s")
    }
}
