import Foundation
import SyzygyFoundation
import Testing
@testable import SyzygyAI

private func claude(
    _ transport: any AITransport,
    key: String? = "k-1",
    headers: [String: String] = [:]
) -> ClaudeProvider {
    ClaudeProvider(config: ClaudeConfig(apiKey: { key }, headers: headers), transport: transport)
}

private func custom(
    _ transport: any AITransport,
    url: String = "https://mine.test/chat",
    headers: [String: String] = [:],
    allowInsecureHttp: Bool = false,
    lines: Box<[String]> = Box([]),
    timeoutMs: Int = 60_000
) -> CustomLLMProvider {
    let spec = CustomLLMSpec(
        timeoutMs: timeoutMs,
        buildRequest: { _, _ in CustomHTTPRequest(url: url, headers: headers, body: Data()) },
        parseResponse: { body in
            throw AIError(.provider, "server said " + (String(bytes: body, encoding: .utf8) ?? ""))
        },
        parseStreamLine: { line in
            lines.update { $0.append(line) }
            return line == "end" ? [.done(LLMResponse(content: "", finishReason: .stop))] : []
        },
        allowInsecureHttp: allowInsecureHttp
    )
    return CustomLLMProvider(spec: spec, transport: transport)
}

private func failure(_ run: () async throws -> Void) async -> AIError? {
    await Fixture.errorCode { try await run() }
}

@Suite("Behaviour shared with the other platforms")
struct ConsistencyTests {
    @Test func customKeepsTheAppsContentType() async throws {
        let transport = FakeTransport(body: "x")
        let provider = custom(transport, headers: ["content-TYPE": "text/plain"])
        _ = await failure { _ = try await provider.complete(Fixture.request) }
        #expect(transport.requests.value.first?.headers == ["content-TYPE": "text/plain"])
    }

    @Test func customStreamPassesBlankLinesToTheReader() async throws {
        let lines = Box<[String]>([])
        _ = try await Fixture.collect(
            custom(FakeTransport(body: "a\n\nend\n"), lines: lines).stream(Fixture.request)
        )
        #expect(lines.value == ["a", "", "end"])
    }

    @Test func errorMessagesNeverCarryTheKeyOrHeaderValues() async throws {
        let echo = #"{"type":"error","error":{"type":"api_error","message":"k-1 Bearer abcd abcd wxyz ab1"}}"#
        let headers = ["X-Login": "Bearer abcd", "X-Id": "wxyz", "X-Short": "ab1"]
        for status in [200, 500] {
            let error = await failure {
                _ = try await claude(FakeTransport(status: status, body: echo), headers: headers)
                    .complete(Fixture.request)
            }
            let message = try #require(error?.message)
            #expect(message.hasSuffix("[redacted] [redacted] [redacted] [redacted] ab1"), "\(message)")
        }
        let thrown = await failure {
            _ = try await custom(FakeTransport(body: "Token q9z8"), headers: ["Authorization": "Token q9z8"])
                .complete(Fixture.request)
        }
        #expect(thrown?.message == "server said [redacted]")
    }

    @Test(arguments: [
        ("authentication_error", "no", AIError.Code.authentication),
        ("permission_error", "no", .permissionDenied),
        ("billing_error", "no", .permissionDenied),
        ("not_found_error", "no", .notFound),
        ("rate_limit_error", "no", .rateLimited),
        ("timeout_error", "no", .timeout),
        ("request_too_large", "no", .invalidRequest),
        ("invalid_request_error", "no", .invalidRequest),
        ("invalid_request_error", "Prompt is too long", .contextLengthExceeded),
        ("overloaded_error", "no", .provider),
        ("api_error", "no", .provider)
    ])
    func claudeErrorsInsideAReplyOrStreamMapByType(type: String, message: String, code: AIError.Code) async {
        let body = #"{"type":"error","error":{"type":"\#(type)","message":"\#(message)"}}"#
        let whole = await failure { _ = try await claude(FakeTransport(body: body)).complete(Fixture.request) }
        let streamed = await failure {
            _ = try await Fixture.collect(
                claude(FakeTransport(body: "data: \(body)\n\n")).stream(Fixture.request)
            )
        }
        #expect(whole?.code == code)
        #expect(streamed?.code == code)
    }

    @Test(arguments: ["", "nope", #"{"id":"msg_1","content":[]}"#])
    func claudeStreamThatIsNotAnEventStreamIsInterrupted(body: String) async {
        let error = await failure {
            _ = try await Fixture.collect(claude(FakeTransport(body: body)).stream(Fixture.request))
        }
        #expect(error?.code == .streamInterrupted)
    }

    @Test func claudeToolUseNeedsAName() async {
        let whole = await failure {
            let body = #"{"content":[{"type":"tool_use","id":"t","input":{}}]}"#
            _ = try await claude(FakeTransport(body: body)).complete(Fixture.request)
        }
        let streamed = await failure {
            let body = #"data: {"type":"content_block_start","index":0,"#
                + #""content_block":{"type":"tool_use","id":"t","name":""}}"#
            _ = try await Fixture.collect(claude(FakeTransport(body: body + "\n\n")).stream(Fixture.request))
        }
        #expect(whole?.code == .invalidResponse)
        #expect(streamed?.code == .invalidResponse)
    }

    @Test func userNamesInAddressesAreRejected() async {
        for url in ["https://user@h.test", "https://user:pw@h.test", "https://@h.test"] {
            let transport = FakeTransport(body: "")
            let errors = [
                await failure {
                    _ = try await ClaudeProvider(config: ClaudeConfig(baseURL: url), transport: transport)
                        .complete(Fixture.request)
                },
                await failure {
                    _ = try await OpenAICompatibleProvider(
                        config: OpenAICompatibleConfig(baseURL: url), transport: transport
                    ).complete(Fixture.request)
                },
                await failure { _ = try await custom(transport, url: url).complete(Fixture.request) }
            ]
            #expect(errors.map { $0?.code } == [.invalidRequest, .invalidRequest, .invalidRequest], "\(url)")
            let message = "The URL must not contain a user name or password"
            #expect(errors.map { $0?.message } == [message, message, message], "\(url)")
            #expect(transport.requests.value.isEmpty)
        }
    }

    @Test func plainHTTPNeedsToBeAllowed() async throws {
        let refused = FakeTransport(body: "x")
        let first = await failure {
            _ = try await ClaudeProvider(config: ClaudeConfig(baseURL: "http://h.test"), transport: refused)
                .complete(Fixture.request)
        }
        let second = await failure {
            _ = try await custom(refused, url: "http://h.test/x").complete(Fixture.request)
        }
        #expect(first?.code == .invalidRequest)
        #expect(second?.code == .invalidRequest)
        #expect(refused.requests.value.isEmpty)

        let allowed = FakeTransport(body: "x")
        let config = ClaudeConfig(baseURL: "http://h.test///", allowInsecureHttp: true)
        _ = await failure {
            _ = try await ClaudeProvider(config: config, transport: allowed).complete(Fixture.request)
        }
        _ = await failure {
            _ = try await custom(allowed, url: "http://h.test/x", allowInsecureHttp: true).complete(Fixture.request)
        }
        #expect(allowed.requests.value.map(\.url.absoluteString) == ["http://h.test/v1/messages", "http://h.test/x"])
    }

    @Test func anErrorFromTheKeyFunctionPassesThrough() async {
        let own = AIError(.rateLimited, "mine")
        let provider = ClaudeProvider(config: ClaudeConfig(apiKey: { throw own }), transport: FakeTransport(body: ""))
        let error = await failure { _ = try await provider.complete(Fixture.request) }
        #expect(error?.code == .rateLimited)
        #expect(error?.message == "mine")
    }

    @Test func theCompleteTimeoutCoversTheKeyFunctionAndBuildingTheRequest() async {
        let slowKey = ClaudeProvider(
            config: ClaudeConfig(apiKey: { try await Task.sleep(for: .seconds(30)); return nil }, timeoutMs: 50),
            transport: FakeTransport(body: "")
        )
        let slowBuild = CustomLLMProvider(spec: CustomLLMSpec(
            timeoutMs: 50,
            buildRequest: { _, _ in
                try await Task.sleep(for: .seconds(30))
                return CustomHTTPRequest(url: "https://h.test", body: Data())
            },
            parseResponse: { _ in LLMResponse(content: "", finishReason: .stop) },
            parseStreamLine: { _ in [] }
        ), transport: FakeTransport(body: ""))
        let first = await failure { _ = try await slowKey.complete(Fixture.request) }
        let second = await failure { _ = try await slowBuild.complete(Fixture.request) }
        #expect(first?.code == .timeout)
        #expect(second?.code == .timeout)
    }

    @Test func wordsKeepCombiningMarks() {
        #expect(searchWords("Cafe\u{301} \u{0915}\u{093F}\u{0924}\u{093E}\u{092C}, x2!") == [
            "cafe\u{301}", "\u{0915}\u{093F}\u{0924}\u{093E}\u{092C}", "x2"
        ])
        #expect(searchWords("\u{0915}\u{094D}\u{0937}").count == 1)
    }

    @Test func memoryWithoutALimitReturnsAll() async throws {
        let memory = InMemoryMemoryManager()
        for index in 0..<25 {
            try await memory.addToNamespace(
                entry: MemoryEntry(id: "\(index)", content: "note", timestamp: .now(), type: "fact"),
                namespace: "n"
            )
        }
        let all = try await memory.retrieveFromNamespace(query: "note", namespace: "n", limit: nil)
        #expect(all.count == 25)
    }

    @Test func fakeCountsAToolResultOnce() async throws {
        let request = LLMRequest(
            messages: [LLMMessage(toolResult: ToolCallResult(toolCallId: "fake-call-1", content: "one two three"))],
            model: "fake"
        )
        let response = try await FakeLLMProvider(delayMs: 0).complete(request)
        #expect(response.tokenUsage?.promptTokens == 3)
    }

    @Test func failingFakeStreamWaitsAndSaysSo() async {
        let start = ContinuousClock.now
        let error = await failure {
            _ = try await Fixture.collect(
                FakeLLMProvider(delayMs: 80, failWith: .network).stream(Fixture.request)
            )
        }
        #expect(ContinuousClock.now - start >= .milliseconds(80))
        #expect(error?.code == .network)
        #expect(error?.message == "The fake provider was told to fail")
    }
}
