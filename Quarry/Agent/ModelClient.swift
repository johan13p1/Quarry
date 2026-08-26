import Foundation

/// Ergebnis eines Modellzugs — immer in Anthropic-Blockform, egal welcher
/// Endpunkt geantwortet hat. Dadurch bleiben Schleife, Werkzeuge und Verlauf
/// von der API-Sprache unberührt.
struct AssistantTurn {
    /// Content-Blocks roh, unverändert für den Rückweg.
    var content: [JSONValue]
    var stopReason: String?
    var inputTokens: Int = 0
    var outputTokens: Int = 0

    var toolUses: [(id: String, name: String, input: JSONValue)] {
        content.compactMap { block in
            guard block["type"]?.stringValue == "tool_use",
                  let id = block["id"]?.stringValue,
                  let name = block["name"]?.stringValue
            else { return nil }
            return (id, name, block["input"] ?? .object([:]))
        }
    }
}

/// Was ein Anbieter können muss.
@MainActor
protocol ModelClient {
    func streamTurn(
        system: String,
        messages: [ChatMessage],
        onUpdate: ([JSONValue]) -> Void,
        onUsage: (Int, Int) -> Void
    ) async throws -> AssistantTurn
}

enum ModelClientFactory {
    @MainActor
    static func make(
        for profile: ModelProfile, apiKey: String, tools: [JSONValue]
    ) -> ModelClient {
        switch profile.flavor {
        case .anthropic:
            return AnthropicClient(
                apiKey: apiKey, model: profile.name,
                baseURL: profile.resolvedBaseURL, tools: tools,
                extraHeaders: profile.extraHeaders)
        case .openAI:
            return OpenAIClient(
                apiKey: apiKey, model: profile.name,
                baseURL: profile.resolvedBaseURL, tools: tools,
                extraHeaders: profile.extraHeaders)
        }
    }
}

// MARK: - Wiederholung

/// Anbieter drosseln, und im Agent-Modus laufen mehrere Läufe nebeneinander.
/// Ein 429 ist dort der Normalfall und kein Grund, den ganzen Zug abzubrechen.
enum Backoff {
    static let maxAttempts = 4

    /// Wiederholbar sind Drosselung und Serverseitiges. Ein 400 oder 401 ändert
    /// sich beim zweiten Versuch nicht.
    static func isTransient(status: Int) -> Bool {
        status == 429 || status == 408 || status >= 500
    }

    /// Verdopplung ab einer Sekunde, mit Streuung — sonst laufen mehrere
    /// Agents nach dem Warten wieder im Gleichschritt gegen dieselbe Grenze.
    /// `Retry-After` des Anbieters hat Vorrang.
    static func delay(attempt: Int, retryAfter: String?) -> Duration {
        if let retryAfter, let seconds = Double(retryAfter.trimmingCharacters(in: .whitespaces)) {
            return .seconds(min(30, max(1, seconds)))
        }
        let base = pow(2.0, Double(attempt))
        return .seconds(min(20, base + Double.random(in: 0...0.75)))
    }
}

// MARK: - Gemeinsame Helfer

extension URLRequest {
    /// Kopfzeilen des Anbieters anhängen. Läuft nach den festen Feldern und
    /// darf sie überschreiben: wer einen Endpunkt vor einen Proxy hängt,
    /// braucht manchmal genau das.
    mutating func apply(extraHeaders: [String: String]) {
        for (field, value) in extraHeaders {
            setValue(value, forHTTPHeaderField: field)
        }
    }
}

enum SSE {
    /// Zieht die Nutzlast aus einer `data:`-Zeile. `nil` heißt: überspringen.
    static func payload(of line: String) -> String? {
        guard line.hasPrefix("data:") else { return nil }
        let body = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        guard !body.isEmpty, body != "[DONE]" else { return nil }
        return body
    }

    /// Zieht eine brauchbare Fehlermeldung aus einem Fehlerkörper.
    static func errorMessage(from raw: String) -> String {
        guard let value = try? JSONValue.from(jsonString: raw) else {
            return raw.isEmpty ? "(no response)" : raw
        }
        // Anthropic: {error:{message}}, OpenAI: {error:{message}} oder {detail}
        if let message = value["error"]?["message"]?.stringValue { return message }
        if let message = value["error"]?.stringValue { return message }
        if let detail = value["detail"]?.stringValue { return detail }
        if let message = value["message"]?.stringValue { return message }
        return raw
    }
}
