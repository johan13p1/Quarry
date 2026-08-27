import SwiftUI

/// Die Farb- und Maßwelt der App — ein Ton auf ruhigem Grau.
///
/// Alles Sichtbare zieht seine Werte hier heraus. Wo eine Ansicht eine eigene
/// Zahl einsetzt, fällt sie beim nächsten Durchgang aus dem Raster.
///
/// Farbig ist genau eine Sache: der Leitton aus `Appearance`. Knöpfe, Marker,
/// Schritte und die laufenden Anzeigen sind alle er — mal tief, mal blass, nie
/// ein anderer. Was daneben noch Farbe trägt, trägt sie als Bedeutung und
/// nicht als Schmuck: Grün für hinzugefügt, Rot für entfernt, Orange für alles,
/// was ohne Nachfrage durchläuft. Diese drei ändern sich mit dem Leitton
/// nicht, sonst hieße Warnung morgen Violett.
enum Theme {

    // MARK: - Farben

    /// Der Leitton. Woher er kommt, entscheidet `Appearance` — hier steht nur,
    /// dass es genau einen gibt.
    static var accent: Color { Appearance.shared.tint }
    static var accentSoft: Color { Appearance.shared.tintSoft }
    static var accentGlow: Color { Appearance.shared.tintGlow }

    /// Hinzugefügte und ersetzte Codezeilen. Gedämpft in derselben Helligkeit
    /// wie der Rest — ein knalliges Ampelgrün neben dem Leitton wäre der
    /// einzige Punkt im Fenster, der schreit.
    static let added = Color(red: 0.42, green: 0.72, blue: 0.48)
    static let removed = Color(red: 0.84, green: 0.44, blue: 0.44)

    /// Warnton für alles, was ohne Nachfrage durchläuft.
    static let warning = Color(red: 0.88, green: 0.46, blue: 0.28)
    static let warningSoft = warning.opacity(0.16)

    /// Farben der Arbeitsschritte im Verlauf.
    ///
    /// Je dichter die Schritte stehen, desto mehr Arbeit muss die Farbe
    /// übernehmen, die vorher der Abstand geleistet hat: was ein Schritt war,
    /// steht jetzt in seinem Ton, nicht mehr im Platz drumherum.
    ///
    /// Sechs Töne, aber ein Ton: es ist derselbe Leitton auf sechs Stufen
    /// zwischen blass und tief. Lesen liegt oben, Befehle unten, Schreiben
    /// genau auf der Mitte — dem Leitton selbst.
    enum Step {
        static var thought: Color { Appearance.shared.steps.thought }
        static var read: Color { Appearance.shared.steps.read }
        static var write: Color { Appearance.shared.steps.write }
        static var command: Color { Appearance.shared.steps.command }
        static var agent: Color { Appearance.shared.steps.agent }
        static var plugin: Color { Appearance.shared.steps.plugin }
    }

    /// Greift in die Runde der Schattierungen. `position` läuft frei weiter und
    /// wird umgebrochen. Glyphe und Schriftzug ziehen beide hier heraus —
    /// deshalb sind sie nie in zwei Tönen unterwegs, die nicht zusammengehören.
    static func tone(at position: Double) -> Color {
        let shades = Appearance.shared.shades
        guard !shades.isEmpty else { return accent }
        let wrapped = position - position.rounded(.down)
        return shades[min(shades.count - 1, Int(wrapped * Double(shades.count)))]
    }

    /// Grundfläche: Seitenleiste und Chat teilen sie sich. Ein eigener Ton für
    /// die Leiste erzeugt oben eine Kante gegen die Titelzeile.
    static let surface = Color(nsColor: .windowBackgroundColor)
    /// Etwas erhoben — Karten, Werkzeugzeilen, Kapseln.
    static let raised = Color.primary.opacity(0.045)
    /// Etwas vertieft — Eingabefelder, Schienen, Segmenthintergründe.
    static let sunken = Color.primary.opacity(0.075)
    static let hairline = Color.primary.opacity(0.10)

    /// Bisheriger Name für `raised`, damit ältere Aufrufe weiter tragen.
    static let toolRow = raised

    static let textPrimary = Color.primary
    static let textSecondary = Color.primary.opacity(0.62)
    static let textTertiary = Color.primary.opacity(0.40)

    // MARK: - Maße

    static let corner: CGFloat = 12
    /// Lesbare Textbreite im Verlauf — und im Composer, damit beide fluchten.
    /// Im normalen Fenster bleibt die Spalte bewusst kompakt; im Vollbild
    /// dürfen lange Antworten und Code jedoch spürbar mehr Raum bekommen.
    static let readingWidth: CGFloat = 760
    static let expandedReadingWidth: CGFloat = 1_040
    static let expandedContentWidthThreshold: CGFloat = 980
    /// Abstand zwischen zwei Einträgen im Verlauf. Er trennt Gesagtes von
    /// Getanem; innerhalb des Getanen stehen die Zeilen dicht.
    static let transcriptSpacing: CGFloat = 13
    /// Zeilenhöhe eines Arbeitsschritts. Knapp über der Textzeile — hoch
    /// genug zum Treffen, niedrig genug, dass acht davon nicht den halben
    /// Bildschirm füllen.
    static let stepHeight: CGFloat = 21
    /// Die Seitenleiste ist an oder aus, nicht breiter oder schmaler.
    static let sidebarWidth: CGFloat = 258
    /// Das OpenClaw-Zeichen im Abschnittstitel muss auch auf Retina-Displays
    /// als eigenes Markenzeichen lesbar sein, nicht wie ein Punkt wirken.
    static let openClawMarkSize: CGFloat = 22
    /// Höhe der Titelzeile. Mit `.windowStyle(.hiddenTitleBar)` gehört sie dem
    /// Inhalt, eigene Knöpfe dürfen also hinein — nur nicht dorthin, wo die
    /// Ampelknöpfe liegen.
    static let titleBarHeight: CGFloat = 28
    /// Platz für die Ampelknöpfe, links in der Titelzeile.
    static let trafficLightInset: CGFloat = 78

    /// Was links in der Titelzeile freibleibt.
    ///
    /// Im Vollbild gibt es keine Ampelknöpfe, für die Platz zu lassen wäre —
    /// dort standen die drei Zeichen bisher trotzdem eingerückt, mit einem
    /// handbreiten Loch davor. Dann gilt dasselbe Polster wie in den Zeilen
    /// darunter, und die Leiste fluchtet von oben bis unten.
    static func titleBarLeadingInset(isFullScreen: Bool) -> CGFloat {
        isFullScreen ? 8 : trafficLightInset
    }

    /// Gibt dem Chat im Vollbild und in sehr breiten Fenstern eine größere
    /// Arbeitsbreite. Die Obergrenze hält Fließtext weiterhin angenehm lesbar.
    static func readingWidth(
        for availableContentWidth: CGFloat,
        isFullScreen: Bool
    ) -> CGFloat {
        guard isFullScreen || availableContentWidth >= expandedContentWidthThreshold else {
            return readingWidth
        }
        return expandedReadingWidth
    }

    // MARK: - Bewegung

    /// Kurz und straff — Schalter, Haken, Druckpunkte.
    static let snap = Animation.spring(response: 0.28, dampingFraction: 0.7)
    /// Gleitend — Markierungen, die von A nach B wandern.
    static let glide = Animation.spring(response: 0.34, dampingFraction: 0.82)
    /// Reines Auf- und Abblenden — Hover, Fokus.
    static let fade = Animation.easeOut(duration: 0.15)
    /// Auf- und Zuklappen.
    static let unfold = Animation.spring(response: 0.32, dampingFraction: 0.86)

    /// Tempo der durchlaufenden Anzeigen — Drehung, Atmen, Lichtstreif.
    ///
    /// Sie laufen über `TimelineView` und nicht über `Animation`; ein
    /// gedrosseltes System-Tempo greift dort nicht. Wer es ruhig mag, stellt
    /// es in den Einstellungen: langsamer, nicht aus. Ein stehendes Zeichen
    /// sagt nicht mehr, ob noch etwas läuft.
    static var motionScale: Double { Appearance.shared.calmMotion ? 0.45 : 1 }
}

extension View {
    /// Dezente Umrandung im Stil der Composer-Kapsel.
    func quarryBorder(cornerRadius: CGFloat = Theme.corner) -> some View {
        clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(Theme.hairline, lineWidth: 1))
    }

    /// Einheitliche Kapsel für die Zeile unter dem Eingabefeld. Gleiche Höhe,
    /// gleiche Rundung, gleiches Polster — sonst steht dort jedes Element auf
    /// einer anderen Linie.
    func quarryChip(
        tint: Color = Theme.textSecondary,
        fill: Color = Theme.raised,
        stroke: Color = .clear
    ) -> some View {
        font(.system(size: 11.5))
            .foregroundStyle(tint)
            .frame(height: 24)
            .padding(.horizontal, 10)
            .background(fill, in: Capsule())
            .overlay(Capsule().stroke(stroke, lineWidth: 1))
    }

    /// Kleine, gesperrte Versalien — Abschnittsüberschriften.
    func sectionLabel() -> some View {
        font(.system(size: 10, weight: .semibold))
            .tracking(0.8)
            .foregroundStyle(Theme.textTertiary)
    }

    /// Neu erscheinende Einträge im Verlauf steigen leicht auf, statt
    /// hart aufzuschlagen.
    func riseIn() -> some View {
        transition(.asymmetric(
            insertion: .opacity.combined(with: .offset(y: 6)),
            removal: .opacity))
    }
}
