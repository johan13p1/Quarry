import Foundation
import Observation

/// Die Identität eines Chats ist unabhängig von der Spalte, die ihn zeigt.
nonisolated enum ChatReference: Hashable, Codable, Sendable {
    case local(UUID)
    case openClaw(String)
}

struct ChatPane: Identifiable, Equatable {
    var id = UUID()
    var chat: ChatReference?
}

/// Nur Fensteranordnung und Fokus. Schließen einer Spalte löscht keinen Chat.
@Observable
@MainActor
final class ChatWorkspace {
    static let minimumPaneWidth: Double = 380
    static let dividerWidth: Double = 7

    private(set) var panes: [ChatPane]
    private(set) var activePaneID: UUID
    private var resizedWidths: [UUID: Double] = [:]

    init() {
        let first = ChatPane()
        panes = [first]
        activePaneID = first.id
    }

    var activeChat: ChatReference? { panes.first { $0.id == activePaneID }?.chat }
    var openChats: [ChatReference] { panes.compactMap(\.chat) }

    func focus(_ id: UUID) {
        guard panes.contains(where: { $0.id == id }) else { return }
        activePaneID = id
    }

    /// Ein normaler Klick ersetzt nur die aktive Spalte. Bereits sichtbare
    /// Chats werden fokussiert, statt ein zweites Mal geöffnet zu werden.
    func select(_ chat: ChatReference?) {
        if let chat, let existing = panes.first(where: { $0.chat == chat }) {
            focus(existing.id)
            return
        }
        guard let index = panes.firstIndex(where: { $0.id == activePaneID }) else { return }
        panes[index].chat = chat
    }

    func openBeside(_ chat: ChatReference, paneID: UUID) {
        if let existing = panes.first(where: { $0.chat == chat }) {
            focus(existing.id)
            return
        }
        guard let index = panes.firstIndex(where: { $0.id == paneID }) else { return }
        if panes[index].chat == nil {
            panes[index].chat = chat
            focus(paneID)
            return
        }
        let pane = ChatPane(chat: chat)
        panes.insert(pane, at: index + 1)
        focus(pane.id)
    }

    func close(_ id: UUID) {
        guard let index = panes.firstIndex(where: { $0.id == id }), panes.count > 1 else { return }
        panes.remove(at: index)
        resizedWidths[id] = nil
        if activePaneID == id { activePaneID = panes[min(index, panes.count - 1)].id }
        if panes.count == 1 { resizedWidths.removeAll() }
    }

    func remove(_ chat: ChatReference) {
        guard let pane = panes.first(where: { $0.chat == chat }) else { return }
        if panes.count == 1 {
            panes[0].chat = nil
        } else {
            close(pane.id)
        }
    }

    /// Ohne manuelle Größenwahl teilen sich die Spalten den vorhandenen
    /// Platz. Unterhalb der Mindestbreite wächst die horizontal scrollbare Fläche.
    func widths(in availableWidth: Double) -> [Double] {
        let usable = max(0, availableWidth - Double(panes.count - 1) * Self.dividerWidth)
        if panes.count == 1 { return [max(Self.minimumPaneWidth, usable)] }
        let widths = panes.map { max(Self.minimumPaneWidth, resizedWidths[$0.id] ?? 0) }
        let extra = max(0, usable - widths.reduce(0, +)) / Double(panes.count)
        return widths.map { $0 + extra }
    }

    func resize(after index: Int, translation: Double, startingWidths: [Double]) {
        guard index >= 0, index + 1 < panes.count,
              startingWidths.count == panes.count, translation.isFinite else { return }
        var widths = startingWidths
        widths[index] = max(Self.minimumPaneWidth, startingWidths[index] + translation)
        let movement = widths[index] - startingWidths[index]
        widths[index + 1] = max(Self.minimumPaneWidth, startingWidths[index + 1] - movement)
        for (pane, width) in zip(panes, widths) { resizedWidths[pane.id] = width }
    }

    func equalizeWidths() { resizedWidths.removeAll() }
}
