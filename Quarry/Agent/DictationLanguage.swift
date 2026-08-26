import Foundation
import Observation
import Speech

/// Die Sprache, in der diktiert wird.
///
/// `Locale.current` war hier die falsche Quelle, und der Fehler sieht von
/// aussen nach einem kaputten Knopf aus: macOS schneidet die Sprache des
/// Systems mit den Sprachen zusammen, die das Bundle mitbringt. Quarry bringt
/// nur Englisch mit, also liefert `Locale.current` auf einem deutschen Mac
/// `en_DE` — Deutschland als Region, aber Englisch als Sprache. Die Erkennung
/// hörte Deutsch und schrieb Englisch, und niemand kam darauf, dass die
/// Sprachliste der App daran schuld ist.
///
/// `Locale.preferredLanguages` geht an dieser Filterung vorbei und nennt, was
/// in den Systemeinstellungen steht. Das ist die Vorgabe. Wer in einer anderen
/// Sprache diktiert als er sein System bedient, stellt sie um — deshalb ist
/// das hier nicht nur eine feste Ableitung, sondern eine Einstellung.
@Observable
@MainActor
final class DictationLanguage {
    /// Beide Composer bauen sich ihren eigenen `SpeechService`; die Sprache
    /// ist trotzdem eine einzige Einstellung. Deshalb liegt sie hier.
    static let shared = DictationLanguage()

    private static let storageKey = "dictationLocale"

    /// Alles, was die Spracherkennung dieses Macs kann — sortiert nach dem
    /// Namen, den eine Sprache sich selbst gibt. Wer Deutsch sucht, sucht
    /// unter „Deutsch“, nicht unter „German“.
    let supported: [Locale]

    var locale: Locale {
        didSet {
            guard locale != oldValue else { return }
            UserDefaults.standard.set(locale.identifier, forKey: Self.storageKey)
        }
    }

    private init() {
        // `supportedLocales()` gibt eine Menge zurück — ohne Reihenfolge.
        let all = Array(SFSpeechRecognizer.supportedLocales())
        supported = all.sorted {
            Self.name(for: $0).localizedStandardCompare(Self.name(for: $1)) == .orderedAscending
        }

        // Gespeichert wird die Kennung, gearbeitet wird mit der Sprache aus
        // der Liste des Systems: Wo eine Sprache aus der Liste fällt — anderer
        // Mac, anderes macOS —, gilt wieder die Vorgabe.
        let stored = UserDefaults.standard.string(forKey: Self.storageKey)
        locale = stored
            .flatMap { identifier in all.first { $0.tag == Locale(identifier: identifier).tag } }
            ?? Self.systemDefault(from: all)
    }

    /// Der Name in der Sprache selbst: „Deutsch (Deutschland)“ statt
    /// „German (Germany)“. Die Oberfläche ist englisch, aber eine Sprachliste
    /// zu übersetzen hilft niemandem, der seine eigene darin sucht.
    static func name(for locale: Locale) -> String {
        locale.localizedString(forIdentifier: locale.identifier) ?? locale.identifier
    }

    var currentName: String { Self.name(for: locale) }

    /// Was das System vorgibt, sofern die Erkennung es kann.
    var systemDefault: Locale { Self.systemDefault(from: supported) }

    var followsSystem: Bool { locale.tag == systemDefault.tag }

    /// Die Sprachen, die im Menü oben stehen: die des Systems und die gerade
    /// eingestellte. Alle dreiundsechzig auf einmal hinzulegen heisst, die
    /// eine zu verstecken, die fast immer gemeint ist.
    var suggestions: [Locale] {
        var result: [Locale] = []
        for tag in Locale.preferredLanguages {
            guard let match = Self.match(Locale(identifier: tag), in: supported) else { continue }
            if !result.contains(where: { $0.tag == match.tag }) { result.append(match) }
        }
        if !result.contains(where: { $0.tag == locale.tag }) { result.insert(locale, at: 0) }
        return result
    }

    func useSystemDefault() { locale = systemDefault }

    private static func systemDefault(from supported: [Locale]) -> Locale {
        for tag in Locale.preferredLanguages {
            if let match = match(Locale(identifier: tag), in: supported) { return match }
        }
        // Nur wenn das System eine Sprache führt, die die Erkennung nicht
        // kann. Englisch ist dann nicht richtig, aber verlässlich da.
        return supported.first { $0.tag == "en-US" } ?? supported.first ?? Locale(identifier: "en-US")
    }

    /// Erst die genaue Sprache samt Region, dann die Sprache allein: Wer sein
    /// System auf `de-DE` stehen hat, bekommt `de-DE`; wer auf `de-BE` steht,
    /// wenigstens Deutsch statt Englisch.
    private static func match(_ wanted: Locale, in supported: [Locale]) -> Locale? {
        if let exact = supported.first(where: { $0.tag == wanted.tag }) { return exact }
        guard let code = wanted.language.languageCode else { return nil }
        return supported.first { $0.language.languageCode == code }
    }
}

extension Locale {
    /// Schreibweise nach BCP 47. `Locale` gibt seine Kennung je nach Herkunft
    /// als „de-DE“ oder als „de_DE“ zurück; verglichen wird deshalb nur diese
    /// eine Form.
    var tag: String { identifier(.bcp47) }
}
