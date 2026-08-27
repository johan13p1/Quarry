import Foundation

/// Art des Zugriffs, den ein Werkzeugaufruf verlangt.
enum ToolAction {
    case read
    case write
    case execute
}

/// Eine anstehende Freigabe. Die Schleife wartet, bis der Nutzer entscheidet.
@MainActor
final class ApprovalRequest: Identifiable {
    let id = UUID()
    let title: String
    let detail: String
    let glyph: Glyph
    let isDestructiveHint: Bool
    /// Welches Modell fragt. `nil` heißt: die Hauptschleife.
    let origin: String?
    let conversationID: UUID?

    private var continuation: CheckedContinuation<Bool, Never>?

    init(title: String, detail: String, glyph: Glyph, isDestructiveHint: Bool,
         origin: String? = nil, conversationID: UUID? = nil,
         continuation: CheckedContinuation<Bool, Never>) {
        self.title = title
        self.detail = detail
        self.glyph = glyph
        self.isDestructiveHint = isDestructiveHint
        self.origin = origin
        self.conversationID = conversationID
        self.continuation = continuation
    }

    /// Darf nur einmal wirken — sonst crasht die Continuation.
    func decide(_ allow: Bool) {
        guard let continuation else { return }
        self.continuation = nil
        continuation.resume(returning: allow)
    }
}

/// Entscheidet, ob ein Werkzeugaufruf laufen darf.
///
/// Es gibt bewusst keine Ordnergrenze mehr — Quarry darf alles anfassen,
/// was der angemeldete Benutzer anfassen darf. Die Berechtigungsstufe ist
/// damit die einzige Bremse.
@MainActor
struct PermissionGate {
    var level: PermissionLevel
    /// Basis für relative Pfade und Arbeitsverzeichnis für Befehle.
    var workingDirectory: URL
    /// Wird aufgerufen, wenn nachgefragt werden muss.
    var ask: (String, String, Glyph, Bool) async -> Bool

    /// Löst einen Pfad auf. Relative Pfade hängen am Arbeitsverzeichnis,
    /// `~` wird expandiert, absolute Pfade bleiben wie sie sind.
    func resolve(path rawPath: String) -> URL {
        let expanded = (rawPath as NSString).expandingTildeInPath
        if expanded.hasPrefix("/") {
            return URL(fileURLWithPath: expanded).standardizedFileURL
        }
        return workingDirectory.appendingPathComponent(expanded).standardizedFileURL
    }

    /// Kürzt einen Pfad für die Anzeige: Home wird zu `~`.
    func displayPath(_ url: URL) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        guard url.path.hasPrefix(home) else { return url.path }
        return "~" + url.path.dropFirst(home.count)
    }

    /// Fragt — abhängig von der Stufe — nach Freigabe.
    func authorize(action: ToolAction, title: String, detail: String) async throws {
        switch (level, action) {
        case (_, .read):
            return
        case (.readOnly, _):
            throw QuarryError.permissionDenied(
                "\(title) — the level is set to “Read only”.")
        case (.allowAll, _):
            return
        case (.askOnWrite, .write):
            guard await ask(title, detail, .pencil, false) else {
                throw QuarryError.permissionDenied(title)
            }
        case (.askOnWrite, .execute):
            guard await ask(title, detail, .terminal, true) else {
                throw QuarryError.permissionDenied(title)
            }
        }
    }
}
