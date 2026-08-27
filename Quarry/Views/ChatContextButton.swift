import SwiftUI

// MARK: - Die Zahlen

/// Wie voll das Kontextfenster eines lokalen Chats ist.
///
/// Beim Gateway meldet ein Server den Stand; hier ist Quarry selbst der
/// Absender, und nur wer verschickt hat, weiß, wie viel es war. Maßgeblich ist
/// deshalb der Prompt der letzten Anfrage — nicht die Summe des Verbrauchs.
/// Das sind zwei verschiedene Zahlen: Der Verbrauch wächst mit jedem Zug
/// weiter, der Füllstand sinkt wieder, sobald `ContextWindow` ältere Aufrufe
/// eindampft. Was hier zählt, ist der Platz, nicht die Rechnung.
///
/// Quarry schickt ohne Prompt-Caching. Deshalb ist `input_tokens` der volle
/// Prompt und nicht nur der ungecachte Rest — die Zahl stimmt also.
struct ChatContextReading {
    var conversation: Conversation?
    var model: ModelProfile?

    /// Was in den Einstellungen am Modell steht — sonst die Annahme.
    var limitTokens: Int { model?.effectiveContextTokens ?? 128_000 }

    /// Ob die Größe geraten ist. Eine geratene Zahl trägt in der Anzeige eine
    /// Tilde, eine gesetzte nicht.
    var isAssumed: Bool { model?.isContextAssumed ?? true }

    var usedTokens: Int? {
        guard let tokens = conversation?.promptTokens, tokens > 0 else { return nil }
        return tokens
    }

    var freeTokens: Int? {
        guard let usedTokens else { return nil }
        return max(0, limitTokens - usedTokens)
    }

    var fraction: Double {
        guard let usedTokens, limitTokens > 0 else { return 0 }
        return max(0, min(1, Double(usedTokens) / Double(limitTokens)))
    }

    /// Dieselbe Schwelle wie beim Gateway-Ring — zwei Schwellen für dieselbe
    /// Sache wären zwei Aussagen.
    var isTight: Bool { fraction >= 0.85 }

    private var mark: String { isAssumed ? "~" : "" }

    var percentLabel: String {
        guard usedTokens != nil else { return "—" }
        return "\(mark)\(Int((fraction * 100).rounded()))%"
    }

    /// „82.4k / ~200k (41%)“. Die Tilde steht an der geratenen Zahl, nicht an
    /// beiden: Der Prompt ist genau gezählt, das Fenster ist geschätzt —
    /// solange niemand es in den Einstellungen gesetzt hat.
    var headline: String {
        guard let usedTokens else { return "Nothing sent yet" }
        return "\(Tokens.short(usedTokens)) / \(mark)\(Tokens.short(limitTokens)) "
            + "(\(Int((fraction * 100).rounded()))%)"
    }

    var slices: [ContextSlice] {
        guard let usedTokens else { return [] }
        return [ContextSlice(id: "used", label: "In context", tokens: usedTokens, color: tint)]
    }

    var tint: Color {
        guard usedTokens != nil else { return Theme.textTertiary }
        return isTight ? Theme.warning : Theme.accent
    }
}

// MARK: - Der Knopf

/// Der Ring in der Composer-Leiste: wie voll das Fenster dieses Chats ist.
///
/// Er steht neben Modell, Mannschaft und Freigabe, weil er zur selben Sorte
/// gehört — Dinge, die für den nächsten Zug gelten und die man vorher einmal
/// ansieht. Und er steht dort, wo ihn der OpenClaw-Bereich auch hat: derselbe
/// Ring, dieselbe Stelle, egal in welchem Chat man gerade ist.
struct ChatContextButton: View {
    @Environment(LocalChatSession.self) private var chat

    private var reading: ChatContextReading {
        return ChatContextReading(
            conversation: chat.currentConversation,
            model: chat.selectedModel)
    }

    var body: some View {
        let reading = reading

        QuarryMenu(width: 286) {
            ContextRing(fraction: reading.fraction, tint: reading.tint)
                .frame(width: 24, height: 24)
                .background(Theme.raised, in: Circle())
                .contentShape(Circle())
                .help("Context window: \(reading.percentLabel) full")
        } content: {
            ChatContextPanel(reading: reading)
        }
    }
}

// MARK: - Was dahinter aufgeht

private struct ChatContextPanel: View {
    var reading: ChatContextReading

    @Environment(AppState.self) private var state
    @Environment(\.quarryMenuDismiss) private var dismissMenu

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Context window")
                    .font(.system(size: 12))
                Spacer(minLength: 8)
                Text(reading.headline)
                    .font(.system(size: 12))
                    .monospacedDigit()
                    .foregroundStyle(reading.isTight ? Theme.warning : Theme.textSecondary)
            }

            SegmentedBar(slices: reading.slices, total: reading.limitTokens)

            if let free = reading.freeTokens {
                legend(free: free)
            }

            note

            if reading.isTight { crowded }
        }
        .padding(.horizontal, 8)
        .padding(.top, 8)
        .padding(.bottom, 7)
    }

    private func legend(free: Int) -> some View {
        HStack(spacing: 9) {
            ForEach(reading.slices) { slice in
                HStack(spacing: 4) {
                    Circle().fill(slice.color).frame(width: 5, height: 5)
                    Text(slice.label).foregroundStyle(Theme.textTertiary)
                    Text(Tokens.short(slice.tokens))
                        .monospacedDigit()
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            HStack(spacing: 4) {
                Circle().strokeBorder(Theme.hairline, lineWidth: 1).frame(width: 5, height: 5)
                Text("Free").foregroundStyle(Theme.textTertiary)
                Text(Tokens.short(free))
                    .monospacedDigit()
                    .foregroundStyle(Theme.textSecondary)
            }
            Spacer(minLength: 0)
        }
        .font(.system(size: 10.5))
        .lineLimit(1)
    }

    private var note: some View {
        Text(noteText)
            .font(.system(size: 10.5))
            .foregroundStyle(Theme.textTertiary)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// Woher die beiden Zahlen kommen. Die eine ist gezählt, die andere unter
    /// Umständen geraten — das gehört dazu, sonst wirkt der Prozentwert
    /// genauer als er ist. Steht die Größe fest, sagt der Satz das auch.
    private var noteText: String {
        guard reading.usedTokens != nil else {
            return "Filled in by the first answer — that is when the prompt gets counted."
        }
        let model = reading.model?.label ?? "this model"
        return reading.isAssumed
            ? "Counted from the last prompt sent. The window size is only assumed for "
                + "\(model) — set it in Settings › Models if it is off."
            : "Counted from the last prompt sent, against the \(Tokens.short(reading.limitTokens)) "
                + "window set for \(model)."
    }

    /// Ab hier lohnt der Schnitt.
    ///
    /// Ein volles Fenster geht nicht kaputt — Quarry dampft ältere Aufrufe vor
    /// dem Versand ein, und das Modell antwortet weiter. Es wird nur teurer,
    /// langsamer und vergesslicher, weil jeder Zug den ganzen Verlauf erneut
    /// mitschleppt. Deshalb steht hier der Ausweg und nicht bloß eine Warnung.
    private var crowded: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .top, spacing: 6) {
                QuarryIcon(glyph: .warning, size: 11)
                    .foregroundStyle(Theme.warning)
                Text("Older steps are being shortened to fit. Every turn resends the "
                     + "whole history — a fresh chat starts clean.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Button("Start a new chat") {
                state.newConversation()
                dismissMenu()
            }
            .quarryButton(.secondary)
        }
        .padding(.top, 2)
        .riseIn()
    }
}
