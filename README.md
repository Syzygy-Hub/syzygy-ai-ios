[![Platform](https://img.shields.io/badge/iOS-16%2B-7F77DD?style=flat)](https://developer.apple.com/ios/) [![Swift](https://img.shields.io/badge/Swift-6.0-1D9E75?logo=swift&logoColor=white&style=flat)](https://swift.org) [![CI](https://img.shields.io/github/actions/workflow/status/Syzygy-Hub/syzygy-ai-ios/ci.yml?label=ci&style=flat)](https://github.com/Syzygy-Hub/syzygy-ai-ios/actions/workflows/ci.yml) [![Version](https://img.shields.io/badge/version-3.5.7-D85A30?style=flat)](https://github.com/Syzygy-Hub/syzygy-ai-ios/releases) [![License](https://img.shields.io/badge/License-MIT-green?style=flat)](LICENSE)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/Syzygy-Hub/.github/main/brand/assets/banners/syzygy-banner-dark-1200.png">
  <img src="https://raw.githubusercontent.com/Syzygy-Hub/.github/main/brand/assets/banners/syzygy-banner-light-1200.png" alt="Syzygy" width="600">
</picture>

# syzygy-ai-ios

The AI layer of the Syzygy ecosystem for iOS: LLM providers, a tool-calling agent, in-memory memory and search, and the AI contracts.

## About

syzygy-ai-ios connects a iOS app to a language model through one `LLMProvider` interface, with OpenAI-compatible, Claude, custom and fake providers, and builds tool calling, memory and search on top. It depends on Foundation only and has no third-party dependencies or provider SDKs.

### Ecosystem

Part of the Syzygy cross-platform mobile ecosystem. See the [ecosystem architecture](https://github.com/Syzygy-Hub/.github/blob/main/engineering/architecture/syzygy-ecosystem.md).

## Platforms

| Platform | Min Version | Package Manager | Status |
|---|---|---|---|
| iOS | 16.0+ | SPM | ✅ Supported |

## Requirements

- iOS 16.0+
- Swift 6.0+
- Xcode 16+

### Dependencies

`syzygy-foundation-ios` 3.5.0 or later. It comes in transitively through Swift Package Manager, so you need not declare it separately.

## Installation

```swift
// In Package.swift
.package(url: "https://github.com/Syzygy-Hub/syzygy-ai-ios", from: "3.5.7")

// Add to your target dependencies
.product(name: "SyzygyAI", package: "syzygy-ai-ios")
```

## Architecture

**Module structure:**

- `SyzygyAI` — one library target; a folder per area

**Depends on:** syzygy-foundation-ios

**Used by:** apps, such as syzygy-base-ios

## Modules

| Type | Description |
|---|---|
| `LLMProvider` | `complete` and `stream` over an LLM backend |
| `OpenAICompatibleProvider` | `LLMProvider` for any OpenAI chat completions server |
| `ClaudeProvider` | `LLMProvider` for the Claude Messages API |
| `CustomLLMProvider` | `LLMProvider` for any other server, from your own request and response mapping |
| `FakeLLMProvider` | Deterministic replies with no key or network, for demos and tests |
| `Agent` / `AgentProtocol` | Tool-calling loop |
| `InMemoryMemoryManager` | `NamespacedMemoryManager` kept in memory |
| `InMemoryRAGProvider` | `RAGProvider` that searches documents kept in memory |
| `MemoryManager` / `NamespacedMemoryManager` | Conversation memory (contract) |
| `RAGProvider` | Retrieval (contract); cap results with `RAGOptions.maxResults` (default 10) |
| `EmbeddingProvider` | Text embeddings (contract only; no implementation here) |

### Connection rules

- Plain `http` is accepted only for `localhost`, `127.0.0.1` and `[::1]` unless `allowInsecureHttp` (default off) is set on the OpenAI-style, Claude or custom connector.
- The OpenAI-style base URL includes `/v1`. A base URL with `user@host` is refused, and its trailing slashes are ignored.
- Requests are never retried and nothing is logged. Redirects are not followed, so the key cannot leak to another host (see Platform Notes where the platform differs).
- The timeout (default 60 s) limits a whole `complete` call, including the key function and building the request; for `stream` it limits each wait for data.

### Errors

Providers and agents throw `AIError`, with a `code`, and where known `status`, `retryAfterMs` (from `retry-after` on any error status) and `cause`. The codes are the same strings on every Syzygy platform: `authentication`, `permission_denied`, `rate_limited`, `network`, `timeout`, `invalid_request`, `not_found`, `context_length_exceeded`, `provider`, `invalid_response`, `stream_interrupted`, `cancelled`.

Error messages never contain the key, or a header value of yours of 4 characters or more, with or without its scheme (`Bearer`): it reads `[redacted]`. An `AIError` thrown by your key function passes through unchanged. `toSyzygyError()` gives the Foundation `SyzygyError` view, so error screens can take it and `isRetryable` works.

## Usage

### API keys

**Never put a provider key inside an app.** Anyone can extract it and spend your money. In production, point the base URL at your own server, which holds the key and checks the app user's login: send that login token in `headers` and give no `apiKey`. A key in the app is acceptable only for local testing, or when each user enters their own (keep it in secure storage).

```swift
import SyzygyAI

func makeProvider(sessionToken: String) -> OpenAICompatibleProvider {
    OpenAICompatibleProvider(config: OpenAICompatibleConfig(
        baseURL: "https://api.example.com/v1",       // your server
        headers: ["X-Session-Token": sessionToken]   // your user's login; no apiKey
    ))
}
```

```swift
import SyzygyAI

func makeOwnKeyProvider(readKey: @escaping @Sendable () async throws -> String?) -> OpenAICompatibleProvider {
    OpenAICompatibleProvider(config: OpenAICompatibleConfig(
        baseURL: "https://api.openai.com/v1",
        apiKey: readKey   // called before every request
    ))
}
```

### Quick start

```swift
import SyzygyAI

func ask(_ provider: any LLMProvider) async throws -> String {
    let response = try await provider.complete(LLMRequest(
        messages: [
            LLMMessage(role: .system, content: "Answer briefly."),
            LLMMessage(role: .user, content: "What is a syzygy?")
        ],
        model: "gpt-4o-mini",
        maxTokens: 200
    ))
    return response.content
}
```

Messages can also carry images and files:

```swift
import SyzygyAI

let message = LLMMessage(role: .user, parts: [
    .text("What is in this picture?"),
    .image(.url("https://example.com/cat.png"))
])
```

### Streaming

```swift
import SyzygyAI

func printStream(_ provider: any LLMProvider, _ request: LLMRequest) async throws {
    for try await event in provider.stream(request) {
        switch event {
        case .textDelta(let text):
            print(text, terminator: "")
        case .thinkingDelta, .toolCallStart, .toolCallDelta:
            break
        case .toolCallEnd(_, let call):
            print("wants", call.name)
        case .usage(let usage):
            print("tokens:", usage.totalTokens)
        case .done(let response):
            print("finished:", response.finishReason?.rawValue ?? "")
        }
    }
}
```

A successful stream ends with exactly one done event carrying the full response. A failure throws, with no done event. Cancelling aborts the request.

### Tools and agent

```swift
import SyzygyAI

func add(with provider: any LLMProvider) async throws -> String {
    let addTool = AgentTool(
        name: "add",
        description: "Adds two whole numbers",
        inputSchema: [
            "type": .string("object"),
            "properties": .object([
                "a": .object(["type": .string("integer")]),
                "b": .object(["type": .string("integer")])
            ]),
            "required": .array([.string("a"), .string("b")])
        ],
        requiresApproval: true
    ) { arguments in
        guard let first = arguments["a"]?.intValue, let second = arguments["b"]?.intValue else {
            return ToolResult(output: "a and b must be whole numbers", isError: true)
        }
        return ToolResult(output: String(first + second))
    }

    let agent = Agent(provider: provider, model: "gpt-4o-mini", approve: { call in call.name == "add" })
    let result = try await agent.run(AgentRequest(input: "What is 2 + 3?", tools: [addTool], maxSteps: 5))
    return result.finalAnswer
}
```

- `maxSteps` (default 10) is the maximum number of model calls. Tools requested by the last allowed response are not run, and the stop reason is max steps. `maxTotalTokens` works the same way, and `timeoutMs` limits a whole run.
- A tool that requires approval runs only if the `approve` callback returns true; no callback means denied.
- An unknown tool, bad arguments, a denial, a tool timeout (`timeoutMs`, default 30 s) or a thrown error is reported to the model and the loop goes on. Exception text is never sent to the model.
- `result.messages` is the transcript without the system prompt; pass it as `history` to continue.

### Handling errors

```swift
import SyzygyAI

func describe(_ error: AIError) -> String {
    switch error.code {
    case .authentication, .permissionDenied: return "Please sign in again."
    case .rateLimited: return "Busy. Retry in \(error.retryAfterMs ?? 1000) ms."
    case .network, .timeout, .streamInterrupted: return "Check your connection."
    case .contextLengthExceeded: return "The conversation is too long."
    case .cancelled: return "Cancelled."
    case .invalidRequest, .notFound, .provider, .invalidResponse: return error.message
    }
}
```

### Claude

```swift
import SyzygyAI

func makeClaude(readKey: @escaping @Sendable () async throws -> String?) -> ClaudeProvider {
    ClaudeProvider(config: ClaudeConfig(apiKey: readKey))   // the key rule above applies
}
```

It posts to `{baseUrl}/v1/messages` (default `https://api.anthropic.com`) with `anthropic-version: 2026-10-21`. The model comes from the request; without a `maxTokens`, 16000 is sent.

- `temperature` and `topP` are never sent: this API version rejects them.
- The JSON schema response format works. The plain JSON-object format and file parts are `invalid_request` errors.
- Thinking parts are returned but never sent back.
- The library's `anthropic-version` and `content-type` win over your headers, an `x-api-key` among them is ignored, and an empty system message is not sent. A reply that names no model reports the requested one.
- Errors inside a 2xx reply or the stream map by type as the HTTP statuses do; "prompt is too long" is `context_length_exceeded`. A reply to `stream` that is not an event stream is `stream_interrupted`, and a tool call without a name is `invalid_response`.

### Any other server

You say how to build the request and read the reply; the library does transport, the HTTPS rule, timeouts, cancellation, HTTP errors (mapped as for the OpenAI-style connector) and the "stream ended early" error. `Content-Type: application/json` is added when your request has none. The stream reader gets blank lines too. Only a final `done` with no parts and no tool calls is filled from the earlier events (with thinking, text and tool calls, plus usage if it had none); otherwise it is kept as is.

```swift
import Foundation
import SyzygyAI

struct Reply: Decodable { let reply: String }

let custom = CustomLLMProvider(spec: CustomLLMSpec(
    buildRequest: { request, _ in
        CustomHTTPRequest(
            url: "https://api.example.com/chat",
            body: Data((request.messages.last?.text ?? "").utf8)
        )
    },
    parseResponse: { body in
        LLMResponse(content: try JSONDecoder().decode(Reply.self, from: body).reply, finishReason: .stop)
    },
    parseStreamLine: { line in
        line == "[end]" ? [.done(LLMResponse(content: "", finishReason: .stop))] : [.textDelta(line)]
    }
))
```

### Fake provider

`FakeLLMProvider` needs no key or network. It looks at the last message: "dark mode" or "light mode" from the user returns a `set_theme` tool call, a tool result returns "Done.", and anything else returns "This is a demo reply. No AI service is connected." `delayMs` (default 30) paces it (use 0 in tests), and `failWith` makes it fail with a chosen `AIError` code.

```swift
import SyzygyAI

let demo = FakeLLMProvider()
```

### Memory and search

Both keep everything in memory only and are safe to call from several threads. Words are runs of letters, combining marks and digits. `InMemoryMemoryManager` ranks entries by how many different query words they have, then by newest; `retrieveFromNamespace` without a limit returns all. Adding a RAG document again moves it to the end. The namespaced operations are `addToNamespace`, `retrieveFromNamespace`, `deleteEntry` and `clearNamespace` on all four platforms.

```swift
import SyzygyAI

func search() async throws -> [RAGChunk] {
    let documents = InMemoryRAGProvider()
    await documents.add(id: "1", text: "A syzygy is an alignment of three bodies.")
    return try await documents.retrieve("what is a syzygy")
}
```

## Platform Notes

- `AIError` is also a `SyzygyError` itself. On `AIError`, `code` is `AIError.Code`; `foundationCode` (or `code` through `any SyzygyError`) is the Foundation code
- App Transport Security applies on top of the HTTP rule
- A `timeoutMs` of 0 times a `complete` call out at once
- Pass your own `AITransport` for pinning or proxies; it must block redirects, stop on cancellation and apply the streaming timeout
- Cancelling the task that consumes a stream aborts the request; the loop then ends without `done`
- Tools run one at a time

## Contributing

Contributions are welcome. Please follow the [Syzygy engineering standards](https://github.com/Syzygy-Hub/.github/tree/main/engineering/standards) when submitting pull requests.

### Development Setup

After cloning, install the pre-push hook to run a Swift build check before every push:

```bash
bash scripts/install-hooks.sh
```

The hook runs `swift build` and blocks the push if the build fails. To bypass in an emergency: `git push --no-verify`.

## Releases

Releases follow a tag-based flow:

1. Create a `release/X.X.X` branch
2. Bump the version in `syzygy.yml`, `SyzygyAI.swift` and the README badge, and update `CHANGELOG.md`
3. Open a PR to `main` and wait for CI to pass
4. Merge the PR
5. Push the tag: `git tag X.X.X` and `git push origin X.X.X`
6. CI validates the tag and creates the GitHub Release.

See the [Syzygy Release Standard](https://github.com/Syzygy-Hub/.github/blob/main/engineering/standards/release-standard.md).

### Upgrading

Upgrading from 3.0.0 has breaking changes; see the [CHANGELOG](CHANGELOG.md).

## License

MIT, [Ayush Kumar Sethi](https://github.com/aks5686). See [LICENSE](LICENSE).
