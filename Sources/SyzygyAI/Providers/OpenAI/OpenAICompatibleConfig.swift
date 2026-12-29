import Foundation

/// Settings for `OpenAICompatibleProvider`.
///
/// Never ship a provider key inside an app. Point `baseURL` at your own server, which holds the
/// key, and send your user's login in `headers`.
public struct OpenAICompatibleConfig: Sendable {
    /// Includes the version path, for example `https://api.openai.com/v1`.
    public let baseURL: String
    /// Read before every request. `nil` or empty sends no `Authorization` header.
    public let apiKey: @Sendable () async throws -> String?
    public let headers: [String: String]
    public let providerName: String
    /// Limit for a whole `complete` call, and for each wait while streaming. 0 or less times
    /// `complete` out at once.
    public let timeoutMs: Int
    /// Request field that carries `maxTokens`, for example `max_completion_tokens`.
    public let maxTokensField: String
    public let includeUsageInStream: Bool
    /// Allows plain HTTP to hosts other than this device.
    public let allowInsecureHttp: Bool

    public init(
        baseURL: String,
        apiKey: @escaping @Sendable () async throws -> String? = { nil },
        headers: [String: String] = [:],
        providerName: String = "openai-compatible",
        timeoutMs: Int = 60_000,
        maxTokensField: String = "max_tokens",
        includeUsageInStream: Bool = true,
        allowInsecureHttp: Bool = false
    ) {
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.headers = headers
        self.providerName = providerName
        self.timeoutMs = timeoutMs
        self.maxTokensField = maxTokensField
        self.includeUsageInStream = includeUsageInStream
        self.allowInsecureHttp = allowInsecureHttp
    }

    /// The chat completions URL, or `invalidRequest` if `baseURL` is unusable.
    func endpoint() throws -> URL {
        var base = baseURL
        while base.hasSuffix("/") { base.removeLast() }
        guard let url = URL(string: base + "/chat/completions"),
              let scheme = url.scheme?.lowercased(),
              let host = url.host?.lowercased(),
              scheme == "https" || scheme == "http" else {
            throw AIError(.invalidRequest, "baseURL is not a valid HTTP(S) URL")
        }
        guard !HTTPSupport.hasUserInfo(url) else {
            throw AIError(.invalidRequest, "The URL must not contain a user name or password")
        }
        let loopback = ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host)
        if scheme == "http" && !loopback && !allowInsecureHttp {
            throw AIError(.invalidRequest, "Plain HTTP is only allowed to this device; use HTTPS")
        }
        return url
    }
}
