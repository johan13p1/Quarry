import SwiftUI

/// Der OpenClaw-Block in der Seitenleiste.
///
/// Er steht unter den Projekten und erscheint nur, wenn auf diesem Rechner
/// überhaupt ein OpenClaw eingerichtet ist — sonst wäre es ein Abschnitt, der
/// nie etwas zeigt.
struct OpenClawSidebarSection: View {
    @Environment(AppState.self) private var state
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openURL) private var openURL
    @State private var renaming: String?
    @State private var renamingProject: OpenClawHub.LocalProject?
    /// Welches Projekt gerade unter dem gezogenen Chat liegt.
    @State private var dropTarget: UUID?
    @State private var looseTargeted = false

    private var hub: OpenClawHub { state.openClaw }

    var body: some View {
        if hub.isConfigured || hub.status.isOnline {
            VStack(alignment: .leading, spacing: 1) {
                sectionDivider
                controls

                if hub.isStartingGateway {
                    infoRow("Starting the local gateway …")
                } else if hub.isRecovering {
                    // Die Leitung ist weg, kommt aber gleich zurück. Die
                    // Liste bleibt so lange stehen und wird nur blasser: Sie
                    // ist einen Augenblick alt, nicht falsch — und ein leerer
                    // Kasten, der zwei Sekunden später wieder voll ist, war
                    // genau das Flackern, das diese Leiste unruhig machte.
                    if hub.sessions.isEmpty {
                        infoRow("Reconnecting …")
                    } else {
                        sessionRows.opacity(0.5)
                    }
                } else if hub.isConnectionBusy, hub.status != .connecting {
                    infoRow("Connecting …")
                } else {
                    switch hub.status {
                    case .online:
                        sessionRows
                        storeRow
                    case .connecting:
                        infoRow("Connecting …")
                    case .offline:
                        if hub.canStartLocalGateway { startGatewayRow }
                        actionRow("Connect", glyph: .bolt) {
                            Task { await hub.connect() }
                        }
                    case .failed(let reason):
                        infoRow(reason, warning: true)
                        if hub.canStartLocalGateway { startGatewayRow }
                        actionRow("Try again", glyph: .bolt) {
                            Task { await hub.reconnect() }
                        }
                    }
                }

                // Der Weg nach drüben. Er hängt nicht an der Leitung: Wenn
                // Quarry nicht verbindet, ist die Weboberfläche oft genau der
                // Ort, an dem man nachsieht, warum.
                if hub.dashboardURL != nil { dashboardRow }
            }
            .animation(Theme.fade, value: hub.isRecovering)
            // Der Abstand trennt zwei Welten, nicht zwei Zeilen: darüber die
            // Chats dieser App, darunter die eines fremden Gateways.
            .padding(.top, 34)
            .sheet(item: Binding(
                get: { renaming.map(RenameKey.init(key:)) },
                set: { renaming = $0?.key }
            )) { target in
                RenameSheet(
                    title: "Name this chat",
                    name: hub.sessions.first { $0.key == target.key }?.displayName ?? ""
                ) { newName in
                    hub.rename(target.key, to: newName)
                }
            }
            .sheet(item: $renamingProject) { project in
                RenameSheet(title: "Name this OpenClaw project", name: project.name) { name in
                    hub.renameLocalProject(project.id, to: name)
                }
            }
        }
    }

    /// `String` ist nicht `Identifiable` — für `sheet(item:)` braucht es eine
    /// Hülle.
    private struct RenameKey: Identifiable {
        let key: String
        var id: String { key }
    }

    // MARK: - Eigener Bereich

    /// Eine mittige Zwischenüberschrift statt einer weiteren Ordnerzeile.
    private var sectionDivider: some View {
        HStack(spacing: 9) {
            Rectangle()
                .fill(Theme.hairline)
                .frame(height: 1)
            HStack(spacing: 6) {
                ClawMark()
                Text("OPENCLAW")
                    .sectionLabel()
            }
            .fixedSize()
            Rectangle()
                .fill(Theme.hairline)
                .frame(height: 1)
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 7)
    }

    /// Status und Aktionen stehen unter dem Trenner und gehören damit nicht
    /// mehr optisch zur Überschrift oder zu den Projektordnern.
    private var controls: some View {
        HStack(spacing: 6) {
            statusDot
            Text(hub.statusLabel)
                .font(.system(size: 10.5))
                .foregroundStyle(Theme.textTertiary)
                .lineLimit(1)
            Spacer(minLength: 0)

            if hub.status.isOnline {
                Button {
                    let key = hub.newSession()
                    state.selectOpenClaw(key)
                } label: {
                    QuarryIcon(glyph: .plus, size: 10, weight: 1.8)
                        .foregroundStyle(Theme.textTertiary)
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("New OpenClaw chat")

                Button {
                    let project = hub.newLocalProject()
                    renamingProject = project
                } label: {
                    QuarryIcon(glyph: .folder, size: 10, weight: 1.7)
                        .foregroundStyle(Theme.textTertiary)
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("New local OpenClaw project")
            }
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 5)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(looseTargeted ? Theme.accentSoft : .clear))
        // Hierher gezogen heißt: raus aus jedem Projekt. Die Überschrift ist
        // dafür die einzige Stelle, die immer da ist — eine leere Liste unter
        // den Projekten hätte keine Fläche zum Treffen.
        .dropDestination(for: ChatReference.self) { chats, _ in
            let keys = chats.compactMap { chat -> String? in
                guard case .openClaw(let key) = chat, state.containsChat(chat) else { return nil }
                return key
            }
            for key in keys { hub.moveSession(key, to: nil) }
            return !keys.isEmpty
        } isTargeted: { looseTargeted = $0 }
        .animation(Theme.fade, value: looseTargeted)
        .help(statusHelp)
    }

    private var statusDot: some View {
        Circle()
            .fill(statusColor)
            .frame(width: 5, height: 5)
            .animation(Theme.fade, value: statusColor)
    }

    private var statusColor: Color {
        if hub.isStartingGateway { return Theme.Step.command }
        switch hub.status {
        case .online: return Theme.accent
        case .connecting: return Theme.Step.command
        case .failed: return Theme.warning
        case .offline: return Color.secondary.opacity(0.4)
        }
    }

    private var statusHelp: String {
        var parts = [hub.statusLabel]
        if let config = hub.config { parts.append(config.label) }
        if let version = hub.serverVersion { parts.append(version) }
        return parts.joined(separator: " · ")
    }

    // MARK: - Sitzungen

    /// Alle Chats in einer Liste — erst die Projekte, dann was in keinem
    /// steckt. Kanäle wie Telegram bekommen keinen eigenen Abschnitt mehr:
    /// sie sind auch nur Chats, tragen ihren Kanal im Namen und lassen sich
    /// genauso in Projekte einsortieren.
    private var sessionRows: some View {
        let loose = hub.sessions.filter { hub.projectID(for: $0.key) == nil }

        return VStack(alignment: .leading, spacing: 1) {
            ForEach(hub.localProjects) { project in
                projectBlock(project)
            }
            ForEach(loose) { session in
                OpenClawRow(session: session) { renaming = session.key }
            }
        }
    }

    private func projectBlock(_ project: OpenClawHub.LocalProject) -> some View {
        let inProject = hub.sessions.filter { project.sessionKeys.contains($0.key) }

        return VStack(alignment: .leading, spacing: 1) {
            projectHeader(project, count: inProject.count)
            if project.isExpanded {
                ForEach(inProject) { session in
                    OpenClawRow(session: session) { renaming = session.key }
                }
            }
        }
        .padding(.top, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(dropTarget == project.id ? Theme.accentSoft : .clear))
        // Ein Chat, der über dem Block hängt, gehört danach hier hinein.
        .dropDestination(for: ChatReference.self) { chats, _ in
            let keys = chats.compactMap { chat -> String? in
                guard case .openClaw(let key) = chat, state.containsChat(chat) else { return nil }
                return key
            }
            for key in keys { hub.moveSession(key, to: project.id) }
            return !keys.isEmpty
        } isTargeted: { targeted in
            dropTarget = targeted ? project.id : (dropTarget == project.id ? nil : dropTarget)
        }
        .animation(Theme.fade, value: dropTarget)
    }

    private func projectHeader(_ project: OpenClawHub.LocalProject, count: Int) -> some View {
        HStack(spacing: 4) {
            Button {
                withAnimation(Theme.unfold) { hub.toggleLocalProject(project.id) }
            } label: {
                HStack(spacing: 5) {
                    Text(project.name.uppercased())
                        .sectionLabel()
                        .lineLimit(1)
                    QuarryIcon(glyph: .chevron, size: 9, weight: 2)
                        .foregroundStyle(Theme.textTertiary)
                        .rotationEffect(.degrees(project.isExpanded ? 90 : 0))
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                let key = hub.newSession()
                hub.moveSession(key, to: project.id)
                state.selectOpenClaw(key)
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
            Button("Rename …") { renamingProject = project }
            Divider()
            Button("Delete Project", role: .destructive) {
                hub.deleteLocalProject(project.id)
            }
        }
        .help(count == 1 ? "1 chat" : "\(count) chats")
    }

    // MARK: - Store

    private var startGatewayRow: some View {
        actionRow("Start OpenClaw", glyph: .plugin) {
            Task { await hub.startGateway() }
        }
        .disabled(hub.isConnectionBusy)
    }

    private var storeRow: some View {
        actionRow("ClawHub", glyph: .bag) {
            openWindow(id: QuarryWindow.store)
        }
        .padding(.top, 8)
    }

    /// Die Control-UI des Gateways im Browser. Sie kann Dinge, die Quarry
    /// bewusst nicht nachbaut — Kanäle, Cron, Geräte — und liegt auf
    /// demselben Port wie die Leitung.
    private var dashboardRow: some View {
        actionRow("OpenClaw Dashboard", glyph: .globe) {
            guard let url = hub.dashboardURL else { return }
            openURL(url)
        }
        .padding(.top, hub.status.isOnline ? 0 : 8)
        .help("Open the OpenClaw control UI in your browser")
    }

    // MARK: - Bausteine

    private func actionRow(
        _ title: String, glyph: Glyph, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 9) {
                QuarryIcon(glyph: glyph, size: 12)
                    .foregroundStyle(Theme.textTertiary)
                    .frame(width: 13)
                Text(title)
                    .font(.system(size: 13))
                    .foregroundStyle(Color.primary.opacity(0.72))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func infoRow(_ text: String, warning: Bool = false) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(warning ? Theme.warning : Theme.textTertiary)
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
    }
}

// MARK: - Zeile

/// Eine Sitzung in der Leiste. Gleiche Form wie ein lokaler Chat, damit die
/// Leiste eine Liste bleibt und nicht in zwei zerfällt.
private struct OpenClawRow: View {
    @Environment(AppState.self) private var state
    let session: OpenClawSession
    var showsSurface = false
    let onRename: () -> Void

    @State private var hovering = false

    private var hub: OpenClawHub { state.openClaw }
    private var selected: Bool { state.workspace.activeChat == .openClaw(session.key) }

    var body: some View {
        HStack(spacing: 9) {
            RoundedRectangle(cornerRadius: 1, style: .continuous)
                .fill(marker)
                .frame(width: 2, height: 13)
            Text(showsSurface ? session.shortLabel : session.displayName)
                .font(.system(size: 13))
                .foregroundStyle(selected ? Color.primary : Color.primary.opacity(0.72))
                .lineLimit(1)
            Spacer(minLength: 0)
            if hub.isRunning(session.key) || session.isRunning {
                ThinkingGlyph(size: 11)
            }
        }
        .padding(.leading, 12)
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
            state.selectOpenClaw(session.key)
        }
        // Der Sitzungsschlüssel ist die Fracht: er identifiziert den Chat
        // eindeutig und die Ablegestelle braucht nichts weiter.
        .draggable(ChatReference.openClaw(session.key)) {
            HStack(spacing: 7) {
                QuarryIcon(glyph: .file, size: 11)
                Text(session.displayName).font(.system(size: 12)).lineLimit(1)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(Theme.raised, in: Capsule())
        }
        .contextMenu {
            Button("Rename …", action: onRename)
            if !hub.localProjects.isEmpty {
                Menu("Move to") {
                    ForEach(hub.localProjects) { project in
                        Button(project.name) { hub.moveSession(session.key, to: project.id) }
                    }
                    if hub.projectID(for: session.key) != nil {
                        Divider()
                        Button("No Project") { hub.moveSession(session.key, to: nil) }
                    }
                }
            }
            Divider()
            Button("Delete Chat", role: .destructive) {
                Task { await state.deleteOpenClaw(session.key) }
            }
        }
        .help(helpText)
    }

    private var helpText: String {
        var parts = [session.key]
        if let tokens = session.totalTokens, tokens > 0 {
            parts.append("\(Tokens.short(tokens)) tokens")
        }
        if let cost = session.estimatedCostUSD, cost > 0 {
            parts.append(String(format: "$%.4f", cost))
        }
        return parts.joined(separator: " · ")
    }

    private var marker: Color {
        if selected { return Theme.accent }
        return Color.secondary.opacity(hovering ? 0.5 : 0.25)
    }

    private var background: Color {
        if selected { return Theme.accentSoft }
        return hovering ? Theme.raised : .clear
    }
}
