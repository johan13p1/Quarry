import SwiftUI

/// Die Denk-Glyphe: sechs Strahlen, die um die Mitte kreisen, versetzt atmen
/// und dabei durch die Schattierungen des Leittons wandern. Läuft über
/// `TimelineView`, also durchgehend flüssig statt in Animationsschritten.
///
/// Die Farbe trägt die Bewegung, nicht das Tempo: Drehung und Atmen sind
/// gegenüber der ersten Fassung deutlich langsamer, weil ein Zeichen, das
/// minutenlang steht, nicht hektisch sein darf.
struct ThinkingGlyph: View {
    var size: CGFloat = 20
    /// `nil` heißt: durch die Farbrunde wandern. Ein fester Ton bleibt stehen.
    var color: Color?

    private let rays = 6

    var body: some View {
        TimelineView(.animation) { timeline in
            Canvas { context, canvasSize in
                let time = timeline.date.timeIntervalSinceReferenceDate * Theme.motionScale
                let radius = min(canvasSize.width, canvasSize.height) / 2
                let rayWidth = radius * 0.28

                context.translateBy(x: canvasSize.width / 2, y: canvasSize.height / 2)

                for index in 0..<rays {
                    let phase = Double(index) / Double(rays)
                    let angle = time * 0.55 + phase * .pi * 2
                    // Der Sinus allein kehrt an den Enden abrupt um. Durch die
                    // Glättung verweilt der Strahl kurz ganz aussen und ganz
                    // innen — das ist der Unterschied zwischen Pulsieren und Atmen.
                    let wave = (sin(time * 1.7 + phase * .pi * 2) + 1) / 2
                    let breath = 0.40 + 0.60 * Self.eased(wave)
                    let length = radius * breath

                    var ray = context
                    ray.rotate(by: .radians(angle))
                    ray.opacity = 0.30 + 0.70 * breath

                    let rect = CGRect(
                        x: -rayWidth / 2,
                        y: -length,
                        width: rayWidth,
                        height: length)
                    ray.fill(
                        Path(roundedRect: rect, cornerRadius: rayWidth / 2),
                        // Die Strahlen greifen dicht beieinander in die Runde: so trägt
                        // das Zeichen in jedem Moment ein paar verwandte Stufen
                        // desselben Tons und atmet als Ganzes von tief nach blass,
                        // statt die halbe Leiter gleichzeitig zu zeigen.
                        with: .color(color ?? Theme.tone(at: time * 0.075 + phase * 0.13)))
                }
            }
            .frame(width: size, height: size)
        }
    }

    /// Weiche Ein- und Ausfahrt (smoothstep).
    private static func eased(_ value: Double) -> Double {
        value * value * (3 - 2 * value)
    }

}

/// Zeile im Verlauf, solange die Schleife läuft. Die Uhr tickt eigenständig,
/// der Rest des Verlaufs wird davon nicht neu gezeichnet.
struct ThinkingRow: View {
    var label: String
    var startedAt: Date?
    var tokens: Int
    /// Lokale Streams können Ein- und Ausgabe getrennt melden. Der Gateway
    /// liefert für einen laufenden Zug dagegen nur einen Gesamt-Snapshot.
    var inputTokens: Int? = nil
    var outputTokens: Int? = nil
    /// Ein `~` macht sichtbar, wenn der Gateway noch keinen frischen Stand
    /// bestätigt hat, statt eine präzise Abrechnung vorzutäuschen.
    var tokensAreEstimated = false

    private var tokenSummary: String {
        let prefix = tokensAreEstimated && tokens > 0 ? "~" : ""
        if let inputTokens, let outputTokens {
            return "\(prefix)\(Tokens.short(inputTokens)) in · \(Tokens.short(outputTokens)) out · \(Tokens.short(tokens)) tokens"
        }
        return "\(prefix)\(Tokens.short(tokens)) tokens"
    }

    private var tokenHelp: String {
        if inputTokens != nil, outputTokens != nil {
            return "Live input, output, and total token usage"
        }
        return tokensAreEstimated
            ? "Latest gateway-reported token snapshot"
            : "Live token progress reported by OpenClaw"
    }

    var body: some View {
        HStack(spacing: 8) {
            ThinkingGlyph(size: 14)
                .frame(width: 13)
            ShimmerLabel(text: label)
            if let startedAt {
                TimelineView(.periodic(from: startedAt, by: 1)) { context in
                    Text(Elapsed.label(context.date.timeIntervalSince(startedAt)))
                        .font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(Theme.textTertiary)
                }
            }
            // Die Zahl steht von Anfang an da, auch wenn das Modell seine
            // erste Nutzungsangabe noch nicht geliefert hat. Beim Eintreffen
            // rollt sie sichtbar hoch statt plötzlich am Zugende zu erscheinen.
            Text("· \(tokenSummary)")
                .font(.system(size: 12).monospacedDigit())
                .foregroundStyle(Theme.textTertiary)
                .contentTransition(.numericText())
                .animation(Theme.snap, value: tokens)
                .help(tokenHelp)
        }
        .frame(height: Theme.stepHeight)
    }
}

/// Text, durch den ein Lichtstreif in den Schattierungen des Leittons wandert.
///
/// Ein blinkender Punkt sagt dasselbe — aber er sagt es ruckweise, und man
/// sieht ihm nicht an, ob er noch läuft oder das Fenster eingefroren ist.
/// Der Streif läuft durch, solange etwas läuft.
private struct ShimmerLabel: View {
    var text: String

    /// Eine Runde. Langsam genug, dass es nicht zappelt.
    private static let period: Double = 2.8

    var body: some View {
        TimelineView(.animation) { timeline in
            let time = timeline.date.timeIntervalSinceReferenceDate * Theme.motionScale
            let sweep = (time.truncatingRemainder(dividingBy: Self.period) / Self.period) * 2.6 - 1.3

            // Zwei dicht beieinanderliegende Griffe in dieselbe Runde, die
            // langsam weiterwandert: der Streif hat damit immer zwei Stufen,
            // die schon von sich aus zueinander passen.
            let head = Theme.tone(at: time * 0.055)
            let tail = Theme.tone(at: time * 0.055 + 0.06)

            Text(text)
                .font(.system(size: 12.5))
                .foregroundStyle(
                    LinearGradient(
                        stops: [
                            .init(color: Theme.textSecondary, location: 0),
                            .init(color: head, location: 0.40),
                            .init(color: tail, location: 0.60),
                            .init(color: Theme.textSecondary, location: 1),
                        ],
                        // Das Band ist schmaler als die Zeile und schiebt sich
                        // über sie hinweg; ausserhalb steht überall derselbe
                        // Grundton, also fällt der Rand nicht auf.
                        startPoint: UnitPoint(x: sweep, y: 0.5),
                        endPoint: UnitPoint(x: sweep + 1.0, y: 0.5)))
        }
    }
}

/// Dauer und Verbrauch eines Zuges, als Anhang an eine bestehende Zeile.
struct RunCostLabel: View {
    var seconds: TimeInterval
    var tokens: Int?

    var body: some View {
        HStack(spacing: 5) {
            QuarryIcon(glyph: .clock, size: 10)
            Text(text)
                .font(.system(size: 11).monospacedDigit())
        }
        .foregroundStyle(Theme.textTertiary)
    }

    private var text: String {
        let took = Elapsed.label(seconds)
        guard let tokens, tokens > 0 else { return took }
        return took + " · " + Tokens.short(tokens)
    }
}

/// Dieselbe Angabe für einen Zug, in dem gar nicht gearbeitet wurde — dann
/// gibt es keine Zeile, an die sie sich hängen könnte.
struct RunFooterRow: View {
    var summary: RunSummary

    var body: some View {
        HStack(spacing: 7) {
            RunCostLabel(seconds: summary.seconds, tokens: summary.tokens)
            CodeDiffLabel(diff: summary.diff)
        }
        .frame(height: Theme.stepHeight)
    }
}

#Preview {
    VStack(alignment: .leading, spacing: 20) {
        ThinkingGlyph(size: 44)
        ThinkingRow(label: "thinking …", startedAt: Date().addingTimeInterval(-83), tokens: 3412)
        RunFooterRow(summary: RunSummary(seconds: 83, tokens: 3412, diff: CodeDiff(added: 52, removed: 3)))
    }
    .padding(40)
}
