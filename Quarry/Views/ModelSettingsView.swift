import SwiftUI

/// Die Bereiche des Einstellungsfensters.
///
/// Steht außerhalb der Ansicht: auch das Menü oben links schlägt gezielt einen
/// davon auf, und dafür muss es ihn benennen können.
enum SettingsSection: Hashable, CaseIterable, Identifiable {
    case models
    case plugins
    case openClaw

    var id: Self { self }

    var label: String {
        switch self {
        case .models: return "Models"
        case .plugins: return "Plugins"
        case .openClaw: return "OpenClaw"
        }
    }
}

/// Einstellungsfenster (⌘,) mit den Bereichen Modelle, Plugins und OpenClaw.
///
/// Farbe, hell/dunkel und Bewegung stehen bewusst *nicht* hier, sondern nur im
/// Menü oben links. Sie standen an beiden Stellen, und zwei Orte für dieselbe
/// Einstellung sind einer zu viel — hier bleibt, was ohne Platz und Erklärung
/// nicht auskommt.
struct ModelSettingsView: View {
    @Environment(AppState.self) private var state
    @State private var showAdd = false

    var body: some View {
        @Bindable var state = state

        return VStack(spacing: 0) {
            QuarrySegmented(
                options: SettingsSection.allCases.map { ($0, $0.label) },
                selection: $state.settingsSection)
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 4)

            Group {
                switch state.settingsSection {
                case .models: modelSection
                case .plugins: PluginSettingsView()
                case .openClaw: OpenClawSettingsView()
                }
            }
            .transition(.opacity)
        }
        .frame(width: 520, height: 420)
        .background(Theme.surface)
        .quarryScheme()
        .animation(Theme.fade, value: state.settingsSection)
        .sheet(isPresented: $showAdd) {
            AddModelSheet()
        }
    }

    // MARK: - Modelle

    private var modelSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsHeader(
                title: "Models",
                subtitle: "Anthropic, OpenAI, OpenRouter, Groq, a local Ollama — anything "
                    + "speaking either API. Keys live in the keychain and are sent only to "
                    + "their own endpoint.")

            if state.models.isEmpty {
                SettingsEmpty(
                    title: "No models yet",
                    detail: "Add one below — pick a provider, paste its key, done.")
            } else {
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(state.models) { model in
                            ModelRow(model: model)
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
    @State private var hovering = false

    @State private var catalog: [CatalogModel] = []
    @State private var isFetching = false
    @State private var failure: String?

    private var active: Bool { model.id == state.selectedModelID }

    var body: some View {
        HStack(spacing: 10) {
            QuarryIcon(glyph: .model, size: 15)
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

            if state.resolvedKey(for: model) == nil {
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

            // Wo der Anbieter keine Liste führt, gäbe der Knopf nur eine
            // Fehlermeldung her — dann bleibt er weg.
            if model.provider?.listsModels ?? true {
                switcher
                    .opacity(hovering || !catalog.isEmpty ? 1 : 0.35)
            }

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
        guard let key = state.resolvedKey(for: model) else {
            failure = "No API key stored for this model."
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

// MARK: - Gemeinsame Bauteile der Einstellungen

struct SettingsHeader: View {
    var title: String
    var subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 14, weight: .semibold))
            Text(subtitle)
                .font(.system(size: 11))
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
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
