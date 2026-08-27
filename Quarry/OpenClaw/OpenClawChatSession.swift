import Foundation
import Observation

/// Eine Spalte bindet sich fest an einen Sitzungsschlüssel. Verbindung,
/// Modellkatalog und Gateway-Ereignisse bleiben beim gemeinsamen Hub.
@dynamicMemberLookup
@Observable
@MainActor
final class OpenClawChatSession {
    unowned let shared: OpenClawHub
    let key: String
    var draft = ""
    var attachments: [OpenClawAttachment] = []
    var error: String?

    init(hub: OpenClawHub, key: String) {
        shared = hub
        self.key = key
    }

    subscript<Value>(dynamicMember keyPath: KeyPath<OpenClawHub, Value>) -> Value {
        shared[keyPath: keyPath]
    }

    var selectedKey: String? { key }
    var messages: [ChatMessage] { shared.messages(for: key) }
    var contextUsage: OpenClawContextUsage { shared.contextUsage(for: key) }
    var isRunning: Bool { shared.isRunning(key) }
    var runStartedAt: Date? { shared.runStartedAt(for: key) }
    var streamingText: String { shared.streamingText(for: key) }
    var runCalls: [ToolCall] { shared.runCalls(for: key) }
    var runTokens: Int { shared.runTokens(for: key) }
    var runTokensAreEstimated: Bool { shared.runTokensAreEstimated(for: key) }
    var availableThinkingStrengths: [OpenClawHub.ThinkingStrength] {
        shared.availableThinkingStrengths(for: key)
    }
    var activeThinkingStrength: OpenClawHub.ThinkingStrength {
        shared.activeThinkingStrength(for: key)
    }
    var thinkingStrengthIndex: Int {
        availableThinkingStrengths.firstIndex(of: activeThinkingStrength) ?? 0
    }
    var activeModelLabel: String { shared.activeModelLabel(for: key) }
    var activeContextTokens: Int? { shared.activeContextTokens(for: key) }
    var isModelSwitching: Bool { shared.isModelSwitching(for: key) }
    var isUsingGatewayDefaultModel: Bool { shared.isUsingGatewayDefaultModel(for: key) }
    var lastError: String? {
        get { error ?? shared.lastError }
        set {
            error = newValue
            if newValue == nil { shared.lastError = nil }
        }
    }

    func isActiveModel(_ model: OpenClawModel) -> Bool { shared.isActiveModel(model, for: key) }
    func setModel(_ model: OpenClawModel?) { shared.setModel(model, for: key) }
    func setThinkingStrength(_ strength: OpenClawHub.ThinkingStrength) {
        shared.setThinkingStrength(strength, for: key)
    }
    func refreshModels() async { await shared.refreshModels() }
    func refreshSessions() async { await shared.refreshSessions() }
    func reconnect() async { await shared.reconnect() }
    func abort() async { await shared.abort(in: key) }
    func send(_ text: String, attachments: [OpenClawAttachment]) async -> Bool {
        await shared.send(text, attachments: attachments, in: key)
    }
}
