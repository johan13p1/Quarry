import SwiftUI

/// Der kleine Knopf oben in der Seitenleiste. Zeigt beim Überfahren die
/// Übersicht — ein Klick hält sie fest, damit man auch darin scrollen kann.
struct UsageButton: View {
    @Environment(AppState.self) private var state

    @State private var showing = false
    @State private var overButton = false
    @State private var overPanel = false
    @State private var closer: Task<Void, Never>?

    var body: some View {
        Button { showing.toggle() } label: {
            QuarryIcon(glyph: .chart, size: 15)
                .foregroundStyle(overButton || showing ? Theme.textPrimary : Theme.textSecondary)
                .frame(width: 26, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.primary.opacity(overButton ? 0.07 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(Theme.fade, value: overButton)
        .onHover { inside in
            overButton = inside
            inside ? open() : scheduleClose()
        }
        .popover(isPresented: $showing, arrowEdge: .bottom) {
            UsagePanel()
                .environment(state)
                .onHover { inside in
                    overPanel = inside
                    inside ? open() : scheduleClose()
                }
        }
        .help("Token usage")
    }

    private func open() {
        closer?.cancel()
        closer = nil
        showing = true
    }

    /// Kurze Gnadenfrist, damit der Weg vom Knopf ins Panel nicht abreißt.
    private func scheduleClose() {
        closer?.cancel()
        closer = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled, !overButton, !overPanel else { return }
            showing = false
        }
    }
}

// MARK: - Panel

struct UsagePanel: View {
    @Environment(AppState.self) private var state
    @State private var range: UsageRange = .all

    /// Beide Blöcke teilen sich ein Raster, damit ihre Kacheln übereinander
    /// stehen statt jeder Block in eigener Breite.
    private static let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 5)

    private var summary: UsageSummary { state.usage.summary(for: range) }

    var body: some View {
        let summary = summary
        let gateway = state.openClaw.usageTotals
        let showsGateway = state.openClawEnabled && gateway.totalTokens > 0

        VStack(alignment: .leading, spacing: 14) {
            header
            if showsGateway { gatewayBlock(gateway) }

            VStack(alignment: .leading, spacing: 14) {
                // Die Überschrift steht nur da, wo es etwas zu unterscheiden
                // gibt. Ohne OpenClaw wäre sie eine Beschriftung für alles,
                // was da ist — und die sagt nichts.
                if showsGateway {
                    Text("THIS MAC").sectionLabel()
                }
                if summary.requests == 0 {
                    empty
                } else {
                    cards(summary)
                    Heatmap(summary: summary, range: range)
                        .animation(Theme.glide, value: range)
                    footer(summary)
                }
            }
        }
        .padding(16)
        .frame(width: 540)
        .background(Theme.surface)
        // Diese Zahlen liegen nicht in der eigenen Ablage, sondern beim
        // Gateway. Einmal nachfragen, wenn die Übersicht aufgeht — sonst steht
        // hier der Stand vom letzten Ereignis.
        .task {
            guard state.openClawEnabled else { return }
            await state.openClaw.refreshSessions()
        }
    }

    // MARK: - OpenClaw

    /// Was über das Gateway lief.
    ///
    /// Oben, weil dort meist der größere Teil entsteht — und weil es die Zahl
    /// ist, nach der man sucht: Der lokale Agent zählt nur, was in Quarry
    /// getippt wurde, das Gateway auch alles andere.
    private func gatewayBlock(_ totals: OpenClawHub.UsageTotals) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("OPENCLAW").sectionLabel()

            // Zwei Kacheln: wie viel über das Gateway lief und in wie vielen
            // Sitzungen. Ein Preis stünde daneben nur als Schätzung, die kein
            // Modell einlöst — was ein Token wirklich kostet, weiß der
            // Anbieter, nicht Quarry.
            //
            // Dasselbe Raster wie unten, obwohl hier drei Plätze leer bleiben:
            // So steht „Tokens“ genau über „Tokens“, und das ist der
            // Vergleich, den man sucht. Auf zwei Spalten verteilt wären es
            // zwei fast leere Kacheln über halbe Panelbreite.
            LazyVGrid(columns: Self.columns, spacing: 8) {
                StatCard(title: "Sessions", value: "\(totals.sessions)")
                StatCard(title: "Tokens", value: Tokens.short(totals.totalTokens), accent: true)
            }
        }
    }

    // MARK: - Kopf

    private var header: some View {
        HStack {
            Text("Usage")
                .font(.system(size: 14, weight: .semibold))
            Spacer(minLength: 12)
            rangePicker
        }
    }

    private var rangePicker: some View {
        QuarrySegmented(
            options: UsageRange.allCases.map { ($0, $0.label) },
            selection: $range,
            compact: true)
    }

    private var empty: some View {
        HStack(spacing: 11) {
            QuarryIcon(glyph: .chart, size: 20)
                .foregroundStyle(Theme.textTertiary)
            VStack(alignment: .leading, spacing: 3) {
                Text("Nothing counted yet")
                    .font(.system(size: 12.5, weight: .medium))
                Text("Quarry records what each turn cost as soon as a model answers.")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textSecondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 14)
    }

    // MARK: - Kacheln

    /// Eine Reihe, fünf Zahlen. Die Aufteilung in ein- und ausgehende Token
    /// stand hier lange daneben, ohne je eine Frage zu beantworten: Verbraucht
    /// ist verbraucht, und wer die Aufteilung eines einzelnen Zuges sehen
    /// will, findet sie an dessen Bilanz im Verlauf.
    private func cards(_ summary: UsageSummary) -> some View {
        LazyVGrid(columns: Self.columns, spacing: 8) {
            StatCard(title: "Requests", value: "\(summary.requests)")
            StatCard(title: "Tokens", value: Tokens.short(summary.totalTokens), accent: true)
            StatCard(title: "Active days", value: "\(summary.activeDays)")
            StatCard(title: "Longest streak", value: "\(summary.longestStreak)d")
            StatCard(title: "Top model", value: shortModel(summary.topModel))
        }
    }

    private func shortModel(_ name: String?) -> String {
        guard let name else { return "—" }
        return ModelProfile.shortLabel(for: name)
    }

    // MARK: - Fuß

    private func footer(_ summary: UsageSummary) -> some View {
        HStack(spacing: 4) {
            Text(Tokens.short(summary.totalTokens))
                .font(.caption.weight(.medium).monospacedDigit())
            Text("tokens across \(summary.requests) \(summary.requests == 1 ? "turn" : "turns")")
                .font(.caption)
            if let first = summary.firstDay {
                Text("· since \(first.formatted(.dateTime.day().month(.abbreviated)))")
                    .font(.caption)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(Theme.textTertiary)
    }
}

// MARK: - Kachel

private struct StatCard: View {
    var title: String
    var value: String
    var accent = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 10.5))
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
                // Lieber eine Spur kleiner als „Longest strea…“.
                .minimumScaleFactor(0.85)
            Text(value)
                .font(.system(size: 16, weight: .medium).monospacedDigit())
                .contentTransition(.numericText())
                .foregroundStyle(accent ? Theme.accent : Color.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Theme.raised)
        .quarryBorder(cornerRadius: 8)
    }
}

// MARK: - Tagesraster

/// Ein Feld je Tag, Wochen als Spalten. Die Sättigung folgt dem stärksten
/// Tag im Zeitraum — absolute Zahlen sagen im Raster ohnehin wenig.
private struct Heatmap: View {
    var summary: UsageSummary
    var range: UsageRange

    private static let cell: CGFloat = 11
    private static let gap: CGFloat = 3

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: Self.gap) {
                ForEach(Array(weeks.enumerated()), id: \.offset) { _, week in
                    VStack(spacing: Self.gap) {
                        ForEach(week, id: \.self) { day in
                            cell(for: day)
                        }
                    }
                }
            }
            legend
        }
    }

    private func cell(for day: Date) -> some View {
        let tokens = summary.daily[day] ?? 0
        let peak = max(summary.busiestDay, 1)
        let share = min(1, Double(tokens) / Double(peak))

        return RoundedRectangle(cornerRadius: 2.5, style: .continuous)
            .fill(tokens == 0
                  ? Theme.sunken
                  : Theme.accent.opacity(0.25 + 0.75 * share))
            .frame(width: Self.cell, height: Self.cell)
            .help(tooltip(day: day, tokens: tokens))
    }

    private func tooltip(day: Date, tokens: Int) -> String {
        let date = day.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        return tokens == 0 ? "\(date) — no usage" : "\(date) — \(Tokens.short(tokens)) tokens"
    }

    private var legend: some View {
        HStack(spacing: 5) {
            Text("less")
                .font(.system(size: 9.5))
            ForEach([0.0, 0.3, 0.55, 0.8, 1.0], id: \.self) { share in
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(share == 0 ? Theme.sunken : Theme.accent.opacity(0.25 + 0.75 * share))
                    .frame(width: 8, height: 8)
            }
            Text("more")
                .font(.system(size: 9.5))
            Spacer(minLength: 0)
        }
        .foregroundStyle(Theme.textTertiary)
    }

    /// Tage in Wochenspalten, an der Wochengrenze ausgerichtet.
    private var weeks: [[Date]] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let span = range.days ?? spanSinceFirstDay(calendar: calendar, today: today)

        guard let rawStart = calendar.date(byAdding: .day, value: -(span - 1), to: today),
              let alignedStart = calendar.dateInterval(of: .weekOfYear, for: rawStart)?.start
        else { return [] }

        var days: [Date] = []
        var cursor = calendar.startOfDay(for: alignedStart)
        while cursor <= today {
            days.append(cursor)
            guard let next = calendar.date(byAdding: .day, value: 1, to: cursor) else { break }
            cursor = next
        }
        return stride(from: 0, to: days.count, by: 7).map {
            Array(days[$0..<min($0 + 7, days.count)])
        }
    }

    /// „Alles“ zeigt mindestens zehn Wochen und höchstens ein halbes Jahr —
    /// sonst wird das Raster entweder mickrig oder breiter als das Panel.
    private func spanSinceFirstDay(calendar: Calendar, today: Date) -> Int {
        guard let first = summary.firstDay,
              let days = calendar.dateComponents([.day], from: first, to: today).day
        else { return 70 }
        return min(182, max(70, days + 1))
    }
}
