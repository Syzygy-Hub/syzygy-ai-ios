import Foundation

/// A tool invocation requested by the model, carried in an `LLMResponse` or an assistant `LLMMessage`.
public struct ToolCall: Sendable, Codable, Equatable {
    /// Provider-assigned identifier for this tool call.
    public let id: String
    /// The name of the tool to invoke.
    public let name: String
    /// Parsed arguments. Empty when `invalidArguments` is set.
    public let arguments: JSONObject
    /// The raw argument text when it could not be parsed into a JSON object, otherwise `nil`.
    public let invalidArguments: String?

    public init(id: String, name: String, arguments: JSONObject = [:], invalidArguments: String? = nil) {
        self.id = id
        self.name = name
        self.arguments = arguments
        self.invalidArguments = invalidArguments
    }

    /// Creates a call from the argument text a model produced. An empty string means `{}`.
    public init(id: String, name: String, rawArguments: String) {
        if rawArguments.isEmpty {
            self.init(id: id, name: name)
        } else if let object = (try? JSONValue.parse(rawArguments))?.objectValue {
            self.init(id: id, name: name, arguments: object)
        } else {
            self.init(id: id, name: name, invalidArguments: rawArguments)
        }
    }
}
