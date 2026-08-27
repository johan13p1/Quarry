import SwiftUI

/// Kennungen der Fenster, die nicht das Hauptfenster sind.
enum QuarryWindow {
    static let store = "clawhub-store"
}

@main
struct QuarryApp: App {
    @State private var state = AppState()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(state)
                .frame(minWidth: 780, minHeight: 500)
        }
        // Setzt Vollflächen-Inhalt und transparente Titelleiste schon beim
        // Bauen der Szene. Am Fenster nachträglich gesetzt kommt es zu spät —
        // SwiftUI hat sein Layout dann längst unter der Titelleiste beendet.
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(after: .newItem) {
                Button("New Chat") { state.newConversation() }
                    .keyboardShortcut("n", modifiers: .command)
                Button("New Project") { state.newProject() }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
                if state.openClawEnabled, state.openClaw.status.isOnline {
                    Button("New OpenClaw Chat") {
                        let key = state.openClaw.newSession()
                        state.selectOpenClaw(key)
                    }
                    .keyboardShortcut("n", modifiers: [.command, .option])
                }
            }
            // Ein Ort für Einstellungen, und der liegt im Fenster. Die
            // macOS-Szene `Settings` machte dafür ein zweites, eigenes Fenster
            // auf — zwei Stellen, an denen „Einstellungen“ stand, und keine
            // davon vollständig. Der Menüpunkt bleibt samt ⌘, erhalten; er
            // führt jetzt dorthin, wohin das Zahnrad auch führt.
            CommandGroup(replacing: .appSettings) {
                Button("Settings …") { state.showSettings = true }
                    .keyboardShortcut(",", modifiers: .command)
                Button("Add Model …") { state.showAddModel = true }
            }
        }

        // Der Store bekommt ein eigenes Fenster: er ist zum Stöbern da und
        // hätte in einem Blatt über dem Chat zu wenig Platz.
        Window("ClawHub", id: QuarryWindow.store) {
            ClawHubStoreView()
                .environment(state)
        }
        .defaultSize(width: 620, height: 520)
    }
}
