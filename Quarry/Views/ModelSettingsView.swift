import SwiftUI

/// Die Bereiche des Einstellungsfensters.
///
/// Steht außerhalb der Ansicht: auch das Menü oben links schlägt gezielt einen
/// davon auf, und dafür muss es ihn benennen können.
enum SettingsSection: Hashable, CaseIterable, Identifiable {
    case models
    /// Steht direkt hinter den Modellen, weil er sie füttert: was dort
    /// angehakt wird, landet in derselben Liste.
    case ollama
    case plugins
    case openClaw
    case appearance

    var id: Self { self }

    var label: String {
        switch self {
        case .models: return "Models"
        case .ollama: return "Ollama"
        case .plugins: return "Plugins"
        case .openClaw: return "OpenClaw"
        case .appearance: return "Look"
        }
    }
}

/// Die Einstellungen: Modelle, Plugins, OpenClaw und das Aussehen.
///
/// Alles an einer Stelle, und die liegt im Fenster. Farbe und hell/dunkel
/// standen früher in einem Klappmenü am Zahnrad, der Rest in einem eigenen
/// Fenster über ⌘, — zwei Orte, an denen „Einstellungen“ stand, und keiner
/// davon vollständig. Wer etwas sucht, soll nicht erst raten müssen, in
/// welchem der beiden es liegt.
struct ModelSettingsView: View {
    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss
    @State private var showAdd = false
    @State private var editingModel: ModelProfile?
    private let startsSettingsServices: Bool

    init(startsSettingsServices: Bool = true) {
        self.startsSettingsServices = startsSettingsServices
    }

    var body: some View {
        @Bindable var state = state

        return VStack(spacing: 0) {
            HStack(spacing: 10) {
                QuarrySegmented(
                    options: SettingsSection.allCases.map { ($0, $0.label) },
                    selection: $state.settingsSection)
                // Als Blatt braucht es einen sichtbaren Weg hinaus. Escape tut
                // es auch, aber nur, wer es schon weiss, probiert es.
                IconButton(glyph: .close, size: 12, help: "Close settings") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 4)

            Group {
                switch state.settingsSection {
                case .models: modelSection
                case .ollama: OllamaSettingsView(startsServices: startsSettingsServices)
                case .plugins: PluginSettingsView()
                case .openClaw: OpenClawSettingsView()
                case .appearance: AppearanceSettingsView()
                }
            }
            .transition(.opacity)
        }
        .frame(width: 680, height: 540)
        .background(Theme.surface)
        .quarryScheme()
        .animation(Theme.fade, value: state.settingsSection)
        .sheet(isPresented: $showAdd) {
            AddModelSheet()
        }
        .sheet(item: $editingModel) { model in
            AddModelSheet(model: model)
        }
    }

    // MARK: - Modelle

    private var modelSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsHeader(
                title: "Models",
                subtitle: "Choose the models available in chats.")

            if state.models.isEmpty {
                SettingsEmpty(
                    title: "No models yet",
                    detail: "Add one below — pick a provider, paste its key, done.")
            } else {
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(state.models) { model in
                            ModelRow(model: model) { editingModel = model }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 12)
                }
            }

            SettingsFooter(title: "Add Model") { showAdd = true }
        }
    }
}

// MARK: - Modellzeile

private struct ModelRow: View {
    @Environment(AppState.self) private var state
    let model: ModelProfile
    var edit: () -> Void
    @State private var hovering = false

    @State private var catalog: [CatalogModel] = []
    @State private var isFetching = false
    @State private var failure: String?

    private var active: Bool { model.id == state.selectedModelID }

    var body: some View {
        let credential = state.modelKey(for: model)
        HStack(spacing: 10) {
            QuarryIcon(glyph: model.glyph, size: 15)
                .foregroundStyle(active ? Theme.accent : Theme.textTertiary)

            VStack(alignment: .leading, spacing: 2) {
                Text(model.label)
                    .font(.system(size: 13, weight: .medium))
                Text(model.name)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(Theme.textSecondary)
                Text(model.providerLabel)
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.textTertiary)
                    .help(model.resolvedBaseURL)
            }
            Spacer(minLength: 8)

            if let error = credential.failure {
                HStack(spacing: 5) {
                    QuarryIcon(glyph: .warning, size: 11)
                    Text(error.requiresRestart ? "Restart needed" : "Keychain blocked")
                }
                .font(.system(size: 10.5))
                .foregroundStyle(Theme.warning)
                .help(error.errorDescription ?? "Keychain access failed")
            } else if credential.value == nil {
                HStack(spacing: 5) {
                    QuarryIcon(glyph: .warning, size: 11)
                    Text("No key")
                }
                .font(.system(size: 10.5))
                .foregroundStyle(Theme.warning)
            } else if active {
                Text("active")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Theme.accent)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Theme.accentSoft, in: Capsule())
            }

            // Ein selbst gesetztes Fenster bleibt stehen, eine Annahme
            // verblasst — sie ist eine Angabe, keine Entscheidung.
            ContextWindowMenu(model: model)
                .opacity(hovering || !model.isContextAssumed ? 1 : 0.45)

            // Wo der Anbieter keine Liste führt, gäbe der Knopf nur eine
            // Fehlermeldung her — dann bleibt er weg.
            if model.provider?.listsModels ?? true {
                switcher
                    .opacity(hovering || !catalog.isEmpty ? 1 : 0.35)
            }

            IconButton(glyph: .pencil, size: 13, help: "Edit model", action: edit)
                .opacity(hovering ? 1 : 0.65)
                .accessibilityLabel("Edit \(model.label)")

            IconButton(glyph: .trash, size: 13, help: "Remove model and key") {
                state.deleteModel(model.id)
            }
            .opacity(hovering ? 1 : 0.35)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(active ? Theme.accentSoft : (hovering ? Theme.raised : .clear)))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(active ? Theme.accent.opacity(0.3) : Theme.hairline, lineWidth: 1))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .animation(Theme.fade, value: hovering)
        .animation(Theme.glide, value: active)
        .onTapGesture {
            withAnimation(Theme.glide) {
                state.selectedModelID = model.id
                state.persistSettings()
            }
        }
    }

    /// Auf ein anderes Modell desselben Endpunkts umstellen.
    ///
    /// Gefragt wird der Anbieter, nicht eine Liste im Code: Was ein Schlüssel
    /// öffnet, weiß nur er selbst, und es ändert sich, ohne dass die App davon
    /// erfährt. Was gerade eingestellt ist, trägt in der Liste den Haken.
    private var switcher: some View {
        QuarryMenu(width: 300, edge: .top) {
            Group {
                if isFetching {
                    ThinkingGlyph(size: 12)
                } else {
                    QuarryIcon(glyph: .spark, size: 12)
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            .frame(width: 24, height: 22)
            .contentShape(Rectangle())
            .help("Switch to another model on this endpoint")
        } content: {
            if let failure {
                Text(failure)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.warning)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                QuarryMenuDivider()
            }

            if catalog.isEmpty {
                Text("Ask \(model.providerLabel) which models this key opens.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
            } else {
                QuarryMenuSection(title: "\(catalog.count) models on this key")
                ScrollView {
                    VStack(alignment: .leading, spacing: 1) {
                        ForEach(catalog) { entry in
                            QuarryMenuRow(
                                title: entry.label,
                                glyph: .model,
                                detail: entry.label == entry.id ? nil : entry.id,
                                selected: entry.id == model.name
                            ) {
                                state.retarget(
                                    model.id, to: entry.id, displayName: entry.displayName)
                            }
                        }
                    }
                }
                .frame(maxHeight: 240)
                QuarryMenuDivider()
            }

            QuarryMenuRow(
                title: catalog.isEmpty ? "Load from API" : "Reload",
                glyph: .spark
            ) {
                Task { await load() }
            }
        }
        .disabled(isFetching)
    }

    private func load() async {
        let credential = state.modelKey(for: model)
        guard let key = credential.value else {
            failure = credential.failure?.errorDescription ?? "No API key stored for this model."
            return
        }
        isFetching = true
        failure = nil
        defer { isFetching = false }

        do {
            catalog = try await ModelCatalog.fetch(for: model, apiKey: key)
            if catalog.isEmpty { failure = "The endpoint returned no models." }
        } catch {
            catalog = []
            failure = error.localizedDescription
        }
    }
}

// MARK: - Fenstergröße

/// Wie groß das Kontextfenster dieses Modells ist — und, falls die Annahme
/// danebenliegt, wie groß es sein soll.
///
/// Die Größe steht am Modell und nicht in einer allgemeinen Einstellung: Sie
/// ist eine Eigenschaft des Modells, und wer zwei benutzt, hat zwei
/// verschiedene. Der Wert steht als Zahl in der Zeile, damit man ihn sieht,
/// ohne ihn zu suchen.
private struct ContextWindowMenu: View {
    @Environment(AppState.self) private var state
    let model: ModelProfile

    /// Position des Griffs, solange gezogen wird. Erst beim Loslassen wird
    /// geschrieben — sonst landet jede Zwischenposition auf der Platte.
    @State private var draft: Double?

    private var shownTokens: Int {
        draft.map(Self.tokens(at:)) ?? model.effectiveContextTokens
    }

    var body: some View {
        QuarryMenu(width: 274, edge: .top) {
            Text(Tokens.short(model.effectiveContextTokens))
                .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                .foregroundStyle(model.isContextAssumed ? Theme.textSecondary : Theme.accent)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(
                    model.isContextAssumed ? Theme.raised : Theme.accentSoft,
                    in: Capsule())
                .overlay(
                    Capsule().stroke(
                        model.isContextAssumed ? Theme.hairline : Theme.accent.opacity(0.3),
                        lineWidth: 1))
                .contentShape(Capsule())
                .help("Context window — click to set it yourself")
        } content: {
            panel
        }
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Context window")
                    .font(.system(size: 12))
                Spacer(minLength: 8)
                Text(Tokens.short(shownTokens))
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(Theme.textSecondary)
                    .contentTransition(.numericText())
            }

            QuarrySlider(
                value: Binding(
                    get: { draft ?? Self.fraction(for: model.effectiveContextTokens) },
                    set: { draft = $0 }),
                onCommit: {
                    if let draft {
                        state.setContextTokens(Self.tokens(at: draft), for: model.id)
                    }
                    draft = nil
                })

            HStack(spacing: 0) {
                Text(Tokens.short(ModelProfile.contextRange.lowerBound))
                Spacer(minLength: 0)
                Text(Tokens.short(ModelProfile.contextRange.upperBound))
            }
            .font(.system(size: 9.5).monospacedDigit())
            .foregroundStyle(Theme.textTertiary)

            Text(note)
                .font(.system(size: 10.5))
                .foregroundStyle(Theme.textTertiary)
                .fixedSize(horizontal: false, vertical: true)

            if !model.isContextAssumed {
                // Wie im Fuß der Einstellungen: Der Knopf hängt links, statt
                // sich über die ganze Breite zu ziehen.
                HStack(spacing: 0) {
                    Button("Back to the assumption (\(Tokens.short(model.assumedContextTokens)))") {
                        state.setContextTokens(nil, for: model.id)
                        draft = nil
                    }
                    .quarryButton(.quiet)
                    Spacer(minLength: 0)
                }
                .padding(.leading, -13)
            }
        }
        .padding(.horizontal, 8)
        .padding(.top, 8)
        .padding(.bottom, 7)
    }

    private var note: String {
        model.isContextAssumed
            ? "Assumed from the model name — no provider reports this. Drag to set the real size."
            : "Set by you. The ring next to the composer fills against this number."
    }

    // MARK: Regler und Zahl

    private static var bounds: (low: Double, high: Double) {
        (log(Double(ModelProfile.contextRange.lowerBound)),
         log(Double(ModelProfile.contextRange.upperBound)))
    }

    private static func fraction(for tokens: Int) -> Double {
        let (low, high) = bounds
        let clamped = min(
            ModelProfile.contextRange.upperBound,
            max(ModelProfile.contextRange.lowerBound, tokens))
        return (log(Double(clamped)) - low) / (high - low)
    }

    /// Logarithmisch, nicht linear: Zwischen 8k und 200k liegen die gängigen
    /// Modelle dicht beieinander, zwischen zwei und sechs Millionen kaum eines.
    /// Linear verteilt läge alles Übliche im ersten Zwanzigstel der Schiene.
    private static func tokens(at fraction: Double) -> Int {
        let (low, high) = bounds
        let raw = exp(low + min(1, max(0, fraction)) * (high - low))
        // Auf runde Schritte einrasten — sonst steht dort 4.283.117.
        let step: Double = raw < 200_000 ? 1_000 : (raw < 1_000_000 ? 10_000 : 100_000)
        return min(
            ModelProfile.contextRange.upperBound,
            max(ModelProfile.contextRange.lowerBound, Int((raw / step).rounded() * step)))
    }
}

// MARK: - Gemeinsame Bauteile der Einstellungen

struct SettingsHeader: View {
    var title: String
    var subtitle: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 14, weight: .semibold))
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 12)
    }
}

struct SettingsEmpty: View {
    var title: String
    var detail: String

    var body: some View {
        VStack(spacing: 6) {
            Text(title)
                .font(.system(size: 13, weight: .medium))
            Text(detail)
                .font(.system(size: 11))
                .foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 30)
    }
}

struct SettingsFooter: View {
    var title: String
    var action: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Rectangle().fill(Theme.hairline).frame(height: 1)
            HStack {
                Button {
                    action()
                } label: {
                    HStack(spacing: 6) {
                        QuarryIcon(glyph: .plus, size: 11, weight: 2)
                        Text(title)
                    }
                }
                .quarryButton(.secondary)
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
        }
    }
}
