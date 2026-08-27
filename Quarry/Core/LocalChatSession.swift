import Foundation
import Observation

/// Eingabe und Agent-Lauf gehören zum Chat, nicht zur Auswahl in der Leiste.
@Observable
@MainActor
final class LocalChatSession {
    unowned let state: AppState
    let conversationID: UUID?
    var draft = ""
    var attachments: [MessageAttachment] = []
    var lastError: String?
    var isRunning = false
    var runStartedAt: Date?
    var runInputTokens = 0
    var runOutputTokens = 0
    private var runTask: Task<Void, Never>?

    init(state: AppState, conversationID: UUID?) {
        self.state = state
        self.conversationID = conversationID
    }

    var currentConversation: Conversation? {
        state.conversations.first { $0.id == conversationID }
    }

    var currentProject: Project? {
        guard let id = currentConversation?.projectID else { return nil }
        return state.projects.first { $0.id == id }
    }

    var workingDirectory: URL {
        currentProject?.folderURL ?? FileManager.default.homeDirectoryForCurrentUser
    }

    var selectedModelID: UUID? {
        get { currentConversation?.modelID ?? state.defaultModelID }
        set {
            if let index = state.conversations.firstIndex(where: { $0.id == conversationID }) {
                state.conversations[index].modelID = newValue
                state.persistConversations()
            }
            state.defaultModelID = newValue
        }
    }

    var selectedModel: ModelProfile? { state.models.first { $0.id == selectedModelID } }

    var permissionLevel: PermissionLevel {
        get { currentConversation?.resolvedPermissionLevel ?? .readOnly }
        set {
            guard let index = state.conversations.firstIndex(where: { $0.id == conversationID }) else { return }
            state.conversations[index].permissionLevel = newValue
            state.persistConversations()
        }
    }

    var agentModeEnabled: Bool {
        get { currentConversation?.resolvedAgentMode ?? false }
        set {
            guard let index = state.conversations.firstIndex(where: { $0.id == conversationID }) else { return }
            state.conversations[index].agentModeEnabled = newValue
            state.persistConversations()
        }
    }

    var teamModels: [ModelProfile] {
        guard agentModeEnabled else { return [] }
        return state.models.filter { state.agentTeam.contains($0.id) && $0.id != selectedModelID }
    }

    func readyForSending() -> LocalChatSession {
        guard conversationID == nil else { return self }
        return state.localChat(state.newConversation().id)
    }

    func setRunTask(_ task: Task<Void, Never>?) { runTask = task }

    func cancelRun() {
        runTask?.cancel()
        // Der Lauf bleibt bis zum tatsächlichen Ende gesperrt. Sonst könnte
        // sein spätes defer bereits den nächsten Lauf zurücksetzen.
        if let conversationID { state.denyApprovals(for: conversationID) }
    }
}
