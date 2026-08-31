import Foundation
import Network
import Observation

// MARK: - Ein gefundener Rechner

/// Ein Quarry Outpost, der sich im Heimnetz gemeldet hat.
///
/// Was hier steht, kommt aus seinem mDNS-Eintrag — Name, Kennung, Port und
/// ob dahinter überhaupt ein Ollama läuft. Nichts Vertrauliches: Der
/// Schlüssel wird erst beim Koppeln herausgegeben, gegen den Code.
struct FoundOutpost: Identifiable, Hashable, Sendable {
    /// Die Kennung, die der Outpost selbst vergeben hat. Sie bleibt gleich,
    /// auch wenn der Router eine neue Adresse verteilt — daran wird ein
    /// bereits gekoppelter Rechner wiedererkannt.
    var id: String
    var name: String
    /// Aufgelöste Adresse, fertig für eine Anfrage.
    var host: String
    var port: Int
    var ollamaUp: Bool
    var modelCount: Int

    /// Die Basis, auf die ein Modellprofil zeigt.
    var baseHost: String { "http://\(host):\(port)" }
}

// MARK: - Die Suche

/// Sucht im Heimnetz nach Outposts.
///
/// Es ist derselbe Mechanismus, mit dem sich Drucker zeigen: Der Outpost
/// meldet sich per mDNS an, Quarry hört zu. Deshalb muss niemand eine
/// IP-Adresse abtippen — und deshalb findet Quarry den Rechner auch dann
/// wieder, wenn der Router ihm über Nacht eine neue gegeben hat.
///
/// macOS fragt beim ersten Suchen einmal um Erlaubnis. Wird sie verweigert,
/// bleibt die Liste leer; die Adresse von Hand einzutragen geht weiterhin.
@Observable
@MainActor
final class OutpostBrowser {

    /// Wonach gesucht wird. Muss Zeichen für Zeichen dem entsprechen, was
    /// Outpost anmeldet.
    nonisolated static let serviceType = "_quarry-outpost._tcp"

    private(set) var found: [FoundOutpost] = []
    private(set) var isSearching = false
    /// Steht nur, wenn etwas zu sagen ist — etwa, dass die Freigabe fehlt.
    private(set) var failure: String?

    @ObservationIgnored private var browser: NWBrowser?
    @ObservationIgnored private var resolvers: [String: NWConnection] = [:]
    /// Outposts, die auf diesem Mac selbst laufen. Sie bleiben draußen —
    /// siehe `settle`.
    @ObservationIgnored private var ownMachine: Set<String> = []

    /// Beginnt zu suchen. Mehrfaches Rufen schadet nicht.
    func start() {
        guard browser == nil else { return }

        let parameters = NWParameters()
        parameters.includePeerToPeer = false
        let browser = NWBrowser(
            for: .bonjourWithTXTRecord(type: Self.serviceType, domain: nil),
            using: parameters)

        browser.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                guard let self else { return }
                switch state {
                case .ready:
                    self.isSearching = true
                    self.failure = nil
                case .waiting(let error), .failed(let error):
                    self.isSearching = false
                    self.failure = Self.reason(for: error)
                case .cancelled:
                    self.isSearching = false
                default:
                    break
                }
            }
        }

        browser.browseResultsChangedHandler = { [weak self] results, _ in
            Task { @MainActor in self?.absorb(results) }
        }

        self.browser = browser
        browser.start(queue: .main)
    }

    /// Hört auf zu suchen. Die zuletzt gefundenen Rechner bleiben stehen —
    /// sie sind eine Sekunde später noch genauso da.
    func stop() {
        browser?.cancel()
        browser = nil
        isSearching = false
        for resolver in resolvers.values { resolver.cancel() }
        resolvers = [:]
    }

    // MARK: - Ergebnisse

    private func absorb(_ results: Set<NWBrowser.Result>) {
        var stillThere: Set<String> = []

        for result in results {
            guard case .service(let name, _, _, _) = result.endpoint else { continue }
            guard case .bonjour(let record) = result.metadata else { continue }

            // Ein Eintrag ohne Kennung stammt nicht von einem Outpost, den
            // diese Fassung versteht. Lieber übergehen als raten.
            guard let id = record["id"], !id.isEmpty,
                  let port = record["port"].flatMap(Int.init)
            else { continue }
            // Ein Outpost auf diesem Mac ist keine zweite Quelle.
            guard !ownMachine.contains(id) else { continue }
            stillThere.insert(id)

            let entry = FoundOutpost(
                id: id,
                name: record["name"] ?? name,
                // Die Adresse steht noch nicht fest — sie kommt aus der
                // Auflösung unten. Bis dahin bleibt der Platz leer.
                host: found.first { $0.id == id }?.host ?? "",
                port: port,
                ollamaUp: record["ollama"] == "1",
                modelCount: record["models"].flatMap(Int.init) ?? 0)

            if let index = found.firstIndex(where: { $0.id == id }) {
                // Die Adresse nicht überschreiben: Sie ist teurer zu
                // beschaffen als der Rest und ändert sich seltener.
                let host = found[index].host
                found[index] = entry
                found[index].host = host
            } else {
                found.append(entry)
            }

            if found.first(where: { $0.id == id })?.host.isEmpty ?? true {
                resolve(result.endpoint, for: id)
            }
        }

        // Wer sich abgemeldet hat, verschwindet auch aus der Liste.
        found.removeAll { !stillThere.contains($0.id) }
        found.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Holt die Adresse hinter einem Bonjour-Namen.
    ///
    /// Der Fund selbst nennt sie nicht: Bonjour liefert einen Dienstnamen,
    /// keine Zahl. Eine kurz geöffnete Verbindung fragt sie ab und wird
    /// sofort wieder geschlossen — verbunden wird erst beim Koppeln.
    private func resolve(_ endpoint: NWEndpoint, for id: String) {
        guard resolvers[id] == nil else { return }

        let connection = NWConnection(to: endpoint, using: .tcp)
        resolvers[id] = connection

        connection.stateUpdateHandler = { [weak self, weak connection] state in
            guard let connection else { return }
            switch state {
            case .ready:
                let address = connection.currentPath?.remoteEndpoint
                connection.cancel()
                Task { @MainActor in self?.settle(id: id, endpoint: address) }
            case .failed, .cancelled:
                connection.cancel()
                Task { @MainActor in self?.resolvers[id] = nil }
            default:
                break
            }
        }
        connection.start(queue: .main)
    }

    private func settle(id: String, endpoint: NWEndpoint?) {
        resolvers[id] = nil
        guard case .hostPort(let host, _) = endpoint,
              let index = found.firstIndex(where: { $0.id == id })
        else { return }
        let address = Self.text(for: host)

        // Läuft der Outpost auf diesem Mac, steht er nicht in der Liste.
        //
        // Er zeigt dasselbe Ollama, das „This Mac“ ohnehin schon zeigt —
        // dieselben Modelle also, nur über einen Umweg mit Token. Wer sie
        // von beiden Seiten anhakt, hat jedes Modell zweimal in der Liste,
        // und beide Einträge meinen dieselbe Datei auf derselben Platte.
        if Self.isThisMachine(address) {
            ownMachine.insert(id)
            found.remove(at: index)
            return
        }
        found[index].host = address
    }

    // MARK: - Der eigene Rechner

    /// Ist diese Adresse eine, unter der dieser Mac selbst zu erreichen ist?
    private static func isThisMachine(_ address: String) -> Bool {
        let plain = address
            .trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
            .components(separatedBy: "%").first ?? address
        guard !plain.isEmpty else { return false }
        return localAddresses().contains(plain.lowercased())
    }

    /// Alle Adressen dieser Maschine, samt Loopback.
    ///
    /// Frisch geholt statt gemerkt: Ein Rechner wechselt das Netz, und eine
    /// Liste von gestern hielte den eigenen Outpost dann für einen fremden.
    private static func localAddresses() -> Set<String> {
        var addresses: Set<String> = ["127.0.0.1", "::1", "localhost"]
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return addresses }
        defer { freeifaddrs(head) }

        for interface in sequence(first: first, next: { $0.pointee.ifa_next }) {
            guard let raw = interface.pointee.ifa_addr else { continue }
            let family = raw.pointee.sa_family
            guard family == UInt8(AF_INET) || family == UInt8(AF_INET6) else { continue }

            var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(
                raw, socklen_t(raw.pointee.sa_len),
                &buffer, socklen_t(buffer.count),
                nil, 0, NI_NUMERICHOST) == 0
            else { continue }

            let text = String(cString: buffer)
            // Der Zonenanhang („%en0“) gehört zur Schnittstelle, nicht zur
            // Adresse — verglichen wird ohne ihn.
            let plain = text.components(separatedBy: "%").first ?? text
            addresses.insert(plain.lowercased())
        }
        return addresses
    }

    /// Aus `NWEndpoint.Host` eine Adresse machen, die in eine URL passt.
    ///
    /// IPv6 gehört dabei in eckige Klammern, und der Zonenanhang („%en0“)
    /// muss weg — er gilt nur auf dieser Maschine und macht die Adresse
    /// anderswo unbrauchbar.
    private static func text(for host: NWEndpoint.Host) -> String {
        switch host {
        case .ipv4(let address):
            return "\(address)".components(separatedBy: "%").first ?? "\(address)"
        case .ipv6(let address):
            let plain = "\(address)".components(separatedBy: "%").first ?? "\(address)"
            return "[\(plain)]"
        case .name(let name, _):
            return name
        @unknown default:
            return ""
        }
    }

    private static func reason(for error: NWError) -> String? {
        // Die verweigerte Netzfreigabe ist der einzige Fall, den man
        // erklären muss — alles andere wiederholt sich von selbst.
        if case .posix(let code) = error, code == .EPERM {
            return "Quarry may not look at the local network. "
                + "Allow it in System Settings › Privacy & Security › Local Network."
        }
        return nil
    }
}
