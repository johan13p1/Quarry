import SwiftUI

/// Die Kapsel in der Composer-Zeile und das Panel dahinter.
///
/// Bewusst per Klick, nicht per Hovern wie die Nutzung: hier stehen Schalter,
/// und ein Panel, das beim Wegziehen der Maus verschwindet, lässt sich nicht
/// bedienen.
struct AgentModeChip: View {
    @Environment(AppState.self) private var state
    @Environment(LocalChatSession.self) private var chat

    @State private var showing = false
    @State private var hovering = false

    var body: some View {
        let team = chat.teamModels
        let active = chat.agentModeEnabled && !team.isEmpty

        Button { showing.toggle() } label: {
            HStack(spacing: 5) {
                QuarryIcon(glyph: .agents, size: 12, weight: active ? 1.8 : 1.5)
                // Aus heisst aus: dann steht dort nur das Zeichen. „Solo“
                // danebenzuschreiben beschriftet einen Zustand, in dem gerade
                // nichts geschieht — und belegt in der Zeile den Platz, den
                // die Kapsel erst braucht, wenn sie etwas zu melden hat. Ist
                // der Modus an, ist die Zahl die ganze Meldung: so viele
                // Modelle sitzen an der Aufgabe, der Kopf mitgezählt.
                if active {
                    Text("\(team.count + 1)")
                        .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                        .contentTransition(.numericText())
                }
            }
            .foregroundStyle(tint(active: active))
            .frame(height: 24)
            .padding(.horizontal, active ? 9 : 0)
            // Ohne Beschriftung ist die Kapsel ein Kreis, kein angeschnittenes
            // Oval — sonst sieht das leere Polster aus wie ein Fehler.
            .frame(width: active ? nil : 24)
            .background(fill(active: active), in: Capsule())
            .overlay(Capsule().strokeBorder(stroke(active: active), lineWidth: 1))
            // Derselbe weiche Ring wie am fokussierten Eingabefeld. Er ist der
            // einzige Unterschied, den man auch aus dem Augenwinkel sieht.
            .overlay {
                Capsule()
                    .stroke(Theme.accent.opacity(active ? 0.2 : 0), lineWidth: 3.5)
                    .blur(radius: 2)
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(Theme.glide, value: active)
        .animation(Theme.glide, value: team.count)
        .animation(Theme.fade, value: hovering)
        .popover(isPresented: $showing, arrowEdge: .bottom) {
            AgentModePanel()
                .environment(state)
                .environment(chat)
        }
        .help(active
              ? "\(chat.selectedModel?.label ?? "The lead") splits work with "
                + team.map(\.label).joined(separator: ", ")
              : "Let several models work on one task together")
    }

    private func tint(active: Bool) -> Color {
        if active { return Theme.accent }
        return hovering ? Theme.textPrimary : Theme.textSecondary
    }

    private func fill(active: Bool) -> Color {
        if active { return Theme.accentSoft }
        return hovering ? Theme.raised.blended(with: .white, amount: 0.06) : Theme.raised
    }

    private func stroke(active: Bool) -> Color {
        active ? Theme.accent.opacity(0.4) : .clear
    }
}

// MARK: - Panel

struct AgentModePanel: View {
    @Environment(AppState.self) private var state
    @Environment(LocalChatSession.self) private var chat

    /// Die tatsächlich angehakten Beauftragten — auch dann, wenn der Modus
    /// gerade aus ist. Das Panel zeigt, was eingestellt ist, nicht nur, was
    /// gerade läuft; sonst wäre es beim Ausschalten leer.
    private var delegates: [ModelProfile] {
        state.models.filter { $0.id != chat.selectedModelID && state.agentTeam.contains($0.id) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            constellation
            roster
        }
        .frame(width: 318)
        .background(Theme.surface)
    }

    // MARK: - Kopf

    private var header: some View {
        let on = chat.agentModeEnabled

        return HStack(alignment: .top, spacing: 10) {
            // Dasselbe Zeichen wie in der Kapsel, nur auf einer Fläche: Das
            // Panel gehört sichtbar zu dem Knopf, aus dem es kam.
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(on ? Theme.accentSoft : Theme.sunken)
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(on ? Theme.accent.opacity(0.3) : Theme.hairline, lineWidth: 1))
                .frame(width: 28, height: 28)
                .overlay {
                    QuarryIcon(glyph: .agents, size: 15, weight: 1.7)
                        .foregroundStyle(on ? Theme.accent : Theme.textSecondary)
                }

            VStack(alignment: .leading, spacing: 3) {
                Text("Agent mode")
                    .font(.system(size: 13, weight: .semibold))
                Text("One model leads and hands subtasks to the others.")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)

            QuarrySwitch(isOn: Binding(
                get: { chat.agentModeEnabled },
                set: { chat.agentModeEnabled = $0; state.persistSettings() }))
        }
        .padding(14)
        .animation(Theme.fade, value: on)
    }

    // MARK: - Aufstellung als Bild

    private var constellation: some View {
        TeamConstellation(
            count: delegates.count,
            active: chat.agentModeEnabled && !delegates.isEmpty
        )
        .frame(height: 74)
        .frame(maxWidth: .infinity)
        .background(Theme.sunken.opacity(0.55))
        .overlay(alignment: .top) { hairline }
        .overlay(alignment: .bottom) { hairline }
    }

    private var hairline: some View {
        Rectangle().fill(Theme.hairline).frame(height: 1)
    }

    // MARK: - Mannschaft

    private var roster: some View {
        VStack(alignment: .leading, spacing: 5) {
            if state.models.count < 2 {
                Text("Add a second model to build a team.")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            } else {
                Text("LEAD").sectionLabel()
                leadRow
                Text("DELEGATES").sectionLabel()
                    .padding(.top, 5)
                ForEach(state.models.filter { $0.id != chat.selectedModelID }) { model in
                    MemberRow(
                        model: model,
                        isOn: state.agentTeam.contains(model.id),
                        toggle: {
                            withAnimation(Theme.glide) { state.toggleTeamMembership(model.id) }
                        })
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 12)
        .opacity(chat.agentModeEnabled ? 1 : 0.4)
        .disabled(!chat.agentModeEnabled)
        .animation(Theme.fade, value: chat.agentModeEnabled)
    }

    private var leadRow: some View {
        HStack(spacing: 8) {
            QuarryIcon(glyph: .star, size: 12)
                .foregroundStyle(Theme.accent)
                .frame(width: 15)
            Text(chat.selectedModel?.label ?? "No model")
                .font(.system(size: 12.5))
                .lineLimit(1)
            Spacer(minLength: 6)
            Text("picked above")
                .font(.system(size: 10))
                .foregroundStyle(Theme.textTertiary)
        }
        .padding(.horizontal, 9)
        .frame(height: 30)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Theme.accentSoft.opacity(0.55)))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(Theme.accent.opacity(0.22), lineWidth: 1))
    }
}

// MARK: - Zeile eines Beauftragten

/// Eine Karte statt einer nackten Zeile: Angehakt trägt sie den Leitton, und
/// beim Überfahren hebt sie sich an. Damit ist die Mannschaft auch ohne Lesen
/// zu erkennen — man sieht, wie viele Karten leuchten.
private struct MemberRow: View {
    var model: ModelProfile
    var isOn: Bool
    var toggle: () -> Void

    @State private var hovering = false

    var body: some View {
        HStack(spacing: 8) {
            QuarryCheck(
                isOn: Binding(get: { isOn }, set: { _ in toggle() }),
                size: 15)
                .frame(width: 15)
            Text(model.label)
                .font(.system(size: 12.5))
                .foregroundStyle(isOn ? Theme.textPrimary : Theme.textSecondary)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 9)
        .frame(height: 30)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isOn
                      ? Theme.accentSoft.opacity(0.4)
                      : (hovering ? Theme.raised : .clear)))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(
                    isOn ? Theme.accent.opacity(0.22) : Theme.hairline.opacity(hovering ? 1 : 0.5),
                    lineWidth: 1))
        .contentShape(Rectangle())
        .onTapGesture(perform: toggle)
        .onHover { hovering = $0 }
        .animation(Theme.fade, value: hovering)
        .animation(Theme.snap, value: isOn)
    }
}

// MARK: - Aufstellung

/// Der Aufbau als Bild: oben der Kopf, darunter die Beauftragten.
///
/// Es ist dieselbe Auskunft wie die Häkchen darunter, nur ohne Lesen — und es
/// ist die eine Stelle, an der der Unterschied zwischen „einer arbeitet“ und
/// „vier arbeiten“ eine Form hat. Ohne Beauftragte bleibt ein einzelner Punkt
/// stehen; das ist das Bild von Solo, und es braucht kein Wort dazu.
private struct TeamConstellation: View {
    var count: Int
    var active: Bool

    private var tint: Color { active ? Theme.accent : Theme.textTertiary }

    var body: some View {
        GeometryReader { geo in
            let lead = leadPoint(in: geo.size)
            let spots = positions(in: geo.size)

            ZStack {
                // Solo: ein Ring um den Kopf, an dem nichts hängt. Das ist der
                // Unterschied zwischen „allein“ und „hier fehlt noch etwas“.
                if spots.isEmpty {
                    Circle()
                        .stroke(
                            tint.opacity(0.32),
                            style: StrokeStyle(lineWidth: 1, dash: [2.5, 3.5]))
                        .frame(width: 34, height: 34)
                        .position(lead)
                }

                ForEach(Array(spots.enumerated()), id: \.offset) { _, spot in
                    Connector(from: lead, to: spot)
                        .stroke(
                            tint.opacity(0.35),
                            style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
                }

                ForEach(Array(spots.enumerated()), id: \.offset) { _, spot in
                    Circle()
                        .fill(tint.opacity(0.7))
                        .frame(width: 7, height: 7)
                        .position(spot)
                        .transition(.opacity.combined(with: .scale(scale: 0.4)))
                }

                Circle()
                    .fill(tint)
                    .frame(width: 10, height: 10)
                    // Derselbe weiche Ring wie an der Kapsel: Der Kopf ist
                    // kein grösserer Punkt, sondern ein hellerer.
                    .overlay {
                        Circle()
                            .stroke(tint.opacity(active ? 0.25 : 0), lineWidth: 5)
                            .blur(radius: 3)
                    }
                    .position(lead)
            }
        }
        .animation(Theme.glide, value: count)
        .animation(Theme.fade, value: active)
    }

    /// Ohne Beauftragte gibt es nichts, wovon der Kopf oben stehen müsste —
    /// dann sitzt er in der Mitte, statt über leerem Raum zu schweben.
    private func leadPoint(in size: CGSize) -> CGPoint {
        CGPoint(x: size.width / 2, y: count > 0 ? 20 : size.height / 2)
    }

    /// Gleichmässig verteilt, aber nie breiter als die Fläche und nie weiter
    /// auseinander, als der Blick in einem Zug fasst.
    private func positions(in size: CGSize) -> [CGPoint] {
        guard count > 0 else { return [] }
        let baseline = size.height - 20
        guard count > 1 else { return [CGPoint(x: size.width / 2, y: baseline)] }

        let span = min(size.width - 64, CGFloat(count - 1) * 58)
        let step = span / CGFloat(count - 1)
        let start = (size.width - span) / 2
        return (0..<count).map { CGPoint(x: start + CGFloat($0) * step, y: baseline) }
    }
}

/// Eine Verbindung vom Kopf zu einem Beauftragten.
///
/// Gebogen, nicht gerade: Fünf gerade Linien aus einem Punkt ergeben einen
/// Stern, fünf gebogene ein Wurzelwerk. Beide Enden sind animierbar, damit
/// eine Linie mitwandert, wenn sich die Mannschaft ändert, statt zu springen.
private struct Connector: Shape {
    var from: CGPoint
    var to: CGPoint

    var animatableData: AnimatablePair<CGPoint.AnimatableData, CGPoint.AnimatableData> {
        get { AnimatablePair(from.animatableData, to.animatableData) }
        set {
            from.animatableData = newValue.first
            to.animatableData = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: from)
        path.addQuadCurve(to: to, control: CGPoint(x: from.x, y: (from.y + to.y) / 2))
        return path
    }
}
