import SwiftUI

/// Verwaltung der Plugin-Server. Wohnt neben den Modellen im
/// Einstellungsfenster (⌘,).
struct PluginSettingsView: View {
    @Environment(AppState.self) private var state
    @State private var showAdd = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsHeader(
                title: "Plugins",
                subtitle: "MCP servers add tools to every chat. They run as programs "
                    + "on this Mac with your rights.")

            ScrollView {
                VStack(spacing: 6) {
                    // Graphify steht über den Servern, weil es keiner ist:
                    // Es liefert kein Werkzeug über eine Leitung, sondern
                    // einen fertigen Graphen auf der Platte.
                    GraphifyCard()

                    if state.mcp.servers.isEmpty {
                        Text("No MCP servers yet — add one below with a name and the "
                             + "command that starts it.")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 4)
                    } else {
                        ForEach(state.mcp.servers) { server in
                            PluginRow(server: server)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
            }

            SettingsFooter(title: "Add Plugin") { showAdd = true }
        }
        .sheet(isPresented: $showAdd) {
            AddPluginSheet()
        }
    }
}

// MARK: - Zeile

private struct PluginRow: View {
    @Environment(AppState.self) private var state
    let server: MCPServerConfig
    @State private var hovering = false

    private var connection: MCPConnection? { state.mcp.connection(for: server.id) }
    private var status: MCPConnection.Status { connection?.status ?? .stopped }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 9) {
                StatusDot(status: status)
                QuarryIcon(glyph: .plugin, size: 14)
                    .foregroundStyle(status.isRunning ? Theme.accent : Theme.textTertiary)
                Text(server.name)
                    .font(.system(size: 13, weight: .medium))
                Spacer(minLength: 8)
                QuarrySwitch(
                    isOn: Binding(
                        get: { server.isEnabled },
                        set: { state.mcp.setEnabled($0, for: server.id) }),
                    width: 32)
                IconButton(glyph: .trash, size: 13, help: "Remove plugin") {
                    state.mcp.remove(server.id)
                }
                .opacity(hovering ? 1 : 0.35)
            }

            Text(server.command)
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
                .truncationMode(.middle)

            HStack(spacing: 12) {
                Text(statusText)
                    .font(.system(size: 10.5))
                    .foregroundStyle(isFailure ? Theme.warning : Theme.textTertiary)

                Spacer(minLength: 0)

                HStack(spacing: 6) {
                    QuarryCheck(
                        isOn: Binding(
                            get: { server.isTrusted },
                            set: { state.mcp.setTrusted($0, for: server.id) }),
                        size: 13)
                    Text("Run without asking")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.textSecondary)
                }

                Button("Reconnect") {
                    Task { await state.mcp.connect(server.id) }
                }
                .quarryButton(.quiet)
                .disabled(!server.isEnabled)
            }
        }
        .padding(11)
        .background(Theme.raised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Theme.hairline, lineWidth: 1))
        .onHover { hovering = $0 }
        .animation(Theme.fade, value: hovering)
    }

    private var isFailure: Bool {
        if case .failed = status { return true }
        return false
    }

    private var statusText: String {
        switch status {
        case .running:
            let count = connection?.tools.count ?? 0
            return count == 1 ? "1 tool" : "\(count) tools"
        case .starting: return "connecting …"
        case .stopped: return "off"
        case .failed(let reason): return reason
        }
    }
}

/// Der Punkt links. Beim Verbinden pulsiert er, damit man sieht, dass etwas
/// läuft, statt auf eine tote Anzeige zu starren.
private struct StatusDot: View {
    var status: MCPConnection.Status
    @State private var pulsing = false

    var body: some View {
        Circle()
            .fill(colour)
            .frame(width: 7, height: 7)
            .scaleEffect(status == .starting && pulsing ? 1.5 : 1)
            .opacity(status == .starting && pulsing ? 0.5 : 1)
            .animation(
                status == .starting
                    ? .easeInOut(duration: 0.7).repeatForever(autoreverses: true)
                    : Theme.fade,
                value: pulsing)
            .onAppear { pulsing = true }
    }

    private var colour: Color {
        switch status {
        case .running: return Theme.accent
        case .starting: return Theme.textSecondary
        case .failed: return Theme.warning
        case .stopped: return Theme.textTertiary.opacity(0.5)
        }
    }
}

// MARK: - Hinzufügen

struct AddPluginSheet: View {
    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var command = ""
    @State private var environment = ""
    @FocusState private var nameFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            SheetTitle(glyph: .plugin, text: "Add Plugin")

            field("Name", hint: "Shown in the transcript and used as the tool prefix.") {
                QuarryField(placeholder: "Filesystem", text: $name)
                    .focused($nameFocused)
            }

            field("Command", hint: "Runs in a login shell, so npx and uvx are on the PATH.") {
                QuarryField(
                    placeholder: "npx -y @modelcontextprotocol/server-filesystem ~/Documents",
                    text: $command,
                    monospaced: true)
            }

            field("Environment", hint: "One KEY=value per line. For tokens the server needs.") {
                TextEditor(text: $environment)
                    .font(.system(size: 12, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .padding(6)
                    .frame(height: 56)
                    .background(
                        Theme.sunken,
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(Theme.hairline, lineWidth: 1))
            }

            HStack(alignment: .top, spacing: 8) {
                QuarryIcon(glyph: .warning, size: 13)
                    .foregroundStyle(Theme.warning)
                Text("A plugin server is third-party code with your user rights, and its "
                     + "output reaches the model. Only add servers you trust.")
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.system(size: 11))
            .foregroundStyle(Theme.textSecondary)
            .padding(10)
            .background(Theme.warningSoft, in: RoundedRectangle(cornerRadius: 8, style: .continuous))

            HStack(spacing: 8) {
                Spacer()
                Button("Cancel") { dismiss() }
                    .quarryButton(.quiet)
                    .keyboardShortcut(.cancelAction)
                Button("Add", action: commit)
                    .quarryButton(.primary)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!isValid)
            }
        }
        .padding(20)
        .frame(width: 480)
        .background(Theme.surface)
        .onAppear { nameFocused = true }
    }

    private func field<Content: View>(
        _ title: String, hint: String, @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title.uppercased()).sectionLabel()
            content()
            Text(hint)
                .font(.system(size: 11))
                .foregroundStyle(Theme.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var isValid: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func commit() {
        var variables: [String: String] = [:]
        for line in environment.split(separator: "\n") {
            // Ohne `omittingEmptySubsequences: false` fällt „KEY=“ heraus:
            // die leere Hälfte verschwindet, und die Zeile sieht aus wie eine
            // ohne Gleichheitszeichen. Ein leerer Wert ist aber einer.
            let parts = line
                .split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                .map(String.init)
            guard parts.count == 2 else { continue }
            let key = parts[0].trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty else { continue }
            variables[key] = parts[1].trimmingCharacters(in: .whitespaces)
        }

        state.mcp.add(
            MCPServerConfig(
                name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                command: command.trimmingCharacters(in: .whitespacesAndNewlines),
                environment: variables))
        dismiss()
    }
}
