import Foundation

/// An event of a streamed response.
///
/// - A successful stream emits exactly one `done`, and it is last.
/// - Every `toolCallEnd` comes before `done`, in index order. Parallel calls are told apart by `index`.
/// - A failure makes the stream throw `AIError`, with no `done`. A stream that closes before the
///   model reported why it stopped throws `streamInterrupted`.
/// - Cancelling the consuming task aborts the request. As with any `AsyncThrowingStream`, the
///   cancelled loop then ends without a `done`; check `Task.isCancelled` if you need to tell.
public enum LLMStreamEvent: Sendable, Equatable {
    case textDelta(String)
    case thinkingDelta(String)
    case toolCallStart(index: Int, id: String, name: String)
    case toolCallDelta(index: Int, argumentsDelta: String)
    case toolCallEnd(index: Int, toolCall: ToolCall)
    case usage(TokenUsage)
    case done(LLMResponse)
}
