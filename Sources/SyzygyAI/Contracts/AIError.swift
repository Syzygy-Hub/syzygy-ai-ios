import Foundation
import SyzygyFoundation

/// The single error type thrown by AI providers and agents.
///
/// Switch on `code`; `code.rawValue` is the stable string shared by every Syzygy platform.
/// Messages never contain the API key or request headers.
///
/// It is also a Foundation `SyzygyError`. `code` is still `AIError.Code`; through `any SyzygyError`
/// (or where a `SyzygyErrorCode` is expected) `code` is `foundationCode`.
public struct AIError: Error, Sendable, LocalizedError, SyzygyError, AIFoundationCoded {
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

    public var foundationCode: SyzygyErrorCode {
        switch code {
        case .authentication: return .unauthenticated
        case .permissionDenied: return .forbidden
        case .rateLimited, .provider: return .serverError
        case .network, .streamInterrupted: return .networkUnavailable
        case .timeout: return .timeout
        case .notFound: return .notFound
        case .invalidResponse: return .decodingFailed
        case .cancelled: return .cancelled
        case .invalidRequest, .contextLengthExceeded: return SyzygyErrorCode(rawValue: code.rawValue)
        }
    }

    public var severity: SyzygyErrorSeverity { code == .cancelled ? .info : .error }

    public var underlyingError: (any Error)? { cause }
}

/// Lets `AIError` keep its own `code` and still satisfy `SyzygyError.code`, which has the same name.
public protocol AIFoundationCoded {
    var foundationCode: SyzygyErrorCode { get }
}

public extension AIFoundationCoded {
    /// The Foundation code, used where a `SyzygyErrorCode` is expected.
    var code: SyzygyErrorCode { foundationCode }
}

/// An `AIError` seen as a plain Foundation error, with the original as `underlyingError`.
public struct AIFoundationError: SyzygyError {
    public let code: SyzygyErrorCode
    public let message: String
    public let severity: SyzygyErrorSeverity
    public let underlyingError: (any Error)?
}

public extension AIError {
    /// The same call as on the other platforms. `AIError` is already a `SyzygyError` on iOS, so it
    /// can also be passed on directly.
    func toSyzygyError() -> AIFoundationError {
        AIFoundationError(code: foundationCode, message: message, severity: severity, underlyingError: self)
    }
}
