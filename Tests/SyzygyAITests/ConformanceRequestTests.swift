import Foundation
import Testing
@testable import SyzygyAI

@Suite("Conformance: request and response")
struct ConformanceRequestTests {
    private func send(_ request: LLMRequest, key: String? = "test-key-000") async throws -> FakeTransport {
        let transport = FakeTransport(body: Fixture.completion())
        _ = try await Fixture.provider(transport, key: key).complete(request)
        return transport
    }

    private func firstContent(_ transport: FakeTransport) -> JSONValue? {
        transport.sentBody["messages"]?.arrayValue?.first?.objectValue?["content"]
    }

    @Test("key-absent") func keyAbsent() async throws {
        for key in [nil, ""] as [String?] {
            let transport = try await send(Fixture.request, key: key)
            #expect(transport.requests.value[0].headers["Authorization"] == nil)
        }
        let transport = try await send(Fixture.request)
        #expect(transport.requests.value[0].headers["Authorization"] == "Bearer test-key-000")
    }

    @Test func callerAuthorizationStaysUnlessThereIsAKey() async throws {
        for (key, expected) in [(nil, "Basic abc"), ("", "Basic abc"), ("k1", "Bearer k1")] as [(String?, String)] {
            let transport = FakeTransport(body: Fixture.completion())
            let config = OpenAICompatibleConfig(
                baseURL: "https://api.test/v1", apiKey: { key }, headers: ["authorization": "Basic abc"]
            )
            _ = try await OpenAICompatibleProvider(config: config, transport: transport).complete(Fixture.request)
            let sent = transport.requests.value[0].headers.filter { $0.key.lowercased() == "authorization" }
            #expect(Array(sent.values) == [expected])
        }
    }

    @Test func invalidArgumentsAreSentBackAsAnEmptyObject() async throws {
        let call = ToolCall(id: "c1", name: "add", rawArguments: "{oops")
        let message = LLMMessage(role: .assistant, parts: [], toolCalls: [call])
        let transport = try await send(LLMRequest(messages: [message], model: "m"))
        let sent = transport.sentBody["messages"]?.stringify() ?? ""
        #expect(sent.contains(#""arguments":"{}""#))
    }

    @Test("insecure-http") func insecureHttp() async {
        let transport = FakeTransport(body: Fixture.completion())
        let provider = Fixture.provider(transport, baseURL: "http://example.com/v1")
        let completeError = await Fixture.errorCode { _ = try await provider.complete(Fixture.request) }
        let streamError = await Fixture.errorCode { _ = try await Fixture.collect(provider.stream(Fixture.request)) }
        #expect(completeError?.code == .invalidRequest)
        #expect(streamError?.code == .invalidRequest)
        #expect(transport.requests.value.isEmpty)
    }

    @Test("loopback-http") func loopbackHttp() async throws {
        for base in ["http://127.0.0.1/v1", "http://localhost:8080/v1/", "http://[::1]:8080/v1"] {
            let transport = FakeTransport(body: Fixture.completion())
            _ = try await Fixture.provider(transport, baseURL: base).complete(Fixture.request)
            #expect(transport.requests.value[0].url.absoluteString.hasSuffix("/v1/chat/completions"))
        }
    }

    @Test("multi-part") func multiPart() async throws {
        let message = LLMMessage(role: .user, parts: [
            .text("look"),
            .image(.base64(data: "AAAA", mimeType: "image/png")),
            .image(.url("https://example.com/a.png")),
            .file(data: "BBBB", mimeType: "application/pdf", filename: "a.pdf")
        ])
        let transport = try await send(LLMRequest(messages: [message], model: "m"))
        let parts = firstContent(transport)?.arrayValue ?? []
        #expect(parts.count == 4)
        #expect(parts.dropFirst().first?.stringify()
            == #"{"image_url":{"url":"data:image/png;base64,AAAA"},"type":"image_url"}"#)
        #expect(parts.last?.stringify()
            == #"{"file":{"file_data":"data:application/pdf;base64,BBBB","filename":"a.pdf"},"type":"file"}"#)
    }

    @Test("tool-choice-named") func toolChoiceNamed() async throws {
        let request = LLMRequest(
            messages: [LLMMessage(role: .user, content: "hi")],
            model: "m",
            tools: [ToolDefinition(name: "add", description: "Adds", inputSchema: ["type": .string("object")])],
            toolChoice: .tool("add")
        )
        let body = try await send(request).sentBody
        #expect(body["tool_choice"]?.stringify() == #"{"function":{"name":"add"},"type":"function"}"#)
        #expect(body["tools"]?.stringify() == #"[{"function":{"description":"Adds","name":"add","#
            + #""parameters":{"type":"object"}},"type":"function"}]"#)
    }

    @Test("thinking-not-sent") func thinkingNotSent() async throws {
        let message = LLMMessage(role: .assistant, parts: [.thinking(text: "secret"), .text("answer")])
        let transport = try await send(LLMRequest(messages: [message], model: "m"))
        #expect(firstContent(transport) == .string("answer"))
    }

    private func respond(_ message: String, finish: String = "stop") async throws -> LLMResponse {
        let transport = FakeTransport(body: Fixture.completion(message, finish: finish))
        return try await Fixture.provider(transport).complete(Fixture.request)
    }

    private func toolMessage(_ arguments: String) -> String {
        #"{"content":null,"tool_calls":[{"id":"c1","type":"function","#
            + #""function":{"name":"add","arguments":\#(JSONValue.string(arguments).stringify())}}]}"#
    }

    @Test("unknown-finish") func unknownFinish() async throws {
        let response = try await respond(#"{"content":"x"}"#, finish: "weird")
        #expect(response.finishReason == .unknown)
        #expect(response.rawFinishReason == "weird")
    }

    @Test("bad-arguments") func badArguments() async throws {
        for raw in ["{oops", "[1]"] {
            let call = try await respond(toolMessage(raw), finish: "tool_calls").toolCalls[0]
            #expect(call.arguments.isEmpty)
            #expect(call.invalidArguments == raw)
        }
    }

    @Test("empty-arguments") func emptyArguments() async throws {
        let call = try await respond(toolMessage(""), finish: "function_call").toolCalls[0]
        #expect(call.arguments.isEmpty)
        #expect(call.invalidArguments == nil)
    }
}
