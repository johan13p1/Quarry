import Foundation

/// Der Text einer Aufnahme, nicht nur der letzten erkannten Äußerung.
/// Laufende Hypothesen ersetzen einander; nach einer Sprechpause oder einem
/// Neustart der Erkennung bleibt das bereits Gesagte davor stehen.
struct DictationTranscript {
    private var committed = ""
    private var current = ""
    private var currentAudioRange: Range<TimeInterval>?
    private var currentIsComplete = false

    var text: String {
        guard !committed.isEmpty else { return current }
        guard !current.isEmpty else { return committed }
        return committed + " " + current
    }

    mutating func update(
        _ hypothesis: String,
        audioRange: Range<TimeInterval>? = nil,
        isUtteranceComplete: Bool = false
    ) {
        let next = hypothesis.trimmingCharacters(in: .whitespacesAndNewlines)
        // Leere Ergebnisse nach einer Pause oder beim Stoppen dürfen den
        // letzten brauchbaren Zwischenstand nicht löschen.
        guard !next.isEmpty else { return }

        if beginsNewUtterance(next, audioRange: audioRange,
                              isComplete: isUtteranceComplete) {
            finishRecognition()
        }

        // Ein wiederholtes Ergebnis ohne Metadaten hebt einen bereits
        // gemeldeten Abschluss nicht wieder auf.
        if next == current {
            currentAudioRange = audioRange ?? currentAudioRange
            currentIsComplete = currentIsComplete || isUtteranceComplete
            return
        }

        current = next
        currentAudioRange = audioRange
        currentIsComplete = isUtteranceComplete
    }

    /// Auch ein Fehler kann eine Erkennung beenden, ohne je ein finales
    /// Ergebnis zu liefern. Dann behalten wir ihre letzte Hypothese.
    mutating func finishRecognition() {
        committed = text
        current = ""
        currentAudioRange = nil
        currentIsComplete = false
    }

    private func beginsNewUtterance(
        _ next: String,
        audioRange: Range<TimeInterval>?,
        isComplete: Bool
    ) -> Bool {
        guard !current.isEmpty else { return false }

        // Eine neue Position im Audiostrom unterscheidet eine weitere
        // Äußerung von einer Korrektur — auch bei zweimal demselben Satz.
        if let previous = currentAudioRange, let audioRange {
            if audioRange.lowerBound >= previous.upperBound,
               audioRange.lowerBound > previous.lowerBound {
                return true
            }
            // Für denselben Audiobereich darf auch eine späte Korrektur den
            // aktuellen Satz ersetzen, ohne ihn ein zweites Mal anzuhängen.
            if audioRange.overlaps(previous) { return false }
        }

        // Die lokale Erkennung kann nach einem Äußerungsabschluss wieder
        // einen Teiltext ohne Zeitangaben liefern, obwohl die Anfrage weiter
        // läuft. Kumulative Ergebnisse dagegen enthalten den bisherigen Text
        // weiterhin und dürfen nicht noch einmal angehängt werden.
        guard currentIsComplete, !isComplete, !next.hasPrefix(current) else { return false }

        // Bei kumulativen Ergebnissen kann das System Satzzeichen und
        // Grossschreibung des bisherigen Anfangs nachträglich korrigieren.
        let previousWords = current.lowercased().split { !$0.isLetter && !$0.isNumber }
        let nextWords = next.lowercased().split { !$0.isLetter && !$0.isNumber }
        return previousWords.isEmpty || !nextWords.starts(with: previousWords)
    }
}
