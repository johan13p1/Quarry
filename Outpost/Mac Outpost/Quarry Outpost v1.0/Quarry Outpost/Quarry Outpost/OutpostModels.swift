import Foundation
import Security

struct OutpostConfiguration: Codable, Sendable, Equatable {
    var id: String
    var name: String
    var port: Int
    var token: String
    var code: String

    static let defaultPort = 11435
    static let pairingAlphabet = Array("23456789ABCDEFGHJKMNPQRSTUVWXYZ")

    static var fileURL: URL {
        if let override = ProcessInfo.processInfo.environment["QUARRY_OUTPOST_CONFIG_PATH"], !override.isEmpty {
            return URL(fileURLWithPath: override)
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appending(path: "QuarryOutpost/outpost.json")
    }

    static var configuredPort: Int {
        ProcessInfo.processInfo.environment["QUARRY_OUTPOST_PORT"].flatMap(Int.init) ?? defaultPort
    }

    static func load() throws -> Self {
        let url = fileURL
        if let data = try? Data(contentsOf: url), var stored = try? JSONDecoder().decode(Self.self, from: data) {
            var changed = false
            if stored.id.isEmpty { stored.id = try randomHex(bytes: 16); changed = true }
            if stored.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { stored.name = defaultName; changed = true }
            if stored.port == 0 { stored.port = configuredPort; changed = true }
            if stored.token.isEmpty { stored.token = try randomHex(bytes: 32); changed = true }
            if stored.code.isEmpty { stored.code = try randomCode(length: 6); changed = true }
            if changed { try stored.save() }
            return stored
        }
        let created = Self(
            id: try randomHex(bytes: 16),
            name: defaultName,
            port: configuredPort,
            token: try randomHex(bytes: 32),
            code: try randomCode(length: 6))
        try created.save()
        return created
    }

    func save() throws {
        let url = Self.fileURL
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        var data = try encoder.encode(self)
        data.append(0x0A)
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    static func randomCode(length: Int) throws -> String {
        let bytes = try secureBytes(count: length)
        return String(bytes.map { pairingAlphabet[Int($0) % pairingAlphabet.count] })
    }

    static func randomHex(bytes count: Int) throws -> String {
        try secureBytes(count: count).map { String(format: "%02x", $0) }.joined()
    }

    static func secureBytes(count: Int) throws -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: count)
        let status = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        guard status == errSecSuccess else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
        return bytes
    }

    static var defaultName: String {
        let raw = Host.current().localizedName ?? ProcessInfo.processInfo.hostName
        let first = raw.split(separator: ".").first.map(String.init) ?? "Mac"
        return first.isEmpty ? "Mac" : first
    }
}

struct OutpostHardware: Codable, Sendable, Equatable {
    var os: String
    var arch: String
    var cpus: Int
    var memoryMB: Int

    static var current: Self {
        #if arch(arm64)
        let architecture = "arm64"
        #elseif arch(x86_64)
        let architecture = "amd64"
        #else
        let architecture = "unknown"
        #endif
        return Self(
            os: "darwin",
            arch: architecture,
            cpus: ProcessInfo.processInfo.processorCount,
            memoryMB: Int(ProcessInfo.processInfo.physicalMemory / 1_048_576))
    }
}

struct OutpostModel: Codable, Identifiable, Sendable, Equatable {
    var name: String
    var size: Int64
    var parameterSize: String?
    var quantization: String?
    var modifiedAt: String?
    var contextTokens: Int?
    var capabilities: [String]?
    var loaded: Bool

    var id: String { name }
    var label: String { name.hasSuffix(":latest") ? String(name.dropLast(7)) : name }
    var supportsTools: Bool? { capabilities.map { $0.contains("tools") } }

    var detail: String {
        var parts: [String] = []
        if let parameterSize, !parameterSize.isEmpty { parts.append(parameterSize) }
        if let quantization, !quantization.isEmpty { parts.append(quantization) }
        if size > 0 { parts.append(Self.fileSize(size)) }
        if let contextTokens { parts.append("\(Self.shortTokens(contextTokens)) context") }
        return parts.joined(separator: " · ")
    }

    static func fileSize(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useGB, .useMB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }

    static func shortTokens(_ count: Int) -> String {
        guard count >= 1_000 else { return "\(count)" }
        let value = count < 999_950 ? Double(count) / 1_000 : Double(count) / 1_000_000
        let suffix = count < 999_950 ? "k" : "M"
        let rounded = (value * 10).rounded() / 10
        return rounded == rounded.rounded() ? "\(Int(rounded))\(suffix)" : String(format: "%.1f%@", rounded, suffix)
    }
}

struct OllamaSnapshot: Sendable, Equatable {
    var isOnline: Bool
    var version: String
    var models: [OutpostModel]
}

struct PullProgress: Sendable, Equatable {
    var status: String
    var completed: Int64
    var total: Int64

    var fraction: Double? {
        guard total > 0 else { return nil }
        return min(1, max(0, Double(completed) / Double(total)))
    }
}

struct EngineSnapshot: Sendable, Equatable {
    var configuration: OutpostConfiguration
    var hardware: OutpostHardware
    var ollama: OllamaSnapshot
    var addresses: [String]
    var isListening: Bool
    var serverError: String?
}
