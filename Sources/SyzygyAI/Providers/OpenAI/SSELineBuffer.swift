import Foundation

/// Reassembles server-sent event lines from arbitrary network chunks. Splitting bytes on the
/// newline before decoding keeps multi-byte characters intact.
struct SSELineBuffer {
    private var pending = Data()

    mutating func append(_ chunk: Data) -> [String] {
        pending.append(chunk)
        var lines: [String] = []
        var start = pending.startIndex
        while let newline = pending[start...].firstIndex(of: 0x0A) {
            lines.append(Self.decode(pending[start..<newline]))
            start = pending.index(after: newline)
        }
        pending = Data(pending[start...])
        return lines
    }

    /// The unterminated last line, if any.
    var remainder: String? {
        pending.isEmpty ? nil : Self.decode(pending[...])
    }

    private static func decode(_ bytes: Data) -> String {
        var line = String(bytes: bytes, encoding: .utf8) ?? ""
        if line.unicodeScalars.last == "\r" { line.unicodeScalars.removeLast() }
        return line
    }

    /// Whether the line belongs to an event stream: a comment or a known field.
    static func isEventStream(_ line: String) -> Bool {
        [":", "data:", "event:", "id:", "retry:"].contains { line.hasPrefix($0) }
    }

    /// The payload of a `data:` line; `nil` for blanks, comments and other fields.
    static func payload(_ line: String) -> String? {
        guard line.hasPrefix("data:") else { return nil }
        let value = line.dropFirst(5)
        return String(value.first == " " ? value.dropFirst() : value)
    }
}
