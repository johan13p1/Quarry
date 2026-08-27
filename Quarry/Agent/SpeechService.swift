import AVFoundation
import AppKit
import Foundation
import Observation
import Speech

/// Eine Freigabe, die das Diktat braucht.
///
/// Welche gerade fehlt, muss die Oberfläche wissen: macOS fragt jede genau
/// einmal, danach führt der einzige Weg über die Systemeinstellungen — und
/// dort ist der falsche Bereich schlimmer als gar keiner. Wer wegen der
/// Spracherkennung unter „Mikrofon“ landet, findet Quarry nicht in der Liste
/// und hält die App für kaputt.
enum SpeechPermission: String, Identifiable {
    case microphone
    case recognition

    var id: String { rawValue }

    var title: String {
        switch self {
        case .microphone: return "Microphone is blocked"
        case .recognition: return "Speech recognition is blocked"
        }
    }

    var explanation: String {
        switch self {
        case .microphone:
            return """
            macOS asks only once. Quarry needs the microphone to hear you — switch \
            it on in System Settings under Privacy & Security › Microphone.
            """
        case .recognition:
            return """
            macOS asks only once. Quarry needs speech recognition to turn the \
            recording into text — switch it on in System Settings under Privacy & \
            Security › Speech Recognition.
            """
        }
    }

    /// Der Bereich der Systemeinstellungen, in dem diese Freigabe steht.
    var settingsURL: URL? {
        let anchor = self == .microphone ? "Privacy_Microphone" : "Privacy_SpeechRecognition"
        return URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)")
    }
}

/// Diktat über die Spracherkennung des Systems. Läuft mit
/// `requiresOnDeviceRecognition` lokal, wo das Modell dafür da ist — kein Netz,
/// keine Kosten.
///
/// Eine Aufnahme besteht aus mehreren Erkennungen hintereinander. Das ist der
/// Kern: Eine einzelne Erkennung endet von sich aus — bei einer Sprechpause und
/// spätestens nach etwa einer Minute. Früher endete damit die ganze Aufnahme.
/// Der Knopf sah weiter aus, als liefe er, aber es hörte niemand mehr zu; wer
/// nach dem Luftholen weitersprach, sprach ins Leere und sagte den Satz danach
/// ein zweites Mal. Genau so entstand der doppelte Text.
@Observable
@MainActor
final class SpeechService {
    var isRecording = false
    var transcript = ""
    var errorMessage: String?
    /// Freigabe, die fehlt und nur noch in den Systemeinstellungen zu holen
    /// ist. `nil` heißt: nichts steht im Weg.
    var missing: SpeechPermission?

    /// Der Motor wird für jede Aufnahme neu gebaut.
    ///
    /// Ein `AVAudioEngine` bindet sich beim ersten Zugriff auf `inputNode` an
    /// ein Eingabegerät und hält daran fest. Angelegt wird er, wenn die App
    /// startet — also bevor irgendjemand das Mikrofon freigegeben hat. Er
    /// merkt sich dann ein Gerät ohne Kanäle und behält es auch, nachdem die
    /// Freigabe längst erteilt ist. Das war der Knopf, der nach dem Erlauben
    /// immer noch nichts tat.
    private var engine: AVAudioEngine?
    private var recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    /// Reicht die Tonpuffer an die gerade laufende Erkennung weiter.
    private let pipe = AudioPipe()

    /// Festgehaltene Äußerungen und der noch korrigierbare Teil dieser Aufnahme.
    private var dictation = DictationTranscript()
    /// Zählt die Erkennungen, auch innerhalb derselben Aufnahme.
    /// Ein Rückruf einer älteren schreibt nichts mehr:
    /// Jeder Rückruf öffnet seinen eigenen Sprung auf den MainActor, und die
    /// kommen nicht zwingend in der Reihenfolge an, in der sie ausgelöst
    /// wurden.
    private var generation = 0
    /// Erkennungen, die nacheinander ohne ein einziges Ergebnis abgebrochen
    /// sind. Eine davon ist Alltag — eine Pause ohne Worte —, drei sind ein
    /// Fehler, den man zeigen muss, statt ewig neu anzusetzen.
    private var failures = 0
    private static let failureLimit = 3

    func toggle() async {
        if isRecording {
            stop()
        } else {
            await start()
        }
    }

    func start() async {
        guard !isRecording else { return }
        errorMessage = nil

        switch await requestPermissions() {
        case .granted:
            break
        case .blocked(let permission):
            // Jeder weitere Druck bietet erneut den Weg in die Einstellungen an.
            missing = permission
            return
        case .unavailable:
            errorMessage = "Speech recognition is not available on this device."
            return
        }

        let language = DictationLanguage.shared.locale
        guard let recognizer = SFSpeechRecognizer(locale: language), recognizer.isAvailable else {
            // Die Sprache gehört in die Meldung. „Nicht verfügbar“ allein
            // schickt einen zum Mikrofon, obwohl dort nichts fehlt.
            errorMessage = "Speech recognition is not available for "
                + "\(DictationLanguage.name(for: language)) right now."
            return
        }
        self.recognizer = recognizer

        // Was von einer vorigen Aufnahme noch läuft, gehört jetzt niemandem mehr.
        generation &+= 1
        task?.cancel()
        task = nil
        request = nil

        let engine = AVAudioEngine()
        self.engine = engine
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)

        // Ohne Kanäle oder ohne Abtastrate gibt es kein Gerät, das sich
        // anzapfen liesse. `installTap` bricht daran mit einer Ausnahme ab —
        // das ist ein Absturz, kein Fehler, den man noch anzeigen könnte.
        guard format.channelCount > 0, format.sampleRate > 0 else {
            errorMessage = "No usable audio input — the system reports "
                + "\(Int(format.sampleRate)) Hz and \(format.channelCount) channels. "
                + "Check the input device in System Settings › Sound."
            cleanup()
            return
        }

        // Der Tap wird einmal gesetzt und bleibt. Ihn zwischen zwei
        // Erkennungen ab- und wieder anzubauen kostet genau die Silben, die
        // dazwischen gesprochen werden — deshalb wechselt darunter nur die
        // Anfrage, an die er weiterreicht.
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [pipe] buffer, _ in
            pipe.append(buffer)
        }

        engine.prepare()
        do {
            try engine.start()
        } catch {
            errorMessage = "Could not start audio: \(error.localizedDescription)"
            cleanup()
            return
        }

        dictation = DictationTranscript()
        transcript = ""
        failures = 0
        isRecording = true
        listen()
    }

    func stop() {
        guard isRecording else { return }
        isRecording = false
        // Das Band abschliessen, aber die Erkennung nicht abschneiden: Ihr
        // letztes Ergebnis trägt Satzzeichen und Grossschreibung, die den
        // Teilergebnissen noch fehlen. Aufgeräumt wird, wenn es da ist.
        request?.endAudio()
        stopAudio()
    }

    /// Öffnet den Bereich der Systemeinstellungen, in dem diese Freigabe steht.
    func openSettings(for permission: SpeechPermission) {
        guard let url = permission.settingsURL else { return }
        NSWorkspace.shared.open(url)
    }

    // MARK: - Eine Erkennung nach der anderen

    /// Hängt die nächste Erkennung an die laufende Aufnahme.
    private func listen() {
        guard isRecording, let recognizer else { return }

        // Auch ein später Fehler oder ein zweites finales Ergebnis der
        // vorherigen Anfrage darf die neue nicht ersetzen oder neu starten.
        generation &+= 1

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        // Offline, wo das System die Sprache lokal kann — sonst über den
        // Dienst. Darauf zu bestehen, wo das Modell fehlt, lässt die Erkennung
        // scheitern, ohne dass die Aufnahme selbst etwas dafür könnte.
        request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
        self.request = request
        pipe.use(request)

        let generation = self.generation
        task?.cancel()
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            Task { @MainActor [weak self] in
                guard let self, generation == self.generation else { return }
                self.receive(result: result, error: error)
            }
        }
    }

    private func receive(result: SFSpeechRecognitionResult?, error: Error?) {
        if let result {
            let best = result.bestTranscription
            if !best.formattedString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                failures = 0
            }
            let start = best.segments.first?.timestamp ?? 0
            let end = best.segments.last.map { $0.timestamp + $0.duration } ?? start
            dictation.update(
                best.formattedString,
                audioRange: end > start ? start..<end : nil,
                isUtteranceComplete: result.isFinal
                    || (result.speechRecognitionMetadata?.speechDuration ?? 0) > 0)
            transcript = dictation.text
        }

        if result?.isFinal == true {
            finishRecognition()
            // Nach dem eigenen Stoppen ist das hier das Schlusswort.
            if isRecording {
                listen()
            } else {
                settle()
            }
            return
        }

        guard let error else { return }
        // Vor dem erneuten Zuhören den letzten Teiltext retten. Auf ein
        // `isFinal` zu warten verliert ihn gerade bei pausenbedingten Abbrüchen.
        finishRecognition()
        guard isRecording else {
            // Nach `stop()` meldet die Erkennung ihren Abbruch. Der ist keiner.
            settle()
            return
        }

        failures += 1
        guard failures >= Self.failureLimit else {
            // Eine Pause ohne Worte lässt die Erkennung aufgeben. Das ist kein
            // Grund, die Aufnahme zu beenden — nur einer, neu anzusetzen.
            listen()
            return
        }
        errorMessage = "Speech recognition stopped: \(error.localizedDescription)"
        stop()
        settle()
    }

    private func finishRecognition() {
        dictation.finishRecognition()
        transcript = dictation.text
    }

    // MARK: - Abbauen

    /// Hält Mikrofon und Tap an. Die Erkennung läuft weiter, bis ihr letztes
    /// Ergebnis da ist.
    private func stopAudio() {
        if let engine {
            if engine.isRunning { engine.stop() }
            engine.inputNode.removeTap(onBus: 0)
        }
        engine = nil
        pipe.use(nil)
    }

    /// Räumt weg, was nach dem letzten Ergebnis übrig ist.
    private func settle() {
        generation &+= 1
        task = nil
        request = nil
    }

    /// Bricht alles ab — für Fehler, bei denen die Aufnahme nie zustande kam.
    private func cleanup() {
        stopAudio()
        task?.cancel()
        settle()
    }

    // MARK: - Freigaben

    /// Holt beide Freigaben, die das Diktat braucht — und zwar jede für sich.
    ///
    /// Die erste Fassung brach nach einer abgelehnten Spracherkennung ab und
    /// kam beim Mikrofon nie an. Damit hat Quarry das Mikrofon kein einziges
    /// Mal angefragt, und was nie angefragt hat, führen die Systemeinstellungen
    /// auch nicht unter „Mikrofon“ auf: Der Eintrag fehlte dort schlicht, und
    /// es gab keinen Weg, ihn anzulegen — die Meldung schickte einen trotzdem
    /// genau dorthin.
    ///
    /// Das Mikrofon kommt zuerst, weil es die Freigabe ist, nach der gesucht
    /// wird, wenn ein Diktat nicht anspringt.
    private func requestPermissions() async -> PermissionOutcome {
        let microphone = await Self.requestMicrophone()
        let recognition = await Self.requestRecognition()

        if microphone == .unavailable || recognition == .unavailable { return .unavailable }
        if microphone == .denied { return .blocked(.microphone) }
        if recognition == .denied { return .blocked(.recognition) }
        return .granted
    }

    /// Fragt nur, wenn noch nie gefragt wurde. Nach einer Ablehnung liefert
    /// das System die Antwort sofort zurück, ohne einen Dialog zu zeigen.
    private nonisolated static func requestMicrophone() async -> Access {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            return .granted
        case .notDetermined:
            return await AVCaptureDevice.requestAccess(for: .audio) ? .granted : .denied
        case .denied:
            return .denied
        case .restricted:
            return .unavailable
        @unknown default:
            return .unavailable
        }
    }

    private nonisolated static func requestRecognition() async -> Access {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized:
            return .granted
        case .notDetermined:
            return await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { status in
                    continuation.resume(returning: status == .authorized ? Access.granted : .denied)
                }
            }
        case .denied:
            return .denied
        case .restricted:
            return .unavailable
        @unknown default:
            return .unavailable
        }
    }
}

/// Die Weiche zwischen Tonabgriff und Erkennung.
///
/// Der Abgriff läuft auf einem Audio-Thread und darf dort weder auf den
/// MainActor greifen noch warten. Er kennt deshalb nur diese Weiche, und
/// gewechselt wird darunter.
private final class AudioPipe: @unchecked Sendable {
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?

    func use(_ request: SFSpeechAudioBufferRecognitionRequest?) {
        lock.lock()
        defer { lock.unlock() }
        self.request = request
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        lock.lock()
        defer { lock.unlock() }
        request?.append(buffer)
    }
}

/// Stand einer einzelnen Freigabe. Steht ausserhalb der Klasse, damit der Wert
/// aus dem Abschluss der Spracherkennung heraus die Actor-Grenze passieren darf.
private enum Access: Sendable {
    case granted
    case denied
    case unavailable
}

/// Ergebnis der Prüfung beider Freigaben.
private enum PermissionOutcome: Sendable {
    case granted
    case blocked(SpeechPermission)
    case unavailable
}
