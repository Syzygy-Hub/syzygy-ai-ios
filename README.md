[![Platform](https://img.shields.io/badge/iOS-16%2B-7F77DD?style=flat)](https://developer.apple.com/ios/) [![Swift](https://img.shields.io/badge/Swift-6.0-1D9E75?logo=swift&logoColor=white&style=flat)](https://swift.org) [![CI](https://img.shields.io/github/actions/workflow/status/Syzygy-Hub/syzygy-ai-ios/ci.yml?label=ci&style=flat)](https://github.com/Syzygy-Hub/syzygy-ai-ios/actions/workflows/ci.yml) [![Version](https://img.shields.io/badge/version-3.0.0-D85A30?style=flat)](https://github.com/Syzygy-Hub/syzygy-ai-ios/releases) [![License](https://img.shields.io/badge/License-MIT-green?style=flat)](LICENSE)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/Syzygy-Hub/.github/main/brand/assets/banners/syzygy-banner-dark-1200.png">
  <img src="https://raw.githubusercontent.com/Syzygy-Hub/.github/main/brand/assets/banners/syzygy-banner-light-1200.png" alt="Syzygy" width="600">
</picture>

# syzygy-ai-ios

The AI layer of the Syzygy ecosystem — providing LLMProvider, AgentProtocol, EmbeddingProvider, RAGProvider, and MemoryManager contracts for iOS.

> **v3.0.0**
> Adds tool calling on `LLMRequest`/`LLMResponse`, uses a single `ToolCall` type for tool invocations, moves the retrieval result cap to `RAGOptions.maxResults`, renames the `NamespacedMemoryManager` methods, moves tool schemas/inputs to `JSONObject`, and requires `syzygy-foundation-ios` 3.0.0+. See the CHANGELOG for the full list of breaking changes.
>
> `RAGChunk.id: String?` is an optional field (nil by default).

> **v1.0.0 — Pure Contracts Only**
> This release contains protocol and struct definitions only. No concrete implementations are included. Implementations targeting specific LLM backends, vector stores, or memory systems should depend on this package and provide their own conforming types.

> **Breaking Changes in v1.1.0**
>
> | Symbol | Change |
> |---|---|
> | `AIError.rateLimited` | Parameter renamed from `retryAfter: TimeInterval?` (seconds) to `retryAfterMs: Int?` (milliseconds). |
> | `LLMMessage.Role.toolCall` | Removed. Tool calls use `toolCalls` field on `.assistant` messages; tool results use `toolCallResult` on `.tool` messages. |
> | `MemoryManager` namespace methods | Moved to separate `NamespacedMemoryManager` protocol. |

## About

syzygy-ai-ios defines the AI contracts that downstream modules implement. It depends only on `syzygy-foundation-ios` and provides the abstraction layer for LLM backends, agent loops, retrieval-augmented generation, memory management, and streaming. No concrete implementations ship here — conforming implementations live in dedicated service modules.

## Role in the Syzygy Ecosystem

`syzygy-ai-ios` is a peer layer that depends on Foundation and nothing else. It exposes AI contracts that application modules and AI service implementations depend on.

Full ecosystem architecture: [ecosystem-fragment.md](https://github.com/Syzygy-Hub/.github/blob/main/docs/ecosystem-fragment.md)

### Contracts

| Contract | Description |
|---|---|
| `LLMProvider` | Abstract interface for LLM backend integration |
| `AgentProtocol` | ReAct loop contract (Reason → Act → Observe) |
| `RAGProvider` | Retrieval-augmented generation interface |
| `MemoryManager` | Conversation context management contract |
| `EmbeddingProvider` | Abstract interface for generating text embeddings |

### NamespacedMemoryManager

`NamespacedMemoryManager` extends `MemoryManager` with namespace-scoped operations. Namespace operations use **distinct method names** (aligned with Flutter and React Native, replacing the earlier overloads): `addToNamespace(entry:namespace:)`, `retrieveFromNamespace(query:namespace:limit:)`, `deleteEntry(id:namespace:)`, `clearNamespace(namespace:)`.

## What's New in v3.0.0

### Tool Calling

- `LLMRequest.tools: [AgentTool]?` (default `nil`) — advertise tools the model may call.
- `LLMResponse.toolCalls: [ToolCall]?` (default `nil`) — tool invocations requested by the model.
- New `ToolCall` type (`id`, `name`, `arguments: JSONObject`) consolidates the earlier `ToolCallRequest`; replace all `ToolCallRequest` usages with `ToolCall`.

### RAGOptions.maxResults

`RAGOptions` gains `maxResults: Int` (default 10, values below 1 clamped to 1). The `topK` parameter on `retrieve` is removed; pass `RAGOptions(maxResults: n)` instead.

### Swift 6 Sendable Conformance

`AgentTool` and `AgentRequest` are now proper `Sendable` structs (the `@unchecked Sendable` workaround is removed). All AI protocols (`LLMProvider`, `AgentProtocol`, `EmbeddingProvider`, `RAGProvider`, `MemoryManager`, `NamespacedMemoryManager`) now explicitly conform to `Sendable`.

### NamespacedMemoryManager — Aligned Method Names

Methods renamed to distinct names matching Flutter and React Native:

| Old | New |
|---|---|
| `add(_:namespace:)` | `addToNamespace(entry:namespace:)` |
| `retrieve(query:namespace:limit:)` | `retrieveFromNamespace(query:namespace:limit:)` |
| `delete(id:namespace:)` | `deleteEntry(id:namespace:)` |
| `clear(namespace:)` | `clearNamespace(namespace:)` |

### Foundation 3.0.0 Minimum

`syzygy-foundation-ios` 3.0.0 is now the minimum. Update your `Package.swift` dependency to `from: "3.0.0"`.

## What's New in v1.1.0

### JSONValue

`JSONValue` is a `Sendable, Codable, Equatable` enum representing arbitrary JSON values. Typealiases `JSONObject` and `JSONArray` are provided.

### Structured Tool Calling

- Structured tool calls (consolidated as `ToolCall` in 3.0.0) — LLM-requested tool invocation (id, name, arguments as `JSONObject`)
- `ToolCallResult` — result returned to the model (toolCallId, content, isError)
- `LLMMessage` gains `toolCalls: [ToolCall]?` (on `.assistant` role) and `toolCallResult: ToolCallResult?` (on `.tool` role)

### Tool Calling on LLM (3.0.0)

- `LLMRequest.tools: [AgentTool]?` (default `nil`) offers tools to the model.
- `LLMResponse.toolCalls: [ToolCall]?` (default `nil`) returns model-requested calls (`ToolCall`: id, name, arguments).

### AIError

`AIError` is a typed `Error & Sendable` enum covering authentication failures, rate limiting, network errors, invalid requests, provider failures, and cancellation. All provider protocols document that they throw `AIError`.

### Operational Metadata

- `LLMRequest` gains `requestId: String?` and `correlationId: String?`
- `LLMResponse` gains `providerName: String?` and `modelName: String?`
- `LLMChunk` gains `providerName: String?` and `modelName: String?`

### Stream Semantics

`StreamContract` (in `StreamSemantics.swift`) documents the stream lifecycle: completion, cancellation, partial results, retry semantics, and thread safety.

### RAG Improvements

- `RAGChunk` gains `id: String?` (optional), `source: String?`, `documentId: String?`
- `scoreThreshold` is `Double?` (cross-platform consistent)
- `RAGProvider.retrieve` signature is `(_ query: String, options: RAGOptions) async throws -> [RAGChunk]`; the result cap is `RAGOptions.maxResults` (default 10, min 1).

**Migrating to 3.0.0:** `retrieve(_:topK:options:)` became `retrieve(_:options:)`; set `RAGOptions.maxResults` instead.

### Memory Improvements

`NamespacedMemoryManager` (separate protocol extending `MemoryManager`) provides: `addToNamespace(entry:namespace:)`, `retrieveFromNamespace(query:namespace:limit:)`, `deleteEntry(id:namespace:)`, `clearNamespace(namespace:)`. Base `MemoryManager` un-namespaced methods are unchanged.

### AgentStep.input

`input` is retained as `[String: String]` for backward compatibility. New optional `structuredInput: JSONObject?` field supports typed JSON values.

## Known Limitations / Deviations

1. **`AgentStep.input` platform deviation**: iOS keeps `input: [String: String]` alongside the optional `structuredInput: JSONObject?`, which carries typed values. Android, React Native, and Flutter use a single `JSONObject` field.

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
.package(url: "https://github.com/Syzygy-Hub/syzygy-ai-ios", from: "3.0.0")

// Add to your target dependencies
.product(name: "SyzygyAI", package: "syzygy-ai-ios")
```

## Foundation Dependency

`syzygy-ai-ios` depends on `syzygy-foundation-ios` via Swift Package Manager (transitive), so you do not need to declare Foundation separately when you already depend on AI.

**Depends on:** `syzygy-foundation-ios` >= 3.0.0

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
