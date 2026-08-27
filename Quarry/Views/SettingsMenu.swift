import SwiftUI

/// Der Knopf oben links, rechts neben Leistenschalter und Nutzung.
///
/// Er klappt nichts mehr auf, sondern öffnet die Einstellungen. Hier stand
/// einmal ein eigenes kleines Menü mit Farbe und hell/dunkel, während alles
/// Übrige in einem zweiten Fenster über ⌘, lag. Zwei Stellen mit demselben
/// Namen, und an keiner davon war alles — wer die Farbe suchte, fand die
/// Modelle, und umgekehrt. Jetzt führen beide Wege an denselben Ort.
struct SettingsButton: View {
    @Environment(AppState.self) private var state

    var body: some View {
        IconButton(glyph: .gear, size: 15, help: "Settings") {
            state.showSettings = true
        }
    }
}

// MARK: - Aussehen

/// Farbe, hell/dunkel und Tempo — der Bereich „Look“ der Einstellungen.
struct AppearanceSettingsView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsHeader(
                title: "Look",
                subtitle: "One tone runs through the whole app — buttons, marks, steps and "
                    + "the running indicators are all the same colour, just at different "
                    + "depths.")

            ScrollView {
                VStack(alignment: .leading, spacing: 15) {
                    block("COLOUR", detail: Appearance.shared.matchingPreset?.label ?? "Custom") {
                        AccentSwatchRow(diameter: 21)
                    }

                    block("WINDOW") {
                        QuarrySegmented(
                            options: SchemePreference.allCases.map { ($0, $0.label) },
                            selection: Binding(
                                get: { Appearance.shared.scheme },
                                set: { Appearance.shared.use($0) }))
                    }

                    block("MOTION") {
                        Toggle("Calm motion", isOn: Binding(
                            get: { Appearance.shared.calmMotion },
                            set: { Appearance.shared.setCalmMotion($0) }))
                            .toggleStyle(QuarryRowToggleStyle())
                        Text("Slows the spinner, the breathing glyph and the light sweep — "
                             + "it does not stop them. A mark that stands still no longer "
                             + "says whether something is running.")
                            .font(.system(size: 10.5))
                            .foregroundStyle(Theme.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 14)
            }
        }
    }

    /// Überschrift, rechts eine Beiläufigkeit, darunter der Inhalt.
    private func block(
        _ title: String,
        detail: String? = nil,
        @ViewBuilder content: () -> some View
    ) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Text(title).sectionLabel()
                Spacer(minLength: 0)
                if let detail {
                    Text(detail)
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.textTertiary)
                }
            }
            content()
        }
    }
}

// MARK: - Farbreihe

/// Die mitgelieferten Töne als Reihe von Punkten.
///
/// Der gewählte trägt einen Ring statt eines Hakens: der Haken säße mitten im
/// Ton und wäre auf hellen Punkten weiß auf weiß.
struct AccentSwatchRow: View {
    var diameter: CGFloat = 17

    var body: some View {
        // Eng gesetzt: acht Punkte plus Ring müssen in die Menübreite passen,
        // sonst schiebt der letzte den Rand hinaus.
        HStack(spacing: 3) {
            ForEach(AccentPreset.all) { preset in
                AccentSwatch(preset: preset, diameter: diameter)
            }
            TonePickerButton(diameter: diameter)
            Spacer(minLength: 0)
        }
    }
}

struct AccentSwatch: View {
    let preset: AccentPreset
    var diameter: CGFloat

    @State private var hovering = false

    private var selected: Bool { Appearance.shared.accent == preset.color }

    var body: some View {
        Circle()
            .fill(Color(
                hue: preset.color.hue,
                saturation: preset.color.saturation,
                brightness: preset.color.brightness))
            .frame(width: diameter, height: diameter)
            .overlay(Circle().stroke(Color.primary.opacity(0.12), lineWidth: 1))
            .padding(3)
            .overlay {
                Circle()
                    .stroke(
                        selected ? Theme.textPrimary.opacity(0.55) : .clear,
                        lineWidth: 1.5)
            }
            .scaleEffect(hovering && !selected ? 1.08 : 1)
            .contentShape(Circle())
            .onHover { hovering = $0 }
            .onTapGesture {
                withAnimation(Theme.glide) { Appearance.shared.use(preset.color) }
            }
            .animation(Theme.snap, value: selected)
            .animation(Theme.fade, value: hovering)
            .help(preset.label)
    }
}

// MARK: - Schalterzeile

/// Beschriftung links, Schalter rechts — für Zeilen in Menüs und Panels.
struct QuarryRowToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            configuration.label
                .font(.system(size: 12.5))
                .foregroundStyle(Theme.textPrimary)
            Spacer(minLength: 6)
            QuarrySwitch(isOn: configuration.$isOn, width: 34)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            withAnimation(Theme.snap) { configuration.isOn.toggle() }
        }
    }
}
