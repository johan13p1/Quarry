import AppKit
import CoreTransferable
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    nonisolated static let quarryChat = UTType(exportedAs: "com.johan.Quarry.chat", conformingTo: .data)
}

extension ChatReference: Transferable {
    nonisolated static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .quarryChat)
    }
}

extension EnvironmentValues {
    @Entry var isChatPaneActive = true
    @Entry var chatPaneID: UUID?
}

struct ChatWorkspaceView: View {
    @Environment(AppState.self) private var state
    var isFullScreen = false

    var body: some View {
        GeometryReader { geometry in
            let widths = state.workspace.widths(in: geometry.size.width)
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    HStack(spacing: 0) {
                        ForEach(Array(state.workspace.panes.enumerated()), id: \.element.id) { index, pane in
                            ChatPaneView(
                                pane: pane,
                                readingWidth: Theme.readingWidth(
                                    for: widths[index], isFullScreen: isFullScreen))
                                .frame(width: widths[index], height: geometry.size.height)
                                .id(pane.id)

                            if index < widths.count - 1 {
                                ChatPaneDivider(workspace: state.workspace, index: index, widths: widths)
                            }
                        }
                    }
                    .frame(height: geometry.size.height)
                }
                .onChange(of: state.workspace.activePaneID) { _, id in
                    withAnimation(Theme.glide) { proxy.scrollTo(id, anchor: .center) }
                }
            }
        }
        .coordinateSpace(name: "chat-workspace")
        .task(id: state.workspace.openChats) {
            let keys = Set(state.workspace.openChats.compactMap { chat -> String? in
                if case .openClaw(let key) = chat { return key }
                return nil
            })
            await state.openClaw.showSessions(keys)
        }
    }
}

private struct ChatPaneView: View {
    @Environment(AppState.self) private var state
    let pane: ChatPane
    let readingWidth: CGFloat

    private var isActive: Bool { pane.id == state.workspace.activePaneID }

    var body: some View {
        content
            .id(pane.chat)
            .environment(\.isChatPaneActive, isActive)
            .environment(\.chatPaneID, pane.id)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.surface)
            .overlay(alignment: .topTrailing) {
                if state.workspace.panes.count > 1 { closeButton }
            }
            .contentShape(Rectangle())
            .simultaneousGesture(TapGesture().onEnded { state.focusPane(pane.id) })
            .clipped()
    }

    @ViewBuilder
    private var content: some View {
        switch pane.chat {
        case .openClaw(let key):
            OpenClawChatView(readingWidth: readingWidth)
                .environment(state.openClaw.chatSession(key))
        case .local(let id):
            ChatView(readingWidth: readingWidth)
                .environment(state.localChat(id))
        case nil:
            ChatView(readingWidth: readingWidth)
                .environment(state.localChat(nil))
        }
    }

    private var closeButton: some View {
        Button { state.closePane(pane.id) } label: {
            QuarryIcon(glyph: .close, size: 9)
                .foregroundStyle(Theme.textTertiary)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.top, 3)
        .padding(.trailing, 6)
        .help("Close this pane — keep the chat")
        .accessibilityLabel("Close chat pane")
    }
}

private struct ChatPaneDivider: View {
    let workspace: ChatWorkspace
    let index: Int
    let widths: [Double]
    @State private var startingWidths: [Double]?
    @State private var hovering = false

    var body: some View {
        Rectangle()
            .fill(hovering || startingWidths != nil ? Theme.accentSoft : Theme.surface)
            .overlay {
                Rectangle().fill(hovering ? Theme.accent : Theme.hairline).frame(width: 1)
            }
            .frame(width: ChatWorkspace.dividerWidth)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("chat-workspace"))
                .onChanged { value in
                    if startingWidths == nil { startingWidths = widths }
                    workspace.resize(after: index, translation: value.translation.width,
                                     startingWidths: startingWidths ?? widths)
                }
                .onEnded { _ in startingWidths = nil })
            .simultaneousGesture(TapGesture(count: 2).onEnded { workspace.equalizeWidths() })
            .onHover { inside in
                guard inside != hovering else { return }
                hovering = inside
                if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
            }
            .onDisappear { if hovering { NSCursor.pop() } }
            .help("Drag to resize · double-click for equal widths")
            .accessibilityLabel("Resize chat panes")
            .accessibilityAdjustableAction { direction in
                workspace.resize(after: index,
                                 translation: direction == .increment ? 40 : -40,
                                 startingWidths: widths)
            }
    }
}
