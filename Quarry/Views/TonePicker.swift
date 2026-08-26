import SwiftUI

/// Der Knopf am Ende der Farbreihe: ein Punkt mit allen Tönen darin.
///
/// Er trägt denselben Ring wie die mitgelieferten Töne, sobald der Leitton
/// keiner von ihnen mehr ist — sonst wüsste man nicht, wo „Custom“ herkommt.
struct TonePickerButton: View {
    var diameter: CGFloat = 17

    @State private var open = false
    @State private var hovering = false

    private var isCustom: Bool { Appearance.shared.matchingPreset == nil }

    var body: some View {
        Button { open.toggle() } label: {
            Circle()
                .fill(
                    AngularGradient(
                        colors: Self.wheel,
                        center: .center))
                .overlay(
                    // Weiße Mitte: sonst ist es ein Farbrad, das aussieht wie
                    // ein weiterer Ton, und nicht wie eine Auswahl.
                    Circle()
                        .fill(Theme.surface)
                        .padding(diameter * 0.32))
                .frame(width: diameter, height: diameter)
                .overlay(Circle().stroke(Color.primary.opacity(0.12), lineWidth: 1))
                .padding(3)
                .overlay {
                    Circle()
                        .stroke(
                            isCustom ? Theme.textPrimary.opacity(0.55) : .clear,
                            lineWidth: 1.5)
                }
                .scaleEffect(hovering && !isCustom ? 1.08 : 1)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(Theme.fade, value: hovering)
        .animation(Theme.snap, value: isCustom)
        .popover(isPresented: $open, arrowEdge: .bottom) {
            TonePickerPanel()
        }
        .help("Pick any tone")
    }

    private static let wheel: [Color] = stride(from: 0.0, through: 1.0, by: 1.0 / 12).map {
        Color(hue: $0, saturation: 0.62, brightness: 0.82)
    }
}

// MARK: - Wähler

/// Eigener Farbwähler: Fläche für Sättigung und Helligkeit, darunter der
/// Farbwinkel. Bewusst kein `ColorPicker` — der öffnet das Farbfenster des
/// Systems, und das ist der eine Punkt, an dem die App wieder wie jede andere
/// aussähe.
struct TonePickerPanel: View {
    @State private var tone = Appearance.shared.accent

    private var color: Color {
        Color(hue: tone.hue, saturation: tone.saturation, brightness: tone.brightness)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 8) {
                Circle()
                    .fill(color)
                    .frame(width: 16, height: 16)
                    .overlay(Circle().stroke(Color.primary.opacity(0.12), lineWidth: 1))
                Text("Custom tone")
                    .font(.system(size: 12.5, weight: .medium))
                Spacer(minLength: 6)
                Text(hex)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(Theme.textTertiary)
            }

            field
            hueStrip

            HStack(spacing: 6) {
                Text("The app shifts it for light and dark on its own.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button("Reset") {
                    withAnimation(Theme.glide) {
                        Appearance.shared.resetToStandard()
                        tone = Appearance.shared.accent
                    }
                }
                .quarryButton(.quiet)
                .disabled(tone == AccentPreset.standard.color)
            }
        }
        .padding(13)
        .frame(width: 232)
        .background(Theme.surface)
    }

    // MARK: - Fläche

    /// Waagerecht die Sättigung, senkrecht die Helligkeit — die übliche
    /// Anordnung, damit niemand sie lernen muss.
    private var field: some View {
        GeometryReader { geometry in
            let size = geometry.size

            ZStack(alignment: .topLeading) {
                LinearGradient(
                    colors: [.white, Color(hue: tone.hue, saturation: 1, brightness: 1)],
                    startPoint: .leading, endPoint: .trailing)
                LinearGradient(
                    colors: [.clear, .black],
                    startPoint: .top, endPoint: .bottom)

                marker
                    .position(
                        x: size.width * tone.saturation,
                        y: size.height * (1 - tone.brightness))
            }
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(Theme.hairline, lineWidth: 1))
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0).onChanged { value in
                    tone.saturation = clamp(value.location.x / size.width)
                    tone.brightness = clamp(1 - value.location.y / size.height)
                    apply()
                })
        }
        .frame(height: 96)
    }

    // MARK: - Farbwinkel

    private var hueStrip: some View {
        GeometryReader { geometry in
            let width = geometry.size.width

            LinearGradient(colors: Self.hues, startPoint: .leading, endPoint: .trailing)
                .clipShape(Capsule())
                .overlay(Capsule().stroke(Theme.hairline, lineWidth: 1))
                .overlay(alignment: .leading) {
                    marker
                        .offset(x: width * tone.hue - 7)
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0).onChanged { value in
                        tone.hue = clamp(value.location.x / width)
                        apply()
                    })
        }
        .frame(height: 14)
    }

    private var marker: some View {
        Circle()
            .stroke(.white, lineWidth: 2)
            .background(Circle().stroke(Color.black.opacity(0.35), lineWidth: 3.5))
            .frame(width: 14, height: 14)
    }

    // MARK: - Hilfen

    private func apply() {
        Appearance.shared.use(tone)
    }

    private func clamp(_ value: CGFloat) -> Double {
        Double(min(1, max(0, value)))
    }

    private var hex: String {
        let resolved = NSColor(color).usingColorSpace(.sRGB) ?? .white
        return String(
            format: "#%02X%02X%02X",
            Int((resolved.redComponent * 255).rounded()),
            Int((resolved.greenComponent * 255).rounded()),
            Int((resolved.blueComponent * 255).rounded()))
    }

    private static let hues: [Color] = stride(from: 0.0, through: 1.0, by: 1.0 / 12).map {
        Color(hue: $0, saturation: 0.75, brightness: 0.9)
    }
}
