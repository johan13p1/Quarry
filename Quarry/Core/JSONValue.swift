import Foundation

/// Verlustfreie JSON-Repräsentation.
///
/// Die Content-Blocks der Messages-API müssen unverändert zurückgeschickt werden —
/// Thinking-Blocks tragen eine Signatur, und Reihenfolge und unbekannte Felder
/// dürfen nicht verlorengehen. Deshalb speichern wir die Antwort roh und leiten
/// für die Darstellung nur eine Projektion ab.
/// `nonisolated`, weil das Projekt Typen standardmäßig an den Main-Actor
/// bindet. Für einen reinen Werttyp ist das zu eng: die Gateway-Verbindung
/// liest und schreibt JSON in ihrem eigenen Actor, weit weg vom Main-Actor.
nonisolated enum JSONValue: Codable, Hashable, Sendable {
    case null
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() {
            self = .null
        } else if let v = try? c.decode(Bool.self) {
            self = .bool(v)
        } else if let v = try? c.decode(Int.self) {
            self = .int(v)
        } else if let v = try? c.decode(Double.self) {
            self = .double(v)
        } else if let v = try? c.decode(String.self) {
            self = .string(v)
        } else if let v = try? c.decode([JSONValue].self) {
            self = .array(v)
        } else if let v = try? c.decode([String: JSONValue].self) {
            self = .object(v)
        } else {
            throw DecodingError.dataCorruptedError(
                in: c, debugDescription: "Unknown JSON value")
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let v): try c.encode(v)
        case .int(let v): try c.encode(v)
        case .double(let v): try c.encode(v)
        case .string(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .object(let v): try c.encode(v)
        }
    }

    // MARK: - Zugriff

    subscript(key: String) -> JSONValue? {
        if case .object(let dict) = self { return dict[key] }
        return nil
    }

    var stringValue: String? {
        if case .string(let s) = self { return s }
        return nil
    }

    var boolValue: Bool? {
        if case .bool(let b) = self { return b }
        return nil
    }

    var intValue: Int? {
        switch self {
        case .int(let i): return i
        case .double(let d): return Int(d)
        default: return nil
        }
    }

    var arrayValue: [JSONValue]? {
        if case .array(let a) = self { return a }
        return nil
    }

    var objectValue: [String: JSONValue]? {
        if case .object(let o) = self { return o }
        return nil
    }

    /// Kompakte Textdarstellung — für Tool-Argumente in der UI.
    var compactDescription: String {
        switch self {
        case .null: return "null"
        case .bool(let v): return String(v)
        case .int(let v): return String(v)
        case .double(let v): return String(v)
        case .string(let v): return v
        case .array(let v): return v.map(\.compactDescription).joined(separator: ", ")
        case .object(let v):
            return v.sorted { $0.key < $1.key }
                .map { "\($0.key): \($0.value.compactDescription)" }
                .joined(separator: ", ")
        }
    }

    /// Kompakte JSON-Zeichenkette — OpenAI erwartet Tool-Argumente so.
    var jsonString: String {
        guard let data = try? JSONEncoder().encode(self),
              let text = String(data: data, encoding: .utf8)
        else { return "{}" }
        return text
    }

    // MARK: - Konstruktion aus rohen Daten

    static func from(jsonData: Data) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: jsonData)
    }

    static func from(jsonString: String) throws -> JSONValue {
        guard let data = jsonString.data(using: .utf8) else {
            throw QuarryError.decoding("Invalid UTF-8")
        }
        return try from(jsonData: data)
    }
}
