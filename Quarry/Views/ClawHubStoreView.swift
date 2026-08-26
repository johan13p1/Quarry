import SwiftUI

/// Der ClawHub-Store in einem eigenen Fenster.
///
/// Gesucht und installiert wird drüben: das Gateway spricht mit ClawHub, lädt
/// in seinen Arbeitsbereich und schaltet frei. Quarry zeigt den Katalog und
/// stößt an — deshalb steht hier auch kein Fortschrittsbalken, sondern nur,
/// was das Gateway hinterher meldet.
struct ClawHubStoreView: View {
    @Environment(AppState.self) private var state
    @State private var query = ""
    @State private var section = Section.store
    @FocusState private var searchFocused: Bool

    private var hub: OpenClawHub { state.openClaw }

    enum Section: Hashable {
        case store
        case installed
    }

    var body: some View {
        VStack(spacing: 0) {
            brand
            Rectangle()
                .fill(Theme.hairline)
                .frame(height: 1)
            header

            if !hub.status.isOnline {
                offline
            } else {
                switch section {
                case .store: storeList
                case .installed: installedList
                }
            }

            if let notice = hub.storeNotice, section == .store {
                noticeBar(notice)
            }
        }
        .frame(minWidth: 560, minHeight: 460)
        .background(Theme.surface)
        .quarryScheme()
        .task {
            guard hub.status.isOnline else { return }
            await hub.refreshSkills()
            // Die abgelegte Liste steht schon beim Öffnen da. Erneuert wird
            // sie trotzdem — sonst veralten die Zahlen still. Solange das
            // läuft, dreht sich nur das Zeichen neben der Überschrift.
            if hub.showsTopSkills { await hub.loadTopSkills() }
        }
    }

    // MARK: - Kopf

    /// Titelbereich des Fensters. Ohne ihn beginnt der Store übergangslos mit
    /// einem Suchfeld und sieht aus wie ein Dialog statt wie ein Ort.
    private var brand: some View {
        HStack(spacing: 11) {
            QuarryIcon(glyph: .bag, size: 17, weight: 1.7)
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(Theme.accent, in: RoundedRectangle(cornerRadius: 9, style: .continuous))

            VStack(alignment: .leading, spacing: 1) {
                Text("ClawHub")
                    .font(.system(size: 16, weight: .medium))
                    .tracking(0.3)
                Text("Skills for your OpenClaw")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textSecondary)
            }

            Spacer(minLength: 8)

            if hub.status.isOnline {
                Text("\(hub.installedSkills.count) installed")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.textTertiary)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 13)
    }

    private var header: some View {
        VStack(spacing: 11) {
            QuarrySegmented(
                options: [(.store, "Store"), (.installed, "Installed")],
                selection: $section)

            if section == .store {
                HStack(spacing: 8) {
                    QuarryField(placeholder: "Search skills …", text: $query)
                        .focused($searchFocused)
                        .onSubmit(search)
                    Button("Search", action: search)
                        .quarryButton(.secondary)
                        .disabled(hub.isSearching)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 10)
    }

    private func search() {
        Task { await hub.searchStore(query) }
    }

    // MARK: - Store

    @ViewBuilder
    private var storeList: some View {
        if hub.isSearching && hub.storeResults.isEmpty {
            centered { ThinkingGlyph(size: 32) }
        } else if hub.storeResults.isEmpty {
            centered {
                SettingsEmpty(
                    title: "Nothing to show",
                    detail: "Search for a skill — “weather”, “calendar”, “notes”.")
            }
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Text(hub.showsTopSkills ? "MOST INSTALLED" : "RESULTS")
                            .sectionLabel()
                        if hub.isSearching {
                            ThinkingGlyph(size: 10)
                        }
                        Spacer(minLength: 0)
                        if hub.showsTopSkills {
                            Button("Refresh") {
                                Task { await hub.loadTopSkills() }
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 10.5))
                            .foregroundStyle(Theme.textTertiary)
                        }
                    }
                    .padding(.bottom, 2)

                    ForEach(hub.storeResults) { skill in
                        StoreRow(skill: skill)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
            }
        }
    }

    // MARK: - Installiert

    @ViewBuilder
    private var installedList: some View {
        if hub.installedSkills.isEmpty {
            centered {
                SettingsEmpty(
                    title: "No skills yet",
                    detail: "Everything you install shows up here.")
            }
        } else {
            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(hub.installedSkills) { skill in
                        InstalledRow(skill: skill)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
            }
        }
    }

    // MARK: - Sonderfälle

    private var offline: some View {
        centered {
            VStack(spacing: 12) {
                QuarryIcon(glyph: .plugin, size: 30)
                    .foregroundStyle(Theme.textTertiary)
                Text("Not connected to OpenClaw")
                    .font(.system(size: 14, weight: .medium))
                Text("The store lives on the gateway — connect first.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textSecondary)
                Button("Connect") {
                    Task { await hub.reconnect() }
                }
                .quarryButton(.primary)
                .disabled(hub.isConnectionBusy)
            }
        }
    }

    private func centered<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func noticeBar(_ text: String) -> some View {
        HStack(spacing: 8) {
            Text(text)
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.textSecondary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .background(Theme.raised)
        .overlay(alignment: .top) {
            Rectangle().fill(Theme.hairline).frame(height: 1)
        }
    }
}

// MARK: - Zeile im Store

private struct StoreRow: View {
    @Environment(AppState.self) private var state
    let skill: ClawHubSkill
    @State private var hovering = false

    private var hub: OpenClawHub { state.openClaw }
    private var isInstalled: Bool { hub.isInstalled(skill) }
    private var isInstalling: Bool { hub.installing.contains(skill.id) }

    var body: some View {
        QuarryCard {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 9) {
                    QuarryIcon(glyph: .spark, size: 14)
                        .foregroundStyle(Theme.accent)
                    Text(skill.displayName)
                        .font(.system(size: 13, weight: .medium))
                    if !skill.owner.isEmpty {
                        Text(skill.owner)
                            .font(.system(size: 10.5))
                            .foregroundStyle(Theme.textTertiary)
                    }
                    Spacer(minLength: 8)
                    installButton
                }

                if !skill.summary.isEmpty {
                    Text(skill.summary)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack(spacing: 12) {
                    metric(glyph: .chart, text: Tokens.short(skill.downloads))
                        .help("Downloads")
                    if skill.stars > 0 {
                        metric(glyph: .star, text: Tokens.short(skill.stars))
                            .help("Stars")
                    }
                    if let category = skill.categories.first {
                        Text(category)
                            .font(.system(size: 10))
                            .foregroundStyle(Theme.textTertiary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Theme.sunken, in: Capsule())
                    }
                    Spacer(minLength: 0)
                    Text(skill.reference)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(Theme.textTertiary)
                        .lineLimit(1)
                        .truncationMode(.head)
                }
            }
        }
        .onHover { hovering = $0 }
        .animation(Theme.fade, value: hovering)
    }

    private func metric(glyph: Glyph, text: String) -> some View {
        HStack(spacing: 4) {
            QuarryIcon(glyph: glyph, size: 10)
            Text(text)
                .font(.system(size: 10.5).monospacedDigit())
        }
        .foregroundStyle(Theme.textTertiary)
    }

    @ViewBuilder
    private var installButton: some View {
        if isInstalled {
            HStack(spacing: 4) {
                QuarryIcon(glyph: .check, size: 10, weight: 2)
                Text("Installed")
            }
            .quarryChip(tint: Theme.accent, fill: Theme.accentSoft)
        } else if isInstalling {
            HStack(spacing: 5) {
                ThinkingGlyph(size: 11)
                Text("Installing …")
            }
            .quarryChip()
        } else {
            Button("Install") {
                Task { await hub.install(skill) }
            }
            .quarryButton(.secondary)
        }
    }
}

// MARK: - Zeile unter „Installiert“

private struct InstalledRow: View {
    let skill: InstalledSkill

    var body: some View {
        QuarryCard {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 9) {
                    if let emoji = skill.emoji, !emoji.isEmpty {
                        Text(emoji).font(.system(size: 13))
                    } else {
                        QuarryIcon(glyph: .spark, size: 13)
                            .foregroundStyle(Theme.textTertiary)
                    }
                    Text(skill.name)
                        .font(.system(size: 13, weight: .medium))
                    Spacer(minLength: 8)
                    Text(skill.bundled ? "bundled" : "installed")
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.textTertiary)
                }

                if !skill.summary.isEmpty {
                    Text(skill.summary)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }

                // Ein Skill kann daliegen und trotzdem nicht laufen, weil ihm
                // ein Programm fehlt. Das gehört sichtbar gemacht, sonst sucht
                // man den Fehler später im Agenten.
                if !skill.missing.isEmpty {
                    HStack(spacing: 5) {
                        QuarryIcon(glyph: .warning, size: 10)
                        Text("needs \(skill.missing.joined(separator: ", "))")
                            .font(.system(size: 10.5))
                    }
                    .foregroundStyle(Theme.warning)
                } else if skill.disabled {
                    Text("disabled")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.textTertiary)
                }
            }
        }
    }
}
