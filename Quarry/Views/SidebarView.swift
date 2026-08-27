import AppKit
import SwiftUI

/// Der Umschalter für die Seitenleiste — nur das Zeichen, keine Kapsel
/// drumherum. Solange die Leiste offen ist, sitzt er oben rechts in ihr;
/// ist sie zu, wandert er in die Titelzeile.
struct SidebarToggle: View {
    var action: () -> Void

    var body: some View {
        IconButton(
            glyph: .sidebar, size: 15,
            help: "Show or hide the sidebar (⌘\\)",
            action: action)
            .keyboardShortcut("\\", modifiers: .command)
    }
}

/// Was gerade umbenannt wird. Ein Ziel für beide Fälle, damit nur ein
/// einziges Sheet an der Leiste hängt.
enum RenameTarget: Identifiable {
    case project(Project)
    case conversation(Conversation)

    var id: UUID {
        switch self {
        case .project(let project): return project.id
        case .conversation(let convo): return convo.id
        }
    }
}

struct SidebarView: View {
    @Environment(AppState.self) private var state
    @State private var renaming: RenameTarget?
    /// Welches Projekt gerade unter einem gezogenen Chat liegt.
    @State private var dropTarget: UUID?
    @State private var looseTargeted = false
    /// Im Vollbild rücken die Zeichen oben nach links auf.
    var isFullScreen = false
    var onCollapse: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header

            newRow
                .padding(.horizontal, 8)
                .padding(.top, 6)
                .padding(.bottom, 8)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(state.sortedProjects) { project in
                        projectBlock(project)
                    }
                    if !state.looseConversations.isEmpty {
                        looseBlock
                    }
                    if state.openClawEnabled {
                        OpenClawSidebarSection()
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 12)
            }
            .overlay {
                // Der OpenClaw-Block ist selbst schon Inhalt — steht er da,
                // legte sich der Hinweis nur darüber.
                if state.projects.isEmpty && state.conversations.isEmpty
                    && !(state.openClawEnabled && state.openClaw.isConfigured) {
                    emptyHint
                }
            }
        }
        // Exakt dieselbe Fläche wie der Chat. Jeder eigene Ton für die Leiste
        // erzeugt oben eine Kante gegen die Titelleiste — getrennt wird hier
        // über die Haarlinie, nicht über die Farbe.
        .background(Theme.surface)
        .sheet(item: $renaming) { target in
            renameSheet(for: target)
        }
    }

    // MARK: - Kopfzeile

    /// Ganz oben in der Titelzeile, direkt rechts neben den Ampelknöpfen.
    /// Weiter links geht nicht — dort sitzen sie. Ausser im Vollbild: dort
    /// sitzen sie nicht.
    private var header: some View {
        HStack(spacing: 2) {
            SidebarToggle(action: onCollapse)
            UsageButton()
            SettingsButton()
            Spacer(minLength: 0)
        }
        .padding(.leading, Theme.titleBarLeadingInset(isFullScreen: isFullScreen))
        .padding(.trailing, 7)
        .frame(height: Theme.titleBarHeight)
    }

    // MARK: - Neu

    private var newRow: some View {
        QuarryMenu(width: 210) {
            HStack(spacing: 9) {
                QuarryIcon(glyph: .plus, size: 11, weight: 2)
                    .foregroundStyle(.white)
                    .frame(width: 19, height: 19)
                    .background(Theme.accent, in: Circle())
                Text("New")
                    .font(.system(size: 13, weight: .medium))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .background(
                Theme.raised,
                in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(Theme.hairline, lineWidth: 1))
            .contentShape(Rectangle())
        } content: {
            QuarryMenuRow(title: "New Chat", glyph: .plus) {
                state.newConversation()
            }
            QuarryMenuRow(title: "New Project", glyph: .folder) {
                createProject()
            }
        }
    }

    // MARK: - Projekt

    private func projectBlock(_ project: Project) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            projectHeader(project)
            if project.isExpanded {
                ForEach(state.conversations(in: project.id)) { convo in
                    ChatRow(convo: convo, indented: true) {
                        renaming = .conversation(convo)
                    }
                }
            }
        }
        .padding(.top, 10)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(dropTarget == project.id ? Theme.accentSoft : .clear))
        // Ein hierher gezogener Chat wandert in dieses Projekt.
        .dropDestination(for: ChatReference.self) { chats, _ in
            let moved = chats.compactMap { chat -> UUID? in
                guard case .local(let id) = chat, state.containsChat(chat) else { return nil }
                return id
            }
            for id in moved { state.move(id, to: project.id) }
            return !moved.isEmpty
        } isTargeted: { targeted in
            dropTarget = targeted ? project.id : (dropTarget == project.id ? nil : dropTarget)
        }
        .animation(Theme.fade, value: dropTarget)
    }

    private func projectHeader(_ project: Project) -> some View {
        HStack(spacing: 4) {
            Button {
                withAnimation(Theme.unfold) {
                    state.toggleExpansion(project.id)
                }
            } label: {
                HStack(spacing: 5) {
                    Text(project.name.uppercased())
                        .sectionLabel()
                        .lineLimit(1)
                    QuarryIcon(glyph: .chevron, size: 9, weight: 2)
                        .foregroundStyle(Theme.textTertiary)
                        .rotationEffect(.degrees(project.isExpanded ? 90 : 0))
                    // Solange der Codegraph gebaut wird, dreht sich hier etwas.
                    // Mehr braucht es nicht: Der Bau kostet nichts, dauert
                    // kurz, und wenn er scheitert, arbeitet Quarry wie zuvor.
                    if state.graphify.state(for: project.folderURL ?? homeFolder).isBusy {
                        ThinkingGlyph(size: 10)
                            .help("Building the code graph …")
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                state.newConversation(in: project.id)
            } label: {
                QuarryIcon(glyph: .plus, size: 10, weight: 1.8)
                    .foregroundStyle(Theme.textTertiary)
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("New chat in “\(project.name)”")
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 4)
        .contextMenu {
            Button("Rename …") { renaming = .project(project) }
            Button(project.folderPath == nil ? "Choose Folder …" : "Change Folder …") {
                chooseFolder(for: project)
            }
            if project.folderPath != nil {
                Button("Remove Folder") { state.setFolder(nil, for: project.id) }
            }
            Divider()
            Button("Delete Project", role: .destructive) { state.deleteProject(project.id) }
        }
        .help(project.folderPath ?? "No folder — commands run in the home directory")
    }

    // MARK: - Chats ohne Projekt

    private var looseBlock: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text("NO PROJECT")
                .sectionLabel()
                .padding(.horizontal, 8)
                .padding(.bottom, 4)
            ForEach(state.looseConversations) { convo in
                ChatRow(convo: convo, indented: false) {
                    renaming = .conversation(convo)
                }
            }
        }
        .padding(.top, 10)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(looseTargeted ? Theme.accentSoft : .clear))
        .dropDestination(for: ChatReference.self) { chats, _ in
            let moved = chats.compactMap { chat -> UUID? in
                guard case .local(let id) = chat, state.containsChat(chat) else { return nil }
                return id
            }
            for id in moved { state.move(id, to: nil) }
            return !moved.isEmpty
        } isTargeted: { looseTargeted = $0 }
        .animation(Theme.fade, value: looseTargeted)
    }

    // MARK: - Leerzustand

    private var emptyHint: some View {
        VStack(spacing: 8) {
            QuarryIcon(glyph: .folder, size: 22)
                .foregroundStyle(Theme.textTertiary)
            Text("Nothing here yet")
                .font(.system(size: 12.5, weight: .medium))
            Text("Start a chat or a project above.")
                .font(.system(size: 11))
                .foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 20)
    }

    // MARK: - Aktionen

    @ViewBuilder
    private func renameSheet(for target: RenameTarget) -> some View {
        switch target {
        case .project(let project):
            RenameSheet(title: "Name this project", name: project.name) { newName in
                state.renameProject(project.id, to: newName)
            }
        case .conversation(let convo):
            RenameSheet(title: "Name this chat", name: convo.title) { newName in
                state.renameConversation(convo.id, to: newName)
            }
        }
    }

    private func createProject() {
        let project = state.newProject()
        // Aus dem sich schließenden Menü heraus geht das Sheet sonst verloren.
        Task { @MainActor in renaming = .project(project) }
    }

    private var homeFolder: URL { FileManager.default.homeDirectoryForCurrentUser }

    private func chooseFolder(for project: Project) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        panel.message = "Working directory for “\(project.name)”"
        panel.directoryURL = project.folderURL
        guard panel.runModal() == .OK, let url = panel.url else { return }
        state.setFolder(url, for: project.id)
    }
}

// MARK: - Chatzeile

/// Eine Zeile im Verlauf der Seitenleiste. Eigener Marker statt Systemauswahl:
/// ein kupferner Strich links, kein blauer Balken.
private struct ChatRow: View {
    @Environment(AppState.self) private var state
    let convo: Conversation
    let indented: Bool
    let onRename: () -> Void

    @State private var hovering = false

    private var selected: Bool { convo.id == state.selectedConversationID }

    var body: some View {
        HStack(spacing: 9) {
            RoundedRectangle(cornerRadius: 1, style: .continuous)
                .fill(marker)
                .frame(width: 2, height: 13)
            Text(convo.title)
                .font(.system(size: 13))
                .foregroundStyle(selected ? Color.primary : Color.primary.opacity(0.72))
                .lineLimit(1)
            Spacer(minLength: 0)
            if state.localChat(convo.id).isRunning {
                ThinkingGlyph(size: 11)
            }
        }
        .padding(.leading, indented ? 12 : 8)
        .padding(.trailing, 8)
        .padding(.vertical, 6)
        .background(
            background,
            in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .animation(Theme.fade, value: hovering)
        .animation(Theme.glide, value: selected)
        .onTapGesture {
            withAnimation(Theme.glide) { state.selectLocal(convo.id) }
        }
        .draggable(ChatReference.local(convo.id)) {
            HStack(spacing: 7) {
                QuarryIcon(glyph: .file, size: 11)
                Text(convo.title).font(.system(size: 12)).lineLimit(1)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(Theme.raised, in: Capsule())
        }
        .contextMenu {
            Button("Rename …", action: onRename)
            moveMenu
            Divider()
            Button("Delete Chat", role: .destructive) { state.deleteConversation(convo.id) }
        }
    }

    private var marker: Color {
        if selected { return Theme.accent }
        return Color.secondary.opacity(hovering ? 0.5 : 0.25)
    }

    private var background: Color {
        if selected { return Theme.accentSoft }
        return hovering ? Theme.raised : .clear
    }

    private var moveMenu: some View {
        Menu("Move to") {
            ForEach(state.sortedProjects) { project in
                Button(project.name) { state.move(convo.id, to: project.id) }
            }
            if convo.projectID != nil {
                Divider()
                Button("No Project") { state.move(convo.id, to: nil) }
            }
        }
    }
}

// MARK: - Umbenennen

/// Ein Dialog für Projekte und Chats — beide brauchen dasselbe Feld.
struct RenameSheet: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let commit: (String) -> Void

    @State private var name: String
    @FocusState private var focused: Bool

    init(title: String, name: String, commit: @escaping (String) -> Void) {
        self.title = title
        self.commit = commit
        _name = State(initialValue: name)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title)
                .font(.system(size: 15, weight: .semibold))
            QuarryField(placeholder: "Name", text: $name)
                .focused($focused)
                .onSubmit(save)
            HStack(spacing: 8) {
                Spacer()
                Button("Cancel") { dismiss() }
                    .quarryButton(.quiet)
                    .keyboardShortcut(.cancelAction)
                Button("Save", action: save)
                    .quarryButton(.primary)
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 340)
        .onAppear { focused = true }
    }

    private func save() {
        commit(name)
        dismiss()
    }
}
