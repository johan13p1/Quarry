import Foundation

// MARK: - Anbieter

/// Welche API-Sprache der Endpunkt spricht.
enum APIFlavor: String, Codable, CaseIterable, Identifiable {
    case anthropic
    case openAI

    var id: String { rawValue }

    var label: String {
        switch self {
        case .anthropic: return "Anthropic"
        case .openAI: return "OpenAI-compatible"
        }
    }

    var defaultBaseURL: String {
        switch self {
        case .anthropic: return "https://api.anthropic.com"
        case .openAI: return "https://api.openai.com/v1"
        }
    }

    var hint: String {
        switch self {
        case .anthropic:
            return "Messages API, the key goes in as x-api-key."
        case .openAI:
            return "Chat Completions API, the key goes in as a bearer token. That is what "
                + "almost everyone speaks — OpenRouter, Groq, Mistral, DeepSeek, a local "
                + "Ollama, and most things not on the list."
        }
    }
}

// MARK: - Modell-Eintrag

/// Ein Eintrag im Modell-Menü.
///
/// `name` ist die Modell-ID, die exakt so an die API geht. `displayName` ist
/// frei wählbar und nur für die Anzeige — sonst steht unten in der Leiste
/// immer eine lange Kennung.
/// Der Key liegt in der Keychain, nicht hier.
struct ModelProfile: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var name: String
    var displayName: String?
    /// Ältere Einträge kennen das Feld nicht — die waren alle Anthropic.
    var flavor: APIFlavor = .anthropic
    /// Leer heißt: Standard des Anbieters.
    var baseURL: String?
    /// Bei welchem Anbieter dieser Schlüssel gilt — siehe `Provider`.
    /// Optional, weil Einträge aus älteren Fassungen keinen kennen; die
    /// erkennt `provider` am Endpunkt wieder.
    var providerID: String?
    /// Von welchem Outpost dieses Modell stammt.
    ///
    /// Das Profil lebt nur für die aktuelle Verbindung und wird nicht
    /// gespeichert. Die stabile Kennung trennt trotzdem zwei Rechner mit
    /// demselben Modellnamen innerhalb dieser Sitzung.
    var outpostID: String?
    /// Selbst gesetzte Größe des Kontextfensters. `nil` heißt: die Annahme
    /// gilt. Optional, weil ältere Profile das Feld nicht kennen — und weil
    /// „nicht gesetzt“ etwas anderes ist als „auf den Vorgabewert gesetzt“:
    /// Ein Profil ohne eigenen Wert zieht später von selbst nach, wenn sich
    /// die Annahme ändert.
    var contextTokens: Int?

    var keychainAccount: String { "model-\(id.uuidString)" }

    var resolvedBaseURL: String {
        let trimmed = baseURL?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? flavor.defaultBaseURL : trimmed
    }

    /// Der Anbieter hinter diesem Profil, wenn er bekannt ist.
    var provider: Provider? {
        Provider.find(providerID)
            ?? Provider.matching(baseURL: resolvedBaseURL, flavor: flavor)
    }

    /// Woher die Antworten kommen — Anbietername, sonst der blanke Host.
    var providerLabel: String {
        provider?.name ?? URL(string: resolvedBaseURL)?.host ?? resolvedBaseURL
    }

    /// Kommt dieses Profil aus dem Ollama-Bereich? Das schließt einen
    /// Outpost ein: Dahinter steht dasselbe Ollama, nur auf einem anderen
    /// Rechner — für die Liste ist das kein Unterschied.
    var isOllama: Bool {
        providerID == Provider.ollamaID || providerID == Provider.outpostID
    }

    /// Steht dieses Modell auf einem anderen Rechner im Heimnetz?
    var isOutpost: Bool { providerID == Provider.outpostID }

    /// Das Zeichen vor dem Namen in den Listen. So bleibt sichtbar, ob Ollama
    /// auf diesem Mac oder hinter einem Quarry Outpost läuft.
    var glyph: Glyph {
        if isOutpost { return .outpost }
        return isOllama ? .ollama : .model
    }

    /// Kopfzeilen, die dieser Anbieter über den Schlüssel hinaus erwartet.
    /// Kommen aus der Liste, nicht aus der gespeicherten Datei — so gilt eine
    /// Korrektur am Katalog sofort auch für längst angelegte Profile.
    var extraHeaders: [String: String] { provider?.extraHeaders ?? [:] }

    /// Was in der Oberfläche steht.
    var label: String {
        if let displayName, !displayName.trimmingCharacters(in: .whitespaces).isEmpty {
            return displayName
        }
        return Self.shortLabel(for: name)
    }

    /// Die Fenstergröße, mit der gerechnet wird: die eigene, sonst die Annahme.
    var effectiveContextTokens: Int { contextTokens ?? assumedContextTokens }

    /// Ob dieser Wert geraten ist. Der Unterschied gehört in die Anzeige —
    /// eine geratene Zahl darf nicht so dastehen wie eine gewusste.
    var isContextAssumed: Bool { contextTokens == nil }

    /// Grenzen des Reglers in den Einstellungen.
    ///
    /// Oben sechs Millionen, weil ein Zug im Agent-Modus oder bei einem
    /// gesprächigen Modell schneller groß wird, als eine Vorgabe je vorwegnimmt
    /// — und weil eine Obergrenze, die man erreicht, keine ist. Unten acht
    /// Tausend: darunter liegt kein Modell mehr, das man ernsthaft benutzt.
    static let contextRange = 8_000...6_000_000

    /// Wie groß das Kontextfenster dieses Modells vermutlich ist.
    ///
    /// Vermutlich, weil es niemand sagt: Weder Anthropic noch die
    /// OpenAI-kompatiblen Modell-Listen melden die Fenstergröße mit, und eine
    /// Tabelle je einzelnem Modell veraltet mit dem nächsten Namen. Deshalb
    /// steht hier eine grobe Annahme je Familie — sie soll den Ring in der
    /// Leiste in die richtige Größenordnung bringen, nicht eine Zahl auf das
    /// Token genau treffen. Wer es genauer will, sieht am Verbrauch selbst,
    /// wo sein Modell wirklich anschlägt.
    var assumedContextTokens: Int { Self.assumedContextTokens(for: name) }

    static func assumedContextTokens(for modelID: String) -> Int {
        let id = modelID.lowercased()
        if id.contains("gemini") { return 1_000_000 }
        if id.contains("gpt-5") { return 400_000 }
        if id.contains("claude") || id.contains("opus")
            || id.contains("sonnet") || id.contains("haiku") { return 200_000 }
        // Der Rest — GPT-4-Familie, offene Modelle, lokale Endpunkte — liegt
        // ganz überwiegend hier. Zu klein geschätzt ist dabei das kleinere
        // Übel: Der Ring warnt dann zu früh statt zu spät.
        return 128_000
    }

    /// Kürzt eine Modell-ID zu etwas Lesbarem:
    /// claude-opus-5 → Opus 5, z-ai/glm-5.2 → GLM 5.2.
    static func shortLabel(for modelID: String) -> String {
        var rest = modelID
        // Anbieter-Präfix wie „z-ai/“ abschneiden.
        if let slash = rest.lastIndex(of: "/") {
            rest = String(rest[rest.index(after: slash)...])
        }
        if rest.hasPrefix("claude-") { rest.removeFirst("claude-".count) }

        let parts = rest.split(whereSeparator: { $0 == "-" || $0 == "_" }).map(String.init)
        guard let first = parts.first, !first.isEmpty else { return modelID }
        // Kurze Wörter sind meist Abkürzungen: glm → GLM, opus → Opus.
        let head = first.count <= 3
            ? first.uppercased()
            : first.prefix(1).uppercased() + first.dropFirst()
        let numbers = parts.dropFirst().filter { $0.first?.isNumber == true }
        return numbers.isEmpty ? head : head + " " + numbers.joined(separator: ".")
    }
}

// MARK: - Berechtigungen

enum PermissionLevel: String, Codable, CaseIterable, Identifiable {
    case readOnly
    case askOnWrite
    case allowAll

    var id: String { rawValue }

    var label: String {
        switch self {
        case .readOnly: return "Read only"
        case .askOnWrite: return "Ask before changes"
        case .allowAll: return "Allow everything"
        }
    }

    var glyph: Glyph {
        switch self {
        case .readOnly: return .eye
        case .askOnWrite: return .hand
        case .allowAll: return .bolt
        }
    }

    var explanation: String {
        switch self {
        case .readOnly:
            return "Reading is allowed. Writes and commands are refused."
        case .askOnWrite:
            return "Reading goes through. Writes and commands ask first."
        case .allowAll:
            return "Everything runs without asking."
        }
    }
}

// MARK: - Nachrichten

enum MessageRole: String, Codable, Hashable {
    case user
    case assistant
}

/// Eine Datei, die direkt an einer sichtbaren Chatnachricht hängt.
///
/// Das Gateway bekommt für OpenClaw eigene Attachment-Blöcke. Diese kleine
/// Darstellungsschicht hält zusätzlich die Daten für die Oberfläche fest,
/// damit ein gerade gesendetes Bild nicht beim nächsten Verlaufs-Reload zu
/// einem bloßen Dateinamen schrumpft.
struct MessageAttachment: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var fileName: String
    var mimeType: String
    var data: Data

    var isImage: Bool { mimeType.hasPrefix("image/") }
}

/// Eine Nachricht im Verlauf.
///
/// `content` hält die Blocks roh, exakt so wie sie über die Leitung kamen —
/// das ist Voraussetzung dafür, dass Thinking-Signaturen beim Zurückschicken
/// gültig bleiben.
struct ChatMessage: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var role: MessageRole
    var content: [JSONValue]
    var date: Date = Date()
    /// Wie lange der Zug gedauert hat, der mit dieser Nachricht endete,
    /// und was er an Token gekostet hat.
    /// Bewusst optional: `Codable` füllt fehlende Schlüssel nicht mit dem
    /// Standardwert, ein neues Pflichtfeld würde alte Verläufe unlesbar machen.
    var duration: TimeInterval?
    var tokens: Int?
    /// Lokale, sichtbare Anhangsdaten. Optional, damit gespeicherte Verläufe
    /// aus älteren App-Versionen weiterhin ohne Migration lesbar bleiben.
    var attachments: [MessageAttachment]?

    var displayAttachments: [MessageAttachment] { attachments ?? [] }

    /// Für die Darstellung aufbereitete Sicht auf `content`.
    var displayBlocks: [DisplayBlock] {
        content.enumerated().compactMap { DisplayBlock(index: $0.offset, raw: $0.element) }
    }

    /// Reiner Text der Nachricht — für Titel und Vorschau.
    var plainText: String {
        displayBlocks.compactMap {
            if case .text(let t) = $0.kind { return t }
            return nil
        }.joined(separator: "\n")
    }

    static func userText(
        _ text: String,
        id: UUID = UUID(),
        attachments: [MessageAttachment] = []
    ) -> ChatMessage {
        ChatMessage(
            id: id,
            role: .user,
            content: [.object(["type": .string("text"), "text": .string(text)])],
            attachments: attachments.isEmpty ? nil : attachments)
    }
}

/// Darstellungsprojektion eines Content-Blocks.
struct DisplayBlock: Identifiable, Hashable {
    enum Kind: Hashable {
        case text(String)
        case thinking(String)
        case toolUse(id: String, name: String, input: JSONValue)
        case toolResult(toolUseID: String, text: String, isError: Bool)
        case other(String)
    }

    var index: Int
    var kind: Kind

    var id: Int { index }

    init?(index: Int, raw: JSONValue) {
        guard let type = raw["type"]?.stringValue else { return nil }
        self.index = index
        switch type {
        case "text":
            kind = .text(raw["text"]?.stringValue ?? "")
        case "thinking":
            kind = .thinking(raw["thinking"]?.stringValue ?? "")
        case "tool_use":
            kind = .toolUse(
                id: raw["id"]?.stringValue ?? "",
                name: raw["name"]?.stringValue ?? "",
                input: raw["input"] ?? .object([:]))
        case "tool_result":
            kind = .toolResult(
                toolUseID: raw["tool_use_id"]?.stringValue ?? "",
                text: DisplayBlock.flattenResultContent(raw["content"]),
                isError: raw["is_error"]?.boolValue ?? false)
        default:
            kind = .other(type)
        }
    }

    private static func flattenResultContent(_ value: JSONValue?) -> String {
        guard let value else { return "" }
        if let s = value.stringValue { return s }
        if let blocks = value.arrayValue {
            return blocks.compactMap { $0["text"]?.stringValue }.joined(separator: "\n")
        }
        return value.compactDescription
    }
}

// MARK: - Projekt

/// Klammer um mehrere Chats. Der Ordner ist optional und dient nur als
/// Arbeitsverzeichnis — er begrenzt nichts.
struct Project: Identifiable, Codable, Hashable {
    /// `nonisolated`, weil der Wert als Standardargument von `newProject`
    /// ausserhalb des Main-Actors ausgewertet wird.
    nonisolated static let defaultName = "New Project"

    var id: UUID = UUID()
    var name: String
    var folderPath: String?
    var isExpanded: Bool = true
    var createdAt: Date = Date()

    var folderURL: URL? {
        folderPath.map { URL(fileURLWithPath: $0) }
    }

    var folderLabel: String {
        folderURL?.lastPathComponent ?? "No folder"
    }
}

// MARK: - Konversation

struct Conversation: Identifiable, Codable, Hashable {
    static let defaultTitle = "New Chat"

    /// Titel, die die App selbst vergeben hat und darum überschreiben darf.
    /// Der deutsche Eintrag steht hier, damit Verläufe aus der alten Fassung
    /// nach der ersten Nachricht trotzdem noch einen Namen bekommen.
    private static let autoTitles: Set<String> = [defaultTitle, "Neuer Chat"]

    var id: UUID = UUID()
    var title: String = defaultTitle
    var messages: [ChatMessage] = []
    var createdAt: Date = Date()
    var updatedAt: Date = Date()
    /// Zuletzt in dieser Konversation benutztes Modell.
    var modelID: UUID?
    /// Projekt, unter dem dieser Chat in der Seitenleiste hängt.
    var projectID: UUID?
    /// Eigene Berechtigung dieses Chats. Optional für Verläufe aus älteren
    /// Fassungen — sie erben beim Laden die bislang globale Stufe.
    var permissionLevel: PermissionLevel?
    /// Agent-Modus gilt je Chat. Optional aus demselben Grund wie oben.
    var agentModeEnabled: Bool?
    /// Wie groß der Prompt der letzten Anfrage war — also das, was in diesem
    /// Chat gerade im Kontextfenster liegt.
    ///
    /// Niemand meldet diese Zahl von außen: Beim lokalen Agenten ist Quarry
    /// selbst der Absender, und nur wer verschickt hat, weiß, wie viel es war.
    /// `AgentLoop` schreibt sie nach jeder Runde her, damit der Ring in der
    /// Leiste sie auch nach einem Neustart noch kennt. Optional, weil ältere
    /// Verläufe sie nicht haben — dort steht der Ring auf leer, bis die
    /// nächste Antwort kommt.
    var promptTokens: Int?

    var previewText: String {
        messages.last(where: { !$0.plainText.isEmpty })?.plainText
            .replacingOccurrences(of: "\n", with: " ") ?? "No messages yet"
    }

    /// Titel aus der ersten Nutzernachricht ableiten. Ein selbst vergebener
    /// Name bleibt stehen.
    mutating func retitleIfNeeded() {
        guard Self.autoTitles.contains(title),
              let first = messages.first(where: { $0.role == .user })?.plainText,
              !first.isEmpty else { return }
        let trimmed = first.trimmingCharacters(in: .whitespacesAndNewlines)
        let oneLine = trimmed.replacingOccurrences(of: "\n", with: " ")
        title = oneLine.count > 48 ? String(oneLine.prefix(48)) + "…" : oneLine
    }

    /// Die wirksame Berechtigung: die des Chats, oder — bei Verläufen aus
    /// älteren Fassungen, die das Feld noch nicht kennen — die bislang
    /// globale Stufe als Erbe.
    var resolvedPermissionLevel: PermissionLevel {
        permissionLevel ?? .askOnWrite
    }

    /// Der im Chat wirksame Agent-Modus, für alte Verläufe `false`.
    var resolvedAgentMode: Bool {
        agentModeEnabled ?? false
    }
}
