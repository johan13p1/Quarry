import CryptoKit
import Foundation

// MARK: - Sitzung

/// Eine Sitzung des Gateways. OpenClaw führt jeden Kanal als eigene Sitzung —
/// Telegram-Verlauf, Web-Oberfläche und dieser Client landen alle in derselben
/// Liste, unterschieden nur durch ihren Schlüssel.
nonisolated struct OpenClawSession: Identifiable, Hashable, Sendable {
    var key: String
    var sessionID: String?
    var displayName: String
    /// Über welchen Kanal die Sitzung läuft: `telegram`, `dashboard`, `main` …
    var surface: String?
    var updatedAt: Date
    var status: String?
    var inputTokens: Int?
    var outputTokens: Int?
    var totalTokens: Int?
    /// `false` bedeutet: OpenClaw konnte nur einen älteren Näherungswert
    /// liefern. Der Wert ist weiterhin nützlich, darf aber nicht exakt wirken.
    var totalTokensFresh: Bool?
    var contextTokens: Int?
    var estimatedCostUSD: Double?
    var modelProvider: String?
    var model: String?
    /// Eine explizite Auswahl bleibt im Gateway getrennt vom aktuell
    /// ausgeführten Modell erhalten. Nicht jede `sessions.list`-Antwort
    /// liefert sie mit; die Darstellung fällt deshalb auf `model` zurück.
    var modelOverride: String?
    var providerOverride: String?
    var thinkingLevel: String?
    var thinkingLevels: [OpenClawThinkingLevel]
    var thinkingDefault: String?

    var id: String { key }

    var isRunning: Bool { status == "running" || status == "started" }

    /// Von Quarry selbst angelegte Sitzungen tragen diesen Stempel im
    /// Schlüssel — daran erkennt die Leiste die eigenen Chats.
    static let ownPrefix = "quarry"

    var isOwn: Bool { key.contains(":\(Self.ownPrefix)-") }

    init?(raw: JSONValue) {
        guard let key = raw["key"]?.stringValue else { return nil }
        self.key = key
        sessionID = raw["sessionId"]?.stringValue
        displayName = raw["displayName"]?.stringValue ?? key
        surface = raw["origin"]?["surface"]?.stringValue ?? raw["origin"]?["provider"]?.stringValue
        let millis = raw["updatedAt"]?.intValue ?? 0
        updatedAt = Date(timeIntervalSince1970: Double(millis) / 1000)
        status = raw["status"]?.stringValue
        inputTokens = raw["inputTokens"]?.intValue
        outputTokens = raw["outputTokens"]?.intValue
        totalTokens = raw["totalTokens"]?.intValue
        totalTokensFresh = raw["totalTokensFresh"]?.boolValue
        contextTokens = raw["contextTokens"]?.intValue
        modelProvider = raw["modelProvider"]?.stringValue
        model = raw["model"]?.stringValue
        modelOverride = raw["modelOverride"]?.stringValue
            ?? raw["modelOverride"]?["value"]?.stringValue
        providerOverride = raw["providerOverride"]?.stringValue
            ?? raw["providerOverride"]?["value"]?.stringValue
        thinkingLevel = raw["thinkingLevel"]?.stringValue
        thinkingLevels = (raw["thinkingLevels"]?.arrayValue ?? [])
            .compactMap(OpenClawThinkingLevel.init(raw:))
        thinkingDefault = raw["thinkingDefault"]?.stringValue
        estimatedCostUSD = raw["estimatedCostUsd"].flatMap {
            if case .double(let d) = $0 { return d }
            if case .int(let i) = $0 { return Double(i) }
            return nil
        }
    }

    /// Kurzer Name für die Leiste. Die Schlüssel sind maschinenlesbar lang.
    var shortLabel: String {
        if isOwn { return displayName.isEmpty ? "Quarry chat" : displayName }
        if let surface, !surface.isEmpty {
            return surface.prefix(1).uppercased() + surface.dropFirst()
        }
        return displayName
    }

    /// Das Format, das `sessions.patch` und `models.list` verwenden:
    /// `anbieter/modell`. Ältere Gateways liefern in der Sitzung teilweise
    /// nur den Modellteil, deshalb wird der Anbieter behutsam ergänzt.
    var modelReference: String? {
        let selectedModel = modelOverride ?? model
        guard let selectedModel, !selectedModel.isEmpty else { return nil }
        if selectedModel.contains("/") { return selectedModel }
        let provider = providerOverride ?? modelProvider
        guard let provider, !provider.isEmpty else { return selectedModel }
        return "\(provider)/\(selectedModel)"
    }
}

// MARK: - Modellkatalog

/// Ein Modell, das der verbundene OpenClaw-Gateway für diese Runtime
/// freigibt. Die Liste kommt bewusst vom Gateway statt aus einer festen
/// Quarry-Liste: verfügbare Anbieter und Modellnamen sind installations- und
/// zugangsspezifisch.
nonisolated struct OpenClawModel: Identifiable, Hashable, Sendable {
    /// Vollständige Referenz, etwa `openai/gpt-5.6-sol`.
    var id: String
    var label: String
    var contextTokens: Int?
    var isAvailable: Bool

    init?(raw: JSONValue) {
        guard let rawID = raw["key"]?.stringValue
            ?? raw["id"]?.stringValue
            ?? raw["model"]?.stringValue,
              !rawID.isEmpty
        else { return nil }

        // Der RPC liefert meistens `provider` + nackte `id`, die
        // Sitzungs-API dagegen oft schon `provider/model`. Für `sessions.patch`
        // bewahren wir stets die eindeutige vollständige Referenz.
        let provider = raw["provider"]?.stringValue
        if rawID.contains("/") {
            self.id = rawID
        } else if let provider, !provider.isEmpty {
            self.id = "\(provider)/\(rawID)"
        } else {
            self.id = rawID
        }
        label = raw["name"]?.stringValue ?? raw["label"]?.stringValue ?? rawID
        contextTokens = raw["contextWindow"]?.intValue ?? raw["contextTokens"]?.intValue
        isAvailable = raw["available"]?.boolValue ?? true
    }

    /// Vergleicht sowohl vollständige Referenzen als auch die Kurzform, die
    /// manche Gateway-Versionen in `sessions.list` zurückgeben.
    func matches(reference: String?) -> Bool {
        OpenClawModelReference.matches(id, reference)
    }
}

/// Gateway-Antworten verwenden je nach Methode entweder `anbieter/modell` oder
/// nur `modell`. Diese kleine Normalisierung hält die UI unabhängig davon.
enum OpenClawModelReference {
    nonisolated static func matches(_ lhs: String?, _ rhs: String?) -> Bool {
        guard let lhs, !lhs.isEmpty, let rhs, !rhs.isEmpty else { return false }
        if lhs.caseInsensitiveCompare(rhs) == .orderedSame { return true }
        let leftModel = String(lhs.split(separator: "/").last ?? "")
        let rightModel = String(rhs.split(separator: "/").last ?? "")
        return leftModel.caseInsensitiveCompare(rightModel) == .orderedSame
    }
}

/// Eine vom Gateway für das konkrete Sitzungsmodell freigegebene Denkstufe.
/// Diese Liste ist modell- und runtimeabhängig und darf deshalb nicht in der
/// Oberfläche hart codiert werden.
nonisolated struct OpenClawThinkingLevel: Identifiable, Hashable, Sendable {
    var id: String
    var label: String

    init?(raw: JSONValue) {
        guard let id = raw["id"]?.stringValue, !id.isEmpty else { return nil }
        self.id = id
        label = raw["label"]?.stringValue ?? id
    }
}

// MARK: - Anhänge

/// Eine lokal ausgewählte Datei in dem Format, das `chat.send` erwartet.
/// Quarry hält die Binärdaten nur bis zum Versand im Speicher; OpenClaw
/// entscheidet anschließend, ob ein Bild direkt ans Modell geht oder eine
/// Dokumentdatei in dessen Arbeitsbereich abgelegt wird.
nonisolated struct OpenClawAttachment: Identifiable, Hashable, Sendable {
    let id: UUID
    let fileName: String
    let mimeType: String
    let data: Data

    init(id: UUID = UUID(), fileName: String, mimeType: String, data: Data) {
        self.id = id
        self.fileName = fileName
        self.mimeType = mimeType
        self.data = data
    }

    var isImage: Bool { mimeType.hasPrefix("image/") }

    /// Die Variante für die Darstellung im Quarry-Verlauf. Die Daten bleiben
    /// damit an der gerade gesendeten Nachricht, auch wenn `chat.history` vom
    /// Gateway nur den Textteil der Nutzernachricht zurückliefert.
    var messageAttachment: MessageAttachment {
        MessageAttachment(id: id, fileName: fileName, mimeType: mimeType, data: data)
    }

    var gatewayValue: JSONValue {
        .object([
            "type": .string(isImage ? "image" : "file"),
            "mimeType": .string(mimeType),
            "fileName": .string(fileName),
            "content": .string(data.base64EncodedString()),
        ])
    }
}

// MARK: - Kontext und Verbrauch

/// Was im Kontextfenster einer Sitzung liegt — und was sie insgesamt
/// gekostet hat.
///
/// Beides steckt im selben Ort, wird aber gern verwechselt: `sessions.list`
/// meldet als `totalTokens` **nicht** die Summe des Verbrauchs, sondern den
/// Prompt des letzten Zuges — also genau das, was gerade im Fenster liegt.
/// An zwei echten Sitzungen nachgerechnet: `input + cacheRead + cacheWrite`
/// des letzten Zuges ergibt exakt diesen Wert, während die Summe aller Züge
/// beinahe doppelt so hoch liegt. Der Kreis in der Leiste zeigt deshalb den
/// Füllstand des Fensters, und der Verbrauch steht daneben als eigene Zahl.
nonisolated struct OpenClawContextUsage: Equatable, Sendable {
    /// Der letzte Zug — er bestimmt, wie voll das Fenster ist.
    var cacheReadTokens = 0
    var freshInputTokens = 0
    var cacheWriteTokens = 0
    var lastOutputTokens = 0

    /// Über alle Züge summiert — was tatsächlich abgerechnet wurde.
    var spentCacheReadTokens = 0
    var spentInputTokens = 0
    var spentOutputTokens = 0
    var turns = 0

    /// Was beim nächsten Aufruf als Prompt hinausgeht: der belegte Kontext.
    /// Deckt sich mit `totalTokens` aus `sessions.list`.
    var promptTokens: Int { cacheReadTokens + freshInputTokens + cacheWriteTokens }

    /// Frisch gelesen — alles, was nicht aus dem Zwischenspeicher kam.
    var freshTokens: Int { freshInputTokens + cacheWriteTokens }

    var spentTokens: Int { spentCacheReadTokens + spentInputTokens + spentOutputTokens }

    var hasNumbers: Bool { promptTokens > 0 || spentTokens > 0 }
}

// MARK: - Verlauf

/// Übersetzt OpenClaws Verlauf in Quarrys eigene Nachrichtenform.
///
/// Beide beschreiben dasselbe, nur anders benannt: OpenClaw schreibt
/// `toolCall`, die Messages-API `tool_use`, und Werkzeugergebnisse stehen dort
/// als eigene Rolle statt als Block in einer Nutzernachricht. Wer hier
/// übersetzt, bekommt die gesamte bestehende Verlaufsdarstellung geschenkt —
/// Gruppierung, Farben, Werkzeugzeilen — statt sie ein zweites Mal zu bauen.
nonisolated enum OpenClawTranscript {

    /// Zieht Kontextstand und Verbrauch aus demselben Verlauf, den auch
    /// `messages(from:)` liest.
    ///
    /// Kein eigener Aufruf ans Gateway: `chat.history` liegt beim Öffnen und
    /// nach jedem Zug ohnehin vor, und Zahlen für einen Zug schreibt die
    /// Runtime erst, wenn er abgeschlossen ist — Einträge ohne Zahlen sind
    /// deshalb keine Lücke, sondern Zwischenschritte desselben Zuges.
    static func usage(from payload: JSONValue) -> OpenClawContextUsage {
        var result = OpenClawContextUsage()
        guard let raw = payload["messages"]?.arrayValue else { return result }

        for entry in raw {
            guard let usage = entry["usage"] else { continue }
            let input = usage["input"]?.intValue ?? 0
            let cacheRead = usage["cacheRead"]?.intValue ?? 0
            let cacheWrite = usage["cacheWrite"]?.intValue ?? 0
            let output = usage["output"]?.intValue ?? 0
            guard input > 0 || cacheRead > 0 || cacheWrite > 0 || output > 0 else { continue }

            result.spentCacheReadTokens += cacheRead
            result.spentInputTokens += input + cacheWrite
            result.spentOutputTokens += output
            result.turns += 1

            // Der jüngste Zug mit Zahlen ist der Stand des Fensters.
            result.cacheReadTokens = cacheRead
            result.freshInputTokens = input
            result.cacheWriteTokens = cacheWrite
            result.lastOutputTokens = output
        }
        return result
    }

    static func messages(from payload: JSONValue) -> [ChatMessage] {
        guard let raw = payload["messages"]?.arrayValue else { return [] }

        var result: [ChatMessage] = []
        /// Wann der laufende Zug angefangen hat — das ist die letzte Frage
        /// des Nutzers. OpenClaw schreibt keine Dauer in den Verlauf, also
        /// wird sie aus den Zeitstempeln gebildet.
        var turnStarted: Date?
        /// Token sammeln sich über alle Antworten eines Zuges an, nicht nur
        /// über die letzte.
        var turnTokens = 0

        for (index, entry) in raw.enumerated() {
            guard var message = message(from: entry, index: index) else { continue }
            let role = entry["role"]?.stringValue ?? ""

            if role == "user", entry["toolCallId"] == nil {
                turnStarted = message.date
                turnTokens = 0
            }

            if role == "assistant" {
                let usage = entry["usage"]
                turnTokens += usage?["totalTokens"]?.intValue
                    ?? ((usage?["input"]?.intValue ?? 0) + (usage?["output"]?.intValue ?? 0))

                // Ein Zug endet mit der Antwort, die kein Werkzeug mehr ruft.
                // Genau daran hängt im Verlauf die Fusszeile mit Dauer und
                // Verbrauch — ohne sie fehlten OpenClaw-Chats beide Angaben.
                let stop = entry["stopReason"]?.stringValue ?? ""
                if stop != "toolUse", stop != "toolCalls" {
                    if let started = turnStarted {
                        message.duration = max(0, message.date.timeIntervalSince(started))
                    }
                    if turnTokens > 0 { message.tokens = turnTokens }
                    turnTokens = 0
                }
            }

            result.append(message)
        }
        return result
    }

    private static func message(from raw: JSONValue, index: Int) -> ChatMessage? {
        let role = raw["role"]?.stringValue ?? ""
        let date = timestamp(raw["timestamp"])
        let id = identity(of: raw, index: index)

        switch role {
        case "user":
            let blocks = textBlocks(raw["content"])
            guard !blocks.isEmpty else { return nil }
            return ChatMessage(id: id, role: .user, content: blocks, date: date)

        case "assistant":
            let blocks = assistantBlocks(raw["content"])
            guard !blocks.isEmpty else { return nil }
            return ChatMessage(id: id, role: .assistant, content: blocks, date: date)

        case "toolResult":
            // Ergebnisse hängen im Verlauf an ihrem Aufruf und werden nicht
            // für sich gezeichnet. Quarry erwartet sie als Nutzernachricht.
            guard let callID = raw["toolCallId"]?.stringValue else { return nil }
            let block: JSONValue = .object([
                "type": .string("tool_result"),
                "tool_use_id": .string(callID),
                "content": .string(resultText(raw["content"]) ?? ""),
                "is_error": .bool(raw["isError"]?.boolValue ?? false),
            ])
            return ChatMessage(id: id, role: .user, content: [block], date: date)

        default:
            return nil
        }
    }

    /// Ein Textblock — oder mehrere, falls der Inhalt schon zerlegt ankam.
    private static func textBlocks(_ content: JSONValue?) -> [JSONValue] {
        guard let content else { return [] }
        if let text = content.stringValue {
            return text.isEmpty ? [] : [.object(["type": .string("text"), "text": .string(text)])]
        }
        guard let blocks = content.arrayValue else { return [] }
        return blocks.compactMap { block in
            guard block["type"]?.stringValue == "text",
                  let text = block["text"]?.stringValue, !text.isEmpty
            else { return nil }
            return .object(["type": .string("text"), "text": .string(text)])
        }
    }

    private static func assistantBlocks(_ content: JSONValue?) -> [JSONValue] {
        guard let content else { return [] }
        if let text = content.stringValue {
            return text.isEmpty ? [] : [.object(["type": .string("text"), "text": .string(text)])]
        }
        guard let blocks = content.arrayValue else { return [] }

        return blocks.compactMap { block -> JSONValue? in
            switch block["type"]?.stringValue {
            case "text":
                guard let text = block["text"]?.stringValue, !text.isEmpty else { return nil }
                return .object(["type": .string("text"), "text": .string(text)])

            case "reasoning", "thinking":
                let text = block["text"]?.stringValue ?? block["thinking"]?.stringValue ?? ""
                guard !text.isEmpty else { return nil }
                return .object(["type": .string("thinking"), "thinking": .string(text)])

            case "toolCall":
                guard let id = block["id"]?.stringValue else { return nil }
                return .object([
                    "type": .string("tool_use"),
                    "id": .string(id),
                    "name": .string(block["name"]?.stringValue ?? "tool"),
                    "input": block["arguments"] ?? block["input"] ?? .object([:]),
                ])

            case "toolResult":
                // Kommt gelegentlich schon im Block der Antwort mit.
                let id = block["toolCallId"]?.stringValue ?? block["id"]?.stringValue ?? ""
                guard !id.isEmpty else { return nil }
                return .object([
                    "type": .string("tool_result"),
                    "tool_use_id": .string(id),
                    "content": .string(
                        block["text"]?.stringValue ?? resultText(block["content"]) ?? ""),
                    "is_error": .bool(block["isError"]?.boolValue ?? false),
                ])

            default:
                return nil
            }
        }
    }

    private static func resultText(_ value: JSONValue?) -> String? {
        guard let value else { return nil }
        if let text = value.stringValue { return text }
        if let blocks = value.arrayValue {
            let parts = blocks.compactMap {
                $0["text"]?.stringValue ?? $0.stringValue
            }
            return parts.isEmpty ? value.compactDescription : parts.joined(separator: "\n")
        }
        return value.compactDescription
    }

    private static func timestamp(_ value: JSONValue?) -> Date {
        guard let millis = value?.intValue else { return Date() }
        return Date(timeIntervalSince1970: Double(millis) / 1000)
    }

    /// Immer dieselbe Kennung für dieselbe Nachricht.
    ///
    /// Bei jedem Nachladen frische UUIDs zu vergeben hieße: SwiftUI hält jede
    /// Zeile für neu, zeichnet den ganzen Verlauf noch einmal und springt mit
    /// der Bildlaufposition. Deshalb leiten wir die Kennung aus dem ab, was
    /// die Nachricht ausmacht.
    private static func identity(of raw: JSONValue, index: Int) -> UUID {
        let stamp = raw["__openclaw"]?["id"]?.stringValue
            ?? raw["idempotencyKey"]?.stringValue
            ?? "\(index)-\(raw["timestamp"]?.intValue ?? 0)-\(raw["role"]?.stringValue ?? "")"
        return UUID(stableFrom: stamp)
    }
}

extension UUID {
    /// Baut eine feste Kennung aus einer Zeichenkette.
    init(stableFrom text: String) {
        var digest = SHA256.hash(data: Data(text.utf8)).makeIterator()
        var bytes = [UInt8]()
        for _ in 0..<16 { bytes.append(digest.next() ?? 0) }
        self = UUID(uuid: (
            bytes[0], bytes[1], bytes[2], bytes[3],
            bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11],
            bytes[12], bytes[13], bytes[14], bytes[15]))
    }
}

// MARK: - ClawHub

/// Ein Eintrag aus dem Store.
nonisolated struct ClawHubSkill: Identifiable, Hashable, Sendable, Codable {
    var id: String
    var slug: String
    var displayName: String
    var summary: String
    var owner: String
    var downloads: Int
    var stars: Int
    /// Womit `skills.install` diesen Eintrag holt — „steipete/weather“.
    var reference: String
    var categories: [String]
    var icon: String?

    init?(raw: JSONValue) {
        guard let id = raw["id"]?.stringValue else { return nil }
        let skill = raw["native"]?["skill"]
        self.id = id
        slug = skill?["slug"]?.stringValue ?? ""
        displayName = raw["displayName"]?.stringValue ?? slug
        summary = skill?["description"]?.stringValue
            ?? skill?["summary"]?.stringValue
            ?? raw["description"]?.stringValue ?? ""
        owner = raw["native"]?["ownerHandle"]?.stringValue ?? ""
        downloads = raw["downloads"]?.intValue ?? 0
        stars = skill?["stats"]?["stars"]?.intValue ?? 0
        reference = raw["install"]?["reference"]?.stringValue
            ?? (owner.isEmpty ? slug : "\(owner)/\(slug)")
        categories = skill?["categories"]?.arrayValue?.compactMap(\.stringValue) ?? []
        icon = raw["icon"]?.stringValue
    }
}

/// Ein auf diesem Rechner vorhandener Skill, so wie `skills.status` ihn meldet.
nonisolated struct InstalledSkill: Identifiable, Hashable, Sendable {
    var name: String
    var summary: String
    var source: String
    var bundled: Bool
    var disabled: Bool
    var eligible: Bool
    var emoji: String?
    /// Was fehlt, damit er laufen könnte — Programme, Umgebungsvariablen.
    var missing: [String]

    var id: String { name }

    init?(raw: JSONValue) {
        guard let name = raw["name"]?.stringValue else { return nil }
        self.name = name
        summary = raw["description"]?.stringValue ?? ""
        source = raw["source"]?.stringValue ?? ""
        bundled = raw["bundled"]?.boolValue ?? false
        disabled = raw["disabled"]?.boolValue ?? false
        eligible = raw["eligible"]?.boolValue ?? false
        emoji = raw["emoji"]?.stringValue

        let gaps = raw["missing"]
        let bins = gaps?["bins"]?.arrayValue?.compactMap(\.stringValue) ?? []
        let env = gaps?["env"]?.arrayValue?.compactMap(\.stringValue) ?? []
        missing = bins + env
    }

    /// Aus dem Store geholte Skills lassen sich entfernen, mitgelieferte nicht.
    var isRemovable: Bool { !bundled && source != "openclaw-bundled" }
}
