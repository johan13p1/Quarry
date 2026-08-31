import SwiftUI

/// Der eigene Zeichensatz.
///
/// Alles gezeichnete Pfade in einem Einheitsquadrat, keine Systemsymbole.
/// Damit sieht die App nach sich selbst aus statt nach jeder anderen — und
/// Strichstärke, Rundung und Gewicht bleiben überall gleich.
enum Glyph {
    case sidebar
    case chart
    case gear
    case droplet
    case terminal
    case file
    case pencil
    case eye
    case hand
    case bolt
    case agents
    case plugin
    case clock
    case mic
    case waveform
    case send
    case stop
    case plus
    case chevron
    case spark
    case trash
    case folder
    case star
    case bag
    case check
    case warning
    case close
    case model
    case copy
    case speaker
    case dot
    case globe
    case outpost
    case ollama
}

/// Zeichnet eine Glyphe. Die Strichstärke skaliert mit der Größe, damit ein
/// Zeichen bei 11pt nicht plump und bei 40pt nicht dünn wirkt.
struct QuarryIcon: View {
    var glyph: Glyph
    var size: CGFloat = 15
    /// Strichstärke bei 16pt Kantenlänge.
    var weight: CGFloat = 1.5

    var body: some View {
        // Eines kommt nicht aus dem eigenen Satz: das Lama ist Ollamas Marke,
        // und eine Marke zeichnet man nicht nach — sie soll wiedererkennbar
        // sein, nicht hausgemacht. Als Vorlagenbild nimmt sie trotzdem den
        // Ton der Umgebung an wie jedes gezeichnete Zeichen daneben.
        if glyph == .ollama {
            OllamaMark(size: size)
        } else {
            strokes
        }
    }

    private var strokes: some View {
        ZStack {
            GlyphStroke(glyph: glyph)
                .stroke(
                    style: StrokeStyle(
                        lineWidth: weight * size / 16,
                        lineCap: .round,
                        lineJoin: .round))
            GlyphFill(glyph: glyph)
                .fill()
        }
        .frame(width: size, height: size)
    }
}

/// Ollamas Lama, wie es aus deren eigenem Zeichen kommt.
///
/// Liegt als Vorlagenbild im Katalog: die Zeichnung gehört ihnen, die Farbe
/// der Umgebung. Hochkant wie das Original — in einem quadratischen Rahmen
/// bleibt es damit auf gleicher Höhe wie die übrigen Zeichen.
struct OllamaMark: View {
    var size: CGFloat = 15

    var body: some View {
        Image("OllamaLogo")
            .resizable()
            .renderingMode(.template)
            .interpolation(.high)
            .scaledToFit()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

// MARK: - Striche

private struct GlyphStroke: Shape {
    var glyph: Glyph

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let w = rect.width
        let h = rect.height
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * w, y: rect.minY + y * h)
        }
        func line(_ points: [(CGFloat, CGFloat)]) {
            guard let first = points.first else { return }
            path.move(to: point(first.0, first.1))
            for next in points.dropFirst() { path.addLine(to: point(next.0, next.1)) }
        }

        switch glyph {
        case .sidebar:
            // Rahmen mit abgeteilter linker Spalte.
            path.addRoundedRect(
                in: rect.insetBy(dx: w * 0.10, dy: h * 0.16),
                cornerSize: CGSize(width: w * 0.13, height: w * 0.13))
            line([(0.40, 0.16), (0.40, 0.84)])

        case .chart:
            // Drei Säulen unterschiedlicher Höhe auf einer Grundlinie.
            line([(0.12, 0.84), (0.88, 0.84)])
            line([(0.28, 0.84), (0.28, 0.52)])
            line([(0.50, 0.84), (0.50, 0.22)])
            line([(0.72, 0.84), (0.72, 0.40)])

        case .gear:
            // Ein richtiges Zahnrad: geschlossener Kranz, der zwischen Fuß und
            // Kopf springt, dazu das Loch in der Mitte. Die frühere Fassung war
            // eine Nabe mit acht Strahlen — die liest sich als Sonne, nicht als
            // Einstellung.
            let teeth = 7
            let root: CGFloat = 0.32
            let tip: CGFloat = 0.45
            let steps = teeth * 4
            for step in 0...steps {
                let angle = Double(step) / Double(steps) * 2 * .pi - .pi / 2
                // Zwei Schritte auf dem Fuß, zwei auf dem Kopf: das ergibt die
                // gerade Flanke dazwischen.
                let radius = (step % 4 == 1 || step % 4 == 2) ? tip : root
                let spot = point(
                    0.5 + radius * CGFloat(cos(angle)),
                    0.5 + radius * CGFloat(sin(angle)))
                if step == 0 { path.move(to: spot) } else { path.addLine(to: spot) }
            }
            path.closeSubpath()
            path.addEllipse(in: rect.insetBy(dx: w * 0.37, dy: h * 0.37))

        case .droplet:
            // Tropfen: oben eine Spitze, unten eine Kugel.
            path.move(to: point(0.50, 0.08))
            path.addQuadCurve(to: point(0.82, 0.58), control: point(0.74, 0.30))
            path.addQuadCurve(to: point(0.50, 0.90), control: point(0.82, 0.80))
            path.addQuadCurve(to: point(0.18, 0.58), control: point(0.18, 0.80))
            path.addQuadCurve(to: point(0.50, 0.08), control: point(0.26, 0.30))

        case .terminal:
            line([(0.22, 0.30), (0.46, 0.50), (0.22, 0.70)])
            line([(0.54, 0.72), (0.80, 0.72)])

        case .file:
            // Blatt mit eingeschlagener Ecke.
            path.move(to: point(0.24, 0.12))
            path.addLine(to: point(0.60, 0.12))
            path.addLine(to: point(0.78, 0.32))
            path.addLine(to: point(0.78, 0.88))
            path.addLine(to: point(0.24, 0.88))
            path.closeSubpath()
            line([(0.60, 0.12), (0.60, 0.32), (0.78, 0.32)])

        case .pencil:
            // Schräger Stift mit Spitze links unten.
            path.move(to: point(0.20, 0.80))
            path.addLine(to: point(0.26, 0.62))
            path.addLine(to: point(0.66, 0.22))
            path.addLine(to: point(0.80, 0.36))
            path.addLine(to: point(0.40, 0.76))
            path.closeSubpath()
            line([(0.26, 0.62), (0.40, 0.76)])

        case .eye:
            path.move(to: point(0.10, 0.50))
            path.addQuadCurve(to: point(0.90, 0.50), control: point(0.50, 0.10))
            path.addQuadCurve(to: point(0.10, 0.50), control: point(0.50, 0.90))
            path.addEllipse(in: CGRect(
                x: rect.minX + w * 0.38, y: rect.minY + h * 0.38,
                width: w * 0.24, height: h * 0.24))

        case .hand:
            // Aufgehaltene Handfläche, stark vereinfacht.
            line([(0.30, 0.86), (0.30, 0.40)])
            line([(0.45, 0.86), (0.45, 0.26)])
            line([(0.60, 0.86), (0.60, 0.32)])
            path.move(to: point(0.24, 0.62))
            path.addQuadCurve(to: point(0.72, 0.86), control: point(0.30, 0.94))

        case .bolt:
            path.move(to: point(0.56, 0.10))
            path.addLine(to: point(0.30, 0.52))
            path.addLine(to: point(0.50, 0.52))
            path.addLine(to: point(0.44, 0.90))
            path.addLine(to: point(0.70, 0.46))
            path.addLine(to: point(0.50, 0.46))
            path.closeSubpath()

        case .agents:
            // Ein führender Knoten, zwei angebundene.
            line([(0.50, 0.28), (0.26, 0.70)])
            line([(0.50, 0.28), (0.74, 0.70)])
            path.addEllipse(in: CGRect(
                x: rect.minX + w * 0.38, y: rect.minY + h * 0.06,
                width: w * 0.24, height: h * 0.24))
            path.addEllipse(in: CGRect(
                x: rect.minX + w * 0.10, y: rect.minY + h * 0.66,
                width: w * 0.24, height: h * 0.24))
            path.addEllipse(in: CGRect(
                x: rect.minX + w * 0.66, y: rect.minY + h * 0.66,
                width: w * 0.24, height: h * 0.24))

        case .plugin:
            // Baustein mit zwei Steckzapfen oben.
            path.addRoundedRect(
                in: CGRect(
                    x: rect.minX + w * 0.18, y: rect.minY + h * 0.36,
                    width: w * 0.64, height: h * 0.48),
                cornerSize: CGSize(width: w * 0.10, height: w * 0.10))
            line([(0.34, 0.36), (0.34, 0.16)])
            line([(0.66, 0.36), (0.66, 0.16)])

        case .clock:
            path.addEllipse(in: rect.insetBy(dx: w * 0.12, dy: h * 0.12))
            line([(0.50, 0.30), (0.50, 0.52), (0.68, 0.62)])

        case .mic:
            path.addRoundedRect(
                in: CGRect(
                    x: rect.minX + w * 0.36, y: rect.minY + h * 0.10,
                    width: w * 0.28, height: h * 0.46),
                cornerSize: CGSize(width: w * 0.14, height: w * 0.14))
            path.move(to: point(0.22, 0.50))
            path.addQuadCurve(to: point(0.78, 0.50), control: point(0.50, 0.86))
            line([(0.50, 0.72), (0.50, 0.90)])

        case .waveform:
            line([(0.16, 0.42), (0.16, 0.58)])
            line([(0.33, 0.24), (0.33, 0.76)])
            line([(0.50, 0.12), (0.50, 0.88)])
            line([(0.67, 0.28), (0.67, 0.72)])
            line([(0.84, 0.44), (0.84, 0.56)])

        case .send:
            line([(0.50, 0.82), (0.50, 0.20)])
            line([(0.26, 0.42), (0.50, 0.18), (0.74, 0.42)])

        case .stop:
            path.addRoundedRect(
                in: rect.insetBy(dx: w * 0.28, dy: h * 0.28),
                cornerSize: CGSize(width: w * 0.06, height: w * 0.06))

        case .plus:
            line([(0.50, 0.20), (0.50, 0.80)])
            line([(0.20, 0.50), (0.80, 0.50)])

        case .chevron:
            line([(0.38, 0.22), (0.66, 0.50), (0.38, 0.78)])

        case .bag:
            // Tragetasche: flacher Körper, darüber ein hoher Bügel. Ein
            // quadratischer Bogen kommt von der Öffnungskante aus nicht weit
            // genug hoch und sähe aus wie eine Beule — die kubische Kurve
            // zieht den Henkel über zwei Kontrollpunkte auf Griffhöhe.
            path.addRoundedRect(
                in: CGRect(
                    x: rect.minX + w * 0.19, y: rect.minY + h * 0.40,
                    width: w * 0.62, height: h * 0.47),
                cornerSize: CGSize(width: w * 0.07, height: w * 0.07))
            path.move(to: point(0.37, 0.40))
            path.addCurve(
                to: point(0.63, 0.40),
                control1: point(0.37, 0.12),
                control2: point(0.63, 0.12))

        case .spark:
            // Vierstrahliger Funke — kleine Schwester der Denk-Glyphe.
            path.move(to: point(0.50, 0.06))
            path.addQuadCurve(to: point(0.94, 0.50), control: point(0.58, 0.42))
            path.addQuadCurve(to: point(0.50, 0.94), control: point(0.58, 0.58))
            path.addQuadCurve(to: point(0.06, 0.50), control: point(0.42, 0.58))
            path.addQuadCurve(to: point(0.50, 0.06), control: point(0.42, 0.42))

        case .trash:
            line([(0.18, 0.28), (0.82, 0.28)])
            line([(0.40, 0.28), (0.40, 0.18), (0.60, 0.18), (0.60, 0.28)])
            path.move(to: point(0.28, 0.28))
            path.addLine(to: point(0.33, 0.86))
            path.addLine(to: point(0.67, 0.86))
            path.addLine(to: point(0.72, 0.28))

        case .folder:
            path.move(to: point(0.12, 0.80))
            path.addLine(to: point(0.12, 0.24))
            path.addLine(to: point(0.42, 0.24))
            path.addLine(to: point(0.52, 0.38))
            path.addLine(to: point(0.88, 0.38))
            path.addLine(to: point(0.88, 0.80))
            path.closeSubpath()

        case .star:
            path.move(to: point(0.50, 0.12))
            path.addLine(to: point(0.62, 0.40))
            path.addLine(to: point(0.90, 0.44))
            path.addLine(to: point(0.69, 0.63))
            path.addLine(to: point(0.75, 0.90))
            path.addLine(to: point(0.50, 0.76))
            path.addLine(to: point(0.25, 0.90))
            path.addLine(to: point(0.31, 0.63))
            path.addLine(to: point(0.10, 0.44))
            path.addLine(to: point(0.38, 0.40))
            path.closeSubpath()

        case .check:
            line([(0.20, 0.52), (0.42, 0.74), (0.80, 0.28)])

        case .warning:
            path.move(to: point(0.50, 0.14))
            path.addLine(to: point(0.92, 0.84))
            path.addLine(to: point(0.08, 0.84))
            path.closeSubpath()
            line([(0.50, 0.42), (0.50, 0.60)])

        case .close:
            line([(0.26, 0.26), (0.74, 0.74)])
            line([(0.74, 0.26), (0.26, 0.74)])

        case .model:
            // Sechseck — steht für einen Endpunkt.
            path.move(to: point(0.50, 0.10))
            path.addLine(to: point(0.85, 0.30))
            path.addLine(to: point(0.85, 0.70))
            path.addLine(to: point(0.50, 0.90))
            path.addLine(to: point(0.15, 0.70))
            path.addLine(to: point(0.15, 0.30))
            path.closeSubpath()

        case .copy:
            // Zwei Blätter, das hintere schaut oben links hervor.
            path.addRoundedRect(
                in: CGRect(
                    x: rect.minX + w * 0.34, y: rect.minY + h * 0.34,
                    width: w * 0.52, height: h * 0.52),
                cornerSize: CGSize(width: w * 0.11, height: w * 0.11))
            line([(0.66, 0.14), (0.14, 0.14), (0.14, 0.66)])

        case .speaker:
            // Kegel plus zwei Schallbögen.
            path.move(to: point(0.10, 0.38))
            path.addLine(to: point(0.26, 0.38))
            path.addLine(to: point(0.46, 0.18))
            path.addLine(to: point(0.46, 0.82))
            path.addLine(to: point(0.26, 0.62))
            path.addLine(to: point(0.10, 0.62))
            path.closeSubpath()
            path.move(to: point(0.60, 0.34))
            path.addQuadCurve(to: point(0.60, 0.66), control: point(0.74, 0.50))
            path.move(to: point(0.74, 0.22))
            path.addQuadCurve(to: point(0.74, 0.78), control: point(0.94, 0.50))

        case .globe:
            // Kugel mit Äquator und einem Längenkreis: das Zeichen für „das
            // steht im Browser“, nicht in dieser App.
            path.addEllipse(in: rect.insetBy(dx: w * 0.10, dy: h * 0.10))
            line([(0.10, 0.50), (0.90, 0.50)])
            path.move(to: point(0.50, 0.10))
            path.addQuadCurve(to: point(0.50, 0.90), control: point(0.18, 0.50))
            path.move(to: point(0.50, 0.10))
            path.addQuadCurve(to: point(0.50, 0.90), control: point(0.82, 0.50))

        case .outpost:
            // Ein kleiner Funkposten: der gefüllte Kopf ist das Quarry-Zeichen,
            // die Bögen und der Standfuß machen daraus einen entfernten Ort.
            path.move(to: point(0.28, 0.16))
            path.addQuadCurve(to: point(0.28, 0.48), control: point(0.10, 0.32))
            path.move(to: point(0.72, 0.16))
            path.addQuadCurve(to: point(0.72, 0.48), control: point(0.90, 0.32))
            line([(0.50, 0.46), (0.33, 0.84)])
            line([(0.50, 0.46), (0.67, 0.84)])
            line([(0.24, 0.84), (0.76, 0.84)])

        case .dot, .ollama:
            // Beide zeichnen keinen Strich: der Punkt ist reine Fläche, das
            // Lama kommt als Bild.
            break
        }
        return path
    }
}

// MARK: - Flächen

private struct GlyphFill: Shape {
    var glyph: Glyph

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let w = rect.width
        let h = rect.height

        switch glyph {
        case .sidebar:
            // Die linke Spalte ist gefüllt — das macht das Zeichen lesbar.
            path.addRect(CGRect(
                x: rect.minX + w * 0.10, y: rect.minY + h * 0.16,
                width: w * 0.30, height: h * 0.68))
        case .warning:
            path.addEllipse(in: CGRect(
                x: rect.minX + w * 0.44, y: rect.minY + h * 0.68,
                width: w * 0.12, height: h * 0.12))
        case .dot:
            path.addEllipse(in: rect.insetBy(dx: w * 0.34, dy: h * 0.34))
        case .outpost:
            path.move(to: CGPoint(x: rect.minX + w * 0.50, y: rect.minY + h * 0.10))
            path.addLine(to: CGPoint(x: rect.minX + w * 0.65, y: rect.minY + h * 0.29))
            path.addLine(to: CGPoint(x: rect.minX + w * 0.50, y: rect.minY + h * 0.48))
            path.addLine(to: CGPoint(x: rect.minX + w * 0.35, y: rect.minY + h * 0.29))
            path.closeSubpath()
        default:
            break
        }
        return path
    }
}

#Preview {
    let all: [Glyph] = [
        .sidebar, .chart, .gear, .droplet, .terminal, .file, .pencil, .eye, .hand, .bolt,
        .agents, .plugin, .clock, .mic, .waveform, .send, .stop, .plus, .bag,
        .chevron, .spark, .trash, .folder, .star, .check, .warning, .close,
        .model, .copy, .speaker, .dot, .globe, .outpost, .ollama,
    ]
    return LazyVGrid(columns: Array(repeating: GridItem(.fixed(44)), count: 9), spacing: 16) {
        ForEach(Array(all.enumerated()), id: \.offset) { _, glyph in
            QuarryIcon(glyph: glyph, size: 26)
                .foregroundStyle(Theme.accent)
        }
    }
    .padding(30)
}
