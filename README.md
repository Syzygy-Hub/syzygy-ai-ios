[![Platform](https://img.shields.io/badge/iOS-16%2B-7F77DD?style=flat)](https://developer.apple.com/ios/) [![Swift](https://img.shields.io/badge/Swift-6.0-1D9E75?logo=swift&logoColor=white&style=flat)](https://swift.org) [![CI](https://img.shields.io/github/actions/workflow/status/Syzygy-Hub/syzygy-ai-ios/ci.yml?label=ci&style=flat)](https://github.com/Syzygy-Hub/syzygy-ai-ios/actions/workflows/ci.yml) [![Version](https://img.shields.io/badge/version-3.5.7-D85A30?style=flat)](https://github.com/Syzygy-Hub/syzygy-ai-ios/releases) [![License](https://img.shields.io/badge/License-MIT-green?style=flat)](LICENSE)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/Syzygy-Hub/.github/main/brand/assets/banners/syzygy-banner-dark-1200.png">
  <img src="https://raw.githubusercontent.com/Syzygy-Hub/.github/main/brand/assets/banners/syzygy-banner-light-1200.png" alt="Syzygy" width="600">
</picture>

# syzygy-ai-ios

The AI layer of the Syzygy ecosystem for iOS: shared LLM, agent, embedding, RAG and memory contracts, providers (fake, OpenAI-compatible, Claude and your own), in-memory memory and search, and a tool-calling agent. It depends only on `syzygy-foundation-ios`. Upgrading from 3.0.0 has breaking changes; see the [CHANGELOG](CHANGELOG.md).

Full ecosystem architecture: [ecosystem-fragment.md](https://github.com/Syzygy-Hub/.github/blob/main/docs/ecosystem-fragment.md)

| Type | Description |
|---|---|
| `LLMProvider` | `complete` and `stream` over an LLM backend |
| `OpenAICompatibleProvider` | `LLMProvider` for any OpenAI chat completions server |
| `FakeLLMProvider` | Deterministic replies with no key or network, for demos and tests |
| `ClaudeProvider` | `LLMProvider` for the Claude Messages API |
| `CustomLLMProvider` | `LLMProvider` for any other server, from your own request and response mapping |
| `InMemoryMemoryManager` | `NamespacedMemoryManager` kept in memory |
| `InMemoryRAGProvider` | `RAGProvider` that searches documents kept in memory |
| `Agent` / `AgentProtocol` | Tool-calling loop |
| `EmbeddingProvider` | Text embeddings (contract) |
| `RAGProvider` | Retrieval (contract); cap results with `RAGOptions.maxResults` |
| `MemoryManager` / `NamespacedMemoryManager` | Conversation memory (contract) |

## API keys

**Never put a provider key inside an app.** Anyone can extract it and spend your money. In production, point `baseURL` at your own server: it holds the key and checks the app user's login.

```swift
import SyzygyAI

func makeProvider(sessionToken: String) -> OpenAICompatibleProvider {
    OpenAICompatibleProvider(config: OpenAICompatibleConfig(
        baseURL: "https://api.example.com/v1",       // your server
        headers: ["X-Session-Token": sessionToken]   // your user's login; no apiKey
    ))
}
```

A key in the app is acceptable only for local testing, or when each user enters their own (keep it in the Keychain):

```swift
import SyzygyAI

func makeOwnKeyProvider(readKey: @escaping @Sendable () async throws -> String?) -> OpenAICompatibleProvider {
    OpenAICompatibleProvider(config: OpenAICompatibleConfig(
        baseURL: "https://api.openai.com/v1",
        apiKey: readKey   // called before every request
    ))
}
```

## Quick start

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

Plain HTTP is accepted only for `localhost`, `127.0.0.1` and `[::1]` unless `allowInsecureHttp` is set (App Transport Security still applies). Nothing is logged and nothing is retried. Redirects are never followed, so the key cannot leak to another host.

`timeoutMs` (default 60 s) limits a whole `complete` call; while streaming it limits each wait for data. Pass your own `AITransport` for pinning or proxies; it must block redirects, stop on cancellation and apply the streaming timeout.

## Streaming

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

A successful stream ends with exactly one `done` carrying the full response. A failure throws, with no `done`. Cancelling the consuming task aborts the request; the loop then ends without `done`.

## Fake provider

`FakeLLMProvider()` needs no key or network. It looks at the last message: "dark mode" or "light mode" from the user
returns a `set_theme` tool call, a tool result returns "Done.", and anything else returns a fixed demo reply. Pass
`delayMs: 0` in tests, or `failWith: .rateLimited` to show an error state.

```swift
import SyzygyAI

let demo = FakeLLMProvider()
```

## Claude

```swift
import SyzygyAI

func makeClaude(readKey: @escaping @Sendable () async throws -> String?) -> ClaudeProvider {
    ClaudeProvider(config: ClaudeConfig(apiKey: readKey))   // the key rule above applies
}
```

- Sends `anthropic-version: 2026-10-21` to `{baseURL}/v1/messages`. HTTPS only, except to this device.
- `temperature` and `topP` are never sent: this API version rejects them.
- `.jsonSchema` response format is supported. `.jsonObject` and file parts fail with `invalidRequest`.
- An `x-api-key` in your own `headers` is ignored; only the `apiKey` function sets it.
- Thinking parts are returned but never sent back. Without `maxTokens`, 16000 is sent.

## Any other server

You say how to build the request and read the reply; the library does transport, the HTTPS rule, timeouts,
cancellation, HTTP errors and the "stream ended early" error.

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

A `done` with no content is filled in from the events you returned before it.

## Memory and search

Both keep everything in memory and are safe to call from several threads.

```swift
import SyzygyAI

func search() async throws -> [RAGChunk] {
    let documents = InMemoryRAGProvider()
    await documents.add(id: "1", text: "A syzygy is an alignment of three bodies.")
    return try await documents.retrieve("what is a syzygy")
}
```

`InMemoryMemoryManager` ranks entries by how many different query words they have, then by newest.

## Tools and agent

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

- `maxSteps` (default 10) is the maximum number of model calls. On the last one, requested tools are not run and `stopReason` is `maxSteps`. `maxTotalTokens` works the same way (`tokenLimit`).
- Tools run one at a time. An unknown tool, bad arguments, a denial (no approver means denied), a timeout (`timeoutMs`, default 30 s) or a thrown error is reported to the model and the loop goes on. Exception text is never sent to the model.
- `result.messages` is the transcript without the system prompt; pass it as `history` to continue.

## Errors

Providers and the agent throw `AIError`. `code.rawValue` is the same string on every Syzygy platform.
`AIError` is also a Foundation `SyzygyError`, so error screens can take it and `isRetryable` works. On `AIError`,
`code` is still `AIError.Code`; `foundationCode` (or `code` through `any SyzygyError`) is the Foundation code.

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

## Release Process

Releases follow the Syzygy tag-push release flow:

1. Create a `release/X.X.X` branch
2. Bump the version in `syzygy.yml`, `SyzygyAI.swift`, the README badge, and `CHANGELOG.md`
3. Open a PR to `main` and wait for CI to pass
4. Merge the PR
5. Push the tag: `git tag X.X.X` and `git push origin X.X.X`
6. The tag push triggers the org-level release workflow which validates `syzygy.yml` matches the tag, extracts the CHANGELOG entry, and creates the GitHub Release.

For the full release standard see the [Syzygy-Hub/.github release standard](https://github.com/Syzygy-Hub/.github/blob/main/engineering/standards/release-standard.md).

## Platforms

| Platform | Min Version | Package Manager | Status |
|---|---|---|---|
| iOS | 16.0+ | Swift Package Manager | ✅ Supported |

## Requirements

- iOS 16.0+
- Swift 6.0+
- Xcode 16+

## Installation

```swift
// In Package.swift
.package(url: "https://github.com/Syzygy-Hub/syzygy-ai-ios", from: "3.5.7")

// Add to your target dependencies
.product(name: "SyzygyAI", package: "syzygy-ai-ios")
```

## Foundation Dependency

`syzygy-ai-ios` depends on `syzygy-foundation-ios` via Swift Package Manager (transitive), so you do not need to declare Foundation separately when you already depend on AI.

**Depends on:** `syzygy-foundation-ios` >= 3.5.0

**Used by:** application modules and AI service implementations.

## Development Setup

After cloning, install the pre-push hook to run a Swift build check before every push:

```bash
bash scripts/install-hooks.sh
```

The hook runs `swift build` and blocks the push if the build fails. To bypass in an emergency: `git push --no-verify`.

## Contributing

Contributions are welcome. Please follow the [Syzygy engineering standards](https://github.com/Syzygy-Hub/.github/tree/main/engineering/standards) when submitting pull requests.

## License

MIT. Copyright (c) 2026 [Ayush Kumar Sethi](https://github.com/aks5686). See [LICENSE](LICENSE).
