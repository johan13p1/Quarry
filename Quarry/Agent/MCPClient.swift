import Foundation
import Observation

/// Verbindung zu einem MCP-Server über stdio.
///
/// Das Protokoll ist JSON-RPC 2.0, eine Nachricht pro Zeile. Gebraucht wird
/// nur ein kleiner Ausschnitt: `initialize`, `tools/list`, `tools/call`.
/// Deshalb steht hier ein eigener Client statt eines SDK — passend zum Rest
/// der App, die auch ihren SSE-Parser selbst mitbringt.
@Observable
@MainActor
final class MCPConnection {
    enum Status: Equatable {
        case stopped
        case starting
        case running
        case failed(String)

        var isRunning: Bool { self == .running }
    }

    /// Version, auf die wir uns berufen. Server antworten mit ihrer eigenen;
    /// eine breit unterstützte Angabe ist verträglicher als die neueste.
    private static let protocolVersion = "2025-06-18"
    private static let callTimeout: Duration = .seconds(120)
    private static let startTimeout: Duration = .seconds(45)

    let config: MCPServerConfig
    private(set) var status: Status = .stopped
    private(set) var tools: [MCPTool] = []

    private var process: Process?
    private var inputHandle: FileHandle?
    private var reader: Task<Void, Never>?
    private var nextID = 1
    private var waiting: [Int: CheckedContinuation<JSONValue, Error>] = [:]
    /// Antworten, die eintreffen, bevor der Aufrufer wartet. Zwischen dem
    /// Absenden und dem Registrieren der Fortsetzung liegt eine Aufhängestelle,
    /// in der der Leser bereits laufen kann.
    private var inbox: [Int: JSONValue] = [:]
    private var watchdogs: [Int: Task<Void, Never>] = [:]

    init(config: MCPServerConfig) {
        self.config = config
    }

    // MARK: - Leben

    func start() async {
        stop()
        status = .starting

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        // Login-Shell: `npx` und `uvx` liegen sonst nicht im PATH.
        process.arguments = ["-lc", config.command]
        var environment = ProcessInfo.processInfo.environment
        for (key, value) in config.environment { environment[key] = value }
        process.environment = environment

        let input = Pipe()
        let output = Pipe()
        // Die Fehlerausgabe der Server ist gesprächig und gehört nicht in den
        // Nachrichtenstrom — sonst zerbricht das Zeilenprotokoll daran.
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            status = .failed(error.localizedDescription)
            return
        }

        self.process = process
        self.inputHandle = input.fileHandleForWriting
        self.reader = Task { [weak self] in
            do {
                for try await line in output.fileHandleForReading.bytes.lines {
                    await self?.receive(line)
                }
            } catch {
                // Abgebrochener Strom heißt: der Server ist weg.
            }
            await self?.noteTermination()
        }

        do {
            _ = try await send(
                method: "initialize",
                params: .object([
                    "protocolVersion": .string(Self.protocolVersion),
                    "capabilities": .object([:]),
                    "clientInfo": .object([
                        "name": .string("Quarry"),
                        "version": .string("1.0"),
                    ]),
                ]),
                timeout: Self.startTimeout)

            notify(method: "notifications/initialized", params: .object([:]))

            let listed = try await send(
                method: "tools/list", params: .object([:]), timeout: Self.startTimeout)
            tools = Self.parseTools(listed, serverID: config.id, slug: config.slug)
            status = .running
        } catch {
            status = .failed(Self.message(for: error))
            stop()
        }
    }

    func stop() {
        reader?.cancel()
        reader = nil
        for task in watchdogs.values { task.cancel() }
        watchdogs = [:]
        let stranded = waiting
        waiting = [:]
        inbox = [:]
        for continuation in stranded.values {
            continuation.resume(throwing: QuarryError.decoding("Server stopped"))
        }
        if let process, process.isRunning { process.terminate() }
        process = nil
        try? inputHandle?.close()
        inputHandle = nil
        tools = []
        if case .failed = status {} else { status = .stopped }
    }

    private func noteTermination() {
        guard status != .stopped else { return }
        if case .failed = status { return }
        status = .failed("Server exited")
    }

    // MARK: - Werkzeugaufruf

    func call(tool rawName: String, arguments: JSONValue) async throws -> (text: String, isError: Bool) {
        guard status.isRunning else {
            throw QuarryError.decoding("„\(config.name)“ is not connected")
        }
        let result = try await send(
            method: "tools/call",
            params: .object(["name": .string(rawName), "arguments": arguments]),
            timeout: Self.callTimeout)

        let text = Self.flatten(result["content"])
        let isError = result["isError"]?.boolValue ?? false
        return (text.isEmpty ? "(no output)" : text, isError)
    }

    // MARK: - JSON-RPC

    private func send(method: String, params: JSONValue, timeout: Duration) async throws -> JSONValue {
        let id = nextID
        nextID += 1

        try write(.object([
            "jsonrpc": .string("2.0"),
            "id": .int(id),
            "method": .string(method),
            "params": params,
        ]))

        // Ohne Wachhund hängt die ganze Agent-Schleife an einem stummen Server.
        watchdogs[id] = Task { @MainActor [weak self] in
            try? await Task.sleep(for: timeout)
            guard let self, !Task.isCancelled else { return }
            if let stranded = self.waiting.removeValue(forKey: id) {
                stranded.resume(
                    throwing: QuarryError.decoding("„\(self.config.name)“ did not answer \(method)"))
            }
        }

        defer {
            watchdogs[id]?.cancel()
            watchdogs[id] = nil
        }

        let response = try await withCheckedThrowingContinuation { continuation in
            if let early = inbox.removeValue(forKey: id) {
                continuation.resume(returning: early)
            } else {
                waiting[id] = continuation
            }
        }

        if let message = response["error"]?["message"]?.stringValue {
            throw QuarryError.decoding(message)
        }
        return response["result"] ?? .object([:])
    }

    private func notify(method: String, params: JSONValue) {
        try? write(.object([
            "jsonrpc": .string("2.0"),
            "method": .string(method),
            "params": params,
        ]))
    }

    private func write(_ message: JSONValue) throws {
        guard let handle = inputHandle else {
            throw QuarryError.decoding("„\(config.name)“ is not running")
        }
        guard let data = (message.jsonString + "\n").data(using: .utf8) else { return }
        try handle.write(contentsOf: data)
    }

    private func receive(_ line: String) {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let message = try? JSONValue.from(jsonString: trimmed),
              let id = message["id"]?.intValue
        else { return }  // Benachrichtigungen des Servers ignorieren wir.

        watchdogs[id]?.cancel()
        watchdogs[id] = nil
        if let continuation = waiting.removeValue(forKey: id) {
            continuation.resume(returning: message)
        } else {
            inbox[id] = message
        }
    }

    // MARK: - Auswertung

    private static func parseTools(
        _ result: JSONValue, serverID: UUID, slug: String
    ) -> [MCPTool] {
        guard let listed = result["tools"]?.arrayValue else { return [] }
        return listed.compactMap { entry in
            guard let name = entry["name"]?.stringValue, !name.isEmpty else { return nil }
            return MCPTool(
                serverID: serverID,
                rawName: name,
                description: entry["description"]?.stringValue ?? "",
                inputSchema: entry["inputSchema"] ?? .object([
                    "type": .string("object"),
                    "properties": .object([:]),
                ]),
                qualifiedName: MCPTool.qualify(slug: slug, tool: name))
        }
    }

    /// `content` ist eine Liste von Blöcken. Nichttextliches — Bilder, Verweise —
    /// beschreiben wir nur, statt es wegzuwerfen.
    private static func flatten(_ value: JSONValue?) -> String {
        guard let value else { return "" }
        if let text = value.stringValue { return text }
        guard let blocks = value.arrayValue else { return value.compactDescription }
        return blocks.compactMap { block -> String? in
            switch block["type"]?.stringValue {
            case "text": return block["text"]?.stringValue
            case "resource": return block["resource"]?["text"]?.stringValue
                ?? "[resource \(block["resource"]?["uri"]?.stringValue ?? "")]"
            case let other?: return "[\(other)]"
            default: return nil
            }
        }.joined(separator: "\n")
    }

    private static func message(for error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }
}
