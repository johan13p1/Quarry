import Foundation

/// Die Leitung zum OpenClaw-Gateway.
///
/// Ein Actor, weil zwei Seiten gleichzeitig daran ziehen: die Oberfläche
/// schickt Aufrufe hinein, während die Empfangsschleife Antworten und
/// Ereignisse herausreicht. Der Actor serialisiert beides, ohne dass an jeder
/// Stelle ein Schloss stünde.
///
/// Aufrufe sind Frage und Antwort über eine gemeinsame Leitung: jede Anfrage
/// bekommt eine Kennung, die Antwort trägt sie zurück. Bis dahin wartet der
/// Aufrufer an einer hinterlegten Fortsetzung.
actor GatewayClient {

    /// Ereignisse des Gateways — Streaming-Text, Sitzungsänderungen,
    /// Freigabeanfragen. Läuft neben den Aufrufen her.
    nonisolated let events: AsyncStream<GatewayEvent>
    private let eventSink: AsyncStream<GatewayEvent>.Continuation

    /// Die Session muss genauso lange leben wie ihr WebSocket. Ohne diese
    /// starke Referenz darf Foundation die nur lokal erzeugte `URLSession`
    /// nach einem beliebigen Runloop-Durchlauf freigeben; das sah in Quarry
    /// wie ein zufälliger Abbruch beim Wechseln eines Chats aus.
    private var session: URLSession?
    private var socket: URLSessionWebSocketTask?
    private var receiveLoop: Task<Void, Never>?
    private var pending: [String: CheckedContinuation<JSONValue, Error>] = [:]
    private var challengeWaiter: CheckedContinuation<Void, Error>?
    /// Das lokale Gateway kann seine Challenge schon liefern, bevor der
    /// verbindende Task seinen Waiter eingetragen hat. Dann wird sie hier
    /// gepuffert statt verworfen.
    private var receivedChallenge = false
    /// Verhindert, dass ein verspäteter Receive-Fehler einer alten Leitung
    /// beim Reconnect die bereits neu aufgebaute Leitung wieder abbaut.
    private var connectionGeneration = 0
    private var counter = 0

    private(set) var isConnected = false
    /// Was das Gateway beim Verbinden über sich mitgeteilt hat.
    private(set) var serverVersion: String?
    private(set) var grantedScopes: [String] = []

    /// Quarry meldet sich als `cli` an. Die Kennungen im Handshake sind eine
    /// geschlossene Liste, und nur diese bekommt mit dem gemeinsamen Token
    /// volle Operator-Rechte — als `openclaw-macos` antwortet das Gateway mit
    /// leeren Freigaben, weil dieser Platz für gekoppelte Geräte gedacht ist.
    private static let clientID = "cli"
    private static let clientMode = "cli"
    private static let protocolVersion = 4
    /// Obergrenze für eine einzelne Gateway-Nachricht. Kein Vorratsspeicher,
    /// sondern eine Reissleine: So gross darf eine Antwort werden, bevor
    /// Foundation die Leitung kappt.
    private static let maximumMessageBytes = 32 * 1_024 * 1_024

    init() {
        var sink: AsyncStream<GatewayEvent>.Continuation!
        events = AsyncStream(bufferingPolicy: .bufferingNewest(512)) { sink = $0 }
        eventSink = sink
    }

    // MARK: - Verbinden

    func connect(to config: OpenClawConfig) async throws {
        guard let url = config.url else {
            throw GatewayError.invalidAddress(config.label)
        }
        await teardown(reason: nil)
        let generation = connectionGeneration

        let session = URLSession(configuration: .default)
        let socket = session.webSocketTask(with: url)
        // Foundation puffert je Nachricht nur ein Mebibyte und lässt
        // `receive()` danach mit „Message too long“ scheitern — der Socket ist
        // damit hin, nicht nur die eine Nachricht. Ein `chat.history` über 200
        // Einträge liegt gemessen bei anderthalb Megabyte, ein Verlauf mit
        // Bildern deutlich darüber. Das sah aus wie eine Leitung, die beim
        // Chatwechsel zufällig abbricht, und war doch die Antwort selbst, die
        // nicht durch die Tür passte.
        socket.maximumMessageSize = Self.maximumMessageBytes
        self.session = session
        self.socket = socket
        socket.resume()
        startReceiving(on: socket, generation: generation)

        do {
            // Das Gateway eröffnet: erst kommt eine Aufforderung, dann darf der
            // Client sprechen. Wer sofort sendet, wird abgewiesen.
            try await waitForChallenge()

            let payload: JSONValue = .object([
                "minProtocol": .int(Self.protocolVersion),
                "maxProtocol": .int(Self.protocolVersion),
                "client": .object([
                    "id": .string(Self.clientID),
                    "version": .string(Self.appVersion),
                    "platform": .string("macos"),
                    "mode": .string(Self.clientMode),
                ]),
                "role": .string("operator"),
                "scopes": .array([
                    .string("operator.read"),
                    .string("operator.write"),
                    .string("operator.admin"),
                    .string("operator.approvals"),
                ]),
                "auth": .object(["token": .string(config.token)]),
                // Nicht `Locale.current`: Das ist die Sprache der App, nicht
                // die des Nutzers — Quarry bringt nur Englisch mit, also stünde
                // hier auf einem deutschen Mac „en_DE“, und OpenClaw antwortet
                // auf Englisch. Siehe `DictationLanguage`.
                "locale": .string(Locale.preferredLanguages.first ?? Locale.current.identifier),
                "userAgent": .string("quarry/\(Self.appVersion)"),
            ])

            let hello: JSONValue
            do {
                hello = try await perform("connect", params: payload, timeout: 20)
            } catch let fault as GatewayFault {
                if fault.retryable {
                    throw GatewayError.temporarilyUnavailable(
                        fault.message,
                        retryAfterMilliseconds: fault.retryAfterMilliseconds)
                }
                throw GatewayError.handshakeFailed(fault.message)
            }

            // `hello-ok` und ein unmittelbar folgender Socket-Abbruch können
            // zwei Actor-Fortsetzungen gleichzeitig freigeben. Nur die noch
            // aktuelle Leitung darf sich danach als verbunden markieren.
            guard generation == connectionGeneration,
                  self.socket === socket
            else { throw GatewayError.notConnected }

            serverVersion = hello["server"]?["version"]?.stringValue
            grantedScopes = hello["auth"]?["scopes"]?.arrayValue?.compactMap(\.stringValue) ?? []

            // Ohne Freigaben ist die Leitung zwar offen, aber jeder Aufruf läuft
            // ins Leere. Das lieber hier abfangen als bei jedem einzelnen.
            guard grantedScopes.contains("operator.read")
                    || grantedScopes.contains("operator.admin")
            else {
                throw GatewayError.handshakeFailed(
                    "the gateway granted no operator permissions — check gateway.auth.token")
            }

            isConnected = true
        } catch {
            // Auch ein Fehler vor dem eigentlichen `connect`-Aufruf muss die
            // halb geöffnete Leitung schließen. Ein älterer Versuch darf dabei
            // aber nicht die inzwischen neuere Socket-Generation abräumen.
            if generation == connectionGeneration {
                await teardown(reason: nil)
            }
            throw error
        }
    }

    func disconnect() async {
        await teardown(reason: nil)
    }

    private static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    }

    // MARK: - Aufrufe

    /// Ruft eine Methode auf und wartet auf ihre Antwort.
    @discardableResult
    func call(
        _ method: String,
        _ params: JSONValue = .object([:]),
        timeout: TimeInterval = 60
    ) async throws -> JSONValue {
        guard isConnected else { throw GatewayError.notConnected }
        return try await perform(method, params: params, timeout: timeout)
    }

    /// Schickt eine Nachricht in eine Sitzung.
    ///
    /// `chat.send` verlangt einen Schlüssel, an dem das Gateway Wiederholungen
    /// derselben Absicht erkennt, und weist Anfragen ohne ihn ab. Das gilt
    /// ausgerechnet nur hier: `sessions.abort`, `sessions.delete`,
    /// `sessions.reset`, `chat.abort` und `skills.install` lehnen dasselbe
    /// Feld als unbekannt ab. Deshalb sitzt es an dieser einen Stelle statt in
    /// einem gemeinsamen Wrapper für alles Verändernde.
    @discardableResult
    func sendMessage(
        sessionKey: String,
        text: String,
        thinking: String? = nil,
        attachments: [OpenClawAttachment] = [],
        idempotencyKey: String,
        timeout: TimeInterval = 180
    ) async throws -> JSONValue {
        var params: [String: JSONValue] = [
            "sessionKey": .string(sessionKey),
            "message": .string(text),
            "idempotencyKey": .string(idempotencyKey),
        ]
        if let thinking { params["thinking"] = .string(thinking) }
        if !attachments.isEmpty {
            params["attachments"] = .array(attachments.map(\.gatewayValue))
        }
        return try await call("chat.send", .object(params), timeout: timeout)
    }

    private func perform(
        _ method: String,
        params: JSONValue,
        timeout: TimeInterval
    ) async throws -> JSONValue {
        counter += 1
        let id = "q\(counter)"
        let frame: JSONValue = .object([
            "type": .string("req"),
            "id": .string(id),
            "method": .string(method),
            "params": params,
        ])
        let generation = connectionGeneration
        let requestSocket = socket

        let watchdog = Task { [weak self] in
            try? await Task.sleep(for: .seconds(timeout))
            guard !Task.isCancelled else { return }
            await self?.fail(id, with: GatewayError.timedOut(method))
        }
        defer { watchdog.cancel() }

        return try await withCheckedThrowingContinuation { continuation in
            // Erst eintragen, dann senden. Andersherum könnte eine schnelle
            // Antwort eintreffen, bevor jemand auf sie wartet.
            pending[id] = continuation
            Task {
                await self.transmit(
                    frame,
                    requestID: id,
                    on: requestSocket,
                    generation: generation)
            }
        }
    }

    private func transmit(
        _ frame: JSONValue,
        requestID: String,
        on requestSocket: URLSessionWebSocketTask?,
        generation: Int
    ) async {
        guard generation == connectionGeneration,
              let requestSocket,
              let socket,
              socket === requestSocket
        else {
            fail(requestID, with: GatewayError.notConnected)
            return
        }
        do {
            try await requestSocket.send(.string(frame.jsonString))
        } catch {
            fail(requestID, with: error)
        }
    }

    private func fail(_ id: String, with error: Error) {
        pending.removeValue(forKey: id)?.resume(throwing: error)
    }

    // MARK: - Empfangen

    private func startReceiving(
        on socket: URLSessionWebSocketTask,
        generation: Int
    ) {
        receiveLoop = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    let message = try await socket.receive()
                    guard let self else { return }
                    await self.ingest(message, generation: generation)
                } catch {
                    guard let self else { return }
                    // Beim absichtlichen Schließen ist der Fehler nur das Echo
                    // davon — dann steht der Abbau schon fest.
                    await self.handleDrop(error, generation: generation)
                    return
                }
            }
        }
    }

    private func ingest(
        _ message: URLSessionWebSocketTask.Message,
        generation: Int
    ) {
        guard generation == connectionGeneration else { return }

        let raw: JSONValue?
        switch message {
        case .string(let text): raw = try? JSONValue.from(jsonString: text)
        case .data(let data): raw = try? JSONValue.from(jsonData: data)
        @unknown default: raw = nil
        }
        guard let raw, let frame = GatewayFrame(raw: raw) else { return }

        switch frame {
        case .response(let id, let ok, let payload, let fault):
            guard let continuation = pending.removeValue(forKey: id) else { return }
            if ok {
                continuation.resume(returning: payload)
            } else {
                continuation.resume(throwing: fault ?? GatewayFault(
                    code: "UNKNOWN", message: "The gateway refused the call."))
            }

        case .event(let name, let payload):
            if name == "connect.challenge" {
                if let waiter = challengeWaiter {
                    challengeWaiter = nil
                    waiter.resume()
                } else {
                    receivedChallenge = true
                }
                return
            }
            eventSink.yield(GatewayEvent(name: name, payload: payload))
        }
    }

    private func waitForChallenge() async throws {
        let watchdog = Task { [weak self] in
            try? await Task.sleep(for: .seconds(10))
            guard !Task.isCancelled else { return }
            await self?.failChallenge()
        }
        defer { watchdog.cancel() }

        try await withCheckedThrowingContinuation { continuation in
            if receivedChallenge {
                receivedChallenge = false
                continuation.resume()
            } else {
                challengeWaiter = continuation
            }
        }
    }

    private func failChallenge() {
        challengeWaiter?.resume(
            throwing: GatewayError.temporarilyUnavailable(
                "no greeting from the gateway",
                retryAfterMilliseconds: nil))
        challengeWaiter = nil
    }

    // MARK: - Abbau

    private func handleDrop(_ error: Error, generation: Int) async {
        guard generation == connectionGeneration,
              isConnected || socket != nil
        else { return }
        // Während des Handshakes liefert der wartende `connect`-Aufruf den
        // spezifischen Auth-/Protokollfehler an die Oberfläche. Ein paralleles
        // generisches Connection-Lost-Event würde ihn überschreiben und einen
        // eigentlich terminalen Fehler fälschlich erneut versuchen lassen.
        let reason = isConnected ? error.localizedDescription : nil
        await teardown(reason: reason)
    }

    /// Räumt Leitung und Wartende ab. `reason` steht nur dann drin, wenn die
    /// Verbindung von sich aus wegbrach — die Oberfläche zeigt das an.
    private func teardown(reason: String?) async {
        connectionGeneration &+= 1
        isConnected = false
        receiveLoop?.cancel()
        receiveLoop = nil
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
        session?.invalidateAndCancel()
        session = nil

        // Niemand darf an einer Fortsetzung hängen bleiben, die nie kommt.
        for (_, continuation) in pending {
            continuation.resume(throwing: GatewayError.notConnected)
        }
        pending.removeAll()
        challengeWaiter?.resume(throwing: GatewayError.notConnected)
        challengeWaiter = nil
        receivedChallenge = false

        if let reason {
            eventSink.yield(GatewayEvent(
                name: "quarry.connectionLost",
                payload: .object(["reason": .string(reason)])))
        }
    }
}
