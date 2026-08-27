import SwiftUI

// MARK: - Bausteine

/// Ein Abschnitt eines Kontextbalkens.
struct ContextSlice: Identifiable {
    var id: String
    var label: String
    var tokens: Int
    var color: Color
}

/// Der Füllstand eines Kontextfensters als Ring.
///
/// Beide Chatarten zeigen denselben Ring an derselben Stelle in der Leiste.
/// Zweimal gezeichnet hiesse: zweimal gepflegt, und beim ersten Nachbessern
/// sehen sie verschieden aus.
struct ContextRing: View {
    var fraction: Double
    var tint: Color
    var size: CGFloat = 13
    var lineWidth: CGFloat = 2.5

    var body: some View {
        ZStack {
            Circle()
                .stroke(Theme.sunken, lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: max(0, min(1, fraction)))
                .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: size, height: size)
        .animation(Theme.glide, value: fraction)
    }
}

// MARK: - Die Zahlen

/// Was hinter der Kontextanzeige steht — an einer Stelle gerechnet, damit
/// Ring, Kopfzeile und Balken nicht drei verschiedene Wahrheiten zeigen.
///
/// Der Unterschied, um den es hier geht, ist leicht zu übersehen: Das Gateway
/// meldet unter `totalTokens` **nicht** die Summe des Verbrauchs, sondern den
/// Prompt des letzten Zuges — also genau das, was gerade im Fenster liegt. An
/// zwei echten Sitzungen nachgerechnet ergibt `input + cacheRead + cacheWrite`
/// des letzten Zuges exakt diesen Wert (152 667 bzw. 87 583), während die
/// Summe aller Züge fast doppelt so hoch liegt (281 371 bzw. 110 965).
///
/// Der Ring zeigt deshalb den Füllstand des Fensters. Der Verbrauch ist eine
/// andere Zahl und steht daneben, statt sich mit ihm zu vermischen.
struct ContextReading {
    var hub: OpenClawChatSession
    var session: OpenClawSession?

    /// Bisheriger Name. Der Abschnitt steht jetzt für sich, weil ihn beide
    /// Chatarten füllen — hier bleibt er unter dem Namen erreichbar, unter
    /// dem er schon gelesen wurde.
    typealias Slice = ContextSlice

    private var usage: OpenClawContextUsage { hub.contextUsage }

    // MARK: Fenster

    /// Das Kontextfenster dieses Chats. Die Sitzung kennt ihr eigenes; sonst
    /// gilt, was Modell oder Gateway als Vorgabe melden.
    var limitTokens: Int? { hub.activeContextTokens }

    /// Was davon belegt ist. Vorrang hat der Stand des Gateways — es führt ihn
    /// auch für Züge, die nie durch Quarry liefen. Der aus dem Verlauf
    /// gerechnete Wert springt nur ein, solange dort noch nichts steht.
    var usedTokens: Int? {
        if let reported = session?.totalTokens, reported > 0 { return reported }
        return usage.promptTokens > 0 ? usage.promptTokens : nil
    }

    var freeTokens: Int? {
        guard let limitTokens, let usedTokens else { return nil }
        return max(0, limitTokens - usedTokens)
    }

    var fraction: Double {
        guard let usedTokens, let limitTokens, limitTokens > 0 else { return 0 }
        return max(0, min(1, Double(usedTokens) / Double(limitTokens)))
    }

    /// Kennt das Gateway nur einen älteren Näherungswert? Dann steht ein „~“
    /// davor, damit die Zahl nicht cent-genau wirkt.
    var isEstimated: Bool { session?.totalTokensFresh == false }

    private var mark: String { isEstimated ? "~" : "" }

    var percentLabel: String {
        guard usedTokens != nil, let limitTokens, limitTokens > 0 else { return "—" }
        return "\(mark)\(Int((fraction * 100).rounded()))%"
    }

    /// „152.7k / 372k (41%)“
    var headline: String {
        guard let usedTokens else { return "Nothing sent yet" }
        guard let limitTokens, limitTokens > 0 else {
            return "\(mark)\(Tokens.short(usedTokens)) tokens"
        }
        return "\(mark)\(Tokens.short(usedTokens)) / \(Tokens.short(limitTokens)) "
            + "(\(Int((fraction * 100).rounded()))%)"
    }

    /// Woraus der belegte Kontext besteht: der große Teil kommt aus dem
    /// Zwischenspeicher des Anbieters, der kleine ist frisch gelesen.
    ///
    /// Normiert auf den gemeldeten Stand — sonst zeigte der Balken einen
    /// anderen Füllstand als die Zahl darüber, sobald Verlauf und
    /// Sitzungsliste ein paar Sekunden auseinanderliegen.
    var contextSlices: [Slice] {
        guard let usedTokens, usedTokens > 0 else { return [] }
        let prompt = usage.promptTokens
        guard prompt > 0 else {
            return [Slice(id: "used", label: "In context", tokens: usedTokens, color: Theme.accent)]
        }
        let scale = Double(usedTokens) / Double(prompt)
        return [
            Slice(
                id: "cached", label: "Cached",
                tokens: Int((Double(usage.cacheReadTokens) * scale).rounded()),
                color: Theme.accent),
            Slice(
                id: "fresh", label: "New",
                tokens: Int((Double(usage.freshTokens) * scale).rounded()),
                // Hell gegen kräftig: Auf dunklem Grund ist das der Abstand,
                // den man auch bei einem Segment von einem Prozent noch sieht.
                color: Theme.Step.thought),
        ].filter { $0.tokens > 0 }
    }

    // MARK: Verbrauch

    /// Was die Sitzung tatsächlich gekostet hat: die Summe über alle Züge.
    /// Diese Zahl wächst immer weiter, auch wenn das Fenster zwischendurch
    /// kompaktiert wird und der Füllstand darüber wieder sinkt.
    var spentTokens: Int { usage.spentTokens }

    var spentSlices: [Slice] {
        [
            Slice(
                id: "cached", label: "Cached", tokens: usage.spentCacheReadTokens,
                color: Theme.accent),
            Slice(
                id: "input", label: "New", tokens: usage.spentInputTokens,
                color: Theme.Step.thought),
            Slice(
                id: "output", label: "Answers", tokens: usage.spentOutputTokens,
                color: Theme.Step.command),
        ].filter { $0.tokens > 0 }
    }

    var turns: Int { usage.turns }

    var lastOutputTokens: Int { usage.lastOutputTokens }
    var cachedTokens: Int { usage.cacheReadTokens }
    var freshTokens: Int { usage.freshTokens }

    /// Nur, wo das Gateway einen Preis schätzt. Kleine Beträge brauchen ihre
    /// Nachkommastellen, große nicht.
    var costLabel: String? {
        guard let cost = session?.estimatedCostUSD, cost > 0 else { return nil }
        return cost < 1 ? String(format: "$%.4f", cost) : String(format: "$%.2f", cost)
    }

    var hasNumbers: Bool { usedTokens != nil || spentTokens > 0 }

    /// Ab hier wird es eng. Dieselbe Schwelle, an der auch der Ring in der
    /// Leiste die Farbe wechselt — zwei Schwellen für dieselbe Sache wären
    /// zwei Aussagen.
    var isTight: Bool { fraction >= 0.85 }
}

// MARK: - Die Ansicht

/// Was hinter dem Kontextknopf aufgeht.
///
/// Oben das Fenster: wie viel von wie viel, als Zahl und als Balken. Darunter,
/// deutlich abgesetzt, der Verbrauch der Sitzung — die Zahl, die der Balken
/// gerade *nicht* zeigt. Die Aufschlüsselung liegt eine Zeile tiefer, damit
/// der erste Blick nicht in Zahlen ertrinkt.
struct ContextPopover: View {
    @Environment(AppState.self) private var state
    @State private var showsBreakdown = false

    @Environment(OpenClawChatSession.self) private var hub

    private var reading: ContextReading {
        ContextReading(
            hub: hub,
            session: hub.sessions.first { $0.key == hub.selectedKey })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            contextBlock

            if reading.spentTokens > 0 {
                Rectangle()
                    .fill(Theme.hairline)
                    .frame(height: 1)
                    .padding(.vertical, 11)
                usageBlock
            }

            if reading.hasNumbers {
                breakdownToggle
                    .padding(.top, 11)
            } else {
                Text("No numbers for this chat yet — they arrive with the first answer.")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 9)
            }
        }
        .padding(.horizontal, 8)
        .padding(.top, 8)
        .padding(.bottom, 7)
        // Solange die Anzeige offen steht, hält sie sich frisch.
        //
        // Sonst steht hier der Stand vom letzten Ereignis: Das Gateway
        // schreibt die Zahlen während eines Zuges fort, meldet das aber nicht
        // als eigenes Ereignis. Wer nachsieht, will wissen, wie es jetzt
        // steht — und fragt genau in dem Moment danach, in dem er aufklappt.
        // Beim Zuklappen endet die Aufgabe mit der Ansicht.
        .task {
            while !Task.isCancelled {
                await hub.refreshSessions()
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    // MARK: Fenster

    private var contextBlock: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Context window")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textPrimary)
                Spacer(minLength: 8)
                Text(reading.headline)
                    .font(.system(size: 12))
                    .monospacedDigit()
                    .foregroundStyle(reading.isTight ? Theme.warning : Theme.textSecondary)
            }

            SegmentedBar(slices: reading.contextSlices, total: reading.limitTokens ?? 0)

            if !reading.contextSlices.isEmpty {
                legend(reading.contextSlices, free: reading.freeTokens)
            }
        }
    }

    // MARK: Verbrauch

    private var usageBlock: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Text("SESSION USAGE").sectionLabel()
                Spacer(minLength: 0)
                Text(Tokens.short(reading.spentTokens))
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .foregroundStyle(Theme.textSecondary)
            }

            SegmentedBar(slices: reading.spentSlices, total: reading.spentTokens)

            legend(reading.spentSlices, free: nil)

            // Was die Sitzung insgesamt gekostet hat, ist eine andere Frage als
            // die nach dem Platz im Fenster — deshalb steht sie hier und nicht
            // oben. Kompaktiert das Gateway den Verlauf, sinkt der Füllstand
            // oben wieder; diese Zahl tut es nie.
            if let costLabel = reading.costLabel {
                line("Est. cost", costLabel)
            }
        }
    }

    // MARK: Aufschlüsselung

    private var breakdownToggle: some View {
        VStack(alignment: .leading, spacing: 9) {
            Button {
                withAnimation(Theme.unfold) { showsBreakdown.toggle() }
            } label: {
                HStack(spacing: 5) {
                    Text(showsBreakdown ? "Hide detailed breakdown" : "Show detailed breakdown")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.textSecondary)
                    QuarryIcon(glyph: .chevron, size: 8, weight: 1.8)
                        .foregroundStyle(Theme.textTertiary)
                        .rotationEffect(.degrees(showsBreakdown ? 90 : 0))
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if showsBreakdown {
                VStack(alignment: .leading, spacing: 5) {
                    detail("From cache", reading.cachedTokens)
                    detail("New input", reading.freshTokens)
                    detail("Last answer", reading.lastOutputTokens)
                    if let free = reading.freeTokens {
                        detail("Free in window", free)
                    }
                    if reading.turns > 0 {
                        line("Turns", "\(reading.turns)")
                    }
                }
                .riseIn()
            }
        }
    }

    // MARK: Bausteine

    private func line(_ label: String, _ value: String, strong: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(strong ? Theme.textPrimary : Theme.textSecondary)
            Spacer(minLength: 8)
            Text(value)
                .font(.system(size: 12))
                .monospacedDigit()
                .foregroundStyle(strong ? Theme.textSecondary : Theme.textTertiary)
        }
    }

    private func detail(_ label: String, _ tokens: Int) -> some View {
        line(label, "\(Tokens.short(tokens)) tokens")
    }

    /// Welche Farbe wofür steht — sonst ist der Balken nur Dekoration.
    private func legend(_ slices: [ContextSlice], free: Int?) -> some View {
        HStack(spacing: 9) {
            ForEach(slices) { slice in
                HStack(spacing: 4) {
                    Circle()
                        .fill(slice.color)
                        .frame(width: 5, height: 5)
                    Text(slice.label)
                        .foregroundStyle(Theme.textTertiary)
                    Text(Tokens.short(slice.tokens))
                        .monospacedDigit()
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            if let free, free > 0 {
                HStack(spacing: 4) {
                    Circle()
                        .strokeBorder(Theme.hairline, lineWidth: 1)
                        .frame(width: 5, height: 5)
                    Text("Free")
                        .foregroundStyle(Theme.textTertiary)
                    Text(Tokens.short(free))
                        .monospacedDigit()
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            Spacer(minLength: 0)
        }
        .font(.system(size: 10.5))
        .lineLimit(1)
    }
}

// MARK: - Balken

/// Ein Balken aus mehreren Abschnitten auf einer Schiene.
///
/// Winzige Abschnitte bekommen eine Mindestbreite — ein Anteil von einem
/// Prozent ist sonst unsichtbar, und gerade der frisch gelesene Teil ist neben
/// dem Zwischenspeicher fast immer winzig. Damit die Summe trotzdem nie über
/// die Schiene hinausläuft, werden die Breiten danach gemeinsam gestaucht.
struct SegmentedBar: View {
    var slices: [ContextSlice]
    var total: Int
    var height: CGFloat = 6

    private let gap: CGFloat = 1.5

    var body: some View {
        GeometryReader { geometry in
            HStack(spacing: gap) {
                let widths = widths(in: geometry.size.width)
                ForEach(Array(slices.enumerated()), id: \.element.id) { index, slice in
                    Capsule()
                        .fill(slice.color)
                        .frame(width: index < widths.count ? widths[index] : 0)
                }
                Spacer(minLength: 0)
            }
        }
        .frame(height: height)
        .background(Capsule().fill(Theme.sunken))
        .animation(Theme.glide, value: total)
    }

    private func widths(in available: CGFloat) -> [CGFloat] {
        guard total > 0, !slices.isEmpty, available > 0 else { return [] }
        let usable = max(0, available - CGFloat(slices.count - 1) * gap)
        var raw = slices.map { slice in
            max(3, usable * CGFloat(slice.tokens) / CGFloat(total))
        }
        let sum = raw.reduce(0, +)
        if sum > usable, sum > 0 {
            raw = raw.map { $0 * usable / sum }
        }
        return raw
    }
}
