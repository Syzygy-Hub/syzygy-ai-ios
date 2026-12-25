import Foundation

/// An HTTP request a provider wants sent.
public struct AITransportRequest: Sendable {
    public let url: URL
    public let method: String
    public let headers: [String: String]
    public let body: Data
    /// Longest time to wait for the response or for its next chunk.
    public let timeoutMs: Int

    public init(url: URL, method: String, headers: [String: String], body: Data, timeoutMs: Int) {
        self.url = url
        self.method = method
        self.headers = headers
        self.body = body
        self.timeoutMs = timeoutMs
    }
}

/// The status and headers of a response, with its body delivered in chunks.
public struct AITransportResponse: Sendable {
    public let status: Int
    public let headers: [String: String]
    public let body: AsyncThrowingStream<Data, Error>

    public init(status: Int, headers: [String: String] = [:], body: AsyncThrowingStream<Data, Error>) {
        self.status = status
        self.headers = headers
        self.body = body
    }
}

/// The HTTP layer under a provider. Replace it for pinning, proxies or tests.
///
/// Implementations must not follow redirects (the API key would travel with them), must not log
/// headers or bodies, and must abort the request when the calling task is cancelled or the body
/// stream is dropped.
public protocol AITransport: Sendable {
    func send(_ request: AITransportRequest) async throws -> AITransportResponse
}
