import SwiftUI

/// Verbindungseinstellungen für OpenClaw.
///
/// Im Normalfall ist hier nichts zu tun: liegt auf diesem Rechner ein
/// eingerichtetes OpenClaw, findet Quarry Port und Token in dessen eigener
/// Konfiguration. Von Hand eingetragen wird nur, wer ein Gateway auf einem
/// anderen Rechner anspricht.
struct OpenClawSettingsView: View {
    @Environment(AppState.self) private var state

    @State private var host = ""
    @State private var port = ""
    @State private var token = ""
    @State private var showsManual = false

    private var hub: OpenClawHub { state.openClaw }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsHeader(
                title: "OpenClaw",
                subtitle: "Quarry talks to a running OpenClaw gateway. The agent, its "
                    + "tools and its skills stay over there.")

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    switchCard

                    // Alles Weitere hängt am Schalter darüber. Stehen bleibt
                    // es trotzdem: Wer nachsieht, ob sich das Einschalten
                    // lohnt, will sehen, was ihn dann erwartet.
                    Group {
                        statusCard
                        manualCard
                    }
                    .opacity(state.openClawEnabled ? 1 : 0.4)
                    .disabled(!state.openClawEnabled)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
            }
        }
        .animation(Theme.fade, value: state.openClawEnabled)
        .onAppear(perform: fillFields)
    }

    // MARK: - An oder aus

    /// Der Schalter für den ganzen Bereich.
    ///
    /// Er steht über allem anderen, weil alles andere an ihm hängt: der
    /// Abschnitt in der Leiste, die Sitzungen, der Block in der
    /// Nutzungsübersicht und die Leitung, die sonst im Hintergrund immer
    /// wieder versucht wird.
    private var switchCard: some View {
        QuarryCard {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Show OpenClaw")
                        .font(.system(size: 13, weight: .medium))
                    Text("Off by default — OpenClaw is a second program that has to be "
                         + "running on this Mac. Without it there is nothing here to show, "
                         + "and nothing to connect to.")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                QuarrySwitch(isOn: Binding(
                    get: { state.openClawEnabled },
                    set: { state.openClawEnabled = $0 }))
            }
        }
    }

    // MARK: - Zustand

    private var statusCard: some View {
        QuarryCard {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 8) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 6, height: 6)
                    Text(hub.statusLabel)
                        .font(.system(size: 13, weight: .medium))
                    Spacer(minLength: 8)
                    gatewayButtons
                }

                if !hub.isStartingGateway, case .failed(let reason) = hub.status {
                    Text(reason)
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.warning)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Divider().opacity(0.5)

                detail("Gateway", hub.config?.label ?? "not found")
                if let version = hub.serverVersion {
                    detail("Version", version)
                }
                if hub.status.isOnline {
                    detail("Agent", hub.agentID)
                    if let model = hub.primaryModel {
                        detail("Model", model)
                    }
                }
                detail(
                    "Credentials",
                    hub.config?.discovered == true
                        ? "found in ~/.openclaw/openclaw.json"
                        : (hub.config == nil ? "—" : "entered by hand"))
            }
        }
    }

    private var connectButton: some View {
        Group {
            if hub.status.isOnline {
                Button("Disconnect") {
                    Task { await hub.disconnect() }
                }
                .quarryButton(.quiet)
            } else {
                Button(hub.isConnectionBusy ? "Connecting …" : "Connect") {
                    Task { await hub.reconnect() }
                }
                .quarryButton(.primary)
                .disabled(hub.isConnectionBusy)
            }
        }
    }

    private var gatewayButtons: some View {
        HStack(spacing: 7) {
            if hub.canStartLocalGateway && !hub.status.isOnline {
                Button(hub.isStartingGateway ? "Starting …" : "Start Gateway") {
                    Task { await hub.startGateway() }
                }
                .quarryButton(.quiet)
                .disabled(hub.isConnectionBusy)
            }
            connectButton
        }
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

    private func detail(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(Theme.textTertiary)
                .frame(width: 82, alignment: .leading)
            Text(value)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(Theme.textSecondary)
                .textSelection(.enabled)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
        }
    }

    // MARK: - Von Hand

    private var manualCard: some View {
        QuarryCard {
            VStack(alignment: .leading, spacing: 10) {
                Button {
                    withAnimation(Theme.unfold) { showsManual.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Text("Remote gateway")
                            .font(.system(size: 12, weight: .medium))
                        QuarryIcon(glyph: .chevron, size: 9, weight: 2)
                            .foregroundStyle(Theme.textTertiary)
                            .rotationEffect(.degrees(showsManual ? 90 : 0))
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if showsManual {
                    Text("""
                    Enter address and token of another gateway. The token goes \
                    into the keychain. Anything other than localhost is \
                    contacted over wss://.
                    """)
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 8) {
                        QuarryField(placeholder: "Host", text: $host)
                        QuarryField(placeholder: "Port", text: $port)
                            .frame(width: 88)
                    }
                    QuarrySecureField(placeholder: "Gateway token", text: $token)

                    HStack(spacing: 8) {
                        Button("Use this gateway", action: saveManual)
                            .quarryButton(.primary)
                            .disabled(!isManualValid)
                        Button("Back to local", action: clearManual)
                            .quarryButton(.quiet)
                        Spacer(minLength: 0)
                    }
                }
            }
        }
    }

    /// Geprüft wird nicht nur, ob etwas dasteht, sondern ob daraus eine
    /// Adresse wird: „mein server“ ist keine.
    private var isManualValid: Bool {
        let cleanHost = host.trimmingCharacters(in: .whitespaces)
        guard !cleanHost.isEmpty,
              let portNumber = Int(port.trimmingCharacters(in: .whitespaces)),
              (1...65_535).contains(portNumber),
              !token.trimmingCharacters(in: .whitespaces).isEmpty
        else { return false }
        return OpenClawConfig.isReachableAddress(host: cleanHost, port: portNumber)
    }

    private func fillFields() {
        guard let config = hub.config else { return }
        host = config.host
        port = String(config.port)
        // Der Token wird nicht vorgeblendet — sichtbar wäre er nur ein Risiko,
        // und zum Ändern tippt man ihn ohnehin neu.
        showsManual = !config.discovered
    }

    private func saveManual() {
        guard let portNumber = Int(port.trimmingCharacters(in: .whitespaces)) else { return }
        let config = OpenClawConfig(
            host: host.trimmingCharacters(in: .whitespaces),
            port: portNumber,
            token: token.trimmingCharacters(in: .whitespaces),
            discovered: false)
        config.saveAsOverride()
        token = ""
        Task { await hub.reconnect() }
    }

    private func clearManual() {
        OpenClawConfig.clearOverride()
        token = ""
        showsManual = false
        Task { await hub.reconnect() }
    }
}
