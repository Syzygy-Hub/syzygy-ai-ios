import Foundation

/// A stand-in `LLMProvider` for demos and tests. It needs no key and no network, and the same
/// input always gives the same reply.
///
/// It looks at the last message only:
/// - a tool result gets "Done.";
/// - a user message containing "dark mode" or "light mode" (any case) gets a `set_theme` tool call;
/// - anything else gets a fixed reply saying it is a demo.
public struct FakeLLMProvider: LLMProvider {
    private let delayMs: Int
    private let failWith: AIError.Code?

    /// - Parameters:
    ///   - delayMs: waited before each streamed piece of text, and once by `complete`.
    ///   - failWith: when set, both calls fail with this code.
    public init(delayMs: Int = 30, failWith: AIError.Code? = nil) {
        self.delayMs = max(0, delayMs)
        self.failWith = failWith
    }

    public func complete(_ request: LLMRequest) async throws -> LLMResponse {
        do {
            try await pause()
            try checkFailure()
            return reply(to: request)
        } catch {
            throw ErrorMapper.transport(error)
        }
    }

    public func stream(_ request: LLMRequest) -> AsyncThrowingStream<LLMStreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    if failWith != nil { try await pause() }
                    try checkFailure()
                    let response = reply(to: request)
                    for piece in Self.pieces(response.content) {
                        try await pause()
                        continuation.yield(.textDelta(piece))
                    }
                    try Task.checkCancellation()
                    for (index, call) in response.toolCalls.enumerated() {
                        continuation.yield(.toolCallStart(index: index, id: call.id, name: call.name))
                        continuation.yield(.toolCallDelta(
                            index: index,
                            argumentsDelta: JSONValue.object(call.arguments).stringify()
                        ))
                        continuation.yield(.toolCallEnd(index: index, toolCall: call))
                    }
                    if let usage = response.tokenUsage { continuation.yield(.usage(usage)) }
                    continuation.yield(.done(response))
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: ErrorMapper.transport(error))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func pause() async throws {
        if delayMs > 0 { try await Task.sleep(for: .milliseconds(delayMs)) }
        try Task.checkCancellation()
    }

    private func checkFailure() throws {
        if let failWith {
            throw AIError(failWith, "The fake provider was told to fail")
        }
    }

    private func reply(to request: LLMRequest) -> LLMResponse {
        let (text, theme) = Self.answer(request.messages.last)
        let calls = theme.map {
            [ToolCall(id: "fake-call-1", name: "set_theme", arguments: ["theme": .string($0)])]
        } ?? []
        // A tool message carries its result as text too, so only one of the two is counted.
        let prompt = request.messages.reduce(0) { $0 + Self.wordCount($1.toolCallResult?.content ?? $1.text) }
        let completion = Self.wordCount(text)
        return LLMResponse(
            parts: [.text(text)],
            toolCalls: calls,
            finishReason: calls.isEmpty ? .stop : .toolCall,
            tokenUsage: TokenUsage(
                promptTokens: prompt,
                completionTokens: completion,
                totalTokens: prompt + completion
            ),
            providerName: "fake",
            modelName: "fake",
            id: "fake-1"
        )
    }

    private static func answer(_ last: LLMMessage?) -> (text: String, theme: String?) {
        if last?.role == .tool { return ("Done.", nil) }
        if let last, last.role == .user {
            let text = last.text.lowercased()
            if text.contains("dark mode") { return ("Switching to dark mode.", "dark") }
            if text.contains("light mode") { return ("Switching to light mode.", "light") }
        }
        return ("This is a demo reply. No AI service is connected.", nil)
    }

    private static func wordCount(_ text: String) -> Int {
        text.split(whereSeparator: \.isWhitespace).count
    }

    /// One word at a time, each keeping the space after it.
    private static func pieces(_ text: String) -> [String] {
        let words = text.split(separator: " ", omittingEmptySubsequences: false)
        return words.enumerated().map { index, word in
            index == words.count - 1 ? String(word) : word + " "
        }
    }
}
