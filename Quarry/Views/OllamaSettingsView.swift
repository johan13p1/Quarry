import SwiftUI

/// Der Bereich „Ollama“ der Einstellungen.
///
/// Ollama ist kein Konto, sondern ein Programm: es läuft auf diesem Rechner
/// oder hinter einem Quarry Outpost. Deshalb steht hier kein Schlüsselfeld,
/// sondern eine Quelle und eine Liste — woher die Modelle kommen, was dort
/// liegt, und welches davon in Quarrys Modellliste gehört.
///
/// Drei Blöcke, mehr nicht. Der Zustand steht in der Zeile der Quelle statt
/// in einer eigenen Karte: Er beschreibt genau sie, und was zusammengehört,
/// soll nicht durch einen Rahmen getrennt sein.
struct OllamaSettingsView: View {
    @Environment(AppState.self) private var state

    @State private var hostDraft = ""
    @State private var showsHost = false
    let startsServices: Bool

    /// Wo es Outpost gibt.
    private static let releasesURL = "https://github.com/johan13p1/Quarry/releases"

    init(startsServices: Bool = true) {
        self.startsServices = startsServices
    }

    private var service: OllamaService { state.ollama }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsHeader(title: "Ollama")

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    sourceBlock
                    modelBlock
                    footer
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
            }
        }
        .animation(Theme.fade, value: service.status)
        .animation(Theme.fade, value: service.installed)
        .onAppear {
            hostDraft = service.host
            showsHost = service.host != OllamaService.defaultHost
            guard startsServices else { return }
            // Beim Aufschlagen einmal nachsehen — der Dienst kann seit dem
            // letzten Blick gestartet oder beendet worden sein.
            Task { await state.refreshOllamaSource() }
        }
    }

    // MARK: - Woher

    /// Quelle und Zustand in einem Block: die Liste der Rechner, darüber die
    /// Zeile, die sagt, wie es dem gewählten geht.
    private var sourceBlock: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Text("SOURCE").sectionLabel()
                Spacer(minLength: 8)
                Circle()
                    .fill(statusColor)
                    .frame(width: 5, height: 5)
                Text(service.statusLabel)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textSecondary)
                    .help(service.host)
                Button(service.isChecking ? "Looking …" : "Refresh") {
                    Task { await state.refreshOllamaSource() }
                }
                .quarryButton(.quiet)
                .disabled(service.isChecking)
            }

            OutpostSection(startsBrowser: startsServices)

            if let reason = service.offlineReason {
                Text(reason)
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.warning)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 2)
            }
        }
    }

    // MARK: - Was dort liegt

    private var modelBlock: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Text("MODELS").sectionLabel()
                Spacer(minLength: 8)
                if service.isOnline, !service.installed.isEmpty {
                    Text(modelCountLabel)
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.textTertiary)
                }
            }

            if service.isOnline {
                modelList
            } else if service.isOffline {
                startHint
            } else {
                Text("Checking …")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textTertiary)
                    .padding(.horizontal, 2)
            }
        }
    }

    // MARK: - Unten

    /// Die zwei Dinge unter der Liste: der Weg zu Outpost — sichtbar, denn
    /// ohne ihn bleibt der halbe Bereich leer — und die selten gebrauchte
    /// Adresse von Hand.
    private var footer: some View {
        VStack(alignment: .leading, spacing: 10) {
            outpostCard
            customAddress
        }
    }

    private var outpostCard: some View {
        QuarryCard {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Theme.accentSoft)
                    QuarryIcon(glyph: .outpost, size: 22, weight: 1.65)
                        .foregroundStyle(Theme.accent)
                }
                .frame(width: 40, height: 40)

                VStack(alignment: .leading, spacing: 3) {
                    Text("Quarry Outpost")
                        .font(.system(size: 13, weight: .semibold))
                    Text("Free companion for a Windows PC or another Mac. Its Ollama "
                         + "models join the list above.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 10)

                if let url = URL(string: Self.releasesURL) {
                    Link("Get Outpost", destination: url)
                        .quarryButton(.primary)
                        .help(Self.releasesURL)
                }
            }
        }
    }

    private var customAddress: some View {
        VStack(alignment: .leading, spacing: 9) {
            Button {
                withAnimation(Theme.unfold) { showsHost.toggle() }
            } label: {
                HStack(spacing: 5) {
                    Text("Custom address")
                    QuarryIcon(glyph: .chevron, size: 8, weight: 2)
                        .rotationEffect(.degrees(showsHost ? 90 : 0))
                }
                .font(.system(size: 11))
                .foregroundStyle(Theme.textSecondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if showsHost {
                Text("An Ollama server that does not announce itself — enter its address.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)

                QuarryField(
                    placeholder: OllamaService.defaultHost,
                    text: $hostDraft,
                    monospaced: true)

                HStack(spacing: 8) {
                    Button("Use this address", action: applyHost)
                        .quarryButton(.primary)
                        .disabled(hostDraft.trimmingCharacters(in: .whitespaces).isEmpty)
                    Button("Back to localhost") {
                        hostDraft = OllamaService.defaultHost
                        applyHost()
                    }
                    .quarryButton(.quiet)
                    .disabled(service.host == OllamaService.defaultHost)
                    Spacer(minLength: 0)
                }
            }
        }
    }

    private var modelCountLabel: String {
        guard service.isOnline else { return "—" }
        let added = service.installed.filter { state.ollamaProfile(named: $0.name) != nil }.count
        switch service.installed.count {
        case 0: return "none pulled yet"
        case 1: return added == 1 ? "1 · in the model list" : "1 on disk"
        default: return "\(service.installed.count) on disk · \(added) in the model list"
        }
    }

    private var statusColor: Color {
        switch service.status {
        case .online: return Theme.accent
        case .checking: return Theme.Step.command
        case .offline: return Theme.warning
        case .unknown: return Color.secondary.opacity(0.4)
        }
    }

    // MARK: - Wenn nichts antwortet

    /// Kein Fehler, sondern der Normalfall bei jemandem, der Ollama noch nicht
    /// hat: hier steht, was zu tun ist, statt nur, was fehlt.
    private var startHint: some View {
        QuarryCard {
            VStack(alignment: .leading, spacing: 7) {
                Text(service.outpostName.map { "Nothing running on \($0)" }
                     ?? "Nothing running on this address")
                    .font(.system(size: 13, weight: .medium))
                Text(service.outpostName == nil
                     ? "Start Ollama from its menu bar app or in Terminal:"
                     : "Outpost is reachable. Start Ollama on that PC:")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("ollama serve")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Theme.textPrimary)
                    .textSelection(.enabled)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Theme.sunken, in: RoundedRectangle(cornerRadius: 6))
                if let url = URL(string: "https://ollama.com/download") {
                    Link(destination: url) {
                        HStack(spacing: 4) {
                            QuarryIcon(glyph: .globe, size: 10)
                            Text("Get Ollama")
                        }
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.accent)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - Was auf der Platte liegt

    private var modelList: some View {
        VStack(alignment: .leading, spacing: 6) {
            if service.installed.isEmpty {
                QuarryCard {
                    VStack(alignment: .leading, spacing: 7) {
                        Text("No models pulled yet")
                            .font(.system(size: 13, weight: .medium))
                        Text("Ollama is running, but nothing is downloaded. Fetch one first:")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("ollama pull llama3.3")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(Theme.textPrimary)
                            .textSelection(.enabled)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(Theme.sunken, in: RoundedRectangle(cornerRadius: 6))
                    }
                }
            } else {
                ForEach(service.installed) { model in
                    OllamaModelRow(model: model, loaded: service.loaded.contains(model.name))
                }
            }
        }
    }

    private func applyHost() {
        guard state.useOllamaHost(hostDraft) else {
            state.lastError = "That is not an address Ollama could listen on."
            return
        }
        hostDraft = service.host
        state.persistSettings()
        Task { await state.refreshOllamaSource() }
    }
}

// MARK: - Eine Zeile je lokalem Modell

/// Ein Modell, das hier liegt — mit dem Haken, der es in die Modellliste holt.
private struct OllamaModelRow: View {
    @Environment(AppState.self) private var state
    let model: OllamaModel
    var loaded: Bool

    @State private var hovering = false

    private var profile: ModelProfile? { state.ollamaProfile(named: model.name) }

    private var sourceGlyph: Glyph {
        state.ollama.providerID == Provider.outpostID ? .outpost : .ollama
    }

    var body: some View {
        let added = profile != nil
        HStack(spacing: 10) {
            QuarryCheck(isOn: Binding(
                get: { added },
                set: { wanted in
                    if wanted {
                        state.addOllamaModel(model)
                    } else {
                        state.removeOllamaModel(model)
                    }
                }))

            QuarryIcon(glyph: sourceGlyph, size: 15)
                .foregroundStyle(added ? Theme.accent : Theme.textTertiary)

            VStack(alignment: .leading, spacing: 2) {
                Text(model.label)
                    .font(.system(size: 13, weight: .medium))
                Text(model.detail)
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.textSecondary)
            }
            Spacer(minLength: 8)

            // Der Agent-Modus steht und fällt mit Werkzeugen. Ein Modell ohne
            // sie darf trotzdem in die Liste — unterhalten kann es sich ja —,
            // aber wer es dorthin holt, soll das vorher wissen und nicht erst
            // an einem Zug, der ins Leere läuft.
            if model.supportsTools == false {
                Text("no tools")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.warning)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Theme.sunken, in: Capsule())
                    .help("Chat only — this model does not take tool calls, so agent mode "
                          + "has nothing to hand it.")
            }

            if loaded {
                Text("in memory")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.textTertiary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Theme.sunken, in: Capsule())
                    .help("Loaded and answering right away")
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(added ? Theme.accentSoft : (hovering ? Theme.raised : .clear)))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(added ? Theme.accent.opacity(0.3) : Theme.hairline, lineWidth: 1))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .animation(Theme.fade, value: hovering)
        .animation(Theme.glide, value: added)
        // Die ganze Zeile schaltet — der Haken ist die Anzeige, nicht das
        // einzige Ziel.
        .onTapGesture {
            withAnimation(Theme.glide) {
                if added { state.removeOllamaModel(model) } else { state.addOllamaModel(model) }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(model.label), \(model.detail)")
        .accessibilityValue(added ? "in the model list" : "not in the model list")
    }
}
