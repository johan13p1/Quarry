import SwiftUI

/// Der Regler für die Denkstufe: eine Schiene mit Rastpunkten, ein Griff, der
/// einrastet — und für die höchste Stufe ein Punktraster, das anspringt.
///
/// Ein `Slider` konnte das nicht zeigen. Er zeichnet einen Zug von null bis
/// eins, und beides stimmt hier nicht: Es sind abzählbare Stufen, und die
/// letzte ist nicht einfach eine weiter rechts als die vorletzte. Genau das
/// muss man sehen, bevor man sie einschaltet.
struct ThinkingStrengthSlider: View {
    var steps: [OpenClawHub.ThinkingStrength]
    var selected: OpenClawHub.ThinkingStrength
    /// Die Stufe unter dem Zeiger, solange gezogen wird — und `nil`, sobald
    /// losgelassen ist. Damit kann die Zeile über dem Regler schon während des
    /// Ziehens mitlaufen, ohne dass dabei etwas gesetzt wird.
    var onPreview: (OpenClawHub.ThinkingStrength?) -> Void = { _ in }
    var onSelect: (OpenClawHub.ThinkingStrength) -> Void

    /// Hell und dunkel bestimmen die Enden der Helligkeitsleiter: Weissglut
    /// leuchtet nur auf dunklem Grund; auf hellem ist tiefer die stärkere Farbe.
    @Environment(\.colorScheme) private var scheme

    /// Wann die Fläche zu glimmen begann. Sie fährt hoch, statt da zu sein.
    @State private var ignitedAt: Date?
    /// Die Position während des Ziehens — stufenlos, nicht gerastet.
    ///
    /// Gerastet sah es aus, als hakte der Regler: Der Griff sprang erst, wenn
    /// der Zeiger die halbe Strecke zum nächsten Punkt hinter sich hatte, und
    /// stand dazwischen still. Jetzt folgt er dem Zeiger und rastet erst beim
    /// Loslassen ein. Die Stufe selbst wird weiterhin erst dann übergeben.
    @State private var draftFraction: Double?
    @State private var isDragging = false
    /// Zuletzt gemeldete Stufe. Der Zeiger schickt sechzigmal in der Sekunde
    /// eine neue Position; gemeldet wird nur, wenn dabei eine andere Stufe
    /// herauskommt — sonst zeichnet die halbe Ansicht darüber ständig neu.
    @State private var previewed: OpenClawHub.ThinkingStrength?

    private static let trackHeight: CGFloat = 26
    private static let corner: CGFloat = 9
    /// Feste Griffbreite: Weder Rastpunkte noch Rasterkante dürfen beim
    /// Wechsel zwischen Quick und UltraCode seitlich springen.
    private static let thumbWidth: CGFloat = 24
    private static let thumbHeight: CGFloat = 20
    private static let inset: CGFloat = 3
    private static let dotSize: CGFloat = 3.4

    /// Das Punktraster der höchsten Stufe: Kantenlänge einer Zelle und der
    /// Abstand von Zellmitte zu Zellmitte.
    private static let cell: CGFloat = 2.4
    private static let pitch: CGFloat = 4
    /// Sprossen der Helligkeitsleiter. Die Zellen werden nach ihrem Wert
    /// einsortiert und je Sprosse in einem Zug gefüllt — sonst wären es
    /// dreihundert Füllungen pro Bild statt vierzig.
    private static let rungs = 40

    private var selectedIndex: Int { steps.firstIndex(of: selected) ?? 0 }
    /// Die Stufe, auf die es hinausläuft — für Rastpunkte, Farbe und Auswahl.
    private var index: Int {
        guard !steps.isEmpty else { return 0 }
        let position = draftFraction.map { Int($0.rounded()) } ?? selectedIndex
        return min(steps.count - 1, max(0, position))
    }

    /// Wo der Griff wirklich steht. Beim Ziehen zwischen den Rastpunkten.
    private var knobFraction: Double { draftFraction ?? Double(index) }
    private var isUltra: Bool {
        steps.indices.contains(index) && steps[index] == .ultra
    }
    private var isLocked: Bool { steps.count < 2 }

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            ZStack(alignment: .leading) {
                track
                if isUltra {
                    field(edgeX: knobCenter(width) - Self.thumbWidth / 2)
                }
                dots(width: width)
                thumb.offset(x: knobCenter(width) - Self.thumbWidth / 2)
            }
            .frame(width: width, height: Self.trackHeight)
            .contentShape(Rectangle())
            // Ohne Mindestweg: Ein Klick irgendwohin springt dorthin, und
            // derselbe Griff trägt weiter, wenn die Maus gedrückt bleibt.
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { preview(at: $0.location.x, width: width) }
                    .onEnded { commit(at: $0.location.x, width: width) })
        }
        .frame(height: Self.trackHeight)
        .opacity(isLocked ? 0.45 : 1)
        .allowsHitTesting(!isLocked)
        // Beim Ziehen ohne Animation — der Griff soll am Zeiger kleben, nicht
        // hinterherfedern. Beim Loslassen federt er in den Rastpunkt.
        .animation(isDragging ? nil : Theme.snap, value: knobFraction)
        .animation(Theme.glide, value: isUltra)
        .onChange(of: isUltra) { _, on in ignitedAt = on ? .now : nil }
        .onChange(of: selected) { _, _ in
            if !isDragging { draftFraction = nil }
        }
        .onAppear { if isUltra { ignitedAt = .now } }
    }

    // MARK: - Teile

    private var track: some View {
        RoundedRectangle(cornerRadius: Self.corner, style: .continuous)
            .fill(Theme.sunken)
            .overlay(
                RoundedRectangle(cornerRadius: Self.corner, style: .continuous)
                    .stroke(Theme.hairline, lineWidth: 1))
    }

    /// Das Raster der höchsten Stufe.
    private func field(edgeX: CGFloat) -> some View {
        TimelineView(.animation) { timeline in
            Canvas { context, size in
                let phase = timeline.date.timeIntervalSinceReferenceDate * Theme.motionScale
                // Bis `onAppear` oder `onChange` gelaufen ist, steht sie auf
                // null — ein Bild dunkel ist besser als eins zu hell.
                let ignition = ignitedAt
                    .map { min(1, max(0, timeline.date.timeIntervalSince($0) / 0.55)) } ?? 0
                draw(
                    in: &context,
                    size: size,
                    edgeX: edgeX,
                    phase: phase,
                    ignition: ignition)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: Self.corner, style: .continuous))
        .allowsHitTesting(false)
        .transition(.opacity)
    }

    private func dots(width: CGFloat) -> some View {
        ForEach(Array(steps.enumerated()), id: \.element) { position, step in
            Circle()
                .fill(step == .ultra ? Theme.Step.thought : Theme.textTertiary.opacity(0.7))
                .frame(width: Self.dotSize, height: Self.dotSize)
                // Unter dem Griff wäre der Punkt nur ein Fleck im Hellen, und
                // in der Fläche der höchsten Stufe steht die Rasterung schon
                // im Grund — zwei Raster übereinander sind eins zu viel.
                .opacity(position == index || isUltra ? 0 : 1)
                .offset(x: center(of: position, width: width) - Self.dotSize / 2)
        }
    }

    private var thumb: some View {
        RoundedRectangle(cornerRadius: 7, style: .continuous)
            .fill(isUltra ? hotThumb : Color.primary.opacity(0.78))
            .frame(width: Self.thumbWidth, height: Self.thumbHeight)
            .shadow(
                color: isUltra ? Theme.Step.thought.opacity(0.6) : .black.opacity(0.22),
                radius: isUltra ? 5 : 2,
                y: isUltra ? 0 : 1)
    }

    /// Der Griff der höchsten Stufe sitzt am heissen Ende des Rasters und muss
    /// dort das Stärkste sein, sonst verschwindet er darin.
    private var hotThumb: Color {
        Theme.Step.thought.blended(with: peak, amount: scheme == .dark ? 0.84 : 0.24)
    }

    /// Wohin die Helligkeitsleiter an ihrem heissen Ende läuft: auf dunklem
    /// Grund ins Weisse, auf hellem ins Tiefe. Beides ist dasselbe — der
    /// weiteste Weg vom Grund weg.
    private var peak: Color { scheme == .dark ? .white : .black }
    private var peakAmount: Double { scheme == .dark ? 0.9 : 0.32 }

    // MARK: - Zeichnen

    /// Die Leiter von der kalten Zelle bis zur glühenden. Farbe und Deckkraft
    /// laufen auf derselben Achse — deshalb steht jede Zelle mit ihrem Wert
    /// schon fertig gefärbt in der Leiter, und dreihundert Zellen kosten
    /// vierzig Füllungen statt dreihundert.
    private func ladder() -> [Color] {
        let cold = scheme == .dark ? Color(white: 0.34) : Color(white: 0.74)
        let hot = Theme.Step.thought
        return (0..<Self.rungs).map { rung in
            let level = Double(rung) / Double(Self.rungs - 1)
            let color = level < 0.55
                ? cold.blended(with: hot, amount: level / 0.55)
                : hot.blended(with: peak, amount: (level - 0.55) / 0.45 * peakAmount)
            return color.opacity(0.42 + level * 0.54)
        }
    }

    /// Ein Punktraster, das links vom Griff steht: kalte Zellen am linken
    /// Rand, glühende am Griff. Jede Zelle flimmert in eigenem Takt, und eine
    /// flache Welle läuft nach rechts — dorthin, wo „Smarter“ steht.
    ///
    /// Vorher lief hier ein Partikelschweif nach links weg, wie hinter einer
    /// startenden Rakete. Er zeigte Bewegung, aber nicht die Skala: Was der
    /// Regler sagt, ist „nach rechts wird mehr daraus“, und das steht jetzt im
    /// Verlauf des Rasters statt im Auswurf.
    private func draw(
        in context: inout GraphicsContext,
        size: CGSize,
        edgeX: CGFloat,
        phase: Double,
        ignition: Double
    ) {
        let end = min(size.width, max(0, edgeX))
        guard ignition > 0, end > Self.pitch * 2 else { return }
        // Das Raster ist schneller da als heiss: erst stehen die kalten
        // Zellen, dann läuft die Farbe von links hinein. Andersherum — alles
        // gleichzeitig aufblenden — sieht aus wie ein eingeschaltetes Bild
        // und nicht wie etwas, das anspringt.
        context.opacity = min(1, ignition * 1.6)

        // Ein Hauch Grund unter dem Raster, nach rechts hin dichter. Er hält
        // die Punkte zusammen, ohne selbst als Balken zu lesen.
        context.fill(
            Path(CGRect(x: 0, y: 0, width: end, height: size.height)),
            with: .linearGradient(
                Gradient(colors: [.clear, Theme.Step.thought.opacity(0.07)]),
                startPoint: .zero,
                endPoint: CGPoint(x: end, y: 0)))

        let rungs = ladder()
        var strokes = [Path](repeating: Path(), count: rungs.count)

        let rows = max(1, Int((size.height - 2) / Self.pitch))
        let top = (size.height - CGFloat(rows) * Self.pitch) / 2 + (Self.pitch - Self.cell) / 2
        // Das Raster hängt am linken Rand, nicht am Griff: Beim Ziehen sollen
        // die Zellen stehen bleiben und nur die Kante wandern. Zentriert man
        // sie, wandert beim Ziehen das ganze Feld unter der Hand.
        let columns = Int((end - 2) / Self.pitch)
        guard columns > 0 else { return }

        for column in 0..<columns {
            let x = 2 + CGFloat(column) * Self.pitch
            // Wie weit rechts die Spalte steht: 0 am linken Rand, 1 am Griff.
            let reach = Double((x + Self.cell) / end)
            // Die linke Hälfte bleibt bewusst lange kalt. Ein gleichmässiger
            // Verlauf über die ganze Schiene sähe aus wie eine Füllstandsanzeige.
            let base = pow(reach, 1.35)

            for row in 0..<rows {
                let seed = column * 13 + row * 131
                let speed = 0.9 + noise(seed * 3 + 1) * 2.6
                let twinkle = 0.5 + 0.5 * sin(phase * speed + noise(seed * 3 + 2) * 6.283)
                let band = 1 + 0.22 * sin(reach * 6.2 - phase * 1.25 + Double(row) * 0.42)
                var level = base * (0.7 + 0.3 * twinkle) * band
                // Jede zwölfte Zelle glüht über ihre Nachbarn hinaus. Ohne
                // solche Ausreisser liest sich ein Raster als Farbverlauf mit
                // Rauschen und nicht als etwas, das arbeitet.
                if noise(seed * 3 + 3) > 0.92 { level += 0.3 * twinkle * base }
                // Beim Zünden wandert die Farbe von links nach rechts ein.
                level *= min(1, max(0, (ignition * 1.7 - reach) * 2.5))

                let rung = min(rungs.count - 1, max(0, Int(level * Double(rungs.count - 1))))
                strokes[rung].addRoundedRect(
                    in: CGRect(
                        x: x, y: top + CGFloat(row) * Self.pitch,
                        width: Self.cell, height: Self.cell),
                    cornerSize: CGSize(width: 0.7, height: 0.7),
                    style: .continuous)
            }
        }

        for (rung, path) in strokes.enumerated() where !path.isEmpty {
            context.fill(path, with: .color(rungs[rung]))
        }

        // Der Saum am Griff. Er flackert leicht — eine ruhig stehende Fläche
        // sieht aus wie ein Balken, eine flackernde wie Verbrennung.
        let flicker = 0.86 + 0.14 * sin(phase * 6.1)
        let halo = min(end, 22.0)
        context.fill(
            Path(CGRect(x: end - halo, y: 0, width: halo, height: size.height)),
            with: .radialGradient(
                Gradient(colors: [
                    Theme.Step.thought.blended(with: peak, amount: peakAmount * 0.8)
                        .opacity(0.17 * flicker),
                    .clear,
                ]),
                center: CGPoint(x: end, y: size.height / 2),
                startRadius: 0,
                endRadius: halo))
    }

    /// Reproduzierbarer Zufall: Die Zellen flimmern in festen eigenen Takten,
    /// statt bei jedem Bild neu ausgewürfelt zu werden.
    private func noise(_ seed: Int) -> Double {
        let value = sin(Double(seed) * 12.9898) * 43_758.5453
        return value - floor(value)
    }

    // MARK: - Maße und Griff

    private func travel(_ width: CGFloat) -> CGFloat {
        max(1, width - Self.thumbWidth - Self.inset * 2)
    }

    private func center(of position: Int, width: CGFloat) -> CGFloat {
        center(atFraction: Double(position), width: width)
    }

    private func center(atFraction position: Double, width: CGFloat) -> CGFloat {
        let span = steps.count > 1 ? Double(steps.count - 1) : 1
        return Self.inset + Self.thumbWidth / 2 + travel(width) * CGFloat(position / span)
    }

    private func knobCenter(_ width: CGFloat) -> CGFloat {
        center(atFraction: knobFraction, width: width)
    }

    /// Die stufenlose Position unter dem Zeiger, auf die Enden begrenzt.
    private func fraction(at x: CGFloat, width: CGFloat) -> Double {
        guard steps.count > 1 else { return 0 }
        let span = Double(steps.count - 1)
        let raw = Double((x - Self.inset - Self.thumbWidth / 2) / travel(width)) * span
        return min(span, max(0, raw))
    }

    private func preview(at x: CGFloat, width: CGFloat) {
        guard steps.count > 1 else { return }
        isDragging = true
        let position = fraction(at: x, width: width)
        draftFraction = position
        let step = steps[min(steps.count - 1, max(0, Int(position.rounded())))]
        if step != previewed {
            previewed = step
            onPreview(step)
        }
    }

    private func commit(at x: CGFloat, width: CGFloat) {
        guard steps.count > 1 else { return }
        let target = min(steps.count - 1, max(0, Int(fraction(at: x, width: width).rounded())))
        // Erst loslassen, dann setzen: Die Animation oben greift nur, wenn sie
        // beim Setzen schon weiss, dass nicht mehr gezogen wird.
        isDragging = false
        draftFraction = Double(target)
        // Die Zeile über dem Regler zeigt ab hier wieder die gesetzte Stufe.
        // Sie steht schon auf derselben, der Wechsel ist also unsichtbar.
        previewed = nil
        onPreview(nil)
        if steps[target] != selected {
            onSelect(steps[target])
        } else {
            draftFraction = nil
        }
    }
}

#Preview {
    struct Demo: View {
        @State private var selected = OpenClawHub.ThinkingStrength.max
        var body: some View {
            VStack(spacing: 16) {
                ThinkingStrengthSlider(
                    steps: OpenClawHub.ThinkingStrength.allCases,
                    selected: selected) { selected = $0 }
            }
            .padding(20)
            .frame(width: 260)
        }
    }
    return Demo()
}
