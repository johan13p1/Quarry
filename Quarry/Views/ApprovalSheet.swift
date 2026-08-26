import SwiftUI

/// Nachfrage vor einer Aktion. Das ist kein Komfortdialog — hier hängt
/// die Schleife, bis entschieden ist.
///
/// Das Sheet bleibt stehen, solange noch Anfragen warten, und tauscht nur
/// seinen Inhalt aus. Schließen und sofort neu öffnen verschluckt macOS
/// zuverlässig — bei mehreren Sub-Agents wäre das der Normalfall.
struct ApprovalSheet: View {
    @Environment(AppState.self) private var state

    var body: some View {
        if let request = state.pendingApproval {
            content(for: request)
        } else {
            // Nur der eine Moment zwischen letzter Entscheidung und Schließen.
            Color.clear.frame(width: 480, height: 1)
        }
    }

    private func content(for request: ApprovalRequest) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                QuarryIcon(glyph: request.glyph, size: 18)
                    .foregroundStyle(request.isDestructiveHint ? Theme.warning : Theme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(request.title)
                        .font(.system(size: 15, weight: .semibold))
                    if let origin = request.origin {
                        Text("asked by \(origin)")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
                Spacer(minLength: 8)
                if waiting > 0 {
                    Text("\(waiting) more waiting")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textSecondary)
                        .contentTransition(.numericText())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Theme.raised, in: Capsule())
                }
            }

            ScrollView {
                Text(request.detail)
                    .font(.system(.callout, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            }
            .frame(maxHeight: 200)
            .background(Theme.sunken)
            .quarryBorder(cornerRadius: 8)

            if request.isDestructiveHint {
                HStack(alignment: .top, spacing: 7) {
                    QuarryIcon(glyph: .dot, size: 8)
                    Text("Commands cannot be checked reliably up front — read along.")
                }
                .font(.system(size: 11))
                .foregroundStyle(Theme.textTertiary)
            }

            HStack(spacing: 8) {
                if waiting > 0 {
                    Button("Deny All") { state.denyAllApprovals() }
                        .quarryButton(.destructive)
                }
                Spacer()
                Button("Deny") { state.resolveApproval(request, allow: false) }
                    .quarryButton(.quiet)
                    .keyboardShortcut(.cancelAction)
                Button("Allow") { state.resolveApproval(request, allow: true) }
                    .quarryButton(.primary)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 480)
        .background(Theme.surface)
        // Beim Wechsel auf die nächste Anfrage soll sichtbar etwas passieren.
        .id(request.id)
    }

    private var waiting: Int {
        max(0, state.approvalQueue.count - 1)
    }
}
