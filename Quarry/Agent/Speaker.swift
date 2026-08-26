import AVFoundation
import Foundation
import Observation

/// Liest einen Text vor.
///
/// Ein einziger Sprecher für die ganze App. Zwei Stimmen gleichzeitig sind
/// kein Feature: Wer eine zweite Antwort antippt, meint „die statt der“, nicht
/// „die dazu“. Deshalb hält er auch fest, *was* gerade läuft — nur so kann der
/// Knopf an der laufenden Nachricht zum Stopp-Knopf werden und alle anderen
/// bleiben, was sie sind.
@Observable
@MainActor
final class Speaker {
    static let shared = Speaker()

    /// Kennung der Nachricht, die gerade gelesen wird. `nil` heißt: Stille.
    private(set) var speakingID: String?

    private let synthesizer = AVSpeechSynthesizer()
    private let watcher = EndWatcher()

    private init() {
        watcher.onEnd = { [weak self] in self?.speakingID = nil }
        synthesizer.delegate = watcher
    }

    /// Startet, wechselt oder beendet — je nachdem, was gerade läuft.
    func toggle(_ text: String, id: String) {
        guard speakingID != id else { stop(); return }

        let spoken = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !spoken.isEmpty else { return }

        // Erst anhalten, dann neu ansetzen: `speak` reiht sonst an, statt zu
        // ersetzen, und man hört beide Antworten hintereinander.
        stop()

        let utterance = AVSpeechUtterance(string: spoken)
        utterance.voice = Self.voice
        // Etwas über der Vorgabe. Vorgelesener Fließtext in Standardgeschwindigkeit
        // dauert länger, als ihn zu lesen — dann nimmt es niemand.
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 1.08
        synthesizer.speak(utterance)
        speakingID = id
    }

    func stop() {
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        speakingID = nil
    }

    /// Die Stimme der eingestellten Systemsprache, sonst die Vorgabe des
    /// Systems. Eine feste Sprache wäre falsch — der Text hat die des Nutzers.
    private static let voice: AVSpeechSynthesisVoice? =
        AVSpeechSynthesisVoice(language: Locale.current.identifier.replacingOccurrences(of: "_", with: "-"))
            ?? AVSpeechSynthesisVoice(language: Locale.current.language.languageCode?.identifier)
}

/// Meldet, wenn der Sprecher fertig ist oder abgebrochen wurde. Eigene Klasse,
/// weil die Rückrufe von AVFoundation nicht auf dem Main-Actor eintreffen.
private final class EndWatcher: NSObject, AVSpeechSynthesizerDelegate {
    @MainActor var onEnd: (() -> Void)?

    nonisolated func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance
    ) {
        Task { @MainActor [weak self] in self?.onEnd?() }
    }

    nonisolated func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance
    ) {
        Task { @MainActor [weak self] in self?.onEnd?() }
    }
}
