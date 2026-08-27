import Foundation
import Observation

/// Quarrys Sicht auf ein laufendes OpenClaw.
///
/// Der Hub hält den Zustand, den die Oberfläche zeigt, und übersetzt zwischen
/// ihr und dem Gateway. Die Arbeitsteilung ist bewusst schmal: OpenClaw führt
/// den Agenten, wählt Werkzeuge, verwaltet Skills und Kanäle — Quarry schickt
/// hinein, was der Nutzer tippt, und zeichnet, was zurückkommt. Deshalb steht
/// hier keine Agentenschleife: die gibt es drüben schon.
@Observable
@MainActor
final class OpenClawHub {

    enum ThinkingStrength: String, CaseIterable, Identifiable, Codable {
        case off, minimal, low, medium, high, xhigh, max, ultra
        var id: String { rawValue }
        var label: String {
            switch self {
            case .off: return "Off"
            case .minimal: return "Quick"
            case .low: return "Light"
            case .medium: return "Code"
            case .high: return "High"
            case .xhigh: return "Extra High"
            case .max: return "Max"
            case .ultra: return "UltraCode"
            }
        }
    }

    struct LocalProject: Identifiable, Codable, Hashable {
        var id = UUID()
        var name: String
        var sessionKeys: [String] = []
        var isExpanded = true
    }

    enum Status: Equatable {
        case offline
        case connecting
        case online
        case failed(String)

        var isOnline: Bool { self == .online }

        var label: String {
            switch self {
            case .offline: return "Not connected"
            case .connecting: return "Connecting …"
            case .online: return "Connected"
            case .failed: return "Connection failed"
            }
        }
    }

    // MARK: - Zustand

    private(set) var status: Status = .offline
    /// Die Leitung ist weg, aber nicht aufgegeben: Quarry baut sie gerade
    /// wieder auf und behält solange Liste, Auswahl und Verlauf. Die
    /// Oberfläche zeigt in diesem Zustand weiter den Chat statt der
    /// Verbindungsseite — ein Abriss von zwei Sekunden soll den Nutzer nicht
    /// aus seinem Gespräch werfen.
    private(set) var isRecovering = false
    private(set) var serverVersion: String?
    private(set) var config: OpenClawConfig?
    private(set) var isStartingGateway = false

    private(set) var sessions: [OpenClawSession] = []
    /// Die fokussierte Sitzung. Weitere Spalten dürfen trotzdem OpenClaw zeigen.
    private(set) var selectedKey: String?
    var messages: [ChatMessage] { selectedKey.map { messages(for: $0) } ?? [] }
    /// Kontextstand und Verbrauch der offenen Sitzung, aus ihrem Verlauf
    /// gerechnet. Steht neben `messages`, weil beides aus derselben Antwort
    /// kommt und zusammen aktuell bleiben muss.
    var contextUsage: OpenClawContextUsage {
        selectedKey.map { contextUsage(for: $0) } ?? OpenClawContextUsage()
    }
    private struct History {
        var messages: [ChatMessage] = []
        var usage = OpenClawContextUsage()
    }
    private var histories: [String: History] = [:]
    private var historyGenerations: [String: Int] = [:]
    @ObservationIgnored private var chatSessions: [String: OpenClawChatSession] = [:]

    func chatSession(_ key: String) -> OpenClawChatSession {
        if let session = chatSessions[key] { return session }
        let session = OpenClawChatSession(hub: self, key: key)
        chatSessions[key] = session
        return session
    }

    func messages(for key: String) -> [ChatMessage] { histories[key]?.messages ?? [] }
    func contextUsage(for key: String) -> OpenClawContextUsage {
        histories[key]?.usage ?? OpenClawContextUsage()
    }

    /// Was gerade läuft — je Sitzung, nicht nur für die offene.
    ///
    /// Vorher hing das an einer einzigen Fahne für den offenen Chat. Wer
    /// mitten im Zug den Chat wechselte und zurückkam, sah einen Client, der
    /// untätig aussah, während drüben weitergearbeitet wurde; der laufende
    /// Text war ebenfalls weg. Der Lauf gehört zur Sitzung, nicht zur
    /// Ansicht — also steht er auch dort.
    private struct RunState {
        var startedAt: Date
        var text: String = ""
        /// Der letzte bekannte Kontext-/Verbrauchsstand, als der Zug begann.
        /// Das Gateway liefert diese Werte als Momentaufnahme; Quarry hält
        /// den daraus gebildeten Fortschritt deshalb monotonic fest, damit
        /// der Zähler beim Kompaktieren nicht rückwärts springt.
        var tokensAtStart: Int?
        var reportedTokens = 0
        /// Werkzeuge dieses Zuges, laufende wie fertige.
        var calls: [ToolCall] = []
    }
    private var runs: [String: RunState] = [:]
    /// Der fertige Text eines gerade beendeten Zuges — bis der nachgeladene
    /// Verlauf ihn in seiner endgültigen Form trägt. Ohne diese Übergabe
    /// verschwand die eben gelesene Antwort für einen Augenblick vollständig
    /// und kam dann wieder: ein Blinzeln nach jeder einzelnen Antwort.
    private var settledText: [String: String] = [:]
    /// Fragt die Sitzungszahlen nach, solange irgendwo ein Zug läuft.
    private var runTicker: Task<Void, Never>?

    /// Läuft in der offenen Sitzung gerade etwas?
    var isRunning: Bool { selectedKey.flatMap { runs[$0] } != nil }
    var runStartedAt: Date? { runStartedAt(for: selectedKey) }

    func runStartedAt(for key: String?) -> Date? { key.flatMap { runs[$0]?.startedAt } }
    var streamingText: String { streamingText(for: selectedKey) }

    func streamingText(for key: String?) -> String {
        guard let key = key else { return "" }
        return runs[key]?.text ?? settledText[key] ?? ""
    }

    /// Für die Seitenleiste: arbeitet dieser Chat gerade?
    func isRunning(_ key: String) -> Bool { runs[key] != nil }

    /// Was der Agent im offenen Chat gerade tut und schon getan hat.
    var runCalls: [ToolCall] { runCalls(for: selectedKey) }

    func runCalls(for key: String?) -> [ToolCall] { key.flatMap { runs[$0]?.calls } ?? [] }

    /// Was über das Gateway insgesamt verbraucht wurde.
    ///
    /// Quarry zählt hier nichts selbst mit — anders als beim lokalen Agenten,
    /// wo jeder Zug in die eigene Ablage wandert. Die Zahlen stehen in den
    /// Sitzungen des Gateways, und dort stehen sie auch für Züge, die nie
    /// durch Quarry liefen: über Telegram, über die Weboberfläche, über den
    /// Wecker um vier Uhr morgens. Das ist der Sinn der Anzeige — sie zeigt,
    /// was das OpenClaw insgesamt verbraucht, nicht nur der eigene Anteil.
    struct UsageTotals {
        var sessions = 0
        var inputTokens = 0
        var outputTokens = 0
        var totalTokens = 0
    }

    var usageTotals: UsageTotals {
        var totals = UsageTotals()
        for session in sessions {
            let input = session.inputTokens ?? 0
            let output = session.outputTokens ?? 0
            let total = session.totalTokens ?? (input + output)
            // Sitzungen ohne jede Zahl sind Platzhalter oder unbenutzt. Sie
            // mitzuzählen hiesse, die Zahl der Sitzungen aufzublasen.
            guard total > 0 || input > 0 || output > 0 else { continue }
            totals.sessions += 1
            totals.inputTokens += input
            totals.outputTokens += output
            totals.totalTokens += total
        }
        return totals
    }

    /// Der während dieses Zuges zuletzt vom Gateway gemeldete Tokenfortschritt.
    /// OpenClaw liefert hier Momentaufnahmen statt Token-Deltas für jeden
    /// Stream-Chunks; `reconcileRunTokens()` macht die Anzeige trotzdem
    /// sichtbar und aufsteigend.
    var runTokens: Int { runTokens(for: selectedKey) }

    func runTokens(for key: String?) -> Int {
        key.flatMap { runs[$0]?.reportedTokens } ?? 0
    }

    /// `totalTokensFresh == false` heißt: Das Gateway kennt nur einen älteren
    /// Stand. Das Präfix in der Ansicht verhindert einen falschen Eindruck
    /// von Cent-genauer Abrechnung.
    var runTokensAreEstimated: Bool { runTokensAreEstimated(for: selectedKey) }

    func runTokensAreEstimated(for key: String?) -> Bool {
        guard let key = key, let run = runs[key] else { return false }
        guard let session = sessions.first(where: { $0.key == key }) else { return true }
        return run.tokensAtStart == nil || session.totalTokensFresh != true
    }

    private(set) var agentID = "main"
    private(set) var models: [OpenClawModel] = []
    private(set) var isRefreshingModels = false
    private(set) var primaryModel: String?
    private(set) var defaultThinkingLevels: [ThinkingStrength] = []
    private(set) var defaultThinkingStrength: ThinkingStrength?
    /// Das Kontextfenster, das `sessions.list` als Vorgabe mitschickt. Eine
    /// Sitzung, die das Gateway noch nicht kennt, meldet keines eigenes.
    private(set) var defaultContextTokens: Int?
    var thinkingStrength: ThinkingStrength = .high { didSet { saveViewState() } }

    /// Hier gewählte Stufen, die das Gateway noch nicht führt.
    ///
    /// Ein neuer Chat besteht erst als Schlüssel; angelegt wird die Sitzung
    /// drüben mit der ersten Nachricht. Bis dahin gibt es nichts zu patchen —
    /// und der nächste Abgleich würde die Wahl mit dem Standard des Gateways
    /// überschreiben. Sie steht deshalb hier, bis das Gateway sie selbst meldet.
    private var localThinking: [String: ThinkingStrength] = [:]
    /// Schlüssel, für die gerade ein Patch unterwegs ist. Ohne das schickt
    /// jeder Abgleich, der währenddessen läuft, denselben Patch noch einmal.
    private var patchingThinking: Set<String> = []

    /// Eine Modellwahl für eine ganz neue Quarry-Sitzung. Sie wird erst beim
    /// ersten Versand materialisiert, damit bloßes Umschalten keine leere
    /// Gateway-Sitzung erzeugt.
    private enum ModelSelection: Equatable {
        case gatewayDefault
        case model(String)

        var modelID: String? {
            guard case .model(let id) = self else { return nil }
            return id
        }
    }
    private var localModelSelections: [String: ModelSelection] = [:]
    private var patchingModels: Set<String> = []

    /// OpenClaw meldet die zulässigen Stufen für Modell und Runtime. Eine
    /// statische Liste wäre falsch: etwa `ultra` gibt es nicht überall.
    var availableThinkingStrengths: [ThinkingStrength] { availableThinkingStrengths(for: selectedKey) }

    func availableThinkingStrengths(for key: String?) -> [ThinkingStrength] {
        let sessionLevels = key
            .flatMap { key in sessions.first { $0.key == key } }
            .map(\.thinkingLevels) ?? []
        let resolved = sessionLevels.compactMap { ThinkingStrength(rawValue: $0.id) }
        if !resolved.isEmpty { return resolved }
        if !defaultThinkingLevels.isEmpty { return defaultThinkingLevels }
        return ThinkingStrength.allCases
    }

    /// Tatsächlich für den offenen Chat aktive Stufe. Eine explizite
    /// Sitzungsstufe gewinnt vor dem Gateway-Standard und der lokalen Vorgabe.
    var activeThinkingStrength: ThinkingStrength { activeThinkingStrength(for: selectedKey) }

    func activeThinkingStrength(for key: String?) -> ThinkingStrength {
        let session = key.flatMap { key in sessions.first { $0.key == key } }

        // Was am Gateway ausdrücklich gesetzt ist, gilt: Dort kann auch ein
        // anderer Kanal die Stufe verstellt haben.
        if let raw = session?.thinkingLevel,
           let strength = ThinkingStrength(rawValue: raw),
           availableThinkingStrengths(for: key).contains(strength) {
            return strength
        }
        // Dann, was hier gewählt wurde und drüben noch nicht angekommen ist.
        // Ohne diesen Schritt gewinnt gleich der Standard des Gateways, und
        // die eben eingestellte Stufe springt beim ersten Abgleich zurück.
        if let key = key, let pending = localThinking[key],
           availableThinkingStrengths(for: key).contains(pending) {
            return pending
        }
        if let raw = session?.thinkingDefault,
           let strength = ThinkingStrength(rawValue: raw),
           availableThinkingStrengths(for: key).contains(strength) {
            return strength
        }
        if availableThinkingStrengths(for: key).contains(thinkingStrength) { return thinkingStrength }
        if let defaultThinkingStrength,
           availableThinkingStrengths(for: key).contains(defaultThinkingStrength) {
            return defaultThinkingStrength
        }
        return availableThinkingStrengths(for: key).first ?? thinkingStrength
    }

    private var selectedSession: OpenClawSession? { session(for: selectedKey) }

    private func session(for key: String?) -> OpenClawSession? {
        key.flatMap { key in sessions.first { $0.key == key } }
    }

    /// Das für diesen Chat ausgewählte Modell. Solange ein neuer Chat noch
    /// nicht im Gateway angelegt ist, gewinnt die Wahl im Composer.
    var activeModelReference: String? { activeModelReference(for: selectedKey) }

    func activeModelReference(for key: String?) -> String? {
        if let key = key, let local = localModelSelections[key] {
            return local.modelID ?? primaryModel
        }
        return session(for: key)?.modelReference ?? primaryModel
    }

    var activeModel: OpenClawModel? { activeModel(for: selectedKey) }

    func activeModel(for key: String?) -> OpenClawModel? {
        models.first { $0.matches(reference: activeModelReference(for: key)) }
    }

    var activeModelLabel: String { activeModelLabel(for: selectedKey) }

    func activeModelLabel(for key: String?) -> String {
        activeModel(for: key)?.label ?? activeModelReference(for: key) ?? "OpenClaw agent"
    }

    var isUsingGatewayDefaultModel: Bool { isUsingGatewayDefaultModel(for: selectedKey) }

    func isUsingGatewayDefaultModel(for key: String?) -> Bool {
        guard let key = key else { return true }
        if let local = localModelSelections[key] {
            if case .gatewayDefault = local { return true }
            return false
        }
        guard let active = activeModelReference(for: key), let primaryModel else { return true }
        return OpenClawModelReference.matches(active, primaryModel)
    }

    func isActiveModel(_ model: OpenClawModel, for key: String? = nil) -> Bool {
        model.matches(reference: activeModelReference(for: key ?? selectedKey))
    }

    var isModelSwitching: Bool { isModelSwitching(for: selectedKey) }

    func isModelSwitching(for key: String?) -> Bool {
        key.map { patchingModels.contains($0) || sendingKeys.contains($0) } ?? false
    }

    /// Das Kontextfenster der offenen Sitzung.
    ///
    /// Fällt auf die Vorgabe des Gateways zurück: Vorher stand in einem neuen
    /// Chat „Not reported“, obwohl das Fenster längst feststeht — es hatte nur
    /// noch niemand danach gefragt.
    var activeContextTokens: Int? { activeContextTokens(for: selectedKey) }

    func activeContextTokens(for key: String?) -> Int? {
        session(for: key)?.contextTokens ?? activeModel(for: key)?.contextTokens ?? defaultContextTokens
    }

    var thinkingStrengthIndex: Int {
        availableThinkingStrengths.firstIndex(of: activeThinkingStrength) ?? 0
    }
    var localProjects: [LocalProject] = [] { didSet { saveViewState() } }

    /// Store und was davon schon hier liegt.
    private(set) var storeResults: [ClawHubSkill] = []
    private(set) var installedSkills: [InstalledSkill] = []
    private(set) var isSearching = false
    private(set) var installing: Set<String> = []
    private(set) var storeNotice: String?
    /// Zeigt die Liste gerade die Bestenliste oder ein Suchergebnis? Danach
    /// richtet sich die Überschrift über den Zeilen.
    private(set) var showsTopSkills = true

    var lastError: String?

    private let client = GatewayClient()
    /// Chats, die Quarry angelegt hat, die drüben aber noch nicht existieren.
    /// Eine Sitzung entsteht im Gateway erst mit der ersten Nachricht — ohne
    /// diese Merkliste fiele ein frisch angelegter Chat beim nächsten
    /// Auffrischen aus der Leiste, weil `sessions.list` ihn nicht kennt.
    private var pendingKeys: Set<String> = []
    private var pump: Task<Void, Never>?
    private var historyReloads: [String: Task<Void, Never>] = [:]
    private var sendingKeys: Set<String> = []
    private var sessionsRefresh: Task<Void, Never>?
    /// Alle sichtbaren Spalten bleiben abonniert; Fokuswechsel hängen die
    /// anderen nicht mehr ab. Ein einzelner Abgleich serialisiert Änderungen.
    private var visibleMessageKeys: Set<String> = []
    private var subscribedMessageKeys: Set<String> = []
    private var isSyncingSubscription = false
    private var desiredMessageKeys: Set<String> {
        visibleMessageKeys.union(selectedKey.map { [$0] } ?? [])
    }
    /// Alle Verbindungsversuche sind generationengebunden. So dürfen ein
    /// zweites Fenster oder ein alter Retry keine neuere Statuslage mehr
    /// überschreiben.
    private var connectionAttemptGeneration = 0
    private var retryGeneration = 0
    private var isReconnecting = false
    private var lastConnectionShouldRetry = true
    private var suggestedRetryDelay: Duration?

    /// Namen der eigenen Sitzungen. OpenClaw kennt keinen Titel für eine
    /// Sitzung, die noch keine Nachricht hat — den führt Quarry selbst.
    private var ownTitles: [String: String] {
        didSet { Persistence.save(ownTitles, to: Self.titlesFile) }
    }
    private static let titlesFile = "openclaw-titles.json"
    private static let topCacheFile = "clawhub-top.json"
    private static let viewStateFile = "openclaw-view-state.json"
    private struct ViewState: Codable {
        var thinkingStrength: ThinkingStrength = .high
        var projects: [LocalProject] = []
    }

    init() {
        ownTitles = Persistence.load([String: String].self, from: Self.titlesFile) ?? [:]
        // Die Bestenliste vom letzten Mal, damit der Store beim Öffnen sofort
        // etwas zeigt. Sie wird danach im Hintergrund erneuert.
        storeResults = Persistence.load([ClawHubSkill].self, from: Self.topCacheFile) ?? []
        let view = Persistence.load(ViewState.self, from: Self.viewStateFile) ?? ViewState()
        thinkingStrength = view.thinkingStrength
        localProjects = view.projects
    }

    private func saveViewState() {
        Persistence.save(ViewState(
            thinkingStrength: thinkingStrength,
            projects: localProjects), to: Self.viewStateFile)
    }

    func newLocalProject(name: String = "New Project") -> LocalProject {
        let project = LocalProject(name: name)
        localProjects.append(project)
        return project
    }

    func renameLocalProject(_ id: UUID, to name: String) {
        guard let index = localProjects.firstIndex(where: { $0.id == id }) else { return }
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        localProjects[index].name = clean
    }

    /// Löscht nur den Ordner. Die Chats darin bleiben — sie liegen beim
    /// Gateway, nicht im Projekt, und tauchen danach wieder lose auf.
    func deleteLocalProject(_ id: UUID) {
        localProjects.removeAll { $0.id == id }
    }

    func toggleLocalProject(_ id: UUID) {
        guard let index = localProjects.firstIndex(where: { $0.id == id }) else { return }
        localProjects[index].isExpanded.toggle()
    }

    func moveSession(_ key: String, to projectID: UUID?) {
        for index in localProjects.indices { localProjects[index].sessionKeys.removeAll { $0 == key } }
        if let projectID, let index = localProjects.firstIndex(where: { $0.id == projectID }) {
            localProjects[index].sessionKeys.append(key)
        }
    }

    func projectID(for key: String) -> UUID? {
        localProjects.first { $0.sessionKeys.contains(key) }?.id
    }

    // MARK: - Verbindung

    /// Ob überhaupt ein OpenClaw auf diesem Rechner eingerichtet ist. Danach
    /// richtet sich, ob die Leiste den Bereich zeigt.
    var isConfigured: Bool { OpenClawConfig.resolve() != nil }

    /// Der Bereich ist abgeschaltet. Dann wird weder verbunden noch nach einem
    /// Abbruch wiederaufgebaut.
    ///
    /// Der Schalter dafür steht in den Einstellungen; hier steht nur sein
    /// Ergebnis. Ohne diese Sperre käme ein spät eintreffender Leitungsabbruch
    /// über `scheduleReconnect()` zurück und baute im Hintergrund eine
    /// Verbindung auf, die niemand mehr sehen kann.
    var isSuspended = false

    /// Die Adresse der OpenClaw-Weboberfläche zum eingestellten Gateway.
    ///
    /// Sie hängt nicht an der Leitung: Wer nachsehen will, warum drüben nichts
    /// antwortet, braucht den Verweis gerade dann, wenn Quarry nicht verbunden
    /// ist. `config` steht erst nach dem ersten Versuch, deshalb der Rückgriff
    /// auf die Konfiguration selbst.
    var dashboardURL: URL? { (config ?? OpenClawConfig.resolve())?.dashboardURL }

    /// Einen Prozess kann Quarry nur für das lokal gefundene Gateway starten.
    /// Bei einer von Hand eingetragenen Gegenstelle würde der Knopf sonst den
    /// falschen Rechner starten und sich danach weiterhin remote verbinden.
    var canStartLocalGateway: Bool { OpenClawConfig.resolve()?.discovered == true }

    var isConnectionBusy: Bool {
        status == .connecting || isStartingGateway || isReconnecting
    }

    var statusLabel: String {
        if isStartingGateway { return "Starting OpenClaw …" }
        if isReconnecting { return "Connecting …" }
        return status.label
    }

    func connect() async {
        guard status != .connecting, status != .online else { return }
        guard let config = OpenClawConfig.resolve() else {
            lastConnectionShouldRetry = false
            status = .failed(GatewayError.noGatewayFound.localizedDescription)
            return
        }

        connectionAttemptGeneration &+= 1
        let attempt = connectionAttemptGeneration
        self.config = config
        lastConnectionShouldRetry = true
        suggestedRetryDelay = nil
        status = .connecting
        startPump()

        do {
            try await client.connect(to: config)
            let version = await client.serverVersion
            guard attempt == connectionAttemptGeneration else { return }
            serverVersion = version
            status = .online
            isRecovering = false
            await loadWorkspace()
        } catch {
            guard attempt == connectionAttemptGeneration else { return }
            if let gatewayError = error as? GatewayError {
                lastConnectionShouldRetry = gatewayError.shouldRetryConnection
                suggestedRetryDelay = gatewayError.suggestedRetryDelay
            } else {
                // Transportfehler wie ECONNREFUSED sind üblicherweise genau
                // das kurze Zeitfenster, in dem launchd noch hochfährt.
                lastConnectionShouldRetry = true
                suggestedRetryDelay = nil
            }
            if !lastConnectionShouldRetry { isRecovering = false }
            status = .failed(error.localizedDescription)
        }
    }

    func disconnect() async {
        isRecovering = false
        _ = beginDisconnect()
        await client.disconnect()
    }

    /// Setzt den sichtbaren Zustand vor dem Actor-Hop zurück und gibt die
    /// Generation dieser konkreten Abbauabsicht zurück.
    ///
    /// `keepingSelection` trennt zwei Dinge, die vorher eines waren: Wer von
    /// Hand trennt, will die Leiste leer sehen. Wer nur neu verbindet, wollte
    /// nie seinen offenen Chat verlieren — und genau das geschah, weil beide
    /// Wege durch dieselbe Abrissbirne liefen.
    private func beginDisconnect(keepingSelection: Bool = false) -> Int {
        retryGeneration &+= 1
        connectionAttemptGeneration &+= 1
        let generation = connectionAttemptGeneration
        status = .offline
        if !keepingSelection {
            sessions = []
            selectedKey = nil
        }
        subscribedMessageKeys.removeAll()
        runs.removeAll()
        stopRunTicker()
        for reload in historyReloads.values { reload.cancel() }
        historyReloads.removeAll()
        // Der Event-Pump bleibt absichtlich bestehen. Das zugrunde liegende
        // AsyncStream ist einmalig; würde sein Consumer bei jedem Reconnect
        // gecancelt, wäre der Stream für alle späteren Leitungen terminiert.
        return generation
    }

    /// Nach einem Abbruch von Hand erneut versuchen.
    func reconnect() async {
        guard !isReconnecting,
              !isStartingGateway,
              status != .connecting
        else { return }
        isReconnecting = true
        defer { isReconnecting = false }
        let hasVisibleSessions = !desiredMessageKeys.isEmpty
        if hasVisibleSessions { isRecovering = true }
        let generation = beginDisconnect(keepingSelection: hasVisibleSessions)
        await client.disconnect()
        guard generation == connectionAttemptGeneration,
              !isStartingGateway
        else {
            isRecovering = false
            return
        }
        await connect()
        // Ein Versuch von Hand hat keine Kette hinter sich: Scheitert er,
        // ist die Ansicht wieder ehrlich offline.
        if !status.isOnline { isRecovering = false }
    }

    /// Beim App-Start kann launchd den Dienst bereits geladen haben, während
    /// OpenClaw seine Sidecars noch vorbereitet. Ein einzelner Versuch würde
    /// dann dauerhaft als Fehler stehen bleiben.
    func connectWithRetry() async {
        guard !isSuspended,
              !isReconnecting,
              !isStartingGateway,
              status != .connecting,
              !status.isOnline
        else { return }
        retryGeneration &+= 1
        let retry = retryGeneration
        await retryConnection(afterFailures: [
            .milliseconds(300),
            .milliseconds(700),
            .seconds(1),
            .seconds(2),
            .seconds(3),
            .seconds(4),
        ], generation: retry)
    }

    /// Fährt den lokalen launchd-Dienst über die OpenClaw-CLI hoch und nimmt
    /// danach die Leitung auf.
    func startGateway() async {
        guard canStartLocalGateway,
              status != .connecting,
              !status.isOnline,
              !isReconnecting,
              !isStartingGateway
        else { return }
        retryGeneration &+= 1
        let retry = retryGeneration
        isStartingGateway = true
        lastError = nil
        defer { isStartingGateway = false }

        do {
            // `gateway start` bedeutet in aktuellen OpenClaw-Versionen auch
            // für einen laufenden Dienst einen Restart. Bei gesundem Service
            // genügt ein erneuter Handshake — ohne Prozessunterbrechung.
            if try await !LocalGatewayLauncher.isRunning() {
                try await LocalGatewayLauncher.start()
            }
        } catch is CancellationError {
            return
        } catch {
            status = .failed(error.localizedDescription)
            return
        }

        await retryConnection(afterFailures: [
            .milliseconds(200),
            .milliseconds(500),
            .seconds(1),
            .seconds(2),
            .seconds(3),
            .seconds(4),
        ], generation: retry, allowDuringGatewayStart: true)
    }

    private func retryConnection(
        afterFailures delays: [Duration],
        generation: Int,
        allowDuringGatewayStart: Bool = false
    ) async {
        guard generation == retryGeneration else { return }
        guard allowDuringGatewayStart || !isStartingGateway else { return }
        if !status.isOnline { await connect() }
        for fallbackDelay in delays where !status.isOnline {
            guard generation == retryGeneration,
                  lastConnectionShouldRetry
            else { return }
            let delay = suggestedRetryDelay.map { max(fallbackDelay, $0) }
                ?? fallbackDelay
            do {
                try await Task.sleep(for: delay)
            } catch {
                return
            }
            guard generation == retryGeneration else { return }
            guard allowDuringGatewayStart || !isStartingGateway else { return }
            guard !status.isOnline else { return }
            // Ein manueller Versuch, der gerade läuft, gehört nicht abgebaut.
            // Nach dessen Ergebnis kann ein späterer Schleifendurchlauf noch
            // einmal verbinden.
            if status != .connecting { await connect() }
        }
        // Die Kette ist durch. Bleibt es dabei, ist es kein Wiederaufbau
        // mehr, sondern ein Ausfall — und die Oberfläche darf das sagen.
        if !status.isOnline, generation == retryGeneration { isRecovering = false }
    }

    private func loadWorkspace() async {
        await refreshAgent()
        // `sessions.list` ist nur eine Momentaufnahme. Mit diesem Abo werden
        // neue oder geänderte Chats auch nach einem App-Neustart zuverlässig
        // in die Leiste übernommen.
        _ = try? await client.call("sessions.subscribe")
        await refreshSessions()
        await restoreOpenSession()
        await refreshSkills()
    }

    /// Eine neue Leitung führt keine Abos der alten. Was offen ist, gehört
    /// deshalb erneut angemeldet und nachgeladen — sonst bleibt der sichtbare
    /// Chat nach einem Abriss stumm: keine Deltas, keine Werkzeugzeilen,
    /// nichts, bis jemand zufällig den Chat wechselt und zurückkommt.
    private func restoreOpenSession() async {
        subscribedMessageKeys.removeAll()
        await syncMessageSubscription()
        for key in desiredMessageKeys { await loadHistory(for: key) }
    }

    private func refreshAgent() async {
        guard let payload = try? await client.call("agents.list") else { return }
        agentID = payload["defaultId"]?.stringValue ?? "main"
        if let agents = payload["agents"]?.arrayValue,
           let mine = agents.first(where: { $0["id"]?.stringValue == agentID }) {
            primaryModel = mine["model"]?["primary"]?.stringValue
        }
        await refreshModels()
    }

    /// Fragt den Gateway nach dem aktuell für diesen Anbieter und diese
    /// Installation freigegebenen Katalog. Quarry führt bewusst keine
    /// geratenen Modellnamen: Der Gateway besitzt die Provider-Konfiguration
    /// und ist damit die einzige verlässliche Quelle.
    func refreshModels() async {
        guard status.isOnline, !isRefreshingModels else { return }
        isRefreshingModels = true
        defer { isRefreshingModels = false }

        do {
            let list = try await client.call(
                "models.list", .object(["view": .string("configured")]))
            models = (list["models"]?.arrayValue ?? [])
                .compactMap(OpenClawModel.init(raw:))
                .filter(\.isAvailable)
        } catch {
            // Den zuletzt bekannten Katalog stehen lassen. Ein kurzer Fehler
            // beim Aufklappen darf nicht alle Optionen aus dem Menü löschen.
            report(error)
        }
    }

    // MARK: - Sitzungen

    func refreshSessions() async {
        guard status.isOnline else { return }
        do {
            let payload = try await client.call("sessions.list")
            let defaults = payload["defaults"]
            defaultThinkingLevels = (defaults?["thinkingLevels"]?.arrayValue ?? [])
                .compactMap(OpenClawThinkingLevel.init(raw:))
                .compactMap { ThinkingStrength(rawValue: $0.id) }
            defaultThinkingStrength = defaults?["thinkingDefault"]?.stringValue
                .flatMap(ThinkingStrength.init(rawValue:))
            defaultContextTokens = defaults?["contextTokens"]?.intValue
            let rows = payload["sessions"]?.arrayValue ?? []
            var live = rows.compactMap(OpenClawSession.init(raw:))
                .map { session in
                    var session = session
                    if let title = ownTitles[session.key] { session.displayName = title }
                    return session
                }

            // Was das Gateway inzwischen kennt, muss nicht mehr vorgehalten
            // werden; der Rest wird wieder eingemischt.
            let known = Set(live.map(\.key))
            pendingKeys.subtract(known)
            for key in pendingKeys {
                live.append(placeholder(for: key))
            }

            sessions = live.sorted { $0.updatedAt > $1.updatedAt }
            reconcileRunTokens()
            reconcileThinking()
        } catch {
            report(error)
        }
    }

    /// Hält den Laufzähler an den jüngsten Gateway-Snapshots fest. Bei einer
    /// Kompaktierung kann der Kontextstand kleiner werden; verbraucht wurden
    /// die vorherigen Token trotzdem, daher darf die Live-Anzeige nicht
    /// zurücklaufen.
    private func reconcileRunTokens() {
        for key in Array(runs.keys) {
            guard var run = runs[key],
                  let session = sessions.first(where: { $0.key == key })
            else { continue }

            let latest = session.totalTokens
                ?? ((session.inputTokens ?? 0) + (session.outputTokens ?? 0))
            guard latest > 0 else { continue }
            let progress = run.tokensAtStart.map { max(0, latest - $0) } ?? latest
            guard progress > run.reportedTokens else { continue }
            run.reportedTokens = progress
            runs[key] = run
        }
    }

    /// Reicht Stufen nach, die hier gewählt wurden, als es drüben noch keine
    /// Sitzung gab — und räumt weg, was das Gateway inzwischen selbst führt.
    private func reconcileThinking() {
        for (key, strength) in localThinking {
            guard let index = sessions.firstIndex(where: { $0.key == key }) else { continue }
            if sessions[index].thinkingLevel == strength.rawValue {
                localThinking[key] = nil
                continue
            }
            // Ohne Sitzungskennung gibt es drüben noch nichts zu ändern.
            guard sessions[index].sessionID != nil, !patchingThinking.contains(key) else { continue }
            sessions[index].thinkingLevel = strength.rawValue
            patchThinking(key: key, strength: strength)
        }
    }

    /// Ändert nicht nur Quarrys nächste Anfrage, sondern die echte
    /// OpenClaw-Sitzung. So stimmen Regler, Gateway und spätere Nachrichten
    /// auch nach einem Neustart überein.
    func setThinkingStrength(_ strength: ThinkingStrength, for requestedKey: String? = nil) {
        let key = requestedKey ?? selectedKey
        guard availableThinkingStrengths(for: key).contains(strength),
              strength != activeThinkingStrength(for: key) else { return }
        guard let key else {
            thinkingStrength = strength
            return
        }
        // Die Wahl gilt ab sofort — auch für die nächste Nachricht, die mit
        // ihrer Stufe hinausgeht, bevor das Gateway die Sitzung überhaupt hat.
        localThinking[key] = strength

        guard let index = sessions.firstIndex(where: { $0.key == key }) else { return }
        sessions[index].thinkingLevel = strength.rawValue
        guard sessions[index].sessionID != nil else { return }
        patchThinking(key: key, strength: strength)
    }

    private func patchThinking(key: String, strength: ThinkingStrength) {
        patchingThinking.insert(key)
        Task { [weak self] in
            guard let self else { return }
            do {
                _ = try await self.client.call("sessions.patch", .object([
                    "key": .string(key),
                    "thinkingLevel": .string(strength.rawValue),
                ]))
            } catch {
                self.report(error, for: key)
            }
            // So oder so nicht noch einmal: Entweder führt das Gateway die
            // Stufe jetzt selbst, oder es hat sie abgelehnt — und dann ändert
            // ein zweiter Versuch daran nichts, ausser dass er wiederkommt.
            self.patchingThinking.remove(key)
            self.localThinking[key] = nil
            await self.refreshSessions()
        }
    }

    // MARK: - Modellwahl

    /// Setzt das Modell für genau den geöffneten OpenClaw-Chat. Der Gateway
    /// prüft die Referenz gegen seinen erlaubten Katalog; Quarry schickt also
    /// nie eine frei eingetippte oder möglicherweise unzulässige Modell-ID.
    ///
    /// Bei einem laufenden Zug übernimmt OpenClaw die Änderung an seiner
    /// nächsten sicheren Umschaltstelle. Das ist besser als einen Denkzug
    /// mitten in einer Antwort zu zerreißen.
    func setModel(_ model: OpenClawModel?, for requestedKey: String? = nil) {
        // Auf der Startseite gibt es noch keinen Chat. Eine echte Modellwahl
        // darf dort trotzdem schon vorbereitet werden; die neue Sitzung bleibt
        // lokal, bis der Nutzer die erste Nachricht abschickt.
        guard requestedKey != nil || selectedKey != nil || model != nil else { return }
        let key = requestedKey ?? selectedKey ?? newSession()
        guard !patchingModels.contains(key) else { return }

        let selection = model.map { ModelSelection.model($0.id) } ?? .gatewayDefault
        if selection == localModelSelections[key] { return }
        // `sessions.list` zeigt den effektiven Wert, nicht zwingend, ob er
        // explizit festgepinnt wurde. „Gateway default“ darf daher auch bei
        // bereits gleich aussehender Wahl einen alten Pin zuverlässig lösen.
        if let model, isActiveModel(model, for: key), !isUsingGatewayDefaultModel(for: key) { return }

        // Die Kapsel darf sofort die gewählte Wahl zeigen. Bei einem frischen
        // Chat gibt es noch nichts zu patchen; `prepareSelectedModel` legt ihn
        // erst unmittelbar vor der ersten Nachricht mit dieser Wahl an.
        localModelSelections[key] = selection

        guard session(for: key)?.sessionID != nil else { return }
        patchModel(key: key, selection: selection)
    }

    private func patchModel(key: String, selection: ModelSelection) {
        patchingModels.insert(key)
        Task { [weak self] in
            guard let self else { return }
            do {
                let modelValue: JSONValue
                if let modelID = selection.modelID {
                    modelValue = .string(modelID)
                } else {
                    modelValue = .null
                }
                let payload = try await self.client.call("sessions.patch", .object([
                    "key": .string(key),
                    "model": modelValue,
                ]))
                self.adoptResolvedModel(payload, for: key)
                self.localModelSelections[key] = nil
            } catch {
                // Die optimistische Anzeige muss bei einer abgelehnten
                // Gateway-Wahl wieder den tatsächlich gültigen Stand zeigen.
                if self.localModelSelections[key] == selection {
                    self.localModelSelections[key] = nil
                }
                self.report(error, for: key)
            }
            self.patchingModels.remove(key)
            await self.refreshSessions()
        }
    }

    /// `sessions.patch` gibt den aufgelösten Anbieter und die Modell-ID schon
    /// direkt zurück. Damit springt die Kapsel nicht zurück, falls der nächste
    /// normale Sitzungsabgleich ein paar Augenblicke später eintrifft.
    private func adoptResolvedModel(_ payload: JSONValue, for key: String) {
        guard let index = sessions.firstIndex(where: { $0.key == key }) else { return }
        let resolved = payload["resolved"]
        if let provider = resolved?["modelProvider"]?.stringValue {
            sessions[index].modelProvider = provider
        }
        if let model = resolved?["model"]?.stringValue {
            sessions[index].model = model
        }
    }

    /// Materialisiert eine vor dem ersten Versand getroffene Modellwahl. Das
    /// Gateway unterstützt `sessions.create { model }`; so beginnt auch ein
    /// ganz neuer Chat wirklich mit etwa Sol statt kurz mit dem Defaultmodell.
    private func prepareSelectedModel(for key: String) async throws {
        guard let selection = localModelSelections[key] else { return }
        guard session(for: key)?.sessionID == nil else { return }

        guard let modelID = selection.modelID else {
            localModelSelections[key] = nil
            return
        }

        var params: [String: JSONValue] = [
            "key": .string(key),
            "agentId": .string(agentID),
            "model": .string(modelID),
        ]
        if let title = ownTitles[key], title != "New Chat" {
            params["label"] = .string(title)
        }
        _ = try await client.call("sessions.create", .object(params))
        localModelSelections[key] = nil
        await refreshSessions()
    }

    /// Fokus und sichtbare Sitzungen sind getrennt. Jede Spalte lädt in ihren
    /// eigenen Cache, auch wenn während der Antwort eine andere aktiv wird.
    func open(_ key: String) async {
        selectedKey = key
        await syncMessageSubscription()
        await loadHistory(for: key)
    }

    func showSessions(_ keys: Set<String>) async {
        let added = keys.subtracting(visibleMessageKeys)
        visibleMessageKeys = keys
        await syncMessageSubscription()
        for key in added { await loadHistory(for: key) }
    }

    private func syncMessageSubscription() async {
        guard !isSyncingSubscription else { return }
        isSyncingSubscription = true
        defer { isSyncingSubscription = false }

        while subscribedMessageKeys != desiredMessageKeys {
            guard status.isOnline else {
                subscribedMessageKeys.removeAll()
                return
            }
            let generation = connectionAttemptGeneration
            if let old = subscribedMessageKeys.subtracting(desiredMessageKeys).sorted().first {
                _ = try? await client.call(
                    "sessions.messages.unsubscribe", .object(["key": .string(old)]))
                guard generation == connectionAttemptGeneration else { continue }
                subscribedMessageKeys.remove(old)
            } else if let next = desiredMessageKeys.subtracting(subscribedMessageKeys).sorted().first {
                do {
                    _ = try await client.call(
                        "sessions.messages.subscribe", .object(["key": .string(next)]))
                    guard generation == connectionAttemptGeneration else { continue }
                    subscribedMessageKeys.insert(next)
                } catch {
                    guard generation == connectionAttemptGeneration else { continue }
                    report(error, for: next)
                    return
                }
            }
        }
    }

    func closeSession() {
        selectedKey = nil
        Task { await self.syncMessageSubscription() }
    }

    /// Legt einen neuen Chat an. Die Sitzung selbst entsteht drüben erst mit
    /// der ersten Nachricht — bis dahin ist sie nur ein Schlüssel und ein Name.
    @discardableResult
    func newSession(title: String = "New Chat") -> String {
        // Kleingeschrieben, und das ist keine Kosmetik: das Gateway
        // normalisiert Sitzungsschlüssel auf Kleinbuchstaben. Ein hier
        // erzeugtes „quarry-FD2BE0AC“ kommt als „quarry-fd2be0ac“ zurück —
        // dann passt kein einziges Ereignis mehr auf den Lauf, den diese
        // Sitzung gestartet hat: die Denkanzeige hörte nie auf, der
        // Streaming-Text landete unter einem zweiten Schlüssel, und Titel
        // wie Projektzuordnung fanden ihre Sitzung nicht wieder.
        let suffix = UUID().uuidString.prefix(8).lowercased()
        let key = "agent:\(agentID):\(OpenClawSession.ownPrefix)-\(suffix)"
        ownTitles[key] = title
        pendingKeys.insert(key)
        sessions.insert(placeholder(for: key), at: 0)
        selectedKey = key
        return key
    }

    /// Eine Sitzung, die es nur in Quarry gibt. Sobald die erste Nachricht
    /// durch ist, ersetzt die Fassung des Gateways sie.
    private func placeholder(for key: String) -> OpenClawSession {
        OpenClawSession(raw: .object([
            "key": .string(key),
            "displayName": .string(ownTitles[key] ?? "New Chat"),
            "updatedAt": .int(Int(Date().timeIntervalSince1970 * 1000)),
        ])) ?? OpenClawSession(raw: .object(["key": .string(key)]))!
    }

    func rename(_ key: String, to title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        ownTitles[key] = trimmed
        if let index = sessions.firstIndex(where: { $0.key == key }) {
            sessions[index].displayName = trimmed
        }
    }

    func delete(_ key: String) async {
        ownTitles.removeValue(forKey: key)
        pendingKeys.remove(key)
        sessions.removeAll { $0.key == key }
        // Was zu diesem Chat gehörte, geht mit ihm. Der Schlüssel blieb sonst
        // in seinem Projektordner stehen und zählte dort als Chat mit.
        moveSession(key, to: nil)
        runs.removeValue(forKey: key)
        if runs.isEmpty { stopRunTicker() }
        settledText[key] = nil
        localThinking[key] = nil
        localModelSelections[key] = nil
        histories[key] = nil
        historyGenerations[key, default: 0] += 1
        historyReloads.removeValue(forKey: key)?.cancel()
        chatSessions[key] = nil
        if selectedKey == key { closeSession() }
        _ = try? await client.call("sessions.delete", .object(["key": .string(key)]))
    }

    private func loadHistory(for key: String) async {
        guard status.isOnline else { return }
        historyGenerations[key, default: 0] += 1
        let revision = historyGenerations[key]
        let connection = connectionAttemptGeneration
        do {
            let payload = try await client.call(
                "chat.history", .object(["sessionKey": .string(key), "limit": .int(200)]))
            guard historyGenerations[key] == revision,
                  connection == connectionAttemptGeneration else { return }
            histories[key] = History(
                messages: mergingLocalAttachments(
                    into: OpenClawTranscript.messages(from: payload), for: key),
                usage: OpenClawTranscript.usage(from: payload))
            settledText[key] = nil
        } catch let fault as GatewayFault where fault.code == "NOT_FOUND" {
            guard historyGenerations[key] == revision,
                  connection == connectionAttemptGeneration else { return }
            histories[key] = histories[key] ?? History()
        } catch {
            guard historyGenerations[key] == revision,
                  connection == connectionAttemptGeneration else { return }
            report(error, for: key)
        }
    }

    /// `chat.history` ist die Quelle für den Textverlauf, führt hochgeladene
    /// Dateien aber je nach Gateway-Adapter nicht als lesbare Content-Blöcke.
    /// Wir verbinden deshalb die lokale Vorschau wieder mit derselben
    /// Nutzernachricht. Die Idempotency-ID ist der präzise Match; der
    /// Zeit/Text-Fallback deckt ältere Gateways ab, die diese ID im Verlauf
    /// nicht zurückgeben.
    private func mergingLocalAttachments(into history: [ChatMessage], for key: String) -> [ChatMessage] {
        var remaining = messages(for: key).filter {
            $0.role == .user && !$0.displayAttachments.isEmpty
        }
        guard !remaining.isEmpty else { return history }

        var merged = history.map { message -> ChatMessage in
            guard message.role == .user, message.displayAttachments.isEmpty,
                  let sourceIndex = remaining.firstIndex(where: { source in
                      source.id == message.id
                          || (source.plainText == message.plainText
                              && abs(source.date.timeIntervalSince(message.date)) < 120)
                  })
            else { return message }

            var withAttachments = message
            withAttachments.attachments = remaining.remove(at: sourceIndex).attachments
            return withAttachments
        }

        // Einige Adapter liefern bei einer reinen Bildnachricht überhaupt
        // keinen User-Text zurück. Die lokale Blase bleibt dann trotzdem an
        // ihrer chronologischen Stelle sichtbar, statt nach dem Reload zu
        // verschwinden.
        merged.append(contentsOf: remaining)
        return merged.sorted { $0.date < $1.date }
    }

    /// Die Sitzungsliste nachladen, aber nicht für jedes einzelne Ereignis.
    ///
    /// Während eines Zuges meldet das Gateway laufend Änderungen. Jede davon
    /// sofort zu beantworten hiesse, mehrere `sessions.list` gleichzeitig
    /// unterwegs zu haben — neben der Abfrage, die der Laufzähler ohnehin
    /// jede Sekunde stellt.
    private func scheduleSessionsRefresh() {
        sessionsRefresh?.cancel()
        sessionsRefresh = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            await self?.refreshSessions()
        }
    }

    /// Verlauf nachladen, aber nicht bei jedem einzelnen Ereignis.
    private func scheduleHistoryReload(for key: String) {
        historyReloads[key]?.cancel()
        historyReloads[key] = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            await self?.loadHistory(for: key)
        }
    }

    // MARK: - Senden

    @discardableResult
    func send(_ text: String, attachments: [OpenClawAttachment] = [], in requestedKey: String? = nil) async -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (!trimmed.isEmpty || !attachments.isEmpty), status.isOnline else { return false }
        let key = requestedKey ?? selectedKey ?? newSession()
        guard !isRunning(key), sendingKeys.insert(key).inserted else { return false }
        defer { sendingKeys.remove(key) }

        do {
            try await prepareSelectedModel(for: key)
        } catch {
            report(error, for: key)
            return false
        }

        // Die eigene Nachricht sofort zeigen. Sie kommt gleich noch einmal
        // über den Verlauf, dann mit fester Kennung — und ersetzt diese hier.
        let idempotencyKey = "quarry-\(UUID().uuidString)"
        let optimisticMessage = ChatMessage.userText(
            trimmed,
            id: UUID(stableFrom: idempotencyKey),
            attachments: attachments.map(\.messageAttachment))
        historyGenerations[key, default: 0] += 1
        histories[key, default: History()].messages.append(optimisticMessage)
        beginRun(key)

        // Ein neuer Chat trägt seinen Namen bisher nur hier; die erste
        // Nachricht gibt ihm einen sprechenden.
        if ownTitles[key] == nil || ownTitles[key] == "New Chat" {
            rename(key, to: Self.title(from: trimmed.isEmpty ? attachments[0].fileName : trimmed))
        }

        do {
            try await client.sendMessage(
                sessionKey: key,
                text: trimmed,
                thinking: activeThinkingStrength(for: key).rawValue,
                attachments: attachments,
                idempotencyKey: idempotencyKey)
            return true
        } catch {
            runs.removeValue(forKey: key)
            if runs.isEmpty { stopRunTicker() }
            histories[key]?.messages.removeAll { $0.id == optimisticMessage.id }
            report(error, for: key)
            return false
        }
    }

    func abort(in requestedKey: String? = nil) async {
        guard let key = requestedKey ?? selectedKey else { return }
        runs.removeValue(forKey: key)
        if runs.isEmpty { stopRunTicker() }
        _ = try? await client.call("sessions.abort", .object(["key": .string(key)]))
    }

    private static func title(from text: String) -> String {
        let oneLine = text.replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return oneLine.count > 42 ? String(oneLine.prefix(42)) + "…" : oneLine
    }

    // MARK: - Store

    func searchStore(_ query: String) async {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        // Ohne Suchbegriff gibt es die Bestenliste statt einer leeren Seite.
        guard !trimmed.isEmpty else { return await loadTopSkills() }
        guard status.isOnline else { return }

        isSearching = true
        storeNotice = nil
        showsTopSkills = false
        defer { isSearching = false }

        do {
            let payload = try await client.call(
                "skills.search", .object(["query": .string(trimmed)]))
            storeResults = (payload["results"]?.arrayValue ?? [])
                .compactMap(ClawHubSkill.init(raw:))
            if storeResults.isEmpty {
                storeNotice = "Nothing found for “\(trimmed)”."
            }
        } catch {
            storeResults = []
            storeNotice = error.localizedDescription
        }
    }

    /// Die Startansicht des Stores: was am häufigsten geladen wurde.
    ///
    /// ClawHub hat dafür keinen eigenen Endpunkt — `skills.search` verlangt
    /// mindestens ein Zeichen, kennt weder Sortierung noch Obergrenze und gibt
    /// je Anfrage zehn Treffer. Also fragen wir mit einer Handvoll breiter
    /// Begriffe gleichzeitig, legen die Ergebnisse übereinander und sortieren
    /// selbst. Das ist keine amtliche Bestenliste, aber es sind echte Zahlen —
    /// und es ist besser als eine leere Seite.
    func loadTopSkills() async {
        guard status.isOnline, !isSearching else { return }
        isSearching = true
        storeNotice = nil
        showsTopSkills = true
        defer { isSearching = false }

        var merged: [String: ClawHubSkill] = [:]
        await withTaskGroup(of: [ClawHubSkill].self) { group in
            for seed in Self.topSeeds {
                group.addTask { [client] in
                    guard let payload = try? await client.call(
                        "skills.search", .object(["query": .string(seed)]))
                    else { return [] }
                    return (payload["results"]?.arrayValue ?? [])
                        .compactMap(ClawHubSkill.init(raw:))
                }
            }
            // Nach jeder eingetroffenen Anfrage neu setzen, statt auf alle zu
            // warten: das Gateway beantwortet sie nacheinander, und bis alle
            // durch sind vergehen mehrere Sekunden. So steht nach der ersten
            // schon etwas da und die Liste füllt sich sichtbar auf.
            for await batch in group {
                for skill in batch { merged[skill.id] = skill }
                storeResults = Self.ranked(merged)
            }
        }

        storeResults = Self.ranked(merged)
        if storeResults.isEmpty {
            storeNotice = "The store could not be reached."
        } else {
            Persistence.save(storeResults, to: Self.topCacheFile)
        }
    }

    /// Meistgeladene zuerst; der Name entscheidet nur bei Gleichstand, damit
    /// die Reihenfolge zwischen zwei Aufrufen nicht springt.
    private static func ranked(_ skills: [String: ClawHubSkill]) -> [ClawHubSkill] {
        skills.values
            .sorted { left, right in
                left.downloads == right.downloads
                    ? left.displayName < right.displayName
                    : left.downloads > right.downloads
            }
            .prefix(30)
            .map { $0 }
    }

    /// Breit gestreut statt thematisch — die Liste soll nicht nach einem
    /// Gebiet aussehen, sondern nach dem, was viele benutzen.
    private static let topSeeds = [
        "a", "e", "tool", "web", "search", "code", "notes", "api", "git", "calendar",
    ]

    func refreshSkills() async {
        guard status.isOnline else { return }
        guard let payload = try? await client.call("skills.status") else { return }
        installedSkills = (payload["skills"]?.arrayValue ?? [])
            .compactMap(InstalledSkill.init(raw:))
            .sorted { $0.name < $1.name }
    }

    func isInstalled(_ skill: ClawHubSkill) -> Bool {
        installedSkills.contains { $0.name == skill.slug }
    }

    /// Holt einen Skill aus dem Store auf diesen Rechner.
    ///
    /// Das Installieren läuft ganz drüben: OpenClaw lädt in seinen eigenen
    /// Arbeitsbereich, prüft und schaltet frei. Quarry stößt es nur an — und
    /// zeigt hinterher, was daraus geworden ist.
    func install(_ skill: ClawHubSkill) async {
        guard status.isOnline, !installing.contains(skill.id) else { return }
        installing.insert(skill.id)
        storeNotice = nil
        defer { installing.remove(skill.id) }

        do {
            try await client.call("skills.install", .object([
                "source": .string("clawhub"),
                "slug": .string(skill.reference),
            ]), timeout: 180)
            await refreshSkills()
            storeNotice = "Installed “\(skill.displayName)”."
        } catch {
            storeNotice = error.localizedDescription
        }
    }

    // MARK: - Ereignisse

    private func startPump() {
        guard pump == nil else { return }
        pump = Task { [weak self] in
            guard let self else { return }
            // Der Task erbt die Isolation der Klasse, läuft also schon auf
            // dem Main-Actor — „handle“ braucht kein await.
            for await event in self.client.events {
                if Task.isCancelled { return }
                self.handle(event)
            }
        }
    }

    private func handle(_ event: GatewayEvent) {
        switch event.name {
        case "chat":
            // Bewusst ohne Prüfung auf die offene Sitzung: Läufe anderer
            // Chats sollen weiterlaufen und in der Leiste sichtbar bleiben.
            guard let key = event.sessionKey else { return }
            handleChat(event.payload, for: key)

        case "agent":
            // Diese Ereignisse melden auch Züge, die Quarry nicht angestossen
            // hat — etwa eine Frage über Telegram. Damit zeigt die Leiste
            // ehrlich an, wo gerade gearbeitet wird.
            guard let key = event.sessionKey else { return }
            switch event.payload["stream"]?.stringValue {
            case "lifecycle":
                let data = event.payload["data"]
                switch data?["phase"]?.stringValue {
                case "start":
                    beginRun(key)
                case "end":
                    finishRun(key)
                case "error":
                    // Ein gescheiterter Zug ist auch einer, der endet. Vorher
                    // fiel dieser Fall stillschweigend durch: Die Denkanzeige
                    // lief weiter und weiter, und niemand erfuhr, dass drüben
                    // längst nichts mehr passiert. Das sieht aus wie eine App,
                    // die hängt, und ist doch nur eine, die nicht zuhört.
                    if let message = data?["error"]?.stringValue {
                        chatSession(key).error = "OpenClaw: \(message)"
                    }
                    finishRun(key)
                default:
                    // Was einen Endzeitpunkt trägt, ist zu Ende — auch unter
                    // einem Namen, den wir noch nicht kennen.
                    if data?["endedAt"] != nil { finishRun(key) }
                }
            case "tool":
                handleTool(event.payload["data"], for: key)
            case "item":
                handleItem(event.payload["data"], for: key)
            default:
                // `assistant` läuft über das `chat`-Ereignis herein, und der
                // Denk-Text bleibt vorerst draussen: ein zweiter Textstrom
                // neben der Antwort macht die Zeile unruhig, nicht klarer.
                break
            }

        case "session.message", "session.tool":
            // Auch andere Kanäle schreiben in diese Sitzung — Telegram etwa.
            // Solange dort kein Zug läuft, holen wir den Verlauf nach.
            guard let key = event.sessionKey, desiredMessageKeys.contains(key), !isRunning(key) else { return }
            scheduleHistoryReload(for: key)

        case "sessions.changed":
            scheduleSessionsRefresh()

        case "quarry.connectionLost":
            handleConnectionDrop(
                event.payload["reason"]?.stringValue ?? "the connection dropped")

        case "shutdown":
            handleConnectionDrop("the gateway shut down")

        default:
            break
        }
    }

    /// Die Leitung ist weggebrochen. Was Quarry über das Gateway weiß, bleibt
    /// dabei stehen: Liste, Auswahl und Verlauf gehören dem Nutzer und nicht
    /// dem Socket. Nur die Läufe fallen weg — ob drüben noch einer läuft,
    /// sagen nach dem Verbinden wieder die Ereignisse.
    private func handleConnectionDrop(_ reason: String) {
        connectionAttemptGeneration &+= 1
        lastConnectionShouldRetry = true
        status = .failed(reason)
        subscribedMessageKeys.removeAll()
        runs.removeAll()
        stopRunTicker()
        scheduleReconnect()
    }

    private func handleChat(_ payload: JSONValue, for key: String) {
        switch payload["state"]?.stringValue {
        case "delta":
            guard let delta = payload["deltaText"]?.stringValue else { return }
            // Ein Delta kann eintreffen, bevor der Lebenszyklus etwas gemeldet
            // hat — dann fängt der Lauf hier an.
            var run = runs[key] ?? RunState(startedAt: Date())
            // Ein Ersetzen statt Anhängen kommt vor, wenn das Modell seinen
            // eigenen Text zurücknimmt.
            if payload["replace"]?.boolValue == true {
                run.text = delta
            } else {
                run.text += delta
            }
            runs[key] = run

        case "final":
            finishRun(key)

        default:
            break
        }
    }

    private func beginRun(_ key: String) {
        guard runs[key] == nil else { return }
        settledText[key] = nil
        let session = sessions.first { $0.key == key }
        let initialTokens = session?.totalTokens
            ?? ((session?.inputTokens ?? 0) + (session?.outputTokens ?? 0))
        runs[key] = RunState(
            startedAt: Date(),
            tokensAtStart: initialTokens > 0 ? initialTokens : nil)
        startRunTicker()
    }

    /// Ein Werkzeug des laufenden Zuges.
    ///
    /// Anfang und Ende kommen getrennt und finden über `toolCallId` zueinander.
    /// Solange kein Ergebnis da ist, bleibt `outcome` leer — daran erkennt die
    /// Darstellung von selbst, dass dieser Schritt noch läuft.
    private func handleTool(_ data: JSONValue?, for key: String) {
        guard let data,
              let id = data["toolCallId"]?.stringValue,
              let name = data["name"]?.stringValue
        else { return }
        // Ein Werkzeug ohne vorheriges Lebenszeichen: Der Zug läuft, nur hat
        // es niemand gemeldet.
        beginRun(key)

        switch data["phase"]?.stringValue {
        case "start":
            guard runs[key]?.calls.contains(where: { $0.id == id }) == false else { return }
            runs[key]?.calls.append(ToolCall(
                id: id,
                name: name,
                input: data["args"] ?? .object([:]),
                outcome: nil))
        case "result":
            guard let index = runs[key]?.calls.firstIndex(where: { $0.id == id }) else { return }
            runs[key]?.calls[index].outcome = ToolOutcome(
                text: Self.resultText(data["result"]),
                isError: data["isError"]?.boolValue ?? false)
        default:
            break
        }
    }

    /// Ein Arbeitsschritt, wie ihn die Codex-Runtime meldet.
    ///
    /// Dieselbe Sache, anderer Name: Wo ein CLI-Backend `tool` schickt, meldet
    /// die App-Server-Runtime `item` — mit `itemId` statt `toolCallId`, einer
    /// `kind` und einer fertig formulierten `meta`-Zeile statt der rohen
    /// Argumente. Beides muss hier ankommen, sonst hängt die Anzeige davon ab,
    /// welches Backend gerade hinter dem Agenten steht.
    private func handleItem(_ data: JSONValue?, for key: String) {
        guard let data, let id = data["itemId"]?.stringValue else { return }
        let kind = data["kind"]?.stringValue
        let name = data["name"]?.stringValue

        // „analysis“ ist das Nachdenken selbst und „message“ die Antwort —
        // beides steht schon woanders. Ein Schritt ist, was einen Namen trägt
        // oder sich als Befehl ausgibt.
        guard name != nil || kind == "command" else { return }
        beginRun(key)

        switch data["phase"]?.stringValue {
        case "start":
            guard runs[key]?.calls.contains(where: { $0.id == id }) == false else { return }
            let label = name ?? data["title"]?.stringValue ?? "step"
            runs[key]?.calls.append(ToolCall(
                id: id,
                name: label,
                input: Self.itemInput(name: label, meta: data["meta"]?.stringValue),
                outcome: nil))
        case "end":
            guard let index = runs[key]?.calls.firstIndex(where: { $0.id == id }) else { return }
            // Der Stand, nicht die `meta`-Zeile: Die steht schon oben in der
            // Zeile, und zweimal dasselbe ist keine Auskunft.
            let status = data["status"]?.stringValue ?? "completed"
            runs[key]?.calls[index].outcome = ToolOutcome(
                text: status,
                isError: status != "completed")
        default:
            break
        }
    }

    /// `meta` ist bereits eine lesbare Zeile. Sie kommt dorthin, wo die
    /// Darstellung die Einzelheit erwartet — beim Befehl unter `command`,
    /// sonst unter `path`. Sie in beides zu legen wäre bequem und falsch:
    /// `command` entscheidet anderswo mit darüber, ob ein Schritt als Lesen
    /// oder als Schreiben gilt.
    private static func itemInput(name: String, meta: String?) -> JSONValue {
        guard let meta, !meta.isEmpty else { return .object([:]) }
        return .object([name == "bash" ? "command" : "path": .string(meta)])
    }

    /// Das Ergebnis eines Werkzeugs als Text. Je nach Werkzeug schickt das
    /// Gateway eine Zeichenkette oder ein Objekt; angezeigt wird beides gleich.
    private static func resultText(_ value: JSONValue?) -> String {
        guard let value else { return "" }
        if let text = value.stringValue { return text }
        for key in ["output", "text", "content", "stdout", "message"] {
            if let text = value[key]?.stringValue { return text }
        }
        if case .array(let items) = value {
            let lines = items.compactMap { $0.stringValue ?? $0["text"]?.stringValue }
            if !lines.isEmpty { return lines.joined(separator: "\n") }
        }
        return ""
    }

    /// Fragt die Sitzungszahlen nach, solange ein Zug läuft.
    ///
    /// Der Gateway schickt Tokenstände nicht als eigenes Stream-Ereignis.
    /// Während eines Runs fragen wir deshalb gezielt im Sekundentakt nach;
    /// außerhalb eines Runs läuft keine zusätzliche Abfrage.
    private func startRunTicker() {
        guard runTicker == nil else { return }
        runTicker = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, !Task.isCancelled else { return }
                guard !self.runs.isEmpty else {
                    self.runTicker = nil
                    return
                }
                await self.refreshSessions()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func stopRunTicker() {
        runTicker?.cancel()
        runTicker = nil
    }

    /// Beendet einen Lauf und holt für den offenen Chat den Verlauf nach.
    private func finishRun(_ key: String) {
        guard let run = runs.removeValue(forKey: key) else { return }
        if runs.isEmpty { stopRunTicker() }
        if desiredMessageKeys.contains(key) {
            if !run.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                settledText[key] = run.text
            }
            scheduleHistoryReload(for: key)
        } else {
            settledText[key] = nil
        }
        scheduleSessionsRefresh()
        // Und noch einmal etwas später: Das Gateway trägt den Verbrauch eines
        // Zuges erst ein paar Sekunden nach dessen Ende nach. Wer nur beim
        // Ende fragt, bekommt die Zahlen von davor und behält sie.
        Task { [weak self] in
            for delay in [3, 8] {
                try? await Task.sleep(for: .seconds(delay))
                guard let self else { return }
                await self.refreshSessions()
            }
        }
    }

    // MARK: - Fehler

    private func report(_ error: Error, for key: String? = nil) {
        if let key {
            chatSession(key).error = error.localizedDescription
            return
        }
        if let fault = error as? GatewayFault {
            lastError = fault.errorDescription
        } else {
            lastError = error.localizedDescription
        }
    }

    /// Ein Leitungsabbruch ist für den Nutzer normalerweise kein bewusstes
    /// „Disconnect“. Der Client ist bereits abgebaut; wir verbinden deshalb
    /// im Hintergrund neu, ohne die Chat-Auswahl oder die geladene Liste
    /// wegzuwerfen. Manuelles Disconnect erhöht `retryGeneration` und macht
    /// einen bereits wartenden Versuch dadurch wirkungslos.
    private func scheduleReconnect() {
        guard !isSuspended, isConfigured, !isReconnecting, !isStartingGateway else { return }
        isRecovering = true
        Task { [weak self] in
            await self?.connectWithRetry()
            // Was auch immer die Kette beendet hat — ohne Leitung ist es
            // kein Wiederaufbau mehr. Das Abräumen steht hier und nicht nur
            // in der Kette selbst: Deren eigene Wächter können sie auch
            // verlassen, bevor sie überhaupt anfängt.
            guard let self, !self.status.isOnline else { return }
            self.isRecovering = false
        }
    }
}
