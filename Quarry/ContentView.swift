import SwiftUI

struct ContentView: View {
    @Environment(AppState.self) private var state
    @State private var sidebarVisible = true
    @State private var windowMetrics = WindowMetrics()

    var body: some View {
        @Bindable var state = state
        let sidebarChromeWidth = sidebarVisible ? Theme.sidebarWidth + 1 : 0
        let availableChatWidth = max(0, windowMetrics.contentSize.width - sidebarChromeWidth)
        let readingWidth = Theme.readingWidth(
            for: availableChatWidth,
            isFullScreen: windowMetrics.isFullScreen)

        // Bewusst kein NavigationSplitView: der bringt seinen eigenen
        // Zieh-Trenner und sein eigenes Material mit. Beides wollen wir nicht —
        // die Leiste hat eine feste Breite und eine eigene Fläche.
        HStack(spacing: 0) {
            if sidebarVisible {
                SidebarView(onCollapse: toggleSidebar)
                    .frame(width: Theme.sidebarWidth)
                    // Feste Breite heißt: beim Verkleinern des Fensters gibt
                    // der Chat nach, nicht die Leiste.
                    .layoutPriority(1)
                    .clipped()
                    .transition(.move(edge: .leading))
                Rectangle()
                    .fill(Theme.hairline)
                    .frame(width: 1)
            }
            // Der Chat füllt die ganze Höhe. Nur wenn die Leiste zu ist, liegt
            // ihr Umschalter darüber — sonst hätte er keinen Platz mehr.
            // Welcher Chat, entscheidet die Auswahl in der Leiste: der lokale
            // Agent oder eine Sitzung des Gateways.
            Group {
                if state.showsOpenClaw {
                    OpenClawChatView(readingWidth: readingWidth)
                } else {
                    ChatView(readingWidth: readingWidth)
                }
            }
                .frame(minWidth: 380, maxWidth: .infinity)
                .overlay(alignment: .topLeading) {
                    if !sidebarVisible {
                        // Dieselben drei Knöpfe wie in der Leiste: sonst wäre
                        // mit ihr auch die Nutzung und das Einstellungsmenü zu.
                        HStack(spacing: 2) {
                            SidebarToggle(action: toggleSidebar)
                            UsageButton()
                            SettingsButton()
                        }
                        .padding(.leading, Theme.trafficLightInset)
                        .frame(height: Theme.titleBarHeight)
                        .background(Theme.surface)
                    }
                }
        }
        .background(Theme.surface)
        .ignoresSafeArea(.container, edges: .top)
        // Das Sheet bleibt stehen, solange Freigaben warten, und tauscht nur
        // seinen Inhalt — sonst geht bei parallelen Sub-Agents die zweite
        // Nachfrage im Schließen der ersten unter.
        .sheet(isPresented: Binding(
            get: { !state.approvalQueue.isEmpty },
            set: { if !$0 { state.denyAllApprovals() } }
        )) {
            ApprovalSheet()
        }
        // Beide Dialoge hängen hier oben, nicht in den Views, aus denen sie
        // ausgelöst werden — aus einem sich schließenden Menü heraus geht ein
        // Sheet auf macOS sonst verloren.
        .sheet(isPresented: $state.showAddModel) {
            AddModelSheet()
        }
        .unifiedWindowChrome(windowMetrics)
        .quarryScheme()
        // Plugin-Server hochfahren, sobald das Fenster steht.
        .task {
            await state.mcp.connectEnabled()
        }
        // Und die Leitung zu OpenClaw aufnehmen, falls hier eines läuft.
        // Schlägt es fehl, bleibt es beim Vermerk in der Leiste — ein Dialog
        // beim Start wäre für etwas Optionales zu laut.
        .task {
            guard state.openClaw.isConfigured else { return }
            await state.openClaw.connectWithRetry()
        }
    }

    // MARK: - Aktionen

    private func toggleSidebar() {
        withAnimation(.easeInOut(duration: 0.2)) {
            sidebarVisible.toggle()
        }
    }

}

#Preview {
    ContentView()
        .environment(AppState())
}
