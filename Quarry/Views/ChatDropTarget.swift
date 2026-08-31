import AppKit
import CoreTransferable
import Observation
import SwiftUI
import UniformTypeIdentifiers

/// One drop region handles both payloads. Nesting a chat drop destination
/// around a file drop destination lets the inner region claim the session.
@MainActor
struct ChatDropReceiver {
    enum Kind { case chat, file }

    static let contentTypes: [UTType] = [.quarryChat, .fileURL]
    var canAcceptChats = true
    var canAcceptFiles: Bool
    var onChats: ([ChatReference]) -> Bool
    var onFiles: ([URL]) -> Bool
    var onError: (String) -> Void

    func kind(of providers: [NSItemProvider]) -> Kind? {
        // A chat is never an attachment, even if a provider offers a file or
        // text fallback. It also remains droppable while the chat is running.
        if providers.contains(where: { $0.hasItemConformingToTypeIdentifier(UTType.quarryChat.identifier) }) {
            return canAcceptChats ? .chat : nil
        }
        if canAcceptFiles,
           providers.contains(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) {
            return .file
        }
        return nil
    }

    func receive(_ providers: [NSItemProvider]) async -> Bool {
        guard let kind = kind(of: providers) else { return false }
        do {
            switch kind {
            case .chat:
                var chats: [ChatReference] = []
                for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.quarryChat.identifier) {
                    let chat = try await load(ChatReference.self, from: provider)
                    if !chats.contains(chat) { chats.append(chat) }
                }
                return !chats.isEmpty && onChats(chats)
            case .file:
                var urls: [URL] = []
                for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                    let url = try await load(URL.self, from: provider)
                    if url.isFileURL { urls.append(url) }
                }
                return !urls.isEmpty && onFiles(urls)
            }
        } catch {
            onError("Could not read the dropped item: \(error.localizedDescription)")
            return false
        }
    }

    private func load<T: Transferable>(_ type: T.Type, from provider: NSItemProvider) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            _ = provider.loadTransferable(type: type) { result in
                continuation.resume(with: result)
            }
        }
    }
}

/// A completed drop must not be highlighted again by a late AppKit update
/// while SwiftUI is inserting and resizing the new pane.
@Observable
@MainActor
final class ChatDropFeedback {
    private(set) var kind: ChatDropReceiver.Kind?
    private(set) var generation = 0
    private var completed = false

    func begin() {
        generation += 1
        completed = false
        kind = nil
    }

    func target(_ kind: ChatDropReceiver.Kind?) {
        guard !completed else { return }
        self.kind = kind
    }

    func clear() { kind = nil }

    /// Vor macOS 26 gibt es keine Sitzungskennung. Dort reicht der erste
    /// Eintritt nach einem abgeschlossenen Drop als Beginn der nächsten
    /// AppKit-Drag-Sitzung.
    func beginLegacySessionIfNeeded() {
        guard completed else { return }
        begin()
    }

    func finish(generation expected: Int? = nil) {
        guard expected == nil || expected == generation else { return }
        completed = true
        kind = nil
    }
}

private struct ChatDropDelegate: DropDelegate {
    let receiver: ChatDropReceiver
    let feedback: ChatDropFeedback

    func validateDrop(info: DropInfo) -> Bool {
        receiver.kind(of: providers(in: info)) != nil
    }

    func dropEntered(info: DropInfo) {
        if #unavailable(macOS 26.0) { feedback.beginLegacySessionIfNeeded() }
        feedback.target(receiver.kind(of: providers(in: info)))
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        let kind = receiver.kind(of: providers(in: info))
        feedback.target(kind)
        return DropProposal(operation: kind == nil ? .cancel : .copy)
    }

    func dropExited(info: DropInfo) { feedback.clear() }

    func performDrop(info: DropInfo) -> Bool {
        let providers = providers(in: info)
        let generation = feedback.generation
        feedback.finish()
        guard receiver.kind(of: providers) != nil else { return false }
        // DropInfo is only valid during the callback. Capture its providers
        // and this pane's handler before asynchronously decoding anything.
        Task {
            defer { feedback.finish(generation: generation) }
            _ = await receiver.receive(providers)
        }
        return true
    }

    private func providers(in info: DropInfo) -> [NSItemProvider] {
        info.itemProviders(for: ChatDropReceiver.contentTypes)
    }
}

private struct ChatDropTarget: ViewModifier {
    @Environment(AppState.self) private var state
    @Environment(\.chatPaneID) private var paneID
    @State private var feedback = ChatDropFeedback()
    @Binding var fileTargeted: Bool
    var canAcceptFiles: Bool
    var onFiles: ([URL]) -> Bool
    var onError: (String) -> Void

    func body(content: Content) -> some View {
        content
            .onDrop(of: ChatDropReceiver.contentTypes, delegate: ChatDropDelegate(
                receiver: ChatDropReceiver(
                    canAcceptChats: paneID != nil,
                    canAcceptFiles: canAcceptFiles,
                    onChats: { chats in
                        guard let paneID else { return false }
                        var accepted = false
                        var insertionID = paneID
                        for chat in chats {
                            if state.openBeside(chat, paneID: insertionID) {
                                accepted = true
                                insertionID = state.workspace.activePaneID
                            }
                        }
                        return accepted
                    },
                    onFiles: onFiles,
                    onError: onError),
                feedback: feedback))
            .trackChatDropSession(feedback)
            .onChange(of: feedback.kind) { _, kind in
                fileTargeted = kind == .file
            }
            .onChange(of: state.workspace.panes) { _, _ in feedback.finish() }
            .onDisappear {
                feedback.finish()
                fileTargeted = false
            }
            .overlay {
                if feedback.kind == .chat {
                    ZStack {
                        Theme.accentSoft
                        RoundedRectangle(cornerRadius: 10)
                            .strokeBorder(Theme.accent, style: StrokeStyle(lineWidth: 2, dash: [7, 5]))
                        Label("Open chat beside this one", systemImage: "rectangle.split.2x1")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Theme.accent)
                            .padding(14)
                            .background(Theme.surface, in: Capsule())
                    }
                    .padding(8)
                    .allowsHitTesting(false)
                }
            }
    }
}

/// Die präzise Sitzungsbeobachtung ist neu in macOS 26. In älteren Systemen
/// übernimmt der Drop-Delegate den einfacheren Lebenszyklus, statt den ganzen
/// Drop-Bereich für das niedrigere Deployment Target unbaubar zu machen.
@available(macOS 26.0, *)
private struct ChatDropSessionModifier: ViewModifier {
    let feedback: ChatDropFeedback
    @State private var sessionID: DropSession.ID?

    func body(content: Content) -> some View {
        content.onDropSessionUpdated { session in
            if sessionID != session.id {
                sessionID = session.id
                feedback.begin()
            }
            switch session.phase {
            case .ended, .dataTransferCompleted: feedback.finish()
            case .exiting: feedback.clear()
            default: break
            }
        }
    }
}

private extension View {
    @ViewBuilder
    func trackChatDropSession(_ feedback: ChatDropFeedback) -> some View {
        if #available(macOS 26.0, *) {
            modifier(ChatDropSessionModifier(feedback: feedback))
        } else {
            self
        }
    }
}

extension View {
    func chatDropTarget(
        canAcceptFiles: Bool,
        fileTargeted: Binding<Bool>,
        onFiles: @escaping ([URL]) -> Bool,
        onError: @escaping (String) -> Void
    ) -> some View {
        modifier(ChatDropTarget(fileTargeted: fileTargeted, canAcceptFiles: canAcceptFiles,
                                onFiles: onFiles, onError: onError))
    }
}
