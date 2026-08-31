import AppKit
import SwiftUI

/// Zeichnet einen Eintrag des aufbereiteten Verlaufs.
struct TranscriptItemView: View {
    let item: TranscriptItem
    var isRunning = false
    var workingDirectory: URL? = nil

    var body: some View {
        switch item {
        case .user(let id, let text, let attachments):
            UserBlock(text: text, attachments: attachments)
                .hoverActions(
                    text: text.isEmpty ? attachments.map(\.fileName).joined(separator: ", ") : text,
                    id: "u-\(id.uuidString)",
                    alignment: .bottomTrailing)
        case .assistantText(let id, let text):
            MarkdownText(text: text)
                .frame(maxWidth: .infinity, alignment: .leading)
                .hoverActions(text: text, id: "t-\(id)")
        case .activity(_, let steps, let summary):
            ActivityStrand(steps: steps, summary: summary, isRunning: isRunning,
                           workingDirectory: workingDirectory)
        case .runFooter(_, let summary):
            RunFooterRow(summary: summary)
        }
    }
}

// MARK: - Nutzernachricht

struct UserBlock: View {
    let text: String
    var attachments: [MessageAttachment] = []

    var body: some View {
        HStack {
            Spacer(minLength: 54)
            VStack(alignment: .trailing, spacing: 8) {
                if !text.isEmpty {
                    Text(text)
                        .textSelection(.enabled)
                        // Kurze Nachrichten behalten ihre natürliche Breite;
                        // lange dürfen bis an den verfügbaren Rand wachsen
                        // und dort ganz normal umbrechen.
                        .fixedSize(horizontal: false, vertical: true)
                }

                if !attachments.isEmpty {
                    SentAttachmentStrip(attachments: attachments)
                }
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 9)
            .background(Color.primary.opacity(0.065))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Theme.hairline, lineWidth: 1))
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.vertical, 1)
    }
}

/// Anhänge einer bereits gesendeten Nachricht. Bilder sind echte Vorschaubilder
/// statt nur eines Dateinamens; andere Dateitypen behalten eine kompakte Karte.
private struct SentAttachmentStrip: View {
    let attachments: [MessageAttachment]

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 7) {
                ForEach(attachments) { attachment in
                    SentAttachmentCard(attachment: attachment)
                }
            }
            .frame(maxHeight: 126)
        }
        .scrollIndicators(.hidden)
        .frame(maxWidth: 340, alignment: .trailing)
    }
}

private struct SentAttachmentCard: View {
    let attachment: MessageAttachment

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Group {
                if attachment.isImage, let image = NSImage(data: attachment.data) {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    QuarryIcon(glyph: .file, size: 20, weight: 1.5)
                        .foregroundStyle(Theme.accent)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(width: 138, height: attachment.isImage ? 92 : 50)
            .background(Theme.surface.opacity(0.88))
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            HStack(spacing: 5) {
                if !attachment.isImage {
                    QuarryIcon(glyph: .file, size: 10)
                        .foregroundStyle(Theme.textSecondary)
                }
                Text(attachment.fileName)
                    .font(.system(size: 10.5, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .frame(width: 138, alignment: .leading)
        }
        .frame(width: 138, alignment: .leading)
    }
}

// MARK: - Arbeitsstrang

/// One compact summary per task. The full log is opt-in, even for long runs;
/// completed file changes stay visible without exposing every tool round trip.
struct ActivityStrand: View {
    let steps: [ActivityStep]
    var summary: RunSummary? = nil
    var isRunning = false
    var workingDirectory: URL? = nil
    @State private var expanded = false

    var body: some View {
        let activity = ActivitySummary(steps: steps, workingDirectory: workingDirectory)
        VStack(alignment: .leading, spacing: 8) {
            if !activity.files.isEmpty {
                ChangedFilesCard(files: activity.files, workingDirectory: workingDirectory)
            }

            Button {
                withAnimation(Theme.unfold) { expanded.toggle() }
            } label: {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        activityHeading(activity)
                        Spacer(minLength: 0)
                        cost(activity)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        activityHeading(activity)
                        cost(activity).padding(.leading, 21)
                    }
                }
                .padding(.vertical, 3)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(expanded ? "Hide the full activity log" : "Show all thoughts and tool calls")
            .accessibilityLabel(expanded ? "Hide activity details" : "Show activity details")
            .accessibilityValue("\(activity.stepCount) steps, \(activity.errorCount) failed tool calls")

            if expanded {
                if steps.count > 8 {
                    ScrollView {
                        activityLog
                    }
                    .frame(height: 300)
                } else {
                    activityLog
                }
            } else if isRunning, let call = activity.calls.last {
                Text([call.headline, call.detail].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .padding(.leading, 21)
            }
        }
        .onChange(of: isRunning) { _, running in
            if !running { expanded = false }
        }
        .onChange(of: summary != nil) { _, finished in
            if finished { expanded = false }
        }
    }

    private func activityHeading(_ activity: ActivitySummary) -> some View {
        HStack(spacing: 8) {
            Group {
                if isRunning {
                    ThinkingGlyph(size: 12)
                } else {
                    QuarryIcon(glyph: activity.errorCount > 0 ? .warning : .spark, size: 12)
                        .foregroundStyle(activity.errorCount > 0 ? Theme.warning : Theme.textTertiary)
                }
            }
            .frame(width: 13, height: 13)
            Text("\(isRunning ? "Working" : "Activity") · \(activity.stepCount) \(activity.stepCount == 1 ? "step" : "steps")")
                .font(.system(size: 12.5))
                .foregroundStyle(Theme.textSecondary)
            if activity.errorCount > 0 {
                Text("\(activity.errorCount) failed")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.warning)
            }
            QuarryIcon(glyph: .chevron, size: 8, weight: 1.8)
                .foregroundStyle(Theme.textTertiary)
                .rotationEffect(.degrees(expanded ? 90 : 0))
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    @ViewBuilder
    private func cost(_ activity: ActivitySummary) -> some View {
        if let summary {
            HStack(spacing: 7) {
                if activity.files.isEmpty { CodeDiffLabel(diff: summary.diff) }
                RunCostLabel(seconds: summary.seconds, tokens: summary.tokens)
            }
            .fixedSize()
        }
    }

    private var activityLog: some View {
        LazyVStack(alignment: .leading, spacing: 1) {
            ForEach(steps) { step in
                switch step {
                case .thought(_, let text): ThoughtStep(text: text)
                case .tools(_, let calls): ToolStep(calls: calls)
                }
            }
        }
        .padding(.leading, 8)
    }
}

/// Kopfzeile eines Schritts. Zeichen, Titel, Beiwerk, Pfeil — in beiden
/// Schrittarten gleich gebaut und gleich hoch, sonst steht in einer dicht
/// gestapelten Liste jede Zeile ein bisschen woanders.
private struct StepHeader<Leading: View>: View {
    var title: String
    var detail: String? = nil
    var expanded: Bool
    /// Was der Schritt am Code geändert hat. Leer heisst: nichts anzeigen.
    var diff: CodeDiff = CodeDiff()
    /// Bilanz des Zuges, sofern diese Zeile die letzte ist.
    var summary: RunSummary? = nil
    @ViewBuilder var leading: Leading

    var body: some View {
        HStack(spacing: 8) {
            leading
                .frame(width: 13, height: 13)
            Text(title)
                .font(.system(size: 12.5))
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
            if let detail, !detail.isEmpty {
                Text(detail)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Theme.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            QuarryIcon(glyph: .chevron, size: 8, weight: 1.8)
                .foregroundStyle(Theme.textTertiary)
                .rotationEffect(.degrees(expanded ? 90 : 0))
            Spacer(minLength: 0)
            CodeDiffLabel(diff: summary?.diff ?? diff)
            if let summary {
                RunCostLabel(seconds: summary.seconds, tokens: summary.tokens)
            }
        }
        .frame(height: Theme.stepHeight)
        .contentShape(Rectangle())
    }
}

/// „+52 −3“. Steht überall dort, wo etwas geschrieben wurde — und nirgends
/// sonst, damit die Zeile nicht mit Nullen zugestellt wird.
struct CodeDiffLabel: View {
    var diff: CodeDiff

    var body: some View {
        if !diff.isEmpty {
            HStack(spacing: 5) {
                if diff.added > 0 {
                    Text("+\(diff.added)").foregroundStyle(Theme.added)
                }
                if diff.removed > 0 {
                    // Echtes Minuszeichen: der Bindestrich sitzt zu tief und
                    // zu kurz neben dem Plus.
                    Text("−\(diff.removed)").foregroundStyle(Theme.removed)
                }
            }
            .font(.system(size: 11, design: .monospaced).monospacedDigit())
        }
    }
}

/// Ein Denkschritt des Modells.
private struct ThoughtStep: View {
    let text: String
    var summary: RunSummary? = nil
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Button {
                withAnimation(Theme.unfold) { expanded.toggle() }
            } label: {
                StepHeader(title: "Thought", expanded: expanded, summary: summary) {
                    QuarryIcon(glyph: .spark, size: 12)
                        .foregroundStyle(Theme.Step.thought)
                }
            }
            .buttonStyle(.plain)

            if expanded {
                Text(text)
                    .font(.system(size: 12.5))
                    .foregroundStyle(Theme.textSecondary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 21)
                    .padding(.bottom, 5)
                    .riseIn()
            }
        }
    }
}

/// Eine Gruppe Werkzeugaufrufe.
private struct ToolStep: View {
    let calls: [ToolCall]
    var summary: RunSummary? = nil
    @State private var expanded = false

    private var hasError: Bool { calls.contains { $0.outcome?.isError == true } }
    private var isRunning: Bool { calls.contains { $0.outcome == nil } }

    /// Eine Zeile, eine Farbe: bei gemischten Gruppen führt der erste Aufruf.
    private var tint: Color { calls.first?.tint ?? Theme.textSecondary }

    /// Ging es nur um einen Aufruf, steht sein Ziel gleich daneben — dann muss
    /// man zum Nachsehen, welche Datei oder welcher Befehl gemeint war, nicht
    /// erst aufklappen. Bei mehreren wäre die Zeile eine Aufzählung, und dafür
    /// gibt es das Aufklappen.
    private var detail: String? {
        calls.count == 1 ? calls[0].detail : nil
    }

    /// Was diese Gruppe zusammengenommen geschrieben hat.
    private var groupDiff: CodeDiff {
        calls.reduce(CodeDiff()) { $0 + $1.diff }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Button {
                withAnimation(Theme.unfold) { expanded.toggle() }
            } label: {
                StepHeader(
                    title: Transcript.summary(for: calls),
                    detail: detail,
                    expanded: expanded,
                    diff: groupDiff,
                    summary: summary
                ) {
                    if isRunning {
                        ThinkingGlyph(size: 12)
                    } else {
                        // Kein Häkchen mehr: dass ein abgeschlossener Schritt
                        // abgeschlossen ist, sieht man schon daran, dass er
                        // nicht mehr arbeitet. Ein Haken in jeder Zeile ist
                        // nur Kleingedrucktes, das sich wiederholt. Das
                        // Zeichen der Arbeit selbst sagt dagegen etwas.
                        QuarryIcon(glyph: hasError ? .warning : calls[0].glyph, size: 11, weight: 1.8)
                            .foregroundStyle(hasError ? Theme.warning : tint)
                    }
                }
            }
            .buttonStyle(.plain)

            if expanded {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(calls) { call in
                        ToolCallRow(call: call)
                    }
                }
                .padding(.leading, 21)
                .padding(.bottom, 5)
                .riseIn()
            }
        }
    }
}

/// Ein einzelner Aufruf mit Argumenten und Ergebnis.
struct ToolCallRow: View {
    let call: ToolCall
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(Theme.unfold) { expanded.toggle() }
            } label: {
                HStack(spacing: 8) {
                    QuarryIcon(glyph: call.glyph, size: 12)
                        .foregroundStyle(call.outcome?.isError == true ? Theme.warning : call.tint)
                        .frame(width: 14)
                    Text(call.headline)
                        .font(.system(size: 11.5, weight: .medium))
                    Text(call.detail)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 4)
                    QuarryIcon(glyph: .chevron, size: 8, weight: 1.8)
                        .foregroundStyle(Theme.textTertiary)
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                }
                .padding(.horizontal, 9)
                .frame(height: 26)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if expanded {
                Divider().overlay(Theme.hairline)
                VStack(alignment: .leading, spacing: 10) {
                    detail("Call", text: call.input.compactDescription)
                    if let outcome = call.outcome {
                        detail(
                            outcome.isError ? "Error" : "Result",
                            text: outcome.text.isEmpty ? "(empty)" : outcome.text)
                    }
                }
                .padding(10)
                .riseIn()
            }
        }
        .background(Theme.raised)
        .quarryBorder(cornerRadius: 9)
    }

    private func detail(_ title: String, text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(Theme.textSecondary)
            ScrollView(.horizontal, showsIndicators: false) {
                Text(text)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
            }
            .frame(maxWidth: .infinity, maxHeight: 240, alignment: .leading)
        }
    }
}

// MARK: - Text mit Code-Blöcken

struct MarkdownText: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                if segment.isCode {
                    ScrollView(.horizontal, showsIndicators: false) {
                        Text(segment.text)
                            .font(.system(.callout, design: .monospaced))
                            .textSelection(.enabled)
                            .padding(11)
                    }
                    .background(Theme.raised)
                    .quarryBorder(cornerRadius: 9)
                } else {
                    Text(attributed(segment.text))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private struct Segment {
        var text: String
        var isCode: Bool
    }

    /// Auf ```-Zäune aufteilen, damit Code nicht als Fließtext landet.
    private var segments: [Segment] {
        let parts = text.components(separatedBy: "```")
        return parts.enumerated().compactMap { index, part in
            let isCode = index % 2 == 1
            var body = part
            if isCode, let newline = body.firstIndex(of: "\n") {
                // Erste Zeile ist die Sprachangabe.
                body = String(body[body.index(after: newline)...])
            }
            let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : Segment(text: trimmed, isCode: isCode)
        }
    }

    private func attributed(_ raw: String) -> AttributedString {
        (try? AttributedString(
            markdown: raw,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(raw)
    }
}


// MARK: - Kopieren und Vorlesen

/// Zwei Knöpfe, die beim Überfahren einer Nachricht erscheinen.
///
/// Sie liegen *über* dem Text, nicht daneben oder darunter: Erscheinende
/// Knöpfe dürfen nichts verschieben — ein Absatz, der beim Hovern springt, ist
/// unangenehmer als gar keine Knöpfe. Damit sie über Text lesbar bleiben,
/// tragen sie eine eigene Fläche mit.
///
/// Der Lautsprecher bleibt sichtbar, solange vorgelesen wird, auch wenn die
/// Maus längst weg ist — sonst gäbe es keinen Weg mehr, den Sprecher zu
/// stoppen, ausser die Nachricht wiederzufinden.
///
/// Die Leiste sitzt unten links am Text, nicht oben rechts: Dort endet der
/// Blick beim Lesen, und dort deckt sie nichts zu, was man noch braucht.
private struct HoverActions: ViewModifier {
    let text: String
    let id: String
    let alignment: Alignment

    @State private var hovering = false
    @State private var copied = false

    private var speaker: Speaker { Speaker.shared }
    private var isSpeaking: Bool { speaker.speakingID == id }
    private var showing: Bool { hovering || isSpeaking }

    /// Höhe der Leiste — ein `IconButton` misst `size + 9`.
    private static let barHeight: CGFloat = 21

    func body(content: Content) -> some View {
        content
            // Der Streifen darunter gehört der Leiste und wird immer
            // freigehalten, auch wenn sie gerade nicht zu sehen ist. Ihn erst
            // beim Überfahren einzuschieben hiesse, dass der halbe Verlauf
            // springt, sobald die Maus über eine Nachricht streift — und ein
            // Overlay ohne eigenen Platz läge auf der letzten Textzeile.
            .padding(.bottom, Self.barHeight)
            .overlay(alignment: alignment) { bar }
            // Auch der freie Streifen zwischen Nachricht und Leiste hält den
            // Hover. Sonst verschwindet die Leiste genau auf dem Weg zum
            // Knopf, weil transparente Layoutfläche kein Trefferziel ist.
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .animation(Theme.fade, value: showing)
            .animation(Theme.snap, value: copied)
    }

    private var bar: some View {
        HStack(spacing: 1) {
            IconButton(
                glyph: copied ? .check : .copy,
                size: 12,
                tint: copied ? Theme.added : Theme.textSecondary,
                help: copied ? "Copied" : "Copy text",
                action: copy)
            IconButton(
                glyph: isSpeaking ? .stop : .speaker,
                size: 12,
                tint: isSpeaking ? Theme.accent : Theme.textSecondary,
                help: isSpeaking ? "Stop reading" : "Read aloud",
                action: { speaker.toggle(text, id: id) })
        }
        .padding(.horizontal, 2)
        .background(Theme.surface.opacity(0.92), in: Capsule())
        .overlay(Capsule().stroke(Theme.hairline, lineWidth: 1))
        .opacity(showing ? 1 : 0)
        // Unsichtbar heisst auch unantastbar, sonst fängt die Leiste Klicks,
        // die dem Text darunter galten.
        .allowsHitTesting(showing)
        // Der Text darunter ist auswählbar und färbt den Zeiger zum I-Balken.
        // Über einem Knopf ist das falsch: Er sagt „hier lässt sich markieren“,
        // wo in Wahrheit etwas zu drücken ist.
        .pointerStyle(.default)
    }

    private func copy() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copied = true
        // Der Haken steht kurz und geht dann von selbst wieder.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1_600))
            copied = false
        }
    }
}

extension View {
    /// Kopieren und Vorlesen beim Überfahren. `id` unterscheidet die Nachricht
    /// von allen anderen — daran erkennt der Sprecher, welche gerade läuft.
    func hoverActions(
        text: String,
        id: String,
        alignment: Alignment = .bottomLeading
    ) -> some View {
        modifier(HoverActions(text: text, id: id, alignment: alignment))
    }
}
