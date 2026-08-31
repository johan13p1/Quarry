import Foundation

/// Verlauf und Einstellungen liegen als JSON im Application Support.
/// Die Blockstruktur einer Nachricht ist heterogen — ein relationales Schema
/// würde hier nur Reibung erzeugen.
enum Persistence {
    struct Settings: Codable {
        var selectedModelID: UUID?
        /// Optional, damit alte Bestände ohne diesen Schlüssel decodieren —
        /// nur dann darf die einmalige Übernahme in die Chats greifen.
        var permissionLevel: PermissionLevel?
        /// Neue Felder müssen optional sein — `Codable` füllt fehlende
        /// Schlüssel nicht mit dem Standardwert, sondern wirft.
        var agentMode: Bool?
        var agentTeam: [UUID]?
        /// Ob der OpenClaw-Bereich eingeschaltet ist. Fehlt der Schlüssel —
        /// alte Bestände, frische Installation —, gilt „aus“.
        var openClaw: Bool?
        /// Wo Ollama lauscht, wenn es nicht die Vorgabe ist. Optional wie
        /// alles hier: fehlt der Schlüssel, gilt localhost.
        var ollamaHost: String?
        /// Rechner im Heimnetz, mit denen dieser Mac gekoppelt ist. Nur Name
        /// und Adresse — die Schlüssel liegen in der Keychain.
        var outposts: [StoredOutpost]?
        /// Welcher davon gerade den Ollama-Bereich füllt. Fehlt er, ist es
        /// das Ollama auf diesem Mac.
        var selectedOutpost: String?
        /// Ob der Hinweis auf Graphify schon einmal dastand. Er kommt genau
        /// einmal; wer ihn wegklickt, soll ihn nicht beim nächsten Start
        /// wiedersehen.
        var sawGraphifyHint: Bool?
    }

    static var directory: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("Quarry", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    private static func url(_ name: String) -> URL {
        directory.appendingPathComponent(name)
    }

    static func load<T: Decodable>(_ type: T.Type, from name: String) -> T? {
        guard let data = try? Data(contentsOf: url(name)) else { return nil }
        return try? decoder.decode(T.self, from: data)
    }

    static func save<T: Encodable>(_ value: T, to name: String) {
        guard let data = try? encoder.encode(value) else { return }
        try? data.write(to: url(name), options: .atomic)
    }

    static let projectsFile = "projects.json"
    static let conversationsFile = "conversations.json"
    static let modelsFile = "models.json"
    static let settingsFile = "settings.json"
    static let appearanceFile = "appearance.json"
    static let usageFile = "usage.json"
    static let mcpFile = "mcp.json"
}
