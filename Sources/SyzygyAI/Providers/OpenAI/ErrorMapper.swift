import Foundation

/// Maps HTTP and transport failures to `AIError`.
enum ErrorMapper {
    static func http(
        status: Int,
        headers: [String: String],
        body: Data,
        redact: (String) -> String
    ) -> AIError {
        let error = (try? JSONDecoder().decode(JSONValue.self, from: body))?.objectValue?["error"]?.objectValue
        let code = code(status: status, errorCode: error?["code"]?.stringValue)
        var message = "The provider answered with HTTP \(status)"
        if let detail = error?["message"]?.stringValue {
            message += ": " + String(redact(detail).prefix(500))
        }
        let retryAfter = headers.first { $0.key.lowercased() == "retry-after" }?.value
        return AIError(code, message, status: status, retryAfterMs: retryAfter.flatMap { retryAfterMs($0) })
    }

    private static func code(status: Int, errorCode: String?) -> AIError.Code {
        switch status {
        case 401: return .authentication
        case 403: return .permissionDenied
        case 404: return .notFound
        case 408: return .timeout
        case 429: return .rateLimited
        case 400..<500:
            return errorCode == "context_length_exceeded" ? .contextLengthExceeded : .invalidRequest
        default: return .provider
        }
    }

    /// `Retry-After` is either seconds or an HTTP date.
    static func retryAfterMs(_ value: String, now: Date = Date()) -> Int? {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        if let seconds = Double(trimmed) {
            return Int(exactly: (max(0, seconds) * 1000).rounded())
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        guard let date = formatter.date(from: trimmed) else { return nil }
        return Int(exactly: (max(0, date.timeIntervalSince(now)) * 1000).rounded())
    }

    /// Wraps a transport failure. The message is fixed so it cannot carry headers.
    static func transport(_ error: any Error, fallback: AIError.Code = .network) -> AIError {
        if let error = error as? AIError { return error }
        if error is CancellationError || Task.isCancelled {
            return AIError(.cancelled, "The request was cancelled", cause: error)
        }
        if (error as? URLError)?.code == .timedOut {
            return AIError(.timeout, "The request timed out", cause: error)
        }
        return AIError(fallback, "The network request failed", cause: error)
    }
}
