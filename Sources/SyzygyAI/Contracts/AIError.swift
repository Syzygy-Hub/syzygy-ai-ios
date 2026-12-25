import Foundation

/// The single error type thrown by AI providers and agents.
///
/// Switch on `code`; `code.rawValue` is the stable string shared by every Syzygy platform.
/// Messages never contain the API key or request headers.
public struct AIError: Error, Sendable, LocalizedError {
    /// Stable error codes.
    public enum Code: String, Sendable, CaseIterable {
        case authentication
        case permissionDenied = "permission_denied"
        case rateLimited = "rate_limited"
        case network
        case timeout
        case invalidRequest = "invalid_request"
        case notFound = "not_found"
        case contextLengthExceeded = "context_length_exceeded"
        case provider
        case invalidResponse = "invalid_response"
        case streamInterrupted = "stream_interrupted"
        case cancelled
    }

    public let code: Code
    public let message: String
    /// HTTP status, when the error came from an HTTP response.
    public let status: Int?
    /// Suggested wait before retrying, from `Retry-After`.
    public let retryAfterMs: Int?
    /// The underlying error, if any.
    public let cause: (any Error)?

    public init(
        _ code: Code,
        _ message: String,
        status: Int? = nil,
        retryAfterMs: Int? = nil,
        cause: (any Error)? = nil
    ) {
        self.code = code
        self.message = message
        self.status = status
        self.retryAfterMs = retryAfterMs
        self.cause = cause
    }

    public var errorDescription: String? { message }
}
