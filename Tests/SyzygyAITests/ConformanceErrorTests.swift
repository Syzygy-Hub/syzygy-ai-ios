import Foundation
import Testing
@testable import SyzygyAI

@Suite("Conformance: errors")
struct ConformanceErrorTests {
    /// Runs both `complete` and `stream` and checks they fail the same way.
    private func failure(status: Int, headers: [String: String] = [:], body: String = "") async -> AIError? {
        let provider = Fixture.provider(FakeTransport(status: status, headers: headers, body: body))
        let complete = await Fixture.errorCode { _ = try await provider.complete(Fixture.request) }
        let stream = await Fixture.errorCode { _ = try await Fixture.collect(provider.stream(Fixture.request)) }
        if status != 200 { #expect(complete?.code == stream?.code) }
        return complete
    }

    @Test("unauthorized") func unauthorized() async {
        let error = await failure(status: 401, body: #"{"error":{"message":"Bad key test-key-000"}}"#)
        #expect(error?.code == .authentication)
        #expect(error?.message.contains("test-key-000") == false)
    }

    @Test("rate-limited") func rateLimited() async {
        let error = await failure(status: 429, headers: ["retry-after": "2"])
        #expect(error?.code == .rateLimited)
        #expect(error?.retryAfterMs == 2000)
    }

    @Test("context-length") func contextLength() async {
        let error = await failure(status: 400, body: #"{"error":{"code":"context_length_exceeded"}}"#)
        #expect(error?.code == .contextLengthExceeded)
    }

    @Test("server") func server() async {
        let error = await failure(status: 503, body: "<html>")
        #expect(error?.code == .provider)
        #expect(error?.status == 503)
    }

    @Test("redirect") func redirect() async throws {
        let target = try LocalServer { _ in .json(Fixture.completion()) }
        let server = try LocalServer { _ in
            LocalServer.Response(status: 302, headers: ["Location": "\(target.baseURL)/chat/completions"])
        }
        defer {
            server.stop()
            target.stop()
        }
        let provider = Fixture.provider(URLSessionTransport(), baseURL: server.baseURL)
        let error = await Fixture.errorCode { _ = try await provider.complete(Fixture.request) }
        #expect(error?.code == .provider)
        #expect(error?.status == 302)
        #expect(target.requests.value.isEmpty)
    }

    @Test("bad-body") func badBody() async {
        let error = await failure(status: 200, body: "nope")
        #expect(error?.code == .invalidResponse)
    }

    @Test(arguments: [(403, "permission_denied"), (404, "not_found"), (408, "timeout"), (422, "invalid_request")])
    func otherStatuses(status: Int, code: String) async {
        #expect(await failure(status: status)?.code.rawValue == code)
    }

    @Test func retryAfterAcceptsAnHttpDate() {
        let now = Date(timeIntervalSince1970: 1_445_412_470)
        #expect(ErrorMapper.retryAfterMs("Wed, 21 Oct 2015 07:28:00 GMT", now: now) == 10_000)
        #expect(ErrorMapper.retryAfterMs("soon") == nil)
    }
}
