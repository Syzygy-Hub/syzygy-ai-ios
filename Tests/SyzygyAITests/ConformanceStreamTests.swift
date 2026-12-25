import Foundation
import Testing
@testable import SyzygyAI

@Suite("Conformance: stream")
struct ConformanceStreamTests {
    private func events(_ body: String) async throws -> [LLMStreamEvent] {
        try await Fixture.collect(Fixture.provider(FakeTransport(body: body)).stream(Fixture.request))
    }

    @Test("done-once-last") func doneOnceLast() async throws {
        let events = try await events(
            Fixture.event(delta: #"{"content":"Hel"}"#)
                + Fixture.event(delta: #"{"content":"lo"}"#, finish: "stop")
                + Fixture.done
        )
        #expect(events.text == "Hello")
        #expect(events.responses.count == 1)
        #expect(events.last == events.responses.first.map { .done($0) })
        #expect(events.responses.first?.content == "Hello")
    }

    @Test("parallel-tools") func parallelTools() async throws {
        let events = try await events(
            Fixture.toolDelta(1, id: "b", name: "second", arguments: "{\"y\":")
                + Fixture.toolDelta(0, id: "a", name: "first", arguments: "{\"x\":")
                + Fixture.toolDelta(1, arguments: "2}")
                + Fixture.toolDelta(0, arguments: "1}")
                + Fixture.event(delta: "{}", finish: "tool_calls")
                + Fixture.done
        )
        let ends = events.compactMap { event -> ToolCall? in
            if case .toolCallEnd(_, let call) = event { return call }
            return nil
        }
        let expected = [
            ToolCall(id: "a", name: "first", arguments: ["x": .number(1)]),
            ToolCall(id: "b", name: "second", arguments: ["y": .number(2)])
        ]
        #expect(ends == expected)
        #expect(events.responses.first?.toolCalls == expected)
        #expect(events.first == .toolCallStart(index: 1, id: "b", name: "second"))
        #expect(events.dropFirst().first == .toolCallDelta(index: 1, argumentsDelta: "{\"y\":"))
    }

    @Test("split-chunks") func splitChunks() async throws {
        let body = Data((": keep-alive\r\n\r\n"
            + Fixture.event(delta: #"{"content":"héllo 👋"}"#, finish: "stop")
            + Fixture.done).utf8)
        // Every split point, so lines and multi-byte characters are cut everywhere.
        for split in 1..<body.count {
            let transport = FakeTransport(chunks: [Data(body.prefix(split)), Data(body.dropFirst(split))])
            let events = try await Fixture.collect(Fixture.provider(transport).stream(Fixture.request))
            #expect(events.text == "héllo 👋")
        }
    }

    @Test("interrupted") func interrupted() async {
        let partial = Fixture.event(delta: #"{"content":"Hel"}"#)
        for body in [partial, partial + Fixture.done, partial + "data: {\"choi"] {
            var seen: [LLMStreamEvent] = []
            var failure: AIError?
            do {
                for try await event in Fixture.provider(FakeTransport(body: body)).stream(Fixture.request) {
                    seen.append(event)
                }
            } catch {
                failure = error as? AIError
            }
            #expect(failure?.code == .streamInterrupted)
            #expect(seen.responses.isEmpty)
        }
    }

    @Test("usage") func usage() async throws {
        let transport = FakeTransport(body: Fixture.event(delta: "{}", finish: "stop")
            + #"data: {"choices":[],"usage":{"prompt_tokens":3,"completion_tokens":2,"total_tokens":5}}"#
            + "\n\n" + Fixture.done)
        let events = try await Fixture.collect(Fixture.provider(transport).stream(Fixture.request))
        let expected = TokenUsage(promptTokens: 3, completionTokens: 2, totalTokens: 5)
        #expect(events.contains(.usage(expected)))
        #expect(events.responses.first?.tokenUsage == expected)
        #expect(transport.sentBody["stream"] == .bool(true))
        #expect(transport.sentBody["stream_options"]?.stringify() == #"{"include_usage":true}"#)
    }
}

@Suite("Stream edge cases")
struct StreamEdgeTests {
    private func run(_ transport: FakeTransport) async throws -> [LLMStreamEvent] {
        try await Fixture.collect(Fixture.provider(transport).stream(Fixture.request))
    }

    @Test func thinkingDeltasBecomeAThinkingPart() async throws {
        let events = try await run(FakeTransport(body: Fixture.event(delta: #"{"reasoning_content":"hm"}"#)
            + Fixture.event(delta: #"{"content":"a"}"#, finish: "stop")))
        #expect(events.first == .thinkingDelta("hm"))
        #expect(events.responses.first?.parts == [.thinking(text: "hm"), .text("a")])
    }

    @Test func errorObjectThrowsProviderAndRedactsTheKey() async {
        let body = "data: {\"error\":{\"message\":\"bad key test-key-000\"}}\n\n"
        let error = await Fixture.errorCode { _ = try await run(FakeTransport(body: body)) }
        #expect(error?.code == .provider)
        #expect(error?.message == "bad key [redacted]")
    }

    @Test func droppedConnectionAfterFinishReasonStillCompletes() async throws {
        let transport = FakeTransport(
            body: Fixture.event(delta: "{}", finish: "stop"),
            failure: URLError(.networkConnectionLost)
        )
        #expect(try await run(transport).responses.count == 1)
    }

    @Test func droppedConnectionBeforeFinishReasonIsInterrupted() async {
        let transport = FakeTransport(
            body: Fixture.event(delta: #"{"content":"a"}"#),
            failure: URLError(.networkConnectionLost)
        )
        var seen: [LLMStreamEvent] = []
        var failure: AIError?
        do {
            for try await event in Fixture.provider(transport).stream(Fixture.request) { seen.append(event) }
        } catch {
            failure = error as? AIError
        }
        #expect(seen == [.textDelta("a")])
        #expect(failure?.code == .streamInterrupted)
        #expect(failure?.cause is URLError)
    }

    @Test(arguments: ["", "nope", "{\n  \"id\": \"r1\"\n}"])
    func nonEventStreamBodyIsInvalidResponse(body: String) async {
        let error = await Fixture.errorCode { _ = try await run(FakeTransport(body: body)) }
        #expect(error?.code == .invalidResponse)
    }

    @Test func errorObjectAfterFinishReasonStillThrows() async {
        let body = Fixture.event(delta: "{}", finish: "stop") + "data: {\"error\":{\"message\":\"x\"}}\n\n"
        let error = await Fixture.errorCode { _ = try await run(FakeTransport(body: body)) }
        #expect(error?.code == .provider)
    }

    @Test func invalidChunkIsInvalidResponse() async {
        let error = await Fixture.errorCode { _ = try await run(FakeTransport(body: "data: nope\n\n")) }
        #expect(error?.code == .invalidResponse)
    }
}
