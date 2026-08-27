import AppKit
import SwiftUI

// MARK: - Der einmalige Hinweis

/// Was beim ersten Start dasteht, wenn Graphify fehlt.
///
/// Genau einmal, und nur dann: Wer es schon hat, braucht keine Einladung, und
/// wer es weggeklickt hat, hat entschieden. Damit der Hinweis nicht ins Leere
/// läuft — beim allerersten Start gibt es noch kein Projekt und damit noch
/// keinen Bedarf — steht derselbe Befehl dauerhaft in den Einstellungen.
struct GraphifyHintSheet: View {
    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SheetTitle(glyph: .agents, text: "Work cheaper with a code graph")

            Text("Quarry can read a project once and keep a map of it — which types exist, "
                 + "what calls what, where a change lands. With that map a model answers "
                 + "“where does this happen?” from a few lines instead of searching through "
                 + "files and reading them whole. That difference is most of what a long "
                 + "session costs.")
                .font(.system(size: 12))
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            Text("The map is built by Graphify, a separate command line tool. "
                 + "Quarry never installs anything itself:")
                .font(.system(size: 12))
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            CopyableCommand(command: Graphify.installCommand)

            Text("Without it nothing breaks — Quarry works exactly as before, just more "
                 + "expensively. You can come back to this under Settings › Plugins.")
                .font(.system(size: 11))
                .foregroundStyle(Theme.textTertiary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Spacer()
                Button("Got it") {
                    state.dismissGraphifyHint()
                    dismiss()
                }
                .quarryButton(.primary)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 440)
        .background(Theme.surface)
        .quarryScheme()
    }
}

/// Ein Befehl zum Kopieren. Anklicken legt ihn in die Zwischenablage — tippen
/// muss ihn niemand, und ein Tippfehler im Paketnamen führt ins Nichts.
///
/// Nicht `CommandLine`: Diesen Namen trägt bereits ein Typ der Standard-
/// bibliothek, und ein eigener daneben verdeckt ihn im ganzen Modul.
struct CopyableCommand: View {
    let command: String

    @State private var copied = false
    @State private var hovering = false

    var body: some View {
        Button(action: copy) {
            HStack(spacing: 8) {
                Text(command)
                    .font(.system(.callout, design: .monospaced))
                    .textSelection(.enabled)
                Spacer(minLength: 8)
                QuarryIcon(glyph: copied ? .check : .copy, size: 12)
                    .foregroundStyle(copied ? Theme.added : Theme.textTertiary)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
            .background(Theme.sunken.opacity(hovering ? 1.4 : 1))
            .quarryBorder(cornerRadius: 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(Theme.fade, value: hovering)
        .animation(Theme.snap, value: copied)
        .help("Copy")
    }

    private func copy() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(command, forType: .string)
        copied = true
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1_600))
            copied = false
        }
    }
}

// MARK: - In den Einstellungen

/// Der Stand von Graphify, dauerhaft nachlesbar.
///
/// Steht bei den Plugins und nicht in einem eigenen Bereich: Es ist dasselbe
/// in Grün wie ein MCP-Server — ein fremdes Programm auf diesem Rechner, das
/// Quarry Werkzeuge leiht.
struct GraphifyCard: View {
    @Environment(AppState.self) private var state

    private var graphify: Graphify { state.graphify }

    var body: some View {
        QuarryCard {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 8) {
                    Circle()
                        .fill(graphify.availability.isReady ? Theme.added : Theme.textTertiary)
                        .frame(width: 6, height: 6)
                    Text("Code graph")
                        .font(.system(size: 13, weight: .medium))
                    Spacer(minLength: 8)
                    Text(graphify.availability.version ?? "not installed")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.textTertiary)
                }

                Text(graphify.availability.isReady
                     ? "Projects with a folder get a graph of their code. Models ask it "
                       + "instead of searching through files, which is where most of the "
                       + "tokens in a long session go."
                     : "A map of a project's code that models can ask instead of searching "
                       + "through files. Quarry uses it when it is there and works without "
                       + "it when it is not.")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                if !graphify.availability.isReady {
                    CopyableCommand(command: Graphify.installCommand)
                    HStack(spacing: 0) {
                        Button("Check again") {
                            Task { await graphify.refresh(force: true) }
                        }
                        .quarryButton(.quiet)
                        Spacer(minLength: 0)
                    }
                    .padding(.leading, -13)
                }
            }
        }
        .task { await graphify.refresh() }
    }
}

// MARK: - Chats ohne Projekt

/// Der Vorschlag über der Eingabezeile: aus diesem losen Chat ein Projekt
/// machen und einen Graphen dazu anlegen.
///
/// Er fragt nicht „Graph anlegen?“, sondern nach dem Ordner — denn der fehlt.
/// Ein Chat ohne Projekt arbeitet im Home-Verzeichnis, und ein Graph darüber
/// wäre riesig, langsam und wertlos. Vorgeschlagen wird deshalb der Ordner,
/// unter dem die bisher angefassten Dateien tatsächlich lagen: Das ist die
/// einzige Angabe, die Quarry sich verdienen kann, statt sie zu erfragen.
struct GraphifySuggestion: View {
    @Environment(AppState.self) private var state
    @Environment(LocalChatSession.self) private var chat

    /// Für diesen Chat weggeklickt. Absichtlich nicht gespeichert: Der
    /// Vorschlag gehört zu einer Unterhaltung, nicht zu einer Einstellung.
    @State private var dismissed = false
    /// Der gefundene Ordner. Steht als Zustand da und wird nicht im
    /// Zeichenpfad gerechnet: Die Suche geht durch alle Werkzeugaufrufe des
    /// Verlaufs und fasst dabei die Platte an — bei jedem Tastendruck im
    /// Eingabefeld wäre das ein spürbarer Preis für einen Vorschlag.
    @State private var folder: URL?

    private var messageCount: Int { chat.currentConversation?.messages.count ?? 0 }

    var body: some View {
        content
            // Neu gerechnet wird nur, wenn tatsächlich etwas dazugekommen ist.
            .task(id: messageCount) { await look() }
    }

    private func look() async {
        guard !dismissed,
              state.graphify.availability.isReady,
              chat.currentProject == nil,
              let messages = chat.currentConversation?.messages,
              // Vor der ersten Antwort gibt es nichts zu sehen.
              messages.count > 1
        else {
            folder = nil
            return
        }
        // Erst lesen, was dem Main-Actor gehört, dann prüfen, was der Platte
        // gehört — die Pfade dazwischen sind blosse Zeichenketten.
        let candidates = GraphifyScout.candidatePaths(in: messages)
        guard candidates.count >= 2 else {
            folder = nil
            return
        }
        folder = await Task.detached(priority: .utility) {
            GraphifyScout.root(for: candidates)
        }.value
    }

    @ViewBuilder
    private var content: some View {
        if let folder, !dismissed {
            HStack(spacing: 9) {
                QuarryIcon(glyph: .agents, size: 13)
                    .foregroundStyle(Theme.accent)

                VStack(alignment: .leading, spacing: 1) {
                    Text("This chat is working in \(label(folder))")
                        .font(.system(size: 12, weight: .medium))
                    Text("Make it a project and Quarry maps the code once — later turns "
                         + "ask the map instead of searching.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 8)

                Button("Set up") { adopt(folder) }
                    .quarryButton(.primary)
                IconButton(glyph: .close, size: 11, help: "Not for this chat") {
                    withAnimation(Theme.fade) {
                        dismissed = true
                        self.folder = nil
                    }
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
            .background(Theme.accentSoft.opacity(0.5))
            .quarryBorder(cornerRadius: 10)
            .riseIn()
        }
    }

    private func label(_ folder: URL) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        guard folder.path.hasPrefix(home) else { return folder.path }
        return "~" + folder.path.dropFirst(home.count)
    }

    /// Legt das Projekt an, hängt diesen Chat hinein und setzt den Ordner —
    /// das Setzen löst den Bau von selbst aus.
    private func adopt(_ folder: URL) {
        guard let conversation = chat.currentConversation else { return }
        let project = state.newProject(name: folder.lastPathComponent)
        state.move(conversation.id, to: project.id)
        state.setFolder(folder, for: project.id)
        dismissed = true
    }
}

// MARK: - Wo dieser Chat arbeitet

/// Findet heraus, worüber ein Chat eigentlich gearbeitet hat.
///
/// Zweigeteilt entlang der Isolationsgrenze, und das ist keine Förmlichkeit:
/// Die Nachrichten gehören dem Main-Actor, die Platte niemandem. Also wird
/// hier zuerst auf dem Main-Actor aus den Werkzeugaufrufen gelesen — reine
/// Zeichenkettenarbeit, ohne einen einzigen Dateizugriff — und erst die
/// Prüfung dieser Pfade läuft daneben. Andersherum bliebe das Fenster stehen,
/// während jemand tippt.
enum GraphifyScout {

    /// Pfadverdächtige Wörter aus den Werkzeugaufrufen. Ungeprüft: Ob es sie
    /// gibt, entscheidet die andere Hälfte.
    static func candidatePaths(in messages: [ChatMessage]) -> [String] {
        var found: Set<String> = []
        for message in messages {
            for block in message.displayBlocks {
                guard case .toolUse(_, let name, let input) = block.kind else { continue }
                if let path = input["path"]?.stringValue { found.insert(path) }
                if name == "bash", let command = input["command"]?.stringValue {
                    found.formUnion(tokens(in: command))
                }
            }
        }
        return Array(found)
    }

    /// Der Projektordner unter den angefassten Pfaden — oder keiner.
    ///
    /// `nil`, wenn es zu wenige Pfade gibt, sie zu weit auseinanderliegen oder
    /// nichts nach einer Projektwurzel aussieht. Ein falscher Vorschlag ist
    /// schlechter als keiner: Er kostet einen Bau über zehntausende Dateien.
    nonisolated static func root(for candidates: [String]) -> URL? {
        let paths = candidates.compactMap(absolute)
        // Ein einzelner Treffer kann alles sein — eine Konfigurationsdatei im
        // Home, ein zufälliges Log. Erst mehrere ergeben eine Richtung.
        guard paths.count >= 2 else { return nil }

        var components = paths[0].pathComponents
        for path in paths.dropFirst() {
            let other = path.pathComponents
            var shared: [String] = []
            for (lhs, rhs) in zip(components, other) where lhs == rhs { shared.append(lhs) }
            components = shared
        }

        var folder = URL(fileURLWithPath: "/" + components.dropFirst().joined(separator: "/"))
        // Zeigt der gemeinsame Nenner auf eine Datei, ist ihr Ordner gemeint.
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory)
        else { return nil }
        if !isDirectory.boolValue { folder = folder.deletingLastPathComponent() }

        return sourceRoot(from: folder)
    }

    /// Von einem Ordner aufwärts bis zur Projektwurzel.
    ///
    /// Der gemeinsame Nenner zweier angefasster Dateien ist selten die Wurzel:
    /// Wer `Agent/AgentLoop.swift` und `Core/AppState.swift` gelesen hat,
    /// landet beim Quellordner, eine Ebene unter dem Repository. Ein Graph
    /// darüber liesse alles aus, was daneben liegt. Also weiter nach oben,
    /// bis ein Ordner nach Wurzel aussieht — und niemals über das Home hinaus.
    private nonisolated static func sourceRoot(from folder: URL) -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        var candidate = folder.standardizedFileURL

        while candidate.path.count > 1, candidate.path != home {
            if looksLikeSource(candidate), Graphify.isWorthGraphing(candidate) {
                return candidate
            }
            let parent = candidate.deletingLastPathComponent().standardizedFileURL
            guard parent.path != candidate.path else { break }
            candidate = parent
        }
        return nil
    }

    /// Ein Ordner mit Quellcode trägt fast immer eines dieser Zeichen.
    private nonisolated static func looksLikeSource(_ folder: URL) -> Bool {
        let markers = [
            ".git", "package.json", "Package.swift", "Cargo.toml", "pyproject.toml",
            "go.mod", "pom.xml", "build.gradle", "Gemfile", "requirements.txt", "Makefile",
        ]
        if markers.contains(where: {
            FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path)
        }) { return true }
        let entries = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return entries.contains { $0.hasSuffix(".xcodeproj") }
    }

    /// Nur wirklich absolute Pfade zählen, und nur solche, die es gibt.
    /// Relative hängen am Arbeitsverzeichnis, und das ist hier gerade das
    /// Home — sie sagten also nichts darüber, worum es geht.
    private nonisolated static func absolute(_ raw: String) -> URL? {
        let expanded = (raw as NSString).expandingTildeInPath
        guard expanded.hasPrefix("/"), expanded.count > 1 else { return nil }
        let url = URL(fileURLWithPath: expanded).standardizedFileURL
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    /// Grob nach Pfaden aussehende Wörter eines Befehls.
    private static func tokens(in command: String) -> [String] {
        command
            .split(whereSeparator: { " \t\n\"'|&;()".contains($0) })
            .map(String.init)
            .filter { $0.hasPrefix("/") || $0.hasPrefix("~/") }
    }
}
