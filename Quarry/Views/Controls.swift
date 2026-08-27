import SwiftUI

// MARK: - Schalter

/// Eigener Kippschalter. Die Systemvariante bringt ihr eigenes Blau und ihre
/// eigene Kapselform mit — beides passt nicht zum Rest.
struct QuarrySwitch: View {
    @Binding var isOn: Bool
    var width: CGFloat = 38

    private var height: CGFloat { width * 0.58 }
    private var knob: CGFloat { height - 4 }

    var body: some View {
        Capsule()
            .fill(isOn ? Theme.accent : Theme.sunken)
            .overlay(
                Capsule().stroke(isOn ? .clear : Theme.hairline, lineWidth: 1))
            .overlay(alignment: isOn ? .trailing : .leading) {
                Circle()
                    .fill(.white)
                    .frame(width: knob, height: knob)
                    .shadow(color: .black.opacity(0.25), radius: 1.5, y: 0.5)
                    .padding(2)
            }
            .frame(width: width, height: height)
            .contentShape(Capsule())
            .onTapGesture {
                withAnimation(Theme.snap) { isOn.toggle() }
            }
            .accessibilityAddTraits(.isButton)
    }
}

// MARK: - Kästchen

/// Eigenes Ankreuzfeld. Der Haken wird beim Anschalten gezeichnet statt
/// eingeblendet — das gibt der Bewegung eine Richtung.
struct QuarryCheck: View {
    @Binding var isOn: Bool
    var size: CGFloat = 15

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            .fill(isOn ? Theme.accent : Theme.sunken)
            .overlay(
                RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                    .stroke(isOn ? .clear : Theme.hairline, lineWidth: 1))
            .overlay {
                CheckStroke()
                    .trim(from: 0, to: isOn ? 1 : 0)
                    .stroke(
                        .white,
                        style: StrokeStyle(lineWidth: size * 0.13, lineCap: .round, lineJoin: .round))
                    .padding(size * 0.24)
            }
            .frame(width: size, height: size)
            .contentShape(Rectangle())
            .onTapGesture {
                withAnimation(Theme.snap) { isOn.toggle() }
            }
    }

    private struct CheckStroke: Shape {
        func path(in rect: CGRect) -> Path {
            var path = Path()
            path.move(to: CGPoint(x: rect.minX, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.36, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            return path
        }
    }
}

// MARK: - Regler

/// Ein stufenloser Regler im Stil der App.
///
/// `Slider` bringt seine eigene Farbe und seinen eigenen Griff mit — wie der
/// System-Schalter, den `QuarrySwitch` ersetzt. Der Wert läuft von 0 bis 1;
/// was er bedeutet, entscheidet die Ansicht, die ihn benutzt.
struct QuarrySlider: View {
    @Binding var value: Double
    /// Wird beim Loslassen gerufen — Ziehen ändert die Anzeige, Loslassen
    /// schreibt. Sonst landet jede Zwischenposition auf der Platte.
    var onCommit: () -> Void = {}

    @State private var dragging = false

    private static let height: CGFloat = 20
    private static let rail: CGFloat = 5
    private static let knob: CGFloat = 14

    private var clamped: Double { min(1, max(0, value)) }

    var body: some View {
        GeometryReader { geometry in
            let usable = max(1, geometry.size.width - Self.knob)

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Theme.sunken)
                    .overlay(Capsule().stroke(Theme.hairline, lineWidth: 1))
                    .frame(height: Self.rail)
                Capsule()
                    .fill(Theme.accent)
                    .frame(width: Self.knob / 2 + usable * clamped, height: Self.rail)
                Circle()
                    .fill(.white)
                    .shadow(color: .black.opacity(0.25), radius: 1.5, y: 0.5)
                    .frame(width: Self.knob, height: Self.knob)
                    .scaleEffect(dragging ? 1.12 : 1)
                    .offset(x: usable * clamped)
            }
            .frame(height: Self.height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        dragging = true
                        value = min(1, max(0, (drag.location.x - Self.knob / 2) / usable))
                    }
                    .onEnded { _ in
                        dragging = false
                        onCommit()
                    })
        }
        .frame(height: Self.height)
        .animation(Theme.fade, value: dragging)
    }
}

// MARK: - Segmente

/// Eigene Segmentwahl mit gleitender Markierung. Ersetzt `Picker(.segmented)`,
/// dessen Aussehen sich mit jeder Systemversion ändert.
struct QuarrySegmented<Value: Hashable>: View {
    var options: [(value: Value, label: String)]
    @Binding var selection: Value
    var compact = false

    @Namespace private var indicator

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.value) { option in
                let active = option.value == selection

                Text(option.label)
                    .font(.system(size: compact ? 11 : 12, weight: active ? .semibold : .regular))
                    .foregroundStyle(active ? Color.white : Theme.textSecondary)
                    .padding(.horizontal, compact ? 9 : 12)
                    .padding(.vertical, compact ? 4 : 5)
                    .frame(maxWidth: compact ? nil : .infinity)
                    .background {
                        if active {
                            Capsule()
                                .fill(Theme.accent)
                                .matchedGeometryEffect(id: "segment", in: indicator)
                        }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture {
                        withAnimation(Theme.glide) { selection = option.value }
                    }
            }
        }
        .padding(2)
        .background(Theme.sunken, in: Capsule())
        .overlay(Capsule().stroke(Theme.hairline, lineWidth: 1))
    }
}

// MARK: - Knöpfe

enum QuarryButtonKind {
    case primary
    case secondary
    case quiet
    case destructive
}

/// Eigener Knopfstil: eigene Farben, eigener Radius, und ein spürbares
/// Nachgeben beim Drücken.
struct QuarryButtonStyle: ButtonStyle {
    var kind: QuarryButtonKind = .secondary
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(foreground)
            .padding(.horizontal, 13)
            .padding(.vertical, 6)
            .background(background(pressed: configuration.isPressed))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(border, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .opacity(isEnabled ? 1 : 0.4)
            .animation(Theme.snap, value: configuration.isPressed)
            .animation(Theme.fade, value: hovering)
            .onHover { hovering = $0 }
    }

    private var foreground: Color {
        switch kind {
        case .primary: return .white
        case .destructive: return Theme.warning
        case .secondary, .quiet: return Theme.textPrimary
        }
    }

    private func background(pressed: Bool) -> Color {
        let lift = pressed ? 0.14 : (hovering ? 0.07 : 0)
        switch kind {
        case .primary:
            return Theme.accent.opacity(pressed ? 0.82 : 1)
        case .secondary:
            return Theme.raised.opacity(1).blended(with: .white, amount: lift)
        case .quiet:
            return Color.primary.opacity(lift)
        case .destructive:
            return Theme.warningSoft.opacity(pressed ? 1 : (hovering ? 0.8 : 0.5))
        }
    }

    private var border: Color {
        switch kind {
        case .primary: return .clear
        case .destructive: return Theme.warning.opacity(0.35)
        case .secondary: return Theme.hairline
        case .quiet: return .clear
        }
    }
}

extension View {
    func quarryButton(_ kind: QuarryButtonKind = .secondary) -> some View {
        buttonStyle(QuarryButtonStyle(kind: kind))
    }
}

/// Knopf, der nur aus einem Zeichen besteht — Werkzeugleisten, Zeilenenden.
struct IconButton: View {
    var glyph: Glyph
    var size: CGFloat = 15
    var tint: Color = Theme.textSecondary
    var help: String = ""
    var action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            QuarryIcon(glyph: glyph, size: size)
                .foregroundStyle(hovering ? Theme.textPrimary : tint)
                .frame(width: size + 11, height: size + 9)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.primary.opacity(hovering ? 0.07 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(Theme.fade, value: hovering)
        .help(help)
    }
}

// MARK: - Eingabefelder

/// Eigenes Textfeld mit weichem Fokusring statt der Systemumrandung.
struct QuarryField: View {
    var placeholder: String
    @Binding var text: String
    var monospaced = false

    @FocusState private var focused: Bool

    var body: some View {
        TextField(placeholder, text: $text)
            .textFieldStyle(.plain)
            .font(monospaced ? .system(.callout, design: .monospaced) : .system(size: 13))
            .focused($focused)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Theme.sunken, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(focused ? Theme.accent.opacity(0.7) : Theme.hairline, lineWidth: 1))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(Theme.accent.opacity(focused ? 0.18 : 0), lineWidth: 3.5)
                    .blur(radius: 1.5))
            .animation(Theme.fade, value: focused)
    }
}

/// Dasselbe für verdeckte Eingaben.
struct QuarrySecureField: View {
    var placeholder: String
    @Binding var text: String

    @FocusState private var focused: Bool

    var body: some View {
        SecureField(placeholder, text: $text)
            .textFieldStyle(.plain)
            .font(.system(size: 13))
            .focused($focused)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Theme.sunken, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(focused ? Theme.accent.opacity(0.7) : Theme.hairline, lineWidth: 1))
            .animation(Theme.fade, value: focused)
    }
}

// MARK: - Hilfen

extension Color {
    /// Mischt zwei Farben. Für Hover-Aufhellungen, ohne für jede Stufe ein
    /// eigenes Token anzulegen.
    func blended(with other: Color, amount: Double) -> Color {
        guard amount > 0 else { return self }
        return Color(
            nsColor: NSColor(self).blended(withFraction: amount, of: NSColor(other))
                ?? NSColor(self))
    }
}

// MARK: - Karte

/// Fläche mit Rand, wie sie im Nutzungspanel und in den Einstellungen
/// mehrfach vorkommt.
struct QuarryCard<Content: View>: View {
    var padding: CGFloat = 12
    var radius: CGFloat = 10
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .background(Theme.raised, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .stroke(Theme.hairline, lineWidth: 1))
    }
}

#Preview {
    struct Demo: View {
        @State private var on = true
        @State private var checked = false
        @State private var segment = 1

        var body: some View {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 16) {
                    QuarrySwitch(isOn: $on)
                    QuarryCheck(isOn: $checked)
                    IconButton(glyph: .sidebar) {}
                    IconButton(glyph: .chart) {}
                }
                QuarrySegmented(
                    options: [(0, "All"), (1, "30d"), (2, "7d")],
                    selection: $segment, compact: true)
                HStack(spacing: 8) {
                    Button("Primary") {}.quarryButton(.primary)
                    Button("Secondary") {}.quarryButton()
                    Button("Delete") {}.quarryButton(.destructive)
                }
                QuarryField(placeholder: "Model ID", text: .constant(""))
            }
            .padding(30)
            .background(Theme.surface)
        }
    }
    return Demo()
}

// MARK: - Klappmenü

private struct QuarryMenuDismissKey: EnvironmentKey {
    static let defaultValue: () -> Void = {}
}

extension EnvironmentValues {
    var quarryMenuDismiss: () -> Void {
        get { self[QuarryMenuDismissKey.self] }
        set { self[QuarryMenuDismissKey.self] = newValue }
    }
}

/// Eigenes Klappmenü. Ersetzt `Menu`, das ein natives AppKit-Menü öffnet —
/// mit Systemschrift, Systemabständen und Systemhaken.
struct QuarryMenu<L: View, C: View>: View {
    var width: CGFloat = 230
    var edge: Edge = .bottom
    /// Wird nur beim Aufklappen ausgeführt. Damit können Menüs ihren Inhalt
    /// frisch von der Quelle laden, ohne bei jedem Rendern Netzaufrufe zu
    /// starten.
    var onOpen: () -> Void = {}
    @ViewBuilder var label: () -> L
    @ViewBuilder var content: () -> C

    @State private var open = false

    var body: some View {
        Button {
            open.toggle()
            if open { onOpen() }
        } label: { label() }
            .buttonStyle(.plain)
            .popover(isPresented: $open, arrowEdge: edge) {
                VStack(alignment: .leading, spacing: 1) {
                    content()
                }
                .padding(6)
                .frame(width: width)
                .background(Theme.surface)
                .environment(\.quarryMenuDismiss) { open = false }
            }
    }
}

/// Eine Zeile darin. Der Haken ist gezeichnet, nicht vom System geliehen.
struct QuarryMenuRow: View {
    var title: String
    var glyph: Glyph?
    var detail: String?
    var selected = false
    var destructive = false
    var action: () -> Void

    @Environment(\.quarryMenuDismiss) private var dismissMenu
    @State private var hovering = false

    var body: some View {
        Button {
            action()
            dismissMenu()
        } label: {
            HStack(spacing: 8) {
                if let glyph {
                    QuarryIcon(glyph: glyph, size: 12)
                        .foregroundStyle(selected ? Theme.accent : Theme.textTertiary)
                        .frame(width: 13)
                }
                Text(title)
                    .font(.system(size: 12.5))
                    .foregroundStyle(destructive ? Theme.warning : Theme.textPrimary)
                    .lineLimit(1)
                if let detail {
                    Text(detail)
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.textTertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 6)
                if selected {
                    QuarryIcon(glyph: .check, size: 11, weight: 2)
                        .foregroundStyle(Theme.accent)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(hovering
                          ? (destructive ? Theme.warningSoft : Theme.raised)
                          : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(Theme.fade, value: hovering)
    }
}

/// Überschrift innerhalb eines Klappmenüs.
struct QuarryMenuSection: View {
    var title: String

    var body: some View {
        Text(title.uppercased())
            .sectionLabel()
            .padding(.horizontal, 8)
            .padding(.top, 7)
            .padding(.bottom, 3)
    }
}

struct QuarryMenuDivider: View {
    var body: some View {
        Rectangle()
            .fill(Theme.hairline)
            .frame(height: 1)
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
    }
}
