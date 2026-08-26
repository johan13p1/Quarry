import Foundation

/// Woher Quarry weiß, wo das Gateway steht und womit es sich ausweist.
///
/// Standardweg ist Selbstfinden: OpenClaw legt Port und Token in
/// `~/.openclaw/openclaw.json` ab, und wer die Datei lesen darf, darf das
/// Gateway ohnehin bedienen. Das erspart dem Nutzer, ein Geheimnis von Hand
/// zwischen zwei Programmen zu tragen. Wer ein entferntes Gateway anspricht,
/// trägt die Werte selbst ein — die stehen dann in Quarrys eigener Ablage,
/// der Token in der Keychain.
nonisolated struct OpenClawConfig: Equatable, Sendable {
    var host: String
    var port: Int
    var token: String
    /// Wurde das hier gefunden oder eingetragen? Steht nur in der Oberfläche.
    var discovered: Bool

    /// `nil`, wenn aus dem Eingetragenen keine Adresse wird.
    ///
    /// Hier stand ein Ausrufezeichen. Das Feld „Host“ nimmt aber jede
    /// Zeichenkette an, und ein Leerzeichen darin — „mein server“ — ergibt
    /// keine gültige URL: Die App stürzte beim nächsten Verbindungsversuch
    /// ab, statt zu sagen, was mit der Adresse nicht stimmt.
    var url: URL? {
        // Nur Loopback bleibt unverschlüsselt: über die Leitung gehört ein
        // Token nicht im Klartext.
        let scheme = OpenClawConfig.isLoopback(host) ? "ws" : "wss"
        return URL(string: "\(scheme)://\(host):\(port)")
    }

    /// Die Weboberfläche desselben Gateways — dieselbe Adresse, nur als
    /// HTTP statt WebSocket: Das Gateway bedient beides auf einem Port.
    ///
    /// Der Token steht im Fragment, nicht in der Abfrage. Das ist kein
    /// Schönheitsfehler, sondern der Unterschied: Ein Fragment schickt der
    /// Browser nie an den Server, es bleibt auf diesem Rechner. Genau so
    /// macht es `openclaw dashboard` selbst, und ohne ihn stünde man vor
    /// einem Anmeldefeld statt vor der Oberfläche.
    var dashboardURL: URL? {
        let scheme = OpenClawConfig.isLoopback(host) ? "http" : "https"
        guard var components = URLComponents(string: "\(scheme)://\(host):\(port)/")
        else { return nil }
        components.fragment = "token=\(token)"
        return components.url
    }

    /// Ob aus Host und Port eine Adresse wird — für die Prüfung im Dialog,
    /// bevor überhaupt etwas gespeichert wird.
    static func isReachableAddress(host: String, port: Int) -> Bool {
        OpenClawConfig(host: host, port: port, token: "x", discovered: false).url != nil
    }

    var label: String { "\(host):\(port)" }

    static func isLoopback(_ host: String) -> Bool {
        ["127.0.0.1", "localhost", "::1", "[::1]"].contains(host)
    }

    // MARK: - Selbstfinden

    static var openClawConfigURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".openclaw/openclaw.json")
    }

    /// Liest Port und Token aus OpenClaws eigener Konfiguration.
    static func discover() -> OpenClawConfig? {
        guard let data = try? Data(contentsOf: openClawConfigURL),
              let root = try? JSONValue.from(jsonData: data)
        else { return nil }
        let gateway = root["gateway"]
        guard let token = gateway?["auth"]?["token"]?.stringValue, !token.isEmpty
        else { return nil }
        return OpenClawConfig(
            host: "127.0.0.1",
            port: gateway?["port"]?.intValue ?? 18789,
            token: token,
            discovered: true)
    }

    // MARK: - Eigene Ablage

    /// Was der Nutzer von Hand eingetragen hat. Ohne Token — der liegt in
    /// der Keychain.
    private struct Stored: Codable {
        var host: String
        var port: Int
    }

    private static let file = "openclaw.json"
    private static let keychainAccount = "openclaw-gateway-token"

    static func loadOverride() -> OpenClawConfig? {
        guard let stored = Persistence.load(Stored.self, from: file),
              let token = Keychain.get(account: keychainAccount), !token.isEmpty
        else { return nil }
        return OpenClawConfig(
            host: stored.host, port: stored.port, token: token, discovered: false)
    }

    func saveAsOverride() {
        Persistence.save(Stored(host: host, port: port), to: Self.file)
        Keychain.set(token, account: Self.keychainAccount)
    }

    static func clearOverride() {
        Persistence.save(Optional<Stored>.none, to: file)
        Keychain.delete(account: keychainAccount)
    }

    /// Eingetragenes schlägt Gefundenes — sonst könnte man ein entferntes
    /// Gateway nie ansteuern, solange lokal eines eingerichtet ist.
    static func resolve() -> OpenClawConfig? {
        loadOverride() ?? discover()
    }
}
