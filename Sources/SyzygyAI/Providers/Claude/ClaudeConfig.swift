import Foundation

/// Settings for `ClaudeProvider`.
///
/// Never ship a provider key inside an app. Point `baseURL` at your own server, which holds the
/// key, and send your user's login in `headers`.
public struct ClaudeConfig: Sendable {
    /// Without the version path: requests go to `{baseURL}/v1/messages`.
    public let baseURL: String
    /// Read before every request and sent as `x-api-key`. `nil` or empty sends no key.
    public let apiKey: @Sendable () async throws -> String?
    /// The app's own headers. An `x-api-key` here is ignored: use `apiKey`.
    public let headers: [String: String]
    public let providerName: String
    /// Limit for a whole `complete` call, and for each wait while streaming.
    public let timeoutMs: Int
    /// Allows plain HTTP to hosts other than this device.
    public let allowInsecureHttp: Bool

    public init(
        baseURL: String = "https://api.anthropic.com",
        apiKey: @escaping @Sendable () async throws -> String? = { nil },
        headers: [String: String] = [:],
        providerName: String = "claude",
        timeoutMs: Int = 60_000,
        allowInsecureHttp: Bool = false
    ) {
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.headers = headers
        self.providerName = providerName
        self.timeoutMs = timeoutMs
        self.allowInsecureHttp = allowInsecureHttp
    }

    func endpoint() throws -> URL {
        var base = baseURL
        while base.hasSuffix("/") { base.removeLast() }
        return try HTTPSupport.url(base + "/v1/messages", allowInsecureHttp: allowInsecureHttp)
    }
}
