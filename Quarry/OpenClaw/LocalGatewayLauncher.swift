import Foundation

/// Prüft und startet den lokalen OpenClaw-Dienst über dessen eigene CLI.
///
/// Eine aus dem Finder geöffnete App erbt meist weder Homebrew- noch
/// Node-Version-Manager-Pfade. Quarry löst den CLI-Pfad deshalb explizit auf
/// und führt danach die JSON-Kommandos direkt aus.
nonisolated enum LocalGatewayLauncher {
    private static let statusTimeout: TimeInterval = 8
    private static let startTimeout: TimeInterval = 30

    /// `gateway start` startet bei aktuellen OpenClaw-Versionen einen bereits
    /// laufenden Dienst neu. Diese Prüfung verhindert, dass ein Auth- oder
    /// Protokollfehler versehentlich einen gesunden Gateway abräumt.
    static func isRunning() async throws -> Bool {
        let cli = try await resolveCLI()
        let result = try await run(
            executable: cli,
            arguments: ["gateway", "status", "--json", "--no-probe", "--timeout", "3000"],
            timeout: statusTimeout)

        guard result.exitStatus == 0 else {
            throw LocalGatewayLaunchError.commandFailed(result.failureDetail)
        }
        let response: StatusResponse = try decode(result.stdout)
        guard let service = response.service else {
            throw LocalGatewayLaunchError.invalidResponse(result.stdout)
        }
        return service.runtime?.status?.lowercased() == "running"
            || service.runtime?.state?.lowercased() == "active"
    }

    static func start() async throws {
        let cli = try await resolveCLI()
        let result = try await run(
            executable: cli,
            arguments: ["gateway", "start", "--json"],
            timeout: startTimeout)

        guard result.exitStatus == 0 else {
            throw LocalGatewayLaunchError.commandFailed(result.failureDetail)
        }

        let response: StartResponse = try decode(result.stdout)
        guard response.ok else {
            throw LocalGatewayLaunchError.commandFailed(
                response.detail ?? result.failureDetail)
        }

        if response.result == "not-loaded" || response.service?.loaded == false {
            throw LocalGatewayLaunchError.serviceNotInstalled(response.detail)
        }

        guard let outcome = response.result,
              ["started", "scheduled"].contains(outcome),
              response.service?.loaded == true
        else {
            throw LocalGatewayLaunchError.invalidResponse(result.stdout)
        }
    }

    // MARK: - CLI auflösen

    private static func resolveCLI() async throws -> URL {
        let environment = ProcessInfo.processInfo.environment
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let inherited = environment["PATH"]?.split(separator: ":").map(String.init) ?? []
        let directories = inherited + [
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "\(home)/.local/bin",
            "\(home)/.npm-global/bin",
            "\(home)/.volta/bin",
            "\(home)/.bun/bin",
            "\(home)/.asdf/shims",
            "\(home)/Library/pnpm",
            "/usr/bin",
        ]

        for directory in directories {
            let candidate = URL(fileURLWithPath: directory)
                .appendingPathComponent("openclaw")
            if FileManager.default.isExecutableFile(atPath: candidate.path) {
                return candidate
            }
        }

        // nvm/fnm ergänzen ihren versionsabhängigen Ordner typischerweise in
        // `.zshrc`. Die interaktive Login-Shell wird nur zur Pfadauflösung mit
        // einem vollständig statischen Kommando verwendet; das JSON-Kommando
        // selbst läuft anschließend direkt und bleibt dadurch sauber parsbar.
        if let lookup = try? await run(
            executable: URL(fileURLWithPath: "/bin/zsh"),
            arguments: ["-lic", "command -v openclaw"],
            timeout: 6),
           lookup.exitStatus == 0 {
            for line in lookup.stdout.split(whereSeparator: \.isNewline).reversed() {
                let path = String(line).trimmingCharacters(in: .whitespacesAndNewlines)
                guard path.hasPrefix("/") else { continue }
                if FileManager.default.isExecutableFile(atPath: path) {
                    return URL(fileURLWithPath: path)
                }
            }
        }

        throw LocalGatewayLaunchError.cliNotFound
    }

    // MARK: - Prozess

    private struct CommandResult: Sendable {
        var exitStatus: Int32
        var stdout: String
        var stderr: String

        var failureDetail: String {
            let detail = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            if !detail.isEmpty { return detail }
            let output = stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            return output.isEmpty
                ? "openclaw exited with status \(exitStatus)."
                : output
        }
    }

    private static func run(
        executable: URL,
        arguments: [String],
        timeout: TimeInterval
    ) async throws -> CommandResult {
        let operation = Task.detached(priority: .userInitiated) {
            let manager = FileManager.default
            let stem = "quarry-openclaw-\(UUID().uuidString)"
            let stdoutURL = manager.temporaryDirectory
                .appendingPathComponent("\(stem)-stdout")
            let stderrURL = manager.temporaryDirectory
                .appendingPathComponent("\(stem)-stderr")
            guard manager.createFile(atPath: stdoutURL.path, contents: nil),
                  manager.createFile(atPath: stderrURL.path, contents: nil)
            else {
                throw LocalGatewayLaunchError.couldNotLaunch(
                    "Could not create temporary output files.")
            }

            let stdoutHandle = try FileHandle(forWritingTo: stdoutURL)
            let stderrHandle = try FileHandle(forWritingTo: stderrURL)
            let process = Process()
            defer {
                if process.isRunning {
                    process.terminate()
                    process.waitUntilExit()
                }
                try? stdoutHandle.close()
                try? stderrHandle.close()
                try? manager.removeItem(at: stdoutURL)
                try? manager.removeItem(at: stderrURL)
            }

            process.executableURL = executable
            process.arguments = arguments
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = stdoutHandle
            process.standardError = stderrHandle

            var environment = ProcessInfo.processInfo.environment
            let inherited = environment["PATH"] ?? ""
            let searchPaths = [
                executable.deletingLastPathComponent().path,
                "/opt/homebrew/bin",
                "/usr/local/bin",
                "/usr/bin",
                "/bin",
                "/usr/sbin",
                "/sbin",
            ] + inherited.split(separator: ":").map(String.init)
            environment["PATH"] = searchPaths.reduce(into: [String]()) { paths, path in
                if !paths.contains(path) { paths.append(path) }
            }.joined(separator: ":")
            process.environment = environment

            do {
                try process.run()
            } catch {
                throw LocalGatewayLaunchError.couldNotLaunch(error.localizedDescription)
            }

            let deadline = Date().addingTimeInterval(timeout)
            while process.isRunning {
                try Task.checkCancellation()
                guard Date() < deadline else {
                    throw LocalGatewayLaunchError.timedOut
                }
                try await Task.sleep(for: .milliseconds(50))
            }
            process.waitUntilExit()

            try stdoutHandle.close()
            try stderrHandle.close()
            return CommandResult(
                exitStatus: process.terminationStatus,
                stdout: String(decoding: try Data(contentsOf: stdoutURL), as: UTF8.self),
                stderr: String(decoding: try Data(contentsOf: stderrURL), as: UTF8.self))
        }

        return try await withTaskCancellationHandler {
            try await operation.value
        } onCancel: {
            operation.cancel()
        }
    }

    // MARK: - JSON-Antworten

    private static func decode<Value: Decodable>(_ output: String) throws -> Value {
        guard let data = output.data(using: .utf8),
              let value = try? JSONDecoder().decode(Value.self, from: data)
        else {
            throw LocalGatewayLaunchError.invalidResponse(output)
        }
        return value
    }

    private struct ServiceSnapshot: Decodable {
        var loaded: Bool?
        var runtime: RuntimeSnapshot?
    }

    private struct RuntimeSnapshot: Decodable {
        var status: String?
        var state: String?
    }

    private struct StatusResponse: Decodable {
        var service: ServiceSnapshot?
    }

    private struct StartResponse: Decodable {
        var ok: Bool
        var result: String?
        var message: String?
        var error: String?
        var hints: [String]?
        var service: ServiceSnapshot?

        var detail: String? {
            let parts = [error, message, hints?.joined(separator: " ")]
                .compactMap { $0 }
                .filter { !$0.isEmpty }
            return parts.isEmpty ? nil : parts.joined(separator: " ")
        }
    }
}

nonisolated private enum LocalGatewayLaunchError: LocalizedError {
    case cliNotFound
    case couldNotLaunch(String)
    case commandFailed(String)
    case invalidResponse(String)
    case serviceNotInstalled(String?)
    case timedOut

    var errorDescription: String? {
        switch self {
        case .cliNotFound:
            return "The OpenClaw command was not found. Install OpenClaw or run openclaw onboard first."
        case .couldNotLaunch(let detail):
            return "OpenClaw could not be started: \(detail)"
        case .commandFailed(let detail):
            return "OpenClaw could not start its gateway: \(detail)"
        case .invalidResponse(let detail):
            let output = detail.trimmingCharacters(in: .whitespacesAndNewlines)
            return output.isEmpty
                ? "OpenClaw returned an invalid gateway response."
                : "OpenClaw returned an invalid gateway response: \(output)"
        case .serviceNotInstalled(let detail):
            return detail ?? "The OpenClaw gateway service is not installed. Run openclaw onboard first."
        case .timedOut:
            return "The OpenClaw gateway command took too long."
        }
    }
}
