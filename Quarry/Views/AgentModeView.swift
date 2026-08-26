import SwiftUI

/// Die Kapsel in der Composer-Zeile und das Panel dahinter.
///
/// Bewusst per Klick, nicht per Hovern wie die Nutzung: hier stehen Schalter,
/// und ein Panel, das beim Wegziehen der Maus verschwindet, lässt sich nicht
/// bedienen.
struct AgentModeChip: View {
    @Environment(AppState.self) private var state
    @State private var showing = false

    var body: some View {
        let team = state.teamModels
        let active = state.agentModeEnabled && !team.isEmpty

        Button { showing.toggle() } label: {
            HStack(spacing: 6) {
                QuarryIcon(glyph: .agents, size: 12)
                Text(active ? "Team · \(team.count + 1)" : "Solo")
                    .contentTransition(.numericText())
            }
            .quarryChip(
                tint: active ? Theme.accent : Theme.textSecondary,
                fill: active ? Theme.accentSoft : Theme.raised,
                stroke: active ? Theme.accent.opacity(0.35) : .clear)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .animation(Theme.glide, value: active)
        .animation(Theme.glide, value: team.count)
        .popover(isPresented: $showing, arrowEdge: .bottom) {
            AgentModePanel()
                .environment(state)
        }
        .help(active
              ? "\(state.selectedModel?.label ?? "The lead") splits work with "
                + team.map(\.label).joined(separator: ", ")
              : "Let several models work on one task together")
    }
}

// MARK: - Panel

struct AgentModePanel: View {
    @Environment(AppState.self) private var state

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider().overlay(Theme.hairline)
            roster
            Divider().overlay(Theme.hairline)
            footer
        }
        .frame(width: 306)
        .background(Theme.surface)
    }

    // MARK: - Kopf

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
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
                get: { state.agentModeEnabled },
                set: { state.agentModeEnabled = $0; state.persistSettings() }))
        }
        .padding(14)
    }

    // MARK: - Mannschaft

    private var roster: some View {
        VStack(alignment: .leading, spacing: 8) {
            if state.models.count < 2 {
                Text("Add a second model to build a team.")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            } else {
                label("LEAD")
                leadRow
                label("DELEGATES")
                ForEach(state.models.filter { $0.id != state.selectedModelID }) { model in
                    memberRow(model)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .opacity(state.agentModeEnabled ? 1 : 0.4)
        .disabled(!state.agentModeEnabled)
        .animation(Theme.fade, value: state.agentModeEnabled)
    }

    private func label(_ text: String) -> some View {
        Text(text).sectionLabel()
    }

    private var leadRow: some View {
        HStack(spacing: 8) {
            QuarryIcon(glyph: .star, size: 12)
                .foregroundStyle(Theme.accent)
                .frame(width: 15)
            Text(state.selectedModel?.label ?? "No model")
                .font(.system(size: 13))
            Spacer(minLength: 0)
            Text("picked above")
                .font(.system(size: 10.5))
                .foregroundStyle(Theme.textTertiary)
        }
        .padding(.bottom, 2)
    }

    private func memberRow(_ model: ModelProfile) -> some View {
        HStack(spacing: 8) {
            QuarryCheck(
                isOn: Binding(
                    get: { state.agentTeam.contains(model.id) },
                    set: { _ in state.toggleTeamMembership(model.id) }),
                size: 15)
                .frame(width: 15)
            Text(model.label)
                .font(.system(size: 13))
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            withAnimation(Theme.snap) { state.toggleTeamMembership(model.id) }
        }
    }

    // MARK: - Fuß

    private var footer: some View {
        HStack(spacing: 6) {
            QuarryIcon(glyph: .dot, size: 8)
            Text("At most \(AgentLoop.maxParallelAgents) run at a time. "
                 + "Each one costs its own tokens.")
                .font(.caption2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .foregroundStyle(Theme.textTertiary)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}
