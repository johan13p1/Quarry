import AppKit
import Observation
import SwiftUI

/// Maße und Vollbildstatus des Hauptfensters. Die Ansicht braucht beides, um
/// den Platz eines großen Bildschirms sinnvoll zu nutzen, statt in der
/// normalen, schmalen Lesespalte stehenzubleiben.
@Observable
@MainActor
final class WindowMetrics {
    private(set) var contentSize: CGSize = .zero
    private(set) var isFullScreen = false

    func update(from window: NSWindow) {
        contentSize = window.contentLayoutRect.size
        isFullScreen = window.styleMask.contains(.fullScreen)
    }
}

/// Zieht den Fensterinhalt bis unter die Titelleiste und färbt das Fenster
/// wie ihn. Ohne das sitzt oben ein andersfarbiger Balken über der App.
///
/// Die Titelleiste bleibt bestehen: sie liegt über dem Inhalt, nimmt dort die
/// Klicks entgegen und trägt die Ampelknöpfe. In diesen Streifen gehört
/// deshalb nichts Anklickbares — nur Fläche.
@MainActor
private final class WindowStylingView: NSView {
    private let metrics: WindowMetrics
    private weak var observedWindow: NSWindow?
    private var notificationTokens: [NSObjectProtocol] = []

    init(metrics: WindowMetrics) {
        self.metrics = metrics
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // Erst hier steht das Fenster fest. Der frühere Umweg über
        // `DispatchQueue.main.async` in `makeNSView` traf noch kein Fenster an
        // und hat die Einstellung bis zur ersten Größenänderung verschluckt.
        // Die Titelleiste selbst erledigt `.windowStyle(.hiddenTitleBar)` in
        // der Szene. Hier bleibt nur, was daran nicht einstellbar ist.
        guard let window else { return }
        observe(window)
        window.backgroundColor = .windowBackgroundColor
        // Ohne das zieht macOS unter der Titelleiste eine eigene Trennlinie
        // samt Materialkante — genau der Streifen, der oben stehenblieb.
        window.titlebarSeparatorStyle = .none
        // Quarry bleibt ein vollwertiges Vollbild-Fenster und darf sich dort
        // auf Wunsch auch neben einer zweiten App anordnen lassen.
        window.collectionBehavior.formUnion([.fullScreenPrimary, .fullScreenAllowsTiling])
        metrics.update(from: window)
        // Bewusst nicht `isMovableByWindowBackground`: das macht aus Klicks auf
        // SwiftUI-Flächen Fensterzüge und schluckt Knöpfe. Gezogen wird das
        // Fenster an der Titelleiste, die es ja weiterhin gibt.
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            stopObserving()
        }
        super.viewWillMove(toWindow: newWindow)
    }

    private func observe(_ window: NSWindow) {
        guard observedWindow !== window else { return }

        stopObserving()
        observedWindow = window

        let center = NotificationCenter.default
        let names: [Notification.Name] = [
            NSWindow.didResizeNotification,
            NSWindow.didEnterFullScreenNotification,
            NSWindow.didExitFullScreenNotification,
        ]
        notificationTokens = names.map { name in
            center.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.refreshMetrics()
                }
            }
        }
    }

    private func stopObserving() {
        let center = NotificationCenter.default
        notificationTokens.forEach(center.removeObserver)
        notificationTokens.removeAll()
        observedWindow = nil
    }

    private func refreshMetrics() {
        guard let observedWindow else { return }
        metrics.update(from: observedWindow)
    }
}

struct WindowStyler: NSViewRepresentable {
    let metrics: WindowMetrics

    func makeNSView(context: Context) -> NSView { WindowStylingView(metrics: metrics) }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

extension View {
    func unifiedWindowChrome(_ metrics: WindowMetrics) -> some View {
        background(WindowStyler(metrics: metrics))
    }

    /// Legt die gewählte Hell/Dunkel-Vorgabe auf ein Fenster.
    ///
    /// Gehört an jede Fensterwurzel einzeln: `preferredColorScheme` reicht nur
    /// innerhalb seines Fensters nach oben, und die App hat drei davon.
    func quarryScheme() -> some View {
        preferredColorScheme(Appearance.shared.scheme.colorScheme)
    }
}
