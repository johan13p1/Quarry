import SwiftUI

/// Der Knopf oben links, rechts neben Leistenschalter und Nutzung.
///
/// Dahinter steht genau das, was man im Vorbeigehen umstellt: die Farbe und ob
/// es hell oder dunkel ist. Sonst nichts.
///
/// Hier standen einmal auch die Freigaben und vier Verweise auf Fenster, die es
/// woanders schon gibt. Die Freigaben sind dieselbe Einstellung wie die Kapsel
/// unter dem Eingabefeld — zwei Orte für einen Schalter, und man traut keinem
/// von beiden. Die Verweise führten dorthin, wohin ⌘, und die OpenClaw-Leiste
/// ohnehin führen. Ein Menü wird nicht dadurch nützlich, dass alles darin steht.
struct SettingsButton: View {
    @State private var hovering = false

    var body: some View {
        QuarryMenu(width: 258) {
            QuarryIcon(glyph: .gear, size: 15)
                .foregroundStyle(hovering ? Theme.textPrimary : Theme.textSecondary)
                .frame(width: 26, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.primary.opacity(hovering ? 0.07 : 0)))
                .contentShape(Rectangle())
        } content: {
            colorBlock
            QuarryMenuDivider()
            windowBlock
        }
        .onHover { hovering = $0 }
        .animation(Theme.fade, value: hovering)
        .help("Settings")
    }

    // MARK: - Farbe

    private var colorBlock: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text("COLOUR")
                    .sectionLabel()
                Spacer(minLength: 0)
                Text(Appearance.shared.matchingPreset?.label ?? "Custom")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.textTertiary)
            }
            .padding(.horizontal, 8)
            .padding(.top, 7)

            AccentSwatchRow()
                .padding(.horizontal, 8)
                .padding(.bottom, 2)
        }
    }

    // MARK: - Fenster

    private var windowBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("WINDOW")
                .sectionLabel()
                .padding(.horizontal, 8)
                .padding(.top, 5)

            QuarrySegmented(
                options: SchemePreference.allCases.map { ($0, $0.label) },
                selection: Binding(
                    get: { Appearance.shared.scheme },
                    set: { Appearance.shared.use($0) }),
                compact: true)
                .padding(.horizontal, 8)
                .padding(.bottom, 6)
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
