import AppKit
import Observation
import SwiftUI

// MARK: - Ton

/// Ein Farbton in Ton/Sättigung/Helligkeit statt in Rot/Grün/Blau.
///
/// Die App zieht alles Farbige aus einem einzigen Ton: Knöpfe, Marker,
/// Schritte, die laufenden Anzeigen. Dafür muss er verschiebbar sein — heller,
/// blasser, tiefer —, und das ist in HSB je eine Addition. In RGB wären es
/// drei, und keine davon sagt, was sie tut.
struct AccentColor: Codable, Hashable, Sendable {
    /// Alle drei laufen von 0 bis 1.
    var hue: Double
    var saturation: Double
    var brightness: Double

    init(hue: Double, saturation: Double, brightness: Double) {
        self.hue = hue
        self.saturation = saturation
        self.brightness = brightness
    }

    /// Aus einem Wert des Farbwählers.
    ///
    /// Grau hat keinen brauchbaren Farbwinkel — dort steht irgendeine Zahl.
    /// Deshalb bleibt der bisherige Winkel stehen, solange die Sättigung
    /// unten ist: sonst springt die Auswahl beim Zurückdrehen auf Rot.
    init(_ color: Color, keepingHueOf previous: AccentColor) {
        let resolved = NSColor(color).usingColorSpace(.sRGB) ?? .white
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
        resolved.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
        self.hue = saturation < 0.04 ? previous.hue : Double(hue)
        self.saturation = Double(saturation)
        self.brightness = Double(brightness)
    }
}

/// Ein mitgelieferter Ton mit Namen.
struct AccentPreset: Identifiable, Hashable, Sendable {
    let id: String
    let label: String
    let color: AccentColor
}

extension AccentPreset {
    /// Nach Farbwinkel sortiert, damit die Reihe in den Einstellungen einen
    /// Verlauf ergibt und keine Streuung.
    ///
    /// Jeder Ton ist einzeln in Sättigung und Helligkeit gesetzt, nicht nach
    /// einer Formel: Gelb wirkt bei gleichen Zahlen greller als Blau, Grün
    /// matter als beide. Gesucht ist nicht dieselbe Zahl, sondern dasselbe
    /// Gewicht auf grauem Grund.
    static let all: [AccentPreset] = [
        AccentPreset(id: "copper", label: "Copper",
                     color: AccentColor(hue: 24 / 360, saturation: 0.62, brightness: 0.78)),
        AccentPreset(id: "amber", label: "Amber",
                     color: AccentColor(hue: 42 / 360, saturation: 0.62, brightness: 0.80)),
        AccentPreset(id: "moss", label: "Moss",
                     color: AccentColor(hue: 112 / 360, saturation: 0.44, brightness: 0.58)),
        AccentPreset(id: "teal", label: "Teal",
                     color: AccentColor(hue: 172 / 360, saturation: 0.52, brightness: 0.62)),
        AccentPreset(id: "azure", label: "Azure",
                     color: AccentColor(hue: 208 / 360, saturation: 0.58, brightness: 0.74)),
        AccentPreset(id: "iris", label: "Iris",
                     color: AccentColor(hue: 258 / 360, saturation: 0.55, brightness: 0.76)),
        AccentPreset(id: "orchid", label: "Orchid",
                     color: AccentColor(hue: 320 / 360, saturation: 0.48, brightness: 0.74)),
        AccentPreset(id: "graphite", label: "Graphite",
                     color: AccentColor(hue: 214 / 360, saturation: 0.16, brightness: 0.58)),
    ]

    /// Der Ton, mit dem die App startet.
    ///
    /// Iris statt des früheren Kupfers: Kupfer sitzt genau dort, wo auch der
    /// Warnton liegt — auf warmem Orange —, und wenn beides dieselbe Ecke des
    /// Rades belegt, verliert die Warnung ihre Stimme. Der violette Ton lässt
    /// ihr die Ecke allein.
    static let standard = all.first { $0.id == "iris" } ?? all[0]
}

// MARK: - Hell und dunkel

enum SchemePreference: String, CaseIterable, Codable, Identifiable, Sendable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: return "System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }

    /// `nil` heißt: dem System folgen.
    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

// MARK: - Speicher

/// Was die App farblich ist — an einer Stelle, für alle Fenster.
///
/// Bewusst kein Wert in der Umgebung: `Theme` ist statisch und wird auch aus
/// Code gelesen, der keine View ist (Zeilenfarben im Verlauf, Knopfstile).
/// Dort käme ein Umgebungswert nicht an. Über `@Observable` merkt SwiftUI
/// trotzdem jeden Zugriff und zeichnet beim Wechsel neu — ohne dass eine
/// einzige Ansicht davon wissen muss.
@Observable
final class Appearance {
    static let shared = Appearance()

    private(set) var accent: AccentColor
    private(set) var scheme: SchemePreference
    /// Nimmt den laufenden Anzeigen das Tempo, ohne sie anzuhalten.
    private(set) var calmMotion: Bool

    // Fertig gemischt statt bei jedem Zugriff gerechnet: diese Werte werden
    // beim Zeichnen gelesen, teils sechzigmal in der Sekunde.
    private(set) var tint: Color = .clear
    private(set) var tintSoft: Color = .clear
    private(set) var tintGlow: Color = .clear
    private(set) var steps = StepPalette()
    private(set) var shades: [Color] = []

    /// Die Töne der Arbeitsschritte im Verlauf — eine Leiter aus einem Ton,
    /// von blass nach tief.
    struct StepPalette {
        var thought: Color = .clear
        var read: Color = .clear
        var write: Color = .clear
        var command: Color = .clear
        var agent: Color = .clear
        var plugin: Color = .clear
    }

    private init() {
        let stored = Persistence.load(Stored.self, from: Persistence.appearanceFile)
        accent = stored?.accent ?? AccentPreset.standard.color
        scheme = stored?.scheme ?? .system
        calmMotion = stored?.calmMotion ?? false
        rebuild()
    }

    // MARK: - Ändern

    func use(_ color: AccentColor) {
        guard color != accent else { return }
        accent = color
        rebuild()
        save()
    }

    func use(_ preference: SchemePreference) {
        guard preference != scheme else { return }
        scheme = preference
        save()
    }

    func setCalmMotion(_ calm: Bool) {
        guard calm != calmMotion else { return }
        calmMotion = calm
        save()
    }

    func resetToStandard() {
        use(AccentPreset.standard.color)
    }

    /// Welcher mitgelieferte Ton gerade steht — oder keiner, dann ist es ein
    /// selbst gewählter.
    var matchingPreset: AccentPreset? {
        AccentPreset.all.first { $0.color == accent }
    }

    /// Der gewählte Ton als flache Farbe, ohne Anpassung an hell und dunkel.
    /// Nur für den Farbwähler: der zeigt eine Fläche, keinen Zusammenhang.
    var plainTint: Color {
        Color(hue: accent.hue, saturation: accent.saturation, brightness: accent.brightness)
    }

    // MARK: - Mischen

    private func rebuild() {
        tint = Self.resolve(accent)
        tintSoft = tint.opacity(0.16)
        tintGlow = tint.opacity(0.30)
        steps = StepPalette(
            thought: Self.resolve(accent, shift: 0.07, wash: 0.30),
            read: Self.resolve(accent, shift: 0.12, wash: 0.46),
            write: tint,
            command: Self.resolve(accent, shift: -0.14, wash: -0.05),
            agent: Self.resolve(accent, shift: 0.03, wash: 0.14),
            plugin: Self.resolve(accent, shift: -0.07, wash: 0.12))
        shades = Self.ramp(for: accent)
    }

    /// Baut aus der Vorgabe eine Farbe, die im hellen und im dunklen Fenster
    /// dieselbe Rolle spielt.
    ///
    /// Derselbe Zahlenwert leuchtet auf schwarzem Grund grell und geht auf
    /// weißem unter. Deshalb wird auf dunklem Grund etwas Helligkeit
    /// aufgeschlagen und Sättigung abgezogen — die Farbe bleibt dieselbe, ihr
    /// Gewicht auch.
    private static func resolve(_ spec: AccentColor, shift: Double = 0, wash: Double = 0) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let dark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let brightness = clamped(spec.brightness + shift + (dark ? 0.07 : -0.02))
            let saturation = clamped(spec.saturation - wash - (dark ? 0.05 : 0))
            return NSColor(
                hue: spec.hue, saturation: saturation, brightness: brightness, alpha: 1)
        })
    }

    /// Die Runde, durch die laufende Anzeigen wandern.
    ///
    /// Früher ein volles Farbrad — sieben Töne, durch die die Denk-Glyphe
    /// gewandert ist. Jetzt derselbe Weg, aber im eigenen Ton: er atmet
    /// zwischen tief und hell, statt die Farbe zu wechseln.
    ///
    /// Geatmet wird über die Helligkeit, nicht über die Sättigung. Vorher lief
    /// beides zusammen nach oben, und am Scheitel stand dann eine fast weiße
    /// Farbe: Amber verlor von 0.62 Sättigung auf 0.40 und lief zugleich auf
    /// volle Helligkeit, Moss fiel auf 0.22 — das ist kein blasser Grünton
    /// mehr, das ist Grau. Ausgerechnet im hellsten Moment, also dem, den das
    /// Auge in einer laufenden Anzeige greift, war der Leitton nicht mehr zu
    /// erkennen.
    ///
    /// Jetzt wird an beiden Enden leicht nachgesättigt statt gewaschen, und
    /// nach unten liegt mehr Weg als nach oben: Aufhellen zieht jede Farbe
    /// Richtung Weiß, Abdunkeln lässt sie ihre eigene bleiben.
    ///
    /// Einmal gerechnet: wo sechzigmal in der Sekunde gezeichnet wird, hat
    /// kein Farbmischen etwas verloren.
    private static func ramp(for spec: AccentColor) -> [Color] {
        let steps = 96
        return (0..<steps).map { index in
            let wave = sin(Double(index) / Double(steps) * 2 * .pi)
            let shift = wave < 0 ? 0.16 * wave : 0.05 * wave
            return resolve(spec, shift: shift, wash: -0.10 * abs(wave))
        }
    }

    private static func clamped(_ value: Double) -> CGFloat {
        CGFloat(min(1, max(0.06, value)))
    }

    // MARK: - Platte

    private struct Stored: Codable {
        /// Neue Felder müssen optional sein — `Codable` füllt fehlende
        /// Schlüssel nicht mit dem Standardwert, sondern wirft.
        var accent: AccentColor?
        var scheme: SchemePreference?
        var calmMotion: Bool?
    }

    private func save() {
        Persistence.save(
            Stored(accent: accent, scheme: scheme, calmMotion: calmMotion),
            to: Persistence.appearanceFile)
    }
}
