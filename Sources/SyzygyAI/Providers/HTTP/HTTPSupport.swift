import Foundation

/// What the Claude and custom providers share: the address rule, redaction and reading a response.
enum HTTPSupport {
    /// HTTPS anywhere, plain HTTP only to this device unless `allowInsecureHttp`. No `user@host`.
    static func url(_ string: String, allowInsecureHttp: Bool = false) throws -> URL {
        guard let url = URL(string: string),
              let scheme = url.scheme?.lowercased(),
              let host = url.host?.lowercased(),
              scheme == "https" || scheme == "http" else {
            throw AIError(.invalidRequest, "The address is not a valid HTTP(S) URL")
        }
        guard !hasUserInfo(url) else {
            throw AIError(.invalidRequest, "The URL must not contain a user name or password")
        }
        if scheme == "http" && !allowInsecureHttp && !["localhost", "127.0.0.1", "::1", "[::1]"].contains(host) {
            throw AIError(.invalidRequest, "Plain HTTP is only allowed to this device; use HTTPS")
        }
        return url
    }

    static func hasUserInfo(_ url: URL) -> Bool {
        url.user != nil || url.password != nil
    }

    /// Headers the library or HTTP itself sets; their values are not secrets.
    private static let plainHeaders: Set<String> = ["content-type", "accept", "anthropic-version"]

    /// Removes the key, and every app header value of 4 characters or more (with and without a
    /// scheme such as `Bearer`), from text that goes into an error message.
    static func redactor(key: String?, headers: [String: String]) -> @Sendable (String) -> String {
        let values = headers.filter { !plainHeaders.contains($0.key.lowercased()) }.values
        let pieces = values.flatMap { value -> [String] in
            let words = value.split(separator: " ", maxSplits: 1).map(String.init)
            return words.count == 2 ? [value, words[1].trimmingCharacters(in: .whitespaces)] : [value]
        }
        let hidden = ([key ?? ""].filter { !$0.isEmpty } + pieces.filter { $0.count >= 4 })
            .sorted { $0.count > $1.count }
        return { text in
            hidden.reduce(text) { $0.replacingOccurrences(of: $1, with: "[redacted]") }
        }
    }

    static func collect(_ body: AsyncThrowingStream<Data, Error>) async throws -> Data {
        var data = Data()
        for try await chunk in body {
            data.append(chunk)
        }
        // A cancelled iteration ends quietly; do not mistake a partial body for a whole one.
        try Task.checkCancellation()
        return data
    }

    static func events(
        _ run: @escaping @Sendable (AsyncThrowingStream<LLMStreamEvent, Error>.Continuation) async throws -> Void
    ) -> AsyncThrowingStream<LLMStreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await run(continuation)
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: ErrorMapper.transport(error))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Feeds the body to `reader` line by line until it has emitted `done` or the body ends.
    static func read<Reader: StreamLineReader>(
        _ body: AsyncThrowingStream<Data, Error>,
        into continuation: AsyncThrowingStream<LLMStreamEvent, Error>.Continuation,
        with reader: inout Reader
    ) async throws {
        var buffer = SSELineBuffer()
        var chunks = body.makeAsyncIterator()
        while !reader.isClosed {
            let chunk: Data
            do {
                guard let next = try await chunks.next() else { break }
                chunk = next
            } catch {
                throw ErrorMapper.transport(error, fallback: .streamInterrupted)
            }
            for line in buffer.append(chunk) {
                try reader.consume(line: line).forEach { continuation.yield($0) }
                if reader.isClosed { break }
            }
        }
        try Task.checkCancellation()
        if !reader.isClosed, let rest = buffer.remainder {
            // A cut-off last line is reported as an interruption, not as bad data.
            do {
                try reader.consume(line: rest).forEach { continuation.yield($0) }
            } catch let error as AIError where error.code == .invalidResponse {}
        }
        if !reader.isClosed { throw reader.endedEarly() }
    }
}

/// Turns the lines of one streamed response into events.
protocol StreamLineReader {
    /// Set once `done` has been emitted.
    var isClosed: Bool { get }
    mutating func consume(line: String) throws -> [LLMStreamEvent]
    /// The error for a body that ended before `done`.
    func endedEarly() -> AIError
}
