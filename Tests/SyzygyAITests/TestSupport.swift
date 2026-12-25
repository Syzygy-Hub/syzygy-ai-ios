import Foundation
@testable import SyzygyAI

/// Lock-protected box for values written from `@Sendable` closures.
final class Box<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value

    init(_ value: Value) { stored = value }

    var value: Value {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }

    func update(_ change: (inout Value) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        change(&stored)
    }
}

/// An in-memory transport that answers with fixed chunks.
struct FakeTransport: AITransport {
    var status = 200
    var headers: [String: String] = [:]
    var chunks: [Data] = []
    var failure: URLError?
    let requests = Box<[AITransportRequest]>([])

    init(status: Int = 200, headers: [String: String] = [:], body: String = "", failure: URLError? = nil) {
        self.status = status
        self.headers = headers
        self.chunks = body.isEmpty ? [] : [Data(body.utf8)]
        self.failure = failure
    }

    init(chunks: [Data]) { self.chunks = chunks }

    func send(_ request: AITransportRequest) async throws -> AITransportResponse {
        requests.update { $0.append(request) }
        let (body, continuation) = AsyncThrowingStream.makeStream(of: Data.self)
        chunks.forEach { continuation.yield($0) }
        continuation.finish(throwing: failure)
        return AITransportResponse(status: status, headers: headers, body: body)
    }

    var sentBody: JSONObject {
        let data = requests.value.last?.body ?? Data()
        return (try? JSONValue.parse(String(bytes: data, encoding: .utf8) ?? ""))?.objectValue ?? [:]
    }
}

/// A provider that replays scripted responses; the last one repeats.
struct ScriptedProvider: LLMProvider {
    let script: [LLMResponse]
    let requests = Box<[LLMRequest]>([])

    init(_ script: [LLMResponse]) { self.script = script }

    func complete(_ request: LLMRequest) async throws -> LLMResponse {
        requests.update { $0.append(request) }
        return script[min(requests.value.count, script.count) - 1]
    }

    func stream(_ request: LLMRequest) -> AsyncThrowingStream<LLMStreamEvent, Error> {
        AsyncThrowingStream { $0.finish() }
    }
}

enum Fixture {
    static let request = LLMRequest(messages: [LLMMessage(role: .user, content: "hi")], model: "m")

    static func completion(
        _ message: String = #"{"role":"assistant","content":"ok"}"#,
        finish: String = "stop"
    ) -> String {
        #"{"id":"r1","model":"m1","choices":[{"index":0,"message":\#(message),"finish_reason":"\#(finish)"}],"#
            + #""usage":{"prompt_tokens":3,"completion_tokens":2,"total_tokens":5,"#
            + #""prompt_tokens_details":{"cached_tokens":1},"completion_tokens_details":{"reasoning_tokens":1}}}"#
    }

    static func event(delta: String, finish: String? = nil) -> String {
        let reason = finish.map { "\"\($0)\"" } ?? "null"
        return #"data: {"id":"s1","choices":[{"index":0,"delta":\#(delta),"finish_reason":\#(reason)}]}"# + "\n\n"
    }

    static func toolDelta(_ index: Int, id: String? = nil, name: String? = nil, arguments: String) -> String {
        var call: JSONObject = ["index": JSONValue(index)]
        var function: JSONObject = ["arguments": .string(arguments)]
        if let id { call["id"] = .string(id) }
        if let name { function["name"] = .string(name) }
        call["function"] = .object(function)
        return event(delta: JSONValue.object(["tool_calls": .array([.object(call)])]).stringify())
    }

    static let done = "data: [DONE]\n\n"

    static func provider(
        _ transport: any AITransport,
        baseURL: String = "https://api.test/v1",
        key: String? = "test-key-000"
    ) -> OpenAICompatibleProvider {
        OpenAICompatibleProvider(
            config: OpenAICompatibleConfig(baseURL: baseURL, apiKey: { key }),
            transport: transport
        )
    }

    static func collect(_ stream: AsyncThrowingStream<LLMStreamEvent, Error>) async throws -> [LLMStreamEvent] {
        var events: [LLMStreamEvent] = []
        for try await event in stream { events.append(event) }
        return events
    }

    static func errorCode(_ work: () async throws -> Void) async -> AIError? {
        do {
            try await work()
            return nil
        } catch {
            return error as? AIError
        }
    }
}

extension Array where Element == LLMStreamEvent {
    var text: String {
        compactMap { if case .textDelta(let piece) = $0 { return piece } else { return nil } }.joined()
    }

    var responses: [LLMResponse] {
        compactMap { if case .done(let response) = $0 { return response } else { return nil } }
    }
}
