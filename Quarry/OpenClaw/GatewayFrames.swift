import Foundation

// MARK: - Rahmen

/// Das Gateway spricht drei Rahmenarten über eine WebSocket-Verbindung, alle
/// als JSON-Text: Anfrage, Antwort, Ereignis. Wir senden nur Anfragen, also
/// braucht die eingehende Seite bloß die anderen beiden.
nonisolated enum GatewayFrame {
    case response(id: String, ok: Bool, payload: JSONValue, fault: GatewayFault?)
    case event(name: String, payload: JSONValue)

    init?(raw: JSONValue) {
        switch raw["type"]?.stringValue {
        case "res":
            guard let id = raw["id"]?.stringValue else { return nil }
            let ok = raw["ok"]?.boolValue ?? false
            self = .response(
                id: id,
                ok: ok,
                payload: raw["payload"] ?? .object([:]),
                fault: ok ? nil : GatewayFault(raw: raw["error"]))
        case "event":
            guard let name = raw["event"]?.stringValue else { return nil }
            self = .event(name: name, payload: raw["payload"] ?? .object([:]))
        default:
            // „req“ kommt vom Gateway nicht, alles andere ist eine spätere
            // Protokollfassung — stillschweigend übergehen statt abbrechen.
            return nil
        }
    }
}

/// Ein Ereignis mit seinem Namen. Eigener Typ, weil er durch einen
/// `AsyncStream` wandert und dort ein Tupel schlecht lesbar wäre.
nonisolated struct GatewayEvent: Sendable {
    var name: String
    var payload: JSONValue

    /// Fast jedes Ereignis trägt den Sitzungsschlüssel mit — daran hängt die
    /// Zuordnung zum offenen Chat.
    var sessionKey: String? { payload["sessionKey"]?.stringValue }
}

// MARK: - Fehler

/// Ein vom Gateway abgelehnter Aufruf. Trägt den Code mit, weil sich daran
/// fehlende Berechtigungen von echten Fehlern unterscheiden lassen.
nonisolated struct GatewayFault: Error, LocalizedError {
    var code: String
    var message: String
    var retryable: Bool
    var retryAfterMilliseconds: Int?

    init(
        code: String,
        message: String,
        retryable: Bool = false,
        retryAfterMilliseconds: Int? = nil
    ) {
        self.code = code
        self.message = message
        self.retryable = retryable
        self.retryAfterMilliseconds = retryAfterMilliseconds
    }

    init?(raw: JSONValue?) {
        guard let raw else { return nil }
        code = raw["code"]?.stringValue ?? "UNKNOWN"
        message = raw["message"]?.stringValue ?? "The gateway refused the call."
        retryable = raw["retryable"]?.boolValue ?? (code == "UNAVAILABLE")
        retryAfterMilliseconds = raw["retryAfterMs"]?.intValue
            ?? raw["details"]?["retryAfterMs"]?.intValue
    }

    /// Fehlende Freigabe erkennt man nur am Text — das Gateway schickt für
    /// alles `INVALID_REQUEST`.
    var isMissingScope: Bool { message.contains("missing scope") }

    var errorDescription: String? {
        isMissingScope
            ? "OpenClaw refused the call for lack of permission: \(message)"
            : "OpenClaw: \(message)"
    }
}

/// Fehler der Verbindung selbst, unterhalb der einzelnen Aufrufe.
nonisolated enum GatewayError: LocalizedError {
    case noGatewayFound
    case noToken
    case invalidAddress(String)
    case handshakeFailed(String)
    case temporarilyUnavailable(String, retryAfterMilliseconds: Int?)
    case notConnected
    case timedOut(String)

    var shouldRetryConnection: Bool {
        switch self {
        case .temporarilyUnavailable, .notConnected, .timedOut:
            return true
        case .noGatewayFound, .noToken, .handshakeFailed, .invalidAddress:
            return false
        }
    }

    var suggestedRetryDelay: Duration? {
        guard case .temporarilyUnavailable(_, let milliseconds) = self,
              let milliseconds
        else { return nil }
        return .milliseconds(Int64(max(0, milliseconds)))
    }

    var errorDescription: String? {
        switch self {
        case .noGatewayFound:
            return "No OpenClaw configuration found at ~/.openclaw/openclaw.json."
        case .noToken:
            return "The OpenClaw configuration holds no gateway token."
        case .invalidAddress(let label):
            return "“\(label)” is not a usable gateway address — check host and port."
        case .handshakeFailed(let detail):
            return "OpenClaw refused the connection: \(detail)"
        case .temporarilyUnavailable(let detail, _):
            return "OpenClaw is still starting: \(detail)"
        case .notConnected:
            return "Not connected to OpenClaw."
        case .timedOut(let method):
            return "OpenClaw did not answer “\(method)” in time."
        }
    }
}
