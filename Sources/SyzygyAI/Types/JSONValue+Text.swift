import Foundation

// MARK: - Parsing and serialisation

public extension JSONValue {
    /// Parses a JSON document (any JSON value, including fragments).
    static func parse(_ text: String) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
    }

    /// Serialises to compact JSON. Object keys are sorted and whole numbers carry no ".0".
    func stringify() -> String {
        switch self {
        case .null: return "null"
        case .bool(let value): return value ? "true" : "false"
        case .number(let value): return Self.format(value)
        case .string(let value): return Self.quote(value)
        case .array(let values): return "[" + values.map { $0.stringify() }.joined(separator: ",") + "]"
        case .object(let object):
            let members = object.sorted { $0.key < $1.key }
                .map { Self.quote($0.key) + ":" + $0.value.stringify() }
            return "{" + members.joined(separator: ",") + "}"
        }
    }

    private static func format(_ value: Double) -> String {
        guard value.isFinite else { return "null" }
        if let whole = Int64(exactly: value) { return String(whole) }
        return String(value)
    }

    private static func quote(_ text: String) -> String {
        var out = "\""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default:
                if scalar.value < 0x20 {
                    let hex = String(scalar.value, radix: 16)
                    out += "\\u" + String(repeating: "0", count: 4 - hex.count) + hex
                } else {
                    out.unicodeScalars.append(scalar)
                }
            }
        }
        return out + "\""
    }
}

// MARK: - Typed accessors

public extension JSONValue {
    /// The text, if this is a string.
    var stringValue: String? {
        if case .string(let value) = self { return value }
        return nil
    }

    /// The number, if this is a number.
    var numberValue: Double? {
        if case .number(let value) = self { return value }
        return nil
    }

    /// The integer, if this is a whole number that fits in `Int`.
    var intValue: Int? {
        numberValue.flatMap { Int(exactly: $0) }
    }

    /// The flag, if this is a boolean.
    var boolValue: Bool? {
        if case .bool(let value) = self { return value }
        return nil
    }

    /// The elements, if this is an array.
    var arrayValue: JSONArray? {
        if case .array(let value) = self { return value }
        return nil
    }

    /// The members, if this is an object.
    var objectValue: JSONObject? {
        if case .object(let value) = self { return value }
        return nil
    }
}
