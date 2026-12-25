import Foundation

/// Where the bytes of an image come from.
public enum ImageSource: Sendable, Equatable {
    case url(String)
    case base64(data: String, mimeType: String)
}

/// One piece of a message.
public enum ContentPart: Sendable, Equatable {
    case text(String)
    case image(ImageSource)
    /// A base64-encoded file.
    case file(data: String, mimeType: String, filename: String? = nil)
    /// Model reasoning. Returned by providers and never sent back.
    case thinking(text: String, signature: String? = nil)

    /// Joins the text parts only.
    static func joinedText(_ parts: [ContentPart]) -> String {
        parts.reduce(into: "") { result, part in
            if case .text(let text) = part { result += text }
        }
    }
}
