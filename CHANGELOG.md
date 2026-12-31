# Changelog

All notable changes to this project will be documented in this file.
The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/).

## [Unreleased]

## [3.5.7] - 2026-12-31

### Added
- `AIError.toSyzygyError()`, the same call as on the other platforms
- `FakeLLMProvider`, a deterministic provider that needs no key or network
- `ClaudeProvider` and `ClaudeConfig`, for the Claude Messages API
- `CustomLLMProvider`, `CustomLLMSpec` and `CustomHTTPRequest`, for any other server
- `InMemoryMemoryManager` and `InMemoryRAGProvider`
- `AIError` is a Foundation `SyzygyError` (`foundationCode`, `severity`, `underlyingError`); its own `code` and fields are unchanged

### Changed
- Requires Foundation 3.5.7.
- Minimum iOS raised from 16 to 17. iOS 16 apps must stay on 3.5.0.
- Error messages also hide app header values from 4 characters (was 8), with and without their scheme
- An OpenAI-style `baseURL` with `user@host` is refused

## [3.5.0] - 2026-12-26

### Added
- `OpenAICompatibleProvider` and `OpenAICompatibleConfig`, with `URLSessionTransport` and the replaceable `AITransport`.
- `Agent`, a tool-calling loop with approval, per-tool and per-run timeouts, step and token limits, and `AgentStopReason` / `AgentStepStatus`.
- `LLMStreamEvent`; `ContentPart` and `ImageSource` (images, files, thinking); `ToolDefinition`; `ToolChoice`; `ResponseFormat`.
- `LLMRequest.timeoutMs`; `LLMResponse.parts`, `rawFinishReason` and `id`; `TokenUsage.cachedPromptTokens` and `reasoningTokens`; `FinishReason.unknown`.
- `ToolCall.invalidArguments`; `AgentTool.requiresApproval` and `timeoutMs`; `JSONValue.parse`, `stringify()` and typed accessors.

### Changed
- **BREAKING:** `LLMMessage.content` is replaced by `parts`, and `toolCalls` is no longer optional. Migration: read `message.text`; `LLMMessage(role:content:)` still works; pass `[]` instead of `nil`.
- **BREAKING:** `LLMRequest.tools` is `[ToolDefinition]` (was `[AgentTool]?`) and comes before `requestId`. Migration: `tools: agentTools.map(\.definition)`.
- **BREAKING:** `LLMResponse.toolCalls` is never `nil`. Migration: check `toolCalls.isEmpty`.
- **BREAKING:** `LLMProvider.stream` yields `LLMStreamEvent`; `LLMChunk` and `StreamContract` are removed. Migration: switch over the events (`.textDelta` carries what `chunk.content` did).
- **BREAKING:** `AIError` is a struct with `code`, `message`, `status`, `retryAfterMs` and `cause` (was an enum). Migration: `catch let error as AIError` then `switch error.code`; `authenticationFailure` is `.authentication`, `networkError` is `.network`, `providerFailure` is `.provider`, and construction is `AIError(.provider, "message")`.
- **BREAKING:** `AgentStep` is `toolCall`, `result`, `status`; `action`, `input`, `structuredInput`, `output` and `metadata` are removed. Migration: use `toolCall.name`, `toolCall.arguments`, `result.output`, `result.metadata`.
- **BREAKING:** `AgentRequest.maxSteps` now counts model calls. Migration: allow one call more than the number of tool rounds you expect.
- **BREAKING:** `SyzygyAIVersion` is removed. Migration: use `SyzygyAI.version`.
- **BREAKING:** `FinishReason` gains `unknown`. Migration: handle it in exhaustive switches.
- `AgentRequest` gains `history`, `maxTotalTokens` and `timeoutMs`; `AgentResult` gains `stopReason` and `messages`; `ToolResult` is `Equatable`.
- Minimum `syzygy-foundation-ios` is 3.5.0.

## [3.0.0] - 2026-10-06

### Breaking Changes
- **BREAKING:** `RAGProvider.retrieve` is now `retrieve(_ query: String, options: RAGOptions) async throws -> [RAGChunk]`. The `topK` parameter is removed; use the new `RAGOptions.maxResults` (default 10, clamped to >= 1). A `retrieve(_:)` convenience extension uses default options.
- **BREAKING:** `ToolCallRequest` is removed; `ToolCall` (id, name, arguments with default `[:]`) is the single tool-invocation type. `LLMMessage.toolCalls` is now `[ToolCall]?`.
- **BREAKING:** `NamespacedMemoryManager` methods renamed for cross-platform alignment: `add(_:namespace:)` -> `addToNamespace(entry:namespace:)`, `retrieve(query:namespace:limit:)` -> `retrieveFromNamespace(query:namespace:limit:)`, `delete(id:namespace:)` -> `deleteEntry(id:namespace:)`, `clear(namespace:)` -> `clearNamespace(namespace:)`.

### Added
- `ToolCall` (id, name, arguments; `Sendable, Codable, Equatable`) and `LLMResponse.toolCalls: [ToolCall]?`.
- `LLMRequest.tools: [AgentTool]?` (default `nil`).
- `RAGOptions.maxResults`.

### Changed
- `AgentTool.inputSchema` and `execute` input now use `JSONObject` (`[String: JSONValue]`); `ToolSchema` and `ToolInput` remain as typealiases to `JSONObject`.
- `AgentTool` and `AgentRequest` are now plain `Sendable` (no longer `@unchecked Sendable`); `AgentTool.execute` is a `@Sendable` async closure.
- `LLMProvider`, `EmbeddingProvider`, `RAGProvider`, `MemoryManager`, `NamespacedMemoryManager` and `AgentProtocol` are now explicitly `Sendable`.
- `AgentRequest.maxSteps` (default 10) is clamped to a minimum of 1.
- `SyzygyAI.version` added ("3.0.0"); `SyzygyAIVersion.current` now references it so the two cannot drift.
- Minimum `syzygy-foundation-ios` is now 3.0.0.

## [1.1.0] - 2026-09-24

### Breaking Changes
- **`AIError.rateLimited` parameter renamed** from `retryAfter: TimeInterval?` (seconds) to `retryAfterMs: Int?` (milliseconds) for cross-platform consistency.
- **`AgentStep.input` reverted** to `[String: String]` (backward compat); use new `structuredInput: JSONObject?` for typed values.
- **`MemoryManager` namespace methods moved** to separate `NamespacedMemoryManager` protocol.
- **`LLMMessage.Role.toolCall` removed**; tool calls use `toolCalls: [ToolCallRequest]?` on `.assistant` messages; tool results use `toolCallResult: ToolCallResult?` on `.tool` messages.

### Added
- `RAGChunk.id: String?` — optional chunk identifier
- `NamespacedMemoryManager` — separate protocol extending `MemoryManager` with namespace methods: `add(_:namespace:)`, `retrieve(query:namespace:limit:)`, `delete(id:namespace:)`, `clear(namespace:)`
- `AgentStep.structuredInput: JSONObject?` — additive v1.1.0 field for typed JSON values alongside backward-compat `input: [String: String]`; both unify to `JSONObject` in v2.0.0
- `JSONValue` — `Sendable, Codable, Equatable` enum with `JSONObject` / `JSONArray` typealiases
- `ToolCallRequest` — structured tool invocation type (id, name, arguments as `JSONObject`)
- `ToolCallResult` — tool result type returned to the LLM (toolCallId, content, isError)
- `AIError` — typed `Error & Sendable` enum covering auth failures, rate limiting, network errors, invalid requests, provider failures, and cancellation
- `StreamContract` (StreamSemantics.swift) — documentation-as-code namespace defining stream lifecycle: completion, cancellation, partial results, retry, thread safety
- `SyzygyAIVersion.current` — version constant ("1.1.0") for the AI layer

### Changed
- `LLMMessage` — added `toolCalls: [ToolCallRequest]?` and `toolCallResult: ToolCallResult?` fields (backward compatible); toolCall role removed — tool calls use toolCalls field on assistant messages; tool results use toolCallResult field on tool messages
- `LLMRequest` — added `requestId: String?` and `correlationId: String?` fields
- `LLMResponse` — added `providerName: String?` and `modelName: String?` fields
- `LLMChunk` — added `providerName: String?` and `modelName: String?` fields
- `RAGChunk` — added `id: String?` (optional chunk ID), `source: String?` (citation), `documentId: String?` (parent doc)
- `RAGOptions` — `scoreThreshold` is `Double?` (cross-platform consistent)
- `AgentStep` — `input` retained as `[String: String]` for backward compat; new `structuredInput: JSONObject?` additive field for typed values

## [1.0.0] - 2026-09-22

### Added
- `LLMProvider` — abstract interface for LLM backend integration
- `AgentProtocol` — ReAct loop contract (Reason → Act → Observe)
- `RAGProvider` — retrieval-augmented generation interface
- `MemoryManager` — conversation context management contract

[Unreleased]: https://github.com/Syzygy-Hub/syzygy-ai-ios/compare/3.5.7...HEAD
[3.5.7]: https://github.com/Syzygy-Hub/syzygy-ai-ios/compare/3.5.0...3.5.7
[3.5.0]: https://github.com/Syzygy-Hub/syzygy-ai-ios/compare/3.0.0...3.5.0
[3.0.0]: https://github.com/Syzygy-Hub/syzygy-ai-ios/compare/1.1.0...3.0.0
[1.1.0]: https://github.com/Syzygy-Hub/syzygy-ai-ios/compare/1.0.0...1.1.0
[1.0.0]: https://github.com/Syzygy-Hub/syzygy-ai-ios/releases/tag/1.0.0
