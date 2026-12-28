import Foundation
import SyzygyFoundation
import Testing
@testable import SyzygyAI

private func claude(
    _ transport: any AITransport,
    key: String? = "claude-key-12345",
    headers: [String: String] = [:]
) -> ClaudeProvider {
    ClaudeProvider(config: ClaudeConfig(apiKey: { key }, headers: headers), transport: transport)
}

private func sse(_ events: [String]) -> String {
    events.map { "data: \($0)\n\n" }.joined()
}

private let messageReply = #"""
{"id":"msg_1","type":"message","role":"assistant","model":"claude-opus-5-6","content":[
{"type":"thinking","thinking":"hmm","signature":"sig"},
{"type":"text","text":"Hello"},
{"type":"brand_new_block","data":1},
{"type":"tool_use","id":"toolu_1","name":"set_theme","input":{"theme":"dark"}}],
"stop_reason":"tool_use","stop_sequence":null,
"usage":{"input_tokens":10,"cache_creation_input_tokens":3,"cache_read_input_tokens":4,"output_tokens":7}}
"""#

private let streamStart = [
    #"{"type":"message_start","message":{"id":"msg_2","model":"claude-opus-5-6","content":[],"#
        + #""usage":{"input_tokens":10,"cache_read_input_tokens":2,"output_tokens":1}}}"#,
    #"{"type":"content_block_start","index":0,"content_block":{"type":"thinking","thinking":"","signature":""}}"#,
    #"{"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":"let me"}}"#,
    #"{"type":"content_block_delta","index":0,"delta":{"type":"signature_delta","signature":"abc"}}"#,
    #"{"type":"content_block_stop","index":0}"#,
    #"{"type":"ping"}"#,
    #"{"type":"content_block_start","index":1,"content_block":{"type":"text","text":""}}"#,
    #"{"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"Hi "}}"#,
    #"{"type":"content_block_delta","index":1,"delta":{"type":"new_delta","x":1}}"#,
    #"{"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"there"}}"#,
    #"{"type":"content_block_stop","index":1}"#,
    #"{"type":"new_event"}"#,
    #"{"type":"content_block_start","index":2,"#
        + #""content_block":{"type":"tool_use","id":"toolu_2","name":"set_theme","input":{}}}"#,
    #"{"type":"content_block_delta","index":2,"delta":{"type":"input_json_delta","partial_json":"{\"theme\":"}}"#,
    #"{"type":"content_block_delta","index":2,"delta":{"type":"input_json_delta","partial_json":"\"light\"}"}}"#,
    #"{"type":"content_block_stop","index":2}"#,
    #"{"type":"message_delta","delta":{"stop_reason":"tool_use","stop_sequence":null},"usage":{"output_tokens":9}}"#
]
private let messageStop = #"{"type":"message_stop"}"#

@Suite("Claude connector")
struct ClaudeTests {
    @Test func sendsTheAddressAndHeaders() async throws {
        let transport = FakeTransport(body: messageReply)
        let provider = claude(transport, headers: ["X-App": "1", "Anthropic-Version": "old"])
        _ = try await provider.complete(Fixture.request)
        let sent = try #require(transport.requests.value.first)
        #expect(sent.url.absoluteString == "https://api.anthropic.com/v1/messages")
        #expect(sent.method == "POST")
        #expect(sent.headers == [
            "x-api-key": "claude-key-12345",
            "anthropic-version": "2026-10-21",
            "content-type": "application/json",
            "X-App": "1"
        ])
        #expect(transport.sentBody["max_tokens"] == .number(16000))
        #expect(transport.sentBody["stream"] == nil)
    }

    @Test(arguments: [nil, ""])
    func anAppKeyHeaderIsIgnoredAndNoKeySendsNone(key: String?) async throws {
        let transport = FakeTransport(body: messageReply)
        let provider = claude(transport, key: key, headers: ["X-API-Key": "from-headers"])
        _ = try await provider.complete(Fixture.request)
        let names = transport.requests.value.first?.headers.keys.map { $0.lowercased() }.sorted()
        #expect(names == ["anthropic-version", "content-type"])
    }

    @Test func onlyTheKeyFunctionSetsTheKey() async throws {
        let transport = FakeTransport(body: messageReply)
        _ = try await claude(transport, headers: ["X-API-Key": "from-headers"]).complete(Fixture.request)
        let keys = transport.requests.value.first?.headers.filter { $0.key.lowercased() == "x-api-key" }
        #expect(keys == ["x-api-key": "claude-key-12345"])
    }

    @Test func mapsTheWholeRequest() async throws {
        let transport = FakeTransport(body: messageReply)
        let request = LLMRequest(
            messages: [
                LLMMessage(role: .system, content: "one"),
                LLMMessage(role: .user, parts: [
                    .text("look"),
                    .image(.url("https://h.test/a.png")),
                    .image(.base64(data: "AAAA", mimeType: "image/png"))
                ]),
                LLMMessage(
                    role: .assistant,
                    parts: [.thinking(text: "secret"), .text("ok")],
                    toolCalls: [
                        ToolCall(id: "t1", name: "a", arguments: ["n": .number(1)]),
                        ToolCall(id: "t2", name: "a")
                    ]
                ),
                LLMMessage(toolResult: ToolCallResult(toolCallId: "t1", content: "r1")),
                LLMMessage(toolResult: ToolCallResult(toolCallId: "t2", content: "r2", isError: true)),
                LLMMessage(role: .system, content: "two")
            ],
            model: "claude-opus-5-6",
            temperature: 0.5,
            maxTokens: 50,
            topP: 0.9,
            stopSequences: ["END"],
            tools: [ToolDefinition(name: "a", description: "d", inputSchema: ["type": .string("object")])],
            toolChoice: .required,
            responseFormat: .jsonSchema(name: "s", schema: ["type": .string("object")], strict: true)
        )
        _ = try await claude(transport).complete(request)
        let expected = try JSONValue.parse(#"""
        {"model":"claude-opus-5-6","max_tokens":50,"system":"one\n\ntwo","messages":[
        {"role":"user","content":[{"type":"text","text":"look"},
          {"type":"image","source":{"type":"url","url":"https://h.test/a.png"}},
          {"type":"image","source":{"type":"base64","media_type":"image/png","data":"AAAA"}}]},
        {"role":"assistant","content":[{"type":"text","text":"ok"},
          {"type":"tool_use","id":"t1","name":"a","input":{"n":1}},
          {"type":"tool_use","id":"t2","name":"a","input":{}}]},
        {"role":"user","content":[{"type":"tool_result","tool_use_id":"t1","content":"r1"},
          {"type":"tool_result","tool_use_id":"t2","content":"r2","is_error":true}]}],
        "tools":[{"name":"a","description":"d","input_schema":{"type":"object"}}],
        "tool_choice":{"type":"any"},"stop_sequences":["END"],
        "output_config":{"format":{"type":"json_schema","schema":{"type":"object"}}}}
        """#)
        #expect(JSONValue.object(transport.sentBody) == expected)
    }

    @Test(arguments: [
        (ToolChoice.auto, #"{"type":"auto"}"#),
        (ToolChoice.disabled, #"{"type":"none"}"#),
        (ToolChoice.tool("a"), #"{"type":"tool","name":"a"}"#)
    ])
    func mapsToolChoice(choice: ToolChoice, wire: String) throws {
        let body = try ClaudeMapper.body(LLMRequest(messages: [], model: "m", toolChoice: choice), stream: false)
        let expected = try JSONValue.parse(wire)
        #expect(body.objectValue?["tool_choice"] == expected)
    }

    @Test func refusesWhatItCannotSend() async {
        let transport = FakeTransport(body: messageReply)
        let json = LLMRequest(messages: [], model: "m", responseFormat: .jsonObject)
        let file = LLMRequest(
            messages: [LLMMessage(role: .user, parts: [.file(data: "AA", mimeType: "application/pdf")])],
            model: "m"
        )
        for request in [json, file] {
            let error = await Fixture.errorCode { _ = try await claude(transport).complete(request) }
            #expect(error?.code == .invalidRequest)
        }
        let insecure = ClaudeProvider(config: ClaudeConfig(baseURL: "http://h.test"), transport: transport)
        let error = await Fixture.errorCode { _ = try await insecure.complete(Fixture.request) }
        #expect(error?.code == .invalidRequest)
        #expect(transport.requests.value.isEmpty)
    }

    @Test func readsAWholeReply() async throws {
        let response = try await claude(FakeTransport(body: messageReply)).complete(Fixture.request)
        #expect(response.content == "Hello")
        #expect(response.parts == [.thinking(text: "hmm", signature: "sig"), .text("Hello")])
        #expect(response.toolCalls == [
            ToolCall(id: "toolu_1", name: "set_theme", arguments: ["theme": .string("dark")])
        ])
        #expect(response.finishReason == .toolCall)
        #expect(response.rawFinishReason == "tool_use")
        #expect(response.tokenUsage == TokenUsage(
            promptTokens: 17, completionTokens: 7, totalTokens: 24, cachedPromptTokens: 4
        ))
        #expect(response.id == "msg_1")
        #expect(response.modelName == "claude-opus-5-6")
        #expect(response.providerName == "claude")
    }

    @Test(arguments: [
        ("end_turn", FinishReason.stop), ("stop_sequence", .stop), ("max_tokens", .length),
        ("model_context_window_exceeded", .length), ("tool_use", .toolCall), ("refusal", .contentFilter),
        ("pause_turn", .unknown)
    ])
    func mapsStopReasons(raw: String, reason: FinishReason) {
        #expect(ClaudeMapper.finishReason(raw) == reason)
    }

    @Test func readsAStreamInAnyChunking() async throws {
        let bytes = Data(sse(streamStart + [messageStop]).utf8)
        let chunks = stride(from: 0, to: bytes.count, by: 7).map {
            bytes.subdata(in: $0..<min($0 + 7, bytes.count))
        }
        let transport = FakeTransport(chunks: chunks)
        let events = try await Fixture.collect(claude(transport).stream(Fixture.request))
        #expect(transport.sentBody["stream"] == .bool(true))
        let call = ToolCall(id: "toolu_2", name: "set_theme", arguments: ["theme": .string("light")])
        let usage = TokenUsage(promptTokens: 12, completionTokens: 9, totalTokens: 21, cachedPromptTokens: 2)
        #expect(Array(events.dropLast()) == [
            .thinkingDelta("let me"), .textDelta("Hi "), .textDelta("there"),
            .toolCallStart(index: 0, id: "toolu_2", name: "set_theme"),
            .toolCallDelta(index: 0, argumentsDelta: #"{"theme":"#),
            .toolCallDelta(index: 0, argumentsDelta: #""light"}"#),
            .toolCallEnd(index: 0, toolCall: call),
            .usage(usage)
        ])
        let done = try #require(events.responses.first)
        #expect(done.parts == [.thinking(text: "let me", signature: "abc"), .text("Hi there")])
        #expect(done.toolCalls == [call])
        #expect(done.finishReason == .toolCall)
        #expect(done.tokenUsage == usage)
        #expect(done.id == "msg_2")
    }

    @Test func endingBeforeMessageStopIsInterrupted() async {
        for body in [sse(streamStart), sse(Array(streamStart.prefix(8)))] {
            let error = await Fixture.errorCode {
                _ = try await Fixture.collect(claude(FakeTransport(body: body)).stream(Fixture.request))
            }
            #expect(error?.code == .streamInterrupted)
        }
        let dropped = FakeTransport(body: sse(streamStart), failure: URLError(.networkConnectionLost))
        let error = await Fixture.errorCode {
            _ = try await Fixture.collect(claude(dropped).stream(Fixture.request))
        }
        #expect(error?.code == .streamInterrupted)
    }

    @Test(arguments: [
        ("overloaded_error", AIError.Code.provider), ("api_error", .provider), ("rate_limit_error", .rateLimited)
    ])
    func anErrorEventFailsTheStream(type: String, code: AIError.Code) async {
        let body = sse([
            streamStart[0],
            #"{"type":"error","error":{"type":"\#(type)","message":"no claude-key-12345"}}"#
        ])
        let error = await Fixture.errorCode {
            _ = try await Fixture.collect(claude(FakeTransport(body: body)).stream(Fixture.request))
        }
        #expect(error?.code == code)
        #expect(error?.message == "no [redacted]")
    }

    @Test(arguments: [
        (401, "x", AIError.Code.authentication), (402, "x", .permissionDenied), (403, "x", .permissionDenied),
        (404, "x", .notFound), (429, "x", .rateLimited),
        (400, "prompt is too long: 9 tokens > 1 maximum", .contextLengthExceeded), (400, "bad", .invalidRequest),
        (408, "x", .timeout), (409, "x", .invalidRequest), (413, "x", .invalidRequest), (504, "x", .timeout),
        (500, "x", .provider), (529, "x", .provider), (503, "x", .provider)
    ])
    func mapsHTTPErrors(status: Int, message: String, code: AIError.Code) async {
        let body = #"{"type":"error","error":{"type":"e","message":"\#(message) claude-key-12345"}}"#
        let transport = FakeTransport(status: status, headers: ["Retry-After": "2"], body: body)
        for stream in [false, true] {
            let error = await Fixture.errorCode {
                if stream {
                    _ = try await Fixture.collect(claude(transport).stream(Fixture.request))
                } else {
                    _ = try await claude(transport).complete(Fixture.request)
                }
            }
            #expect(error?.code == code)
            #expect(error?.status == status)
            #expect(error?.retryAfterMs == 2000)
            #expect(error?.message.contains("claude-key") == false)
        }
    }

    @Test func aFailedKeyReadIsAuthenticationWithoutTheKey() async {
        struct Locked: Error {}
        let provider = ClaudeProvider(config: ClaudeConfig(apiKey: { throw Locked() }), transport: FakeTransport())
        let error = await Fixture.errorCode { _ = try await provider.complete(Fixture.request) }
        #expect(error?.code == .authentication)
    }

    @Test func theDefaultTransportDoesNotFollowRedirects() async throws {
        let target = try LocalServer { _ in .json(messageReply) }
        defer { target.stop() }
        let elsewhere = target.baseURL
        let server = try LocalServer { _ in
            LocalServer.Response(status: 307, headers: ["Location": elsewhere])
        }
        defer { server.stop() }
        let provider = ClaudeProvider(config: ClaudeConfig(baseURL: server.baseURL, apiKey: { "claude-key-12345" }))
        let error = await Fixture.errorCode { _ = try await provider.complete(Fixture.request) }
        #expect(error?.status == 307)
        #expect(target.requests.value.isEmpty)
    }
}
