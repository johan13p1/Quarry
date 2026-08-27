import Foundation

/// Ohne Mikrofon, Berechtigungsdialog oder Modell-Download ausführbar:
/// xcrun swiftc -parse-as-library -default-isolation MainActor \
///   Quarry/Agent/DictationTranscript.swift Tests/DictationTranscriptTests.swift \
///   -o /tmp/quarry-dictation-tests && /tmp/quarry-dictation-tests
@main
enum DictationTranscriptTests {
    @MainActor
    static func main() {
        partialResultsReplaceEachOther()
        correctionsMayShortenTheCurrentText()
        pauseWithinOneRecognitionKeepsBothSentences()
        utteranceBoundaryWithoutTimestampsKeepsBothSentences()
        cumulativeResultsAreNotDuplicated()
        repeatedEndpointIsNotDuplicated()
        deliberatelyRepeatedSentenceIsKept()
        retryKeepsTheLastPartialResult()
        emptyResultsNeverEraseText()
        repeatedEmptyRestartsDoNotDuplicateText()
        severalRecognitionRequestsAccumulate()
        newRecordingStartsEmpty()
        repeatedPartialDoesNotForgetAnEndpoint()
        cumulativePunctuationChangesAreNotDuplicated()
        lateCorrectionForTheSameAudioReplacesCurrentText()
        finalCorrectionAfterAPausePreservesEarlierText()
        print("16 dictation regression tests passed.")
    }

    private static func expect(_ actual: String, _ expected: String) {
        precondition(actual == expected, "Expected: \(expected)\nActual: \(actual)")
    }

    private static func partialResultsReplaceEachOther() {
        var transcript = DictationTranscript()
        transcript.update("Das")
        transcript.update("Das ist")
        transcript.update("Das ist der erste Satz.")
        expect(transcript.text, "Das ist der erste Satz.")
    }

    private static func correctionsMayShortenTheCurrentText() {
        var transcript = DictationTranscript()
        transcript.update("Wir fahren heute nach Berlin", audioRange: 0.4..<3.0)
        transcript.update("Wir fahren nach Berlin.", audioRange: 0.5..<3.0)
        expect(transcript.text, "Wir fahren nach Berlin.")
    }

    private static func pauseWithinOneRecognitionKeepsBothSentences() {
        var transcript = DictationTranscript()
        transcript.update("Erster Satz.", audioRange: 0.5..<2.0)
        transcript.update("Zweiter", audioRange: 5.0..<5.5)
        transcript.update("Zweiter Satz.", audioRange: 5.0..<6.5)
        expect(transcript.text, "Erster Satz. Zweiter Satz.")
    }

    private static func utteranceBoundaryWithoutTimestampsKeepsBothSentences() {
        var transcript = DictationTranscript()
        transcript.update("Erster Satz.", isUtteranceComplete: true)
        transcript.update("Zweiter")
        transcript.update("Zweiter Satz.", isUtteranceComplete: true)
        transcript.update("Dritter")
        transcript.update("Dritter Satz.")
        expect(transcript.text, "Erster Satz. Zweiter Satz. Dritter Satz.")
    }

    private static func cumulativeResultsAreNotDuplicated() {
        var transcript = DictationTranscript()
        transcript.update("Erster Satz.", audioRange: 0.5..<2.0,
                          isUtteranceComplete: true)
        transcript.update("Erster Satz. Zweiter", audioRange: 0.5..<5.5)
        transcript.update("Erster Satz. Zweiter Satz.", audioRange: 0.5..<6.5,
                          isUtteranceComplete: true)
        transcript.finishRecognition()
        expect(transcript.text, "Erster Satz. Zweiter Satz.")
    }

    private static func repeatedEndpointIsNotDuplicated() {
        var transcript = DictationTranscript()
        transcript.update("Erster Satz.", audioRange: 0.5..<2.0,
                          isUtteranceComplete: true)
        transcript.update("Erster Satz.", audioRange: 0.5..<2.0,
                          isUtteranceComplete: true)
        transcript.finishRecognition()
        transcript.update("Zweiter Satz.")
        expect(transcript.text, "Erster Satz. Zweiter Satz.")
    }

    private static func deliberatelyRepeatedSentenceIsKept() {
        var transcript = DictationTranscript()
        transcript.update("Danke.", audioRange: 0.5..<1.0,
                          isUtteranceComplete: true)
        transcript.update("Danke.", audioRange: 4.0..<4.5)
        expect(transcript.text, "Danke. Danke.")
    }

    private static func retryKeepsTheLastPartialResult() {
        var transcript = DictationTranscript()
        transcript.update("Erster Satz.")
        // Ein Fehler beendet die Anfrage, bevor ein finales Ergebnis kommt.
        transcript.finishRecognition()
        transcript.update("Zweiter", audioRange: 0.2..<0.8)
        transcript.update("Zweiter Satz.", audioRange: 0.2..<1.5)
        expect(transcript.text, "Erster Satz. Zweiter Satz.")
    }

    private static func emptyResultsNeverEraseText() {
        var transcript = DictationTranscript()
        transcript.update("Erster Satz.")
        transcript.update("")
        transcript.update(" \n ", isUtteranceComplete: true)
        transcript.finishRecognition()
        expect(transcript.text, "Erster Satz.")
    }

    private static func repeatedEmptyRestartsDoNotDuplicateText() {
        var transcript = DictationTranscript()
        transcript.update("Erster Satz.")
        for _ in 0..<5 {
            transcript.finishRecognition()
            transcript.update("")
        }
        transcript.update("Zweiter Satz.")
        expect(transcript.text, "Erster Satz. Zweiter Satz.")
    }

    private static func severalRecognitionRequestsAccumulate() {
        var transcript = DictationTranscript()
        for sentence in ["Erster Satz.", "Zweiter Satz.", "Dritter Satz."] {
            transcript.update(sentence, audioRange: 0.5..<2.0,
                              isUtteranceComplete: true)
            transcript.finishRecognition()
        }
        expect(transcript.text, "Erster Satz. Zweiter Satz. Dritter Satz.")
    }

    private static func newRecordingStartsEmpty() {
        var transcript = DictationTranscript()
        transcript.update("Vorige Aufnahme.")
        transcript.finishRecognition()
        transcript = DictationTranscript()
        expect(transcript.text, "")
        transcript.update("Neue Aufnahme.")
        expect(transcript.text, "Neue Aufnahme.")
    }

    private static func repeatedPartialDoesNotForgetAnEndpoint() {
        var transcript = DictationTranscript()
        transcript.update("Erster Satz.", isUtteranceComplete: true)
        transcript.update("Erster Satz.")
        transcript.update("Zweiter Satz.")
        expect(transcript.text, "Erster Satz. Zweiter Satz.")
    }

    private static func cumulativePunctuationChangesAreNotDuplicated() {
        var transcript = DictationTranscript()
        transcript.update("Erster Satz.", isUtteranceComplete: true)
        transcript.update("erster Satz zweiter Satz")
        expect(transcript.text, "erster Satz zweiter Satz")
    }

    private static func lateCorrectionForTheSameAudioReplacesCurrentText() {
        var transcript = DictationTranscript()
        transcript.update("Wir reisen heute.", audioRange: 0.5..<2.0,
                          isUtteranceComplete: true)
        transcript.update("Wir fahren heute.", audioRange: 0.5..<2.0)
        expect(transcript.text, "Wir fahren heute.")
    }

    private static func finalCorrectionAfterAPausePreservesEarlierText() {
        var transcript = DictationTranscript()
        transcript.update("Erster Satz.", audioRange: 0.5..<2.0,
                          isUtteranceComplete: true)
        transcript.update("zweiter Satz", audioRange: 5.0..<6.5)
        transcript.update("Zweiter Satz.", audioRange: 5.0..<6.5,
                          isUtteranceComplete: true)
        transcript.finishRecognition()
        expect(transcript.text, "Erster Satz. Zweiter Satz.")
    }
}
