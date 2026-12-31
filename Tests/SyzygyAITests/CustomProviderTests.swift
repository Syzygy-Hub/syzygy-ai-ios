import Foundation
import Testing
@testable import SyzygyAI

/// A made-up server: `{"reply": ...}` whole, or lines of `word:x`, ended by `end`.
private let spec = CustomLLMSpec(
    providerName: "mine",
    buildRequest: { request, stream in
        CustomHTTPRequest(
            url: "https://mine.test/\(stream ? "stream" : "chat")",
            headers: ["X-Key": "custom-key-12345"],
            body: Data((request.messages.last?.text ?? "").utf8)
        )
    },
    parseResponse: { body in
        struct Reply: Decodable { let reply: String }
        return LLMResponse(content: try JSONDecoder().decode(Reply.self, from: body).reply, finishReason: .stop)
    },
    parseStreamLine: { line in
        if line.isEmpty { return [] }
        if line == "end" { return [.done(LLMResponse(content: "", finishReason: .stop))] }
        guard line.hasPrefix("word:") else { throw URLError(.cannotParseResponse) }
        return [.textDelta(String(line.dropFirst(5)))]
    }
)

@Suite("Custom provider")
struct CustomProviderTests {
    private func provider(_ transport: FakeTransport) -> CustomLLMProvider {
        CustomLLMProvider(spec: spec, transport: transport)
    }

    @Test func buildsSendsAndReads() async throws {
        let transport = FakeTransport(body: #"{"reply":"hello"}"#)
        let response = try await provider(transport).complete(Fixture.request)
        #expect(response.content == "hello")
        let sent = try #require(transport.requests.value.first)
        #expect(sent.url.absoluteString == "https://mine.test/chat")
        #expect(sent.method == "POST")
        #expect(sent.headers == ["X-Key": "custom-key-12345", "Content-Type": "application/json"])
        #expect(sent.body == Data("hi".utf8))
    }

    @Test func streamsLinesAndFillsTheFinalResponse() async throws {
        let events = try await Fixture.collect(
            provider(FakeTransport(body: "word:a \n\nword:b\nend\nword:late\n")).stream(Fixture.request)
        )
        #expect(events.text == "a b")
        #expect(events.responses.map(\.content) == ["a b"])
        #expect(events.count == 3)
    }

    @Test func endingWithoutDoneIsInterrupted() async {
        let error = await Fixture.errorCode {
            _ = try await Fixture.collect(provider(FakeTransport(body: "word:a\n")).stream(Fixture.request))
        }
        #expect(error?.code == .streamInterrupted)
    }

    @Test func unreadableRepliesAreInvalid() async {
        let whole = await Fixture.errorCode {
            _ = try await provider(FakeTransport(body: "nope")).complete(Fixture.request)
        }
        let line = await Fixture.errorCode {
            _ = try await Fixture.collect(provider(FakeTransport(body: "nope\n")).stream(Fixture.request))
        }
        #expect(whole?.code == .invalidResponse)
        #expect(line?.code == .invalidResponse)
    }

    @Test func mapsHTTPErrorsAndRedactsHeaderValues() async {
        let transport = FakeTransport(status: 401, body: #"{"error":{"message":"bad custom-key-12345"}}"#)
        let error = await Fixture.errorCode { _ = try await provider(transport).complete(Fixture.request) }
        #expect(error?.code == .authentication)
        #expect(error?.message.contains("custom-key") == false)
    }

    @Test func holdsTheHTTPSRule() async {
        let insecure = CustomLLMSpec(
            buildRequest: { _, _ in CustomHTTPRequest(url: "http://mine.test", body: Data()) },
            parseResponse: { _ in LLMResponse(content: "") },
            parseStreamLine: { _ in [] }
        )
        let transport = FakeTransport()
        let error = await Fixture.errorCode {
            _ = try await CustomLLMProvider(spec: insecure, transport: transport).complete(Fixture.request)
        }
        #expect(error?.code == .invalidRequest)
        #expect(transport.requests.value.isEmpty)
    }

    @Test func timesOutAndCancels() async throws {
        let server = try LocalServer { _ in .events([Data("word:a\n".utf8)], hang: true) }
        defer { server.stop() }
        let address = server.baseURL
        let local = CustomLLMProvider(spec: CustomLLMSpec(
            buildRequest: { _, _ in CustomHTTPRequest(url: address, body: Data()) },
            parseResponse: spec.parseResponse,
            parseStreamLine: spec.parseStreamLine
        ))
        let slow = LLMRequest(messages: [], model: "m", timeoutMs: 200)
        let timedOut = await Fixture.errorCode { _ = try await local.complete(slow) }
        #expect(timedOut?.code == .timeout)

        let received = Box(0)
        let task = Task {
            for try await _ in local.stream(Fixture.request) { received.update { $0 += 1 } }
        }
        while received.value == 0 { try await Task.sleep(for: .milliseconds(10)) }
        task.cancel()
        try await task.value
        #expect(received.value == 1)
    }
}
