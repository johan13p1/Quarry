import Foundation
import Network

actor OutpostEngine {
    private static let queue = DispatchQueue(label: "com.johan.quarry-outpost.listener", qos: .userInitiated)
    private var configuration: OutpostConfiguration
    private let hardware = OutpostHardware.current
    private let ollama = OllamaClient()
    private var ollamaSnapshot = OllamaSnapshot(isOnline: false, version: "", models: [])
    private var listener: NWListener?
    private var listenerID = UUID()
    private var preferredPort = OutpostConfiguration.defaultPort
    private var attemptedPorts = Set<Int>()
    private var isListening = false
    private var serverError: String?
    private var failedPairings = 0
    private var pairingLockedUntil: Date?

    init(configuration: OutpostConfiguration) {
        self.configuration = configuration
    }

    func start() throws {
        guard listener == nil else { return }
        preferredPort = configuration.port
        attemptedPorts.removeAll()
        try startListener(on: configuration.port)
    }

    func stop() {
        listenerID = UUID()
        listener?.newConnectionHandler = nil
        listener?.stateUpdateHandler = nil
        listener?.cancel()
        listener = nil
        attemptedPorts.removeAll()
        isListening = false
    }

    func refresh() async -> EngineSnapshot {
        ollamaSnapshot = await ollama.snapshot()
        updateService()
        return snapshot()
    }

    func snapshot() -> EngineSnapshot {
        EngineSnapshot(
            configuration: configuration,
            hardware: hardware,
            ollama: ollamaSnapshot,
            addresses: SystemInfo.addresses(port: configuration.port),
            isListening: isListening,
            serverError: serverError)
    }

    func newCode() throws -> EngineSnapshot {
        configuration.code = try OutpostConfiguration.randomCode(length: 6)
        try configuration.save()
        return snapshot()
    }

    func replaceToken() throws -> EngineSnapshot {
        configuration.token = try OutpostConfiguration.randomHex(bytes: 32)
        configuration.code = try OutpostConfiguration.randomCode(length: 6)
        try configuration.save()
        failedPairings = 0
        pairingLockedUntil = nil
        return snapshot()
    }

    func rename(_ value: String) throws -> EngineSnapshot {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        configuration.name = String((trimmed.isEmpty ? OutpostConfiguration.defaultName : trimmed).prefix(40))
        try configuration.save()
        updateService()
        return snapshot()
    }

    func pull(_ name: String, progress: @escaping @Sendable (PullProgress) async -> Void) async throws -> EngineSnapshot {
        try await ollama.pull(name, progress: progress)
        return await refresh()
    }

    func deleteModel(_ name: String) async throws -> EngineSnapshot {
        try await ollama.delete(name)
        return await refresh()
    }

    func route(_ request: IncomingRequest, connection: HTTPConnection) async {
        switch (request.method, request.path) {
        case ("GET", "/outpost/hello"):
            connection.sendJSON(HelloPayload(
                v: 1,
                id: configuration.id,
                name: configuration.name,
                ollama: ollamaSnapshot.isOnline,
                ollamaVersion: ollamaSnapshot.version,
                models: ollamaSnapshot.models.count,
                hardware: hardware))
        case ("POST", "/outpost/pair"):
            pair(request, connection: connection)
        case ("GET", "/outpost/models"):
            guard authorize(request, connection: connection) else { return }
            connection.sendJSON(ModelsPayload(
                v: 1,
                id: configuration.id,
                name: configuration.name,
                ollama: ollamaSnapshot.isOnline,
                ollamaVersion: ollamaSnapshot.version,
                models: ollamaSnapshot.models,
                hardware: hardware))
        default:
            if request.path.hasPrefix("/v1/") || request.path.hasPrefix("/api/") {
                guard authorize(request, connection: connection) else { return }
                connection.startProxy(request)
            } else {
                connection.sendError("Not found.", status: 404)
            }
        }
    }

    private func pair(_ request: IncomingRequest, connection: HTTPConnection) {
        if let until = pairingLockedUntil, until > Date() {
            let seconds = max(1, Int(until.timeIntervalSinceNow.rounded(.up)))
            connection.sendError(
                "Too many wrong codes. Try again in \(seconds) seconds.",
                status: 429,
                extraHeaders: ["Retry-After": "\(seconds)"])
            return
        }
        guard let body = try? JSONDecoder().decode(PairRequest.self, from: request.body) else {
            connection.sendError("Malformed request.", status: 400)
            return
        }
        let candidate = body.code
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "-", with: "")
            .uppercased()
        guard timingSafeEqual(candidate, configuration.code) else {
            failedPairings += 1
            if failedPairings >= 5 {
                failedPairings = 0
                pairingLockedUntil = Date().addingTimeInterval(120)
            }
            connection.sendError("That code does not match the one on this machine.", status: 403)
            return
        }
        failedPairings = 0
        pairingLockedUntil = nil
        connection.sendJSON(PairPayload(
            v: 1,
            id: configuration.id,
            name: configuration.name,
            token: configuration.token))
    }

    private func authorize(_ request: IncomingRequest, connection: HTTPConnection) -> Bool {
        let header = request.headers["authorization"] ?? ""
        guard header.count > 7, header.prefix(7).lowercased() == "bearer " else {
            connection.sendError(
                "This outpost needs the token from pairing.",
                status: 401,
                extraHeaders: ["WWW-Authenticate": "Bearer realm=\"Quarry Outpost\""])
            return false
        }
        let token = header.dropFirst(7).trimmingCharacters(in: .whitespacesAndNewlines)
        guard timingSafeEqual(token, configuration.token) else {
            connection.sendError(
                "This outpost needs the token from pairing.",
                status: 401,
                extraHeaders: ["WWW-Authenticate": "Bearer realm=\"Quarry Outpost\""])
            return false
        }
        return true
    }

    private func timingSafeEqual(_ lhs: String, _ rhs: String) -> Bool {
        let left = Array(lhs.utf8)
        let right = Array(rhs.utf8)
        var difference = UInt8(left.count == right.count ? 0 : 1)
        let count = max(left.count, right.count)
        for index in 0..<count {
            let a = index < left.count ? left[index] : 0
            let b = index < right.count ? right[index] : 0
            difference |= a ^ b
        }
        return difference == 0
    }

    private func service() -> NWListener.Service {
        let record = NWTXTRecord([
            "v": "1",
            "id": configuration.id,
            "name": configuration.name,
            "port": "\(configuration.port)",
            "ollama": ollamaSnapshot.isOnline ? "1" : "0",
            "models": "\(ollamaSnapshot.models.count)",
        ])
        return NWListener.Service(name: configuration.name, type: "_quarry-outpost._tcp", txtRecord: record)
    }

    private func updateService() {
        listener?.service = service()
    }

    private func startListener(on portValue: Int) throws {
        guard (1...65_535).contains(portValue),
              let port = NWEndpoint.Port(rawValue: UInt16(portValue)) else {
            throw OutpostError.message("The configured port is invalid.")
        }
        configuration.port = portValue
        attemptedPorts.insert(portValue)
        let id = UUID()
        listenerID = id
        let nextListener = try NWListener(using: .tcp, on: port)
        nextListener.service = service()
        nextListener.newConnectionHandler = { [engine = self] connection in
            HTTPConnection(connection: connection, engine: engine).start()
        }
        nextListener.stateUpdateHandler = { [engine = self] state in
            Task { await engine.listenerChanged(state, listenerID: id) }
        }
        listener = nextListener
        nextListener.start(queue: Self.queue)
    }

    private func listenerChanged(_ state: NWListener.State, listenerID id: UUID) {
        guard id == listenerID else { return }
        switch state {
        case .ready:
            isListening = true
            serverError = nil
            attemptedPorts.removeAll()
            try? configuration.save()
        case .waiting(let error):
            handleListenerError(error)
        case .failed(let error):
            handleListenerError(error)
        case .cancelled:
            isListening = false
        default:
            break
        }
    }

    private func handleListenerError(_ error: NWError) {
        isListening = false
        guard isAddressInUse(error), let port = nextFallbackPort() else {
            serverError = isAddressInUse(error)
                ? "Ports \(preferredPort)–\(min(65_535, preferredPort + 10)) are already in use."
                : error.localizedDescription
            return
        }
        listener?.newConnectionHandler = nil
        listener?.stateUpdateHandler = nil
        listener?.cancel()
        listener = nil
        do {
            try startListener(on: port)
        } catch let nextError as NWError {
            handleListenerError(nextError)
        } catch {
            serverError = error.localizedDescription
        }
    }

    private func nextFallbackPort() -> Int? {
        let upperBound = min(65_535, preferredPort + 10)
        guard preferredPort < upperBound else { return nil }
        return ((preferredPort + 1)...upperBound).first { !attemptedPorts.contains($0) }
    }

    private func isAddressInUse(_ error: NWError) -> Bool {
        if case .posix(.EADDRINUSE) = error { return true }
        return false
    }
}

private struct PairRequest: Decodable { var code: String }
private struct PairPayload: Encodable { var v: Int; var id: String; var name: String; var token: String }
private struct HelloPayload: Encodable {
    var v: Int
    var id: String
    var name: String
    var ollama: Bool
    var ollamaVersion: String
    var models: Int
    var hardware: OutpostHardware
}
private struct ModelsPayload: Encodable {
    var v: Int
    var id: String
    var name: String
    var ollama: Bool
    var ollamaVersion: String
    var models: [OutpostModel]
    var hardware: OutpostHardware
}
