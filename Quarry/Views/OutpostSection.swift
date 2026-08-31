import SwiftUI

// MARK: - Woher die Modelle kommen

/// Die Liste der Orte, an denen ein Ollama stehen kann: dieser Mac und jeder
/// Rechner im Heimnetz, der sich gemeldet hat.
///
/// Sie steht über den Modellen, weil sie bestimmt, welche Modelle darunter
/// stehen. Und sie zeigt Namen statt Adressen — die Adresse ist eine Zahl,
/// die sich der Router ausdenkt, der Name ist der Rechner.
struct OutpostSection: View {
    @Environment(AppState.self) private var state
    var startsBrowser = true

    /// Der Rechner, für den gerade der Code abgefragt wird.
    @State private var pairing: FoundOutpost?

    private var browser: OutpostBrowser { state.outpostBrowser }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SourceRow(
                title: "This Mac",
                detail: "Ollama running here",
                glyph: .ollama,
                selected: state.selectedOutpostID == nil,
                action: { state.selectThisMac() })

            ForEach(sources) { source in
                SourceRow(
                    title: source.name,
                    detail: source.detail,
                    glyph: .outpost,
                    selected: state.selectedOutpostID == source.id,
                    warning: source.unreachable,
                    action: {
                        if let outpost = source.stored {
                            state.selectOutpost(outpost)
                        } else if let found = source.found {
                            pairing = found
                        }
                    },
                    trailing: {
                        if source.stored == nil {
                            Text("Pair")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(Theme.accent)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(Theme.accentSoft, in: Capsule())
                        }
                    })
            }

            if let failure = browser.failure {
                Text(failure)
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.warning)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 2)
            } else if sources.isEmpty {
                Text("No Outpost found yet. Open Quarry Outpost on another computer and it shows up here.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 2)
            }
        }
        .sheet(item: $pairing) { found in
            OutpostPairingSheet(outpost: found)
        }
        .onAppear { if startsBrowser { browser.start() } }
        .onDisappear { if startsBrowser { browser.stop() } }
        .onChange(of: browser.found) { _, found in
            // Ein Router, der über Nacht neu verteilt, soll keine Kopplung
            // kosten: Wiedererkannt wird an der Kennung, die Adresse zieht nach.
            for entry in found { state.reconcile(entry) }
        }
    }

    // MARK: - Gefundenes und Gekoppeltes zusammenlegen

    /// Ein Ort in der Liste. Gekoppelt, gefunden, oder beides.
    private struct Source: Identifiable {
        var id: String
        var name: String
        var stored: StoredOutpost?
        var found: FoundOutpost?
        /// Gekoppelt, aber gerade nicht im Netz zu sehen.
        var unreachable: Bool

        var detail: String {
            if let found {
                let models = found.modelCount == 1 ? "1 model" : "\(found.modelCount) models"
                if !found.ollamaUp { return "on the network · Ollama not running" }
                return stored == nil ? "on the network · \(models)" : "paired · \(models)"
            }
            return "paired · not on the network right now"
        }
    }

    private var sources: [Source] {
        var merged: [Source] = []
        var seen: Set<String> = []

        for found in browser.found {
            seen.insert(found.id)
            merged.append(Source(
                id: found.id,
                name: found.name,
                stored: state.storedOutpost(id: found.id),
                found: found,
                unreachable: false))
        }
        // Gekoppelte Rechner, die gerade schweigen, verschwinden nicht aus
        // der Liste — sonst sähe es aus, als wäre die Kopplung weg.
        for outpost in state.outposts where !seen.contains(outpost.id) {
            merged.append(Source(
                id: outpost.id, name: outpost.name,
                stored: outpost, found: nil, unreachable: true))
        }
        return merged
    }
}

// MARK: - Eine Zeile je Ort

private struct SourceRow<Trailing: View>: View {
    let title: String
    let detail: String
    let glyph: Glyph
    var selected: Bool
    var warning: Bool = false
    let action: () -> Void
    @ViewBuilder var trailing: Trailing

    @State private var hovering = false

    init(
        title: String,
        detail: String,
        glyph: Glyph,
        selected: Bool,
        warning: Bool = false,
        action: @escaping () -> Void,
        @ViewBuilder trailing: () -> Trailing = { EmptyView() }
    ) {
        self.title = title
        self.detail = detail
        self.glyph = glyph
        self.selected = selected
        self.warning = warning
        self.action = action
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: 10) {
            QuarryIcon(glyph: glyph, size: 15)
                .foregroundStyle(selected ? Theme.accent : Theme.textTertiary)
                .opacity(warning ? 0.5 : 1)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                Text(detail)
                    .font(.system(size: 10.5))
                    .foregroundStyle(warning ? Theme.textTertiary : Theme.textSecondary)
            }
            Spacer(minLength: 8)
            trailing

            if selected {
                QuarryIcon(glyph: .check, size: 12)
                    .foregroundStyle(Theme.accent)
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(selected ? Theme.accentSoft : (hovering ? Theme.raised : .clear)))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(selected ? Theme.accent.opacity(0.3) : Theme.hairline, lineWidth: 1))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .animation(Theme.fade, value: hovering)
        .animation(Theme.glide, value: selected)
        .onTapGesture(perform: action)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title), \(detail)")
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
    }
}

// MARK: - Der Code

/// Fragt den sechsstelligen Code ab, den der Outpost auf seinem Bildschirm
/// zeigt. Er wird einmal gegen den langen Schlüssel getauscht; danach liegt
/// der in der Keychain und der Code darf drüben wechseln.
private struct OutpostPairingSheet: View {
    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss
    let outpost: FoundOutpost

    @State private var code = ""
    @State private var working = false
    @State private var failure: String?

    private var canPair: Bool {
        !working && code.trimmingCharacters(in: .whitespaces).count >= 6
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Pair with \(outpost.name)")
                    .font(.system(size: 15, weight: .semibold))
                Text("On that machine, Quarry Outpost shows a six-character code. "
                     + "Type it here.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            QuarryField(placeholder: "ABC123", text: $code, monospaced: true)
                .font(.system(size: 17, design: .monospaced))
                .onSubmit { if canPair { pair() } }

            if let failure {
                Text(failure)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 8) {
                Text(outpost.baseHost)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(Theme.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 8)
                Button("Cancel") { dismiss() }
                    .quarryButton(.quiet)
                Button(working ? "Pairing …" : "Pair", action: pair)
                    .quarryButton(.primary)
                    .disabled(!canPair)
            }
        }
        .padding(18)
        .frame(width: 380)
        .background(Theme.surface)
    }

    private func pair() {
        working = true
        failure = nil
        Task {
            let paired = await state.pairOutpost(outpost, code: code)
            working = false
            if paired {
                dismiss()
            } else {
                // Der Fehler gehört in dieses Blatt, nicht ins Banner
                // dahinter — hier steht die Frage, hier steht die Antwort.
                failure = state.lastError
                state.lastError = nil
            }
        }
    }
}
