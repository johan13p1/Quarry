import SwiftUI

struct AddModelSheet: View {
    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss
    private let model: ModelProfile?

    /// Wo der Schlüssel gilt. Setzt Endpunkt und API-Sprache; beides bleibt
    /// darunter sichtbar und änderbar.
    @State private var provider: Provider = .anthropic
    @State private var modelID = ""
    @State private var displayName = ""
    @State private var apiKey = ""
    @State private var flavor: APIFlavor = Provider.anthropic.flavor
    @State private var baseURL = Provider.anthropic.baseURL
    @State private var failure: String?
    @FocusState private var idFocused: Bool

    /// Was der Anbieter auf den Schlüssel hin gemeldet hat.
    @State private var catalog: [CatalogModel] = []
    @State private var isFetching = false
    @State private var fetchFailure: String?
    @State private var hasStoredKey = false
    @State private var keyAccessError: String?

    init(model: ModelProfile? = nil) {
        self.model = model
        let initialProvider = model?.provider ?? (model == nil ? .anthropic : .customOpenAI)
        _provider = State(initialValue: initialProvider)
        _modelID = State(initialValue: model?.name ?? "")
        _displayName = State(initialValue: model?.displayName ?? "")
        _flavor = State(initialValue: model?.flavor ?? initialProvider.flavor)
        _baseURL = State(initialValue: model?.resolvedBaseURL ?? initialProvider.baseURL)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                SheetTitle(glyph: .model, text: model == nil ? "Add Model" : "Edit Model")
                Spacer()
                if provider.listsModels { catalogMenu }
            }

            field("Provider", hint: provider.note) {
                providerPicker
            }

            // Bei den bekannten Anbietern steht die Sprache fest — sie hier
            // zur Wahl zu stellen, wäre eine Falle. Beim freien Eintrag ist
            // sie das Einzige, was die App nicht erraten kann.
            if provider.kind == .custom {
                field("API", hint: flavor.hint) {
                    QuarrySegmented(
                        options: APIFlavor.allCases.map { ($0, $0.label) },
                        selection: $flavor)
                }
            }

            field("Model ID", hint: "Goes to the API exactly like this — a typo yields a 404.") {
                QuarryField(
                    placeholder: provider.exampleModel.isEmpty ? "model-id" : provider.exampleModel,
                    text: $modelID,
                    monospaced: true)
                    .focused($idFocused)
            }

            field("Endpoint", hint: endpointHint) {
                QuarryField(
                    placeholder: provider.baseURL.isEmpty ? "https://…" : provider.baseURL,
                    text: $baseURL,
                    monospaced: true)
            }

            field(
                "Display name",
                hint: "Your choice, shown in the bar below. Leave empty for “\(autoLabel)”."
            ) {
                QuarryField(placeholder: autoLabel, text: $displayName)
            }

            field("API key", hint: keyHint, trailing: { keysLink }) {
                QuarrySecureField(
                    placeholder: keyPlaceholder,
                    text: $apiKey)
                    .disabled(!provider.needsKey)
                    .opacity(provider.needsKey ? 1 : 0.5)
            }

            if let failure {
                HStack(alignment: .top, spacing: 7) {
                    QuarryIcon(glyph: .warning, size: 13)
                    Text(failure)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.warning)
                .riseIn()
            }

            HStack(spacing: 8) {
                Spacer()
                Button("Cancel") { dismiss() }
                    .quarryButton(.quiet)
                    .keyboardShortcut(.cancelAction)
                Button(model == nil ? "Add" : "Save", action: commit)
                    .quarryButton(.primary)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!isValid)
            }
        }
        .padding(20)
        .frame(width: 460)
        .background(Theme.surface)
        .animation(Theme.fade, value: provider)
        // Ein anderer Anbieter oder Endpunkt heisst: andere Modelle. Die alte
        // Liste stehenzulassen wäre schlimmer als keine.
        .onChange(of: flavor) { _, _ in catalog = []; fetchFailure = nil; failure = nil }
        .onChange(of: baseURL) { _, _ in catalog = []; fetchFailure = nil; failure = nil }
        .onChange(of: apiKey) { _, _ in catalog = []; fetchFailure = nil; failure = nil }
        .animation(Theme.snap, value: failure)
        .onAppear {
            idFocused = true
            if let model {
                let credential = state.modelKey(for: model)
                hasStoredKey = credential.value?.isEmpty == false
                keyAccessError = credential.failure?.errorDescription
            }
        }
    }

    // MARK: - Anbieterwahl

    /// Die Liste aus `Provider`, gruppiert. Sie nimmt niemandem etwas weg:
    /// Endpunkt und Sprache bleiben darunter frei, und „Custom endpoint“
    /// führt überall hin, wo die Liste noch nicht war.
    private var providerPicker: some View {
        QuarryMenu(width: 320) {
            HStack(spacing: 8) {
                QuarryIcon(glyph: provider.kind == .local ? .terminal : .globe, size: 12)
                    .foregroundStyle(Theme.accent)
                Text(provider.name)
                    .font(.system(size: 13, weight: .medium))
                Spacer(minLength: 6)
                Text(provider.baseURL.isEmpty ? "your endpoint" : provider.hostLabel)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(Theme.textTertiary)
                    .lineLimit(1)
                QuarryIcon(glyph: .chevron, size: 8, weight: 2)
                    .rotationEffect(.degrees(90))
                    .foregroundStyle(Theme.textTertiary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Theme.sunken, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(Theme.hairline, lineWidth: 1))
            .contentShape(Rectangle())
        } content: {
            ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(Provider.grouped()) { group in
                        QuarryMenuSection(title: group.title)
                        ForEach(group.providers) { candidate in
                            QuarryMenuRow(
                                title: candidate.name,
                                glyph: candidate.kind == .local ? .terminal : .globe,
                                detail: candidate.baseURL.isEmpty ? nil : candidate.hostLabel,
                                selected: candidate.id == provider.id
                            ) {
                                adopt(candidate)
                            }
                        }
                    }
                }
            }
            .frame(maxHeight: 320)
        }
    }

    /// Anbieter wechseln: Endpunkt und Sprache kommen mit, die Modellliste
    /// des alten geht. Schlüssel und ID bleiben stehen — wer sich vertippt
    /// hat, soll nicht alles neu eingeben.
    private func adopt(_ candidate: Provider) {
        withAnimation(Theme.fade) {
            provider = candidate
            flavor = candidate.flavor
            baseURL = candidate.baseURL
            catalog = []
            fetchFailure = nil
        }
    }

    /// Der Weg zum Schlüssel, dort wo es einen gibt.
    @ViewBuilder
    private var keysLink: some View {
        if provider.needsKey, let keysURL = provider.keysURL, let url = URL(string: keysURL) {
            Link(destination: url) {
                HStack(spacing: 4) {
                    QuarryIcon(glyph: .globe, size: 9)
                    Text("Get a key")
                }
                .font(.system(size: 10.5))
                .foregroundStyle(Theme.accent)
            }
            .buttonStyle(.plain)
            .help(keysURL)
        }
    }

    // MARK: - Modellliste des Anbieters

    /// Die Modelle, die dieser Schlüssel wirklich öffnet.
    ///
    /// Vorher stand hier eine fest eingebaute Liste. Die veraltet mit jedem
    /// Modellwechsel und weiß nichts darüber, was für *dieses* Konto
    /// freigeschaltet ist — zwei Schlüssel beim selben Anbieter sehen
    /// Unterschiedliches. Gefragt wird deshalb der Anbieter selbst.
    private var catalogMenu: some View {
        QuarryMenu(width: 300) {
            HStack(spacing: 5) {
                if isFetching {
                    ThinkingGlyph(size: 11)
                } else {
                    QuarryIcon(glyph: catalog.isEmpty ? .model : .check, size: 10, weight: 1.8)
                }
                Text(catalogLabel)
                QuarryIcon(glyph: .chevron, size: 8, weight: 2)
                    .rotationEffect(.degrees(90))
            }
            .quarryChip(tint: canFetch ? Theme.textSecondary : Theme.textTertiary)
            .contentShape(Capsule())
        } content: {
            if let fetchFailure {
                Text(fetchFailure)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.warning)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                QuarryMenuDivider()
            }

            if catalog.isEmpty {
                Text(canFetch
                     ? "Ask \(provider.name) which models are open on this key."
                     : "The API key is needed to ask the provider.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
            } else {
                QuarryMenuSection(title: "\(catalog.count) models on this key")
                ScrollView {
                    VStack(alignment: .leading, spacing: 1) {
                        ForEach(catalog) { model in
                            QuarryMenuRow(
                                title: model.label,
                                glyph: .model,
                                detail: model.label == model.id ? nil : model.id,
                                // Was schon im Feld steht, ist die aktuelle Wahl.
                                selected: model.id == trimmedModelID
                            ) {
                                adopt(model)
                            }
                        }
                    }
                }
                .frame(maxHeight: 260)
                QuarryMenuDivider()
            }

            QuarryMenuRow(
                title: catalog.isEmpty ? "Load from API" : "Reload",
                glyph: .spark
            ) {
                Task { await loadCatalog() }
            }
        }
        .disabled(isFetching)
    }

    private var catalogLabel: String {
        if isFetching { return "Loading …" }
        return catalog.isEmpty ? "Models" : "Models · \(catalog.count)"
    }

    private var trimmedModelID: String {
        modelID.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedKey: String {
        apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canFetch: Bool {
        !trimmedKey.isEmpty || !provider.needsKey || (canKeepStoredKey && (hasStoredKey || keyAccessError != nil))
    }

    private var canKeepStoredKey: Bool {
        model?.canReuseKey(at: effectiveBaseURL) ?? false
    }

    private var keyPlaceholder: String {
        guard provider.needsKey else { return "not needed" }
        if canKeepStoredKey, keyAccessError != nil { return "stored key currently unavailable" }
        return canKeepStoredKey && hasStoredKey ? "unchanged — leave empty to keep" : provider.keyPlaceholder
    }

    private func adopt(_ model: CatalogModel) {
        withAnimation(Theme.fade) {
            modelID = model.id
            // Einen gemeldeten Klartextnamen übernehmen wir; wo keiner kommt,
            // bleibt das Feld leer und `autoLabel` kürzt die ID selbst.
            displayName = model.displayName ?? ""
        }
    }

    private func loadCatalog() async {
        guard canFetch else {
            fetchFailure = "Enter the API key first — the list is per key."
            return
        }
        isFetching = true
        fetchFailure = nil
        defer { isFetching = false }

        let endpoint = effectiveBaseURL
        let requestedFlavor = flavor
        let requestedKey = apiKey
        let key: String
        if !provider.needsKey {
            key = ""
        } else if !trimmedKey.isEmpty {
            key = trimmedKey
        } else if let model, canKeepStoredKey {
            let credential = state.modelKey(for: model)
            guard let stored = credential.value else {
                fetchFailure = credential.failure?.errorDescription ?? "Enter the API key first."
                return
            }
            key = stored
        } else {
            fetchFailure = "Enter the API key first."
            return
        }

        do {
            let fetched = try await ModelCatalog.fetch(
                flavor: requestedFlavor,
                baseURL: endpoint,
                apiKey: key,
                extraHeaders: provider.extraHeaders,
                requiresKey: provider.needsKey)
            guard endpoint == effectiveBaseURL, requestedFlavor == flavor, requestedKey == apiKey else { return }
            catalog = fetched
            if catalog.isEmpty {
                fetchFailure = "The endpoint returned no models."
            }
        } catch {
            guard endpoint == effectiveBaseURL, requestedFlavor == flavor, requestedKey == apiKey else { return }
            catalog = []
            fetchFailure = error.localizedDescription
        }
    }

    // MARK: - Bausteine

    private func field<Content: View, Trailing: View>(
        _ title: String,
        hint: String,
        @ViewBuilder trailing: () -> Trailing,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Text(title.uppercased()).sectionLabel()
                Spacer(minLength: 6)
                trailing()
            }
            content()
            Text(hint)
                .font(.system(size: 11))
                .foregroundStyle(Theme.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func field<Content: View>(
        _ title: String, hint: String, @ViewBuilder content: () -> Content
    ) -> some View {
        field(title, hint: hint, trailing: { EmptyView() }, content: content)
    }

    private var endpointHint: String {
        if provider.baseURL.isEmpty {
            return "The full base URL of your endpoint, without the path."
        }
        return provider.needsKey
            ? "Prefilled for \(provider.name). Change it for a proxy or a mirror."
            : "Prefilled for \(provider.name). Change it if your server listens elsewhere."
    }

    private var keyHint: String {
        if canKeepStoredKey, let keyAccessError { return keyAccessError }
        guard provider.needsKey else {
            return "\(provider.name) runs without one — nothing leaves this Mac."
        }
        if canKeepStoredKey {
            return "Leave empty to keep the stored key, or enter a replacement."
        }
        if model != nil {
            return "The endpoint changed — enter the key for this server. The old key won't be forwarded."
        }
        guard let host = URL(string: effectiveBaseURL)?.host else {
            return "Stored in the keychain and sent only to the endpoint above."
        }
        return "Stored in the keychain and sent only to \(host)."
    }

    /// Der Endpunkt, an den es wirklich geht.
    ///
    /// Beim freien Eintrag gibt es bewusst keinen Rückfall: ein leeres Feld
    /// still zu OpenAI umzubiegen wäre eine Überraschung, die Geld kostet und
    /// den Schlüssel an einen Ort schickt, den niemand genannt hat.
    private var effectiveBaseURL: String {
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? provider.baseURL : trimmed
    }

    private var autoLabel: String {
        let trimmed = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return ModelProfile.shortLabel(for: trimmed) }
        // Solange nichts dasteht, zeigt das Beispiel des Anbieters, was
        // hier landen wird.
        guard !provider.exampleModel.isEmpty else { return "the model ID" }
        return ModelProfile.shortLabel(for: provider.exampleModel)
    }

    private var isValid: Bool {
        !trimmedModelID.isEmpty
            && (!trimmedKey.isEmpty || !provider.needsKey || canKeepStoredKey)
            && !effectiveBaseURL.isEmpty
    }

    private func commit() {
        // Fehler bleibt im Dialog stehen, statt hinter ihm im Banner zu landen.
        let saved: Bool
        if let model {
            saved = state.updateModel(
                model.id, modelID: modelID, displayName: displayName, apiKey: apiKey,
                flavor: flavor, baseURL: effectiveBaseURL, providerID: provider.id)
        } else {
            saved = state.addModel(
                id: modelID, displayName: displayName, apiKey: apiKey,
                flavor: flavor, baseURL: effectiveBaseURL, providerID: provider.id)
        }
        guard saved else {
            failure = state.lastError ?? "Could not save the model."
            state.lastError = nil
            return
        }
        dismiss()
    }
}

// MARK: - Gemeinsame Dialogüberschrift

/// Zeichen plus Titel, in allen Dialogen gleich aufgebaut.
struct SheetTitle: View {
    var glyph: Glyph
    var text: String

    var body: some View {
        HStack(spacing: 9) {
            QuarryIcon(glyph: glyph, size: 16)
                .foregroundStyle(Theme.accent)
            Text(text)
                .font(.system(size: 15, weight: .semibold))
        }
    }
}
