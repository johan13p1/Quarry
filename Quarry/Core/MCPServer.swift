import Foundation

/// Ein Plugin-Server nach dem Model Context Protocol.
///
/// Der Befehl läuft über eine Login-Shell, damit `npx` und `uvx` im PATH
/// liegen — die allermeisten Server werden so gestartet.
struct MCPServerConfig: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var name: String
    /// Vollständige Befehlszeile, z. B.
    /// `npx -y @modelcontextprotocol/server-filesystem ~/Documents`.
    var command: String
    /// Zusätzliche Umgebungsvariablen, meist Zugangsdaten des Dienstes.
    var environment: [String: String] = [:]
    var isEnabled: Bool = true
    /// Läuft ohne Nachfrage. Die Berechtigungsstufe bleibt trotzdem die
    /// Obergrenze — Vertrauen nimmt die Rückfrage weg, nicht die Grenze.
    var isTrusted: Bool = false

    /// Kurzform für den Werkzeugnamen. Anthropic lässt nur Buchstaben,
    /// Ziffern, Strich und Unterstrich zu.
    var slug: String {
        let cleaned = name.lowercased().map { character -> Character in
            character.isLetter || character.isNumber ? character : "_"
        }
        let joined = String(cleaned).replacingOccurrences(
            of: "_+", with: "_", options: .regularExpression)
        let trimmed = joined.trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        return trimmed.isEmpty ? "server" : String(trimmed.prefix(24))
    }
}

/// Ein Werkzeug, wie der Server es meldet.
struct MCPTool: Identifiable, Hashable {
    var serverID: UUID
    /// Name beim Server — so geht er in `tools/call` zurück.
    var rawName: String
    var description: String
    /// Das Schema kommt roh durch. Wir verstehen es nicht, das Modell schon.
    var inputSchema: JSONValue

    /// Eindeutiger Name für das Modell. Ohne Präfix würde ein Server namens
    /// `bash` unsere eigenen Werkzeuge verdecken.
    var qualifiedName: String
    var id: String { qualifiedName }

    static let prefix = "mcp__"

    static func qualify(slug: String, tool: String) -> String {
        let safeTool = String(tool.map { character in
            character.isLetter || character.isNumber || character == "_" || character == "-"
                ? character : "_"
        })
        return String("\(prefix)\(slug)__\(safeTool)".prefix(64))
    }
}
