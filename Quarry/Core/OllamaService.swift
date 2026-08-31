import Foundation
import Observation

// MARK: - Ein Modell, das hier schon liegt

/// Ein Modell, das auf diesem Rechner bereits heruntergeladen ist.
///
/// Anders als bei einem Anbieter im Netz ist die Liste hier endlich und
/// bekannt: was `ollama pull` geholt hat, liegt auf der Platte, mit Größe und
/// Quantisierung. Genau das steht hier — nichts davon muss geraten werden.
struct OllamaModel: Identifiable, Hashable, Sendable {
    /// Der Name mit Tag, exakt so wie er an die API geht: `llama3.3:latest`.
    var name: String
    var sizeBytes: Int
    /// „70.6B“, wenn Ollama es meldet.
    var parameterSize: String?
    /// „Q4_K_M“.
    var quantization: String?
    var modifiedAt: Date?
    /// Wie viel Kontext dieses Modell hält. `nil`, solange ungefragt — und
    /// der Unterschied zählt: Bei einem Modell im Netz ist diese Zahl eine
    /// Annahme je Familie, hier ist sie eine Auskunft.
    var contextTokens: Int?
    /// Was Ollama diesem Modell zutraut: `tools`, `vision`, `thinking`.
    /// `nil` heißt ungefragt, leer heißt gefragt und nichts davon.
    var capabilities: [String]?

    var id: String { name }

    /// Ob das Modell Werkzeuge annimmt — die Bedingung für den Agent-Modus.
    /// Bleibt `nil`, bis jemand gefragt hat: „kann keine“ gehört in die
    /// Zeile, „noch nicht gefragt“ nicht.
    var supportsTools: Bool? { capabilities.map { $0.contains("tools") } }

    /// Ohne `:latest` — der Tag sagt nichts, solange es nur einen gibt.
    var label: String {
        name.hasSuffix(":latest") ? String(name.dropLast(":latest".count)) : name
    }

    /// Die Zeile unter dem Namen: Größe der Gewichte, Parameter,
    /// Quantisierung — und das Fenster, sobald es bekannt ist.
    var detail: String {
        var parts: [String] = []
        if let parameterSize { parts.append(parameterSize) }
        if let quantization { parts.append(quantization) }
        if sizeBytes > 0 { parts.append(Self.fileSize(sizeBytes)) }
        if let contextTokens { parts.append("\(Tokens.short(contextTokens)) context") }
        return parts.joined(separator: " · ")
    }

    /// Platte, nicht Arbeitsspeicher — beim Laden kommt noch Kontext dazu.
    static func fileSize(_ bytes: Int) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useGB, .useMB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: Int64(bytes))
    }
}

// MARK: - Die Leitung zum lokalen Ollama

/// Verbindung zu einem laufenden Ollama.
///
/// Ollama ist ein eigenes Programm, kein Konto: es läuft auf diesem Rechner
/// (oder einem im eigenen Netz), es kostet nichts, und es will keinen
/// Schlüssel. Es kann aber jederzeit *nicht* laufen — darum ist der Zustand
/// hier ein eigener Wert und keine Vermutung. Gefragt wird der Dienst selbst,
/// nach Fassung und nach dem, was tatsächlich auf der Platte liegt.
///
/// Für die Unterhaltung danach braucht es nichts Eigenes: Ollama spricht
/// unter `/v1` die Chat-Completions-API, und die spricht Quarry längst. Der
/// Dienst hier führt also nur zusammen, was dann ein ganz gewöhnliches
/// Modellprofil wird.
@Observable
@MainActor
final class OllamaService {

    enum Status: Equatable {
        case unknown
        case checking
        case online(version: String)
        /// `reason` nur, wenn es etwas Ungewöhnliches zu sagen gibt. Dass
        /// nichts lauscht, steht schon im Hinweis darunter — zweimal
        /// dasselbe ist einmal zu viel.
        case offline(reason: String?)

        var isOnline: Bool {
            if case .online = self { return true }
            return false
        }
    }

    /// Wo Ollama standardmäßig lauscht.
    nonisolated static let defaultHost = "http://localhost:11434"

    private(set) var host: String = defaultHost
    /// Der Schlüssel eines Outposts. Leer heißt: das Ollama auf diesem Mac,
    /// und das will keinen.
    private(set) var token: String = ""
    /// Der Outpost, auf den gerade gezeigt wird — `nil` für das hiesige
    /// Ollama. Steht hier, damit die Oberfläche seinen Namen zeigen kann,
    /// statt eine Adresse.
    private(set) var outpostID: String?
    private(set) var outpostName: String?
    private(set) var status: Status = .unknown
    /// Was `ollama list` zeigen würde.
    private(set) var installed: [OllamaModel] = []
    /// Was gerade im Speicher liegt und sofort antwortet.
    private(set) var loaded: Set<String> = []
    private(set) var lastCheckedAt: Date?

    private var refreshTask: Task<Void, Never>?

    var isOnline: Bool { status.isOnline }

    var isChecking: Bool {
        if case .checking = status { return true }
        return false
    }

    /// Der Endpunkt, den ein Modellprofil bekommt. Ollamas OpenAI-Schicht
    /// hängt unter `/v1`, die native API daneben unter `/api`.
    var apiBaseURL: String { host.trimmingTrailingSlash + "/v1" }

    /// Unter welchem Anbieter ein Modell von hier angelegt wird. Der
    /// Unterschied ist der Schlüssel: Ein Outpost verlangt einen, das
    /// Ollama nebenan nicht.
    var providerID: String {
        token.isEmpty ? Provider.ollamaID : Provider.outpostID
    }

    /// Woher die Modelle gerade kommen — für die Zeile in den Einstellungen.
    var sourceLabel: String { outpostName ?? "This Mac" }

    var statusLabel: String {
        switch status {
        case .unknown: return "Not checked yet"
        case .checking: return "Looking …"
        case .online(let version): return version.isEmpty ? "Running" : "Running · \(version)"
        case .offline: return "Not running"
        }
    }

    var offlineReason: String? {
        if case .offline(let reason) = status { return reason }
        return nil
    }

    var isOffline: Bool {
        if case .offline = status { return true }
        return false
    }

    // MARK: - Adresse

    /// Setzt die Adresse. Leer heißt: zurück zur Vorgabe.
    ///
    /// Rückgabe `false`, wenn daraus keine Adresse wird — dann bleibt die
    /// alte stehen, statt dass die Liste kommentarlos leer bliebe.
    @discardableResult
    func use(
        host text: String,
        token newToken: String = "",
        outpostID newID: String? = nil,
        outpostName newName: String? = nil
    ) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let candidate = trimmed.isEmpty ? Self.defaultHost : Self.normalized(trimmed)
        guard let url = URL(string: candidate),
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              let hostName = url.host, !hostName.isEmpty
        else { return false }
        guard candidate != host || newToken != token || newID != outpostID else { return true }
        host = candidate
        token = newToken
        outpostID = newID
        outpostName = newName
        // Die alte Liste gehört dem alten Rechner.
        installed = []
        loaded = []
        status = .unknown
        return true
    }

    /// Zurück zum Ollama auf diesem Mac.
    func useThisMac() {
        use(host: Self.defaultHost)
    }

    /// „localhost:11434“ ist gemeint wie „http://localhost:11434“.
    private static func normalized(_ text: String) -> String {
        text.contains("://") ? text : "http://" + text
    }

    // MARK: - Nachsehen

    /// Fragt Fassung, Modelle und Geladenes ab.
    ///
    /// Läuft immer nur einmal: der Bereich fragt beim Aufschlagen, und wer
    /// währenddessen auf „Refresh“ drückt, soll keine zweite Anfrage
    /// nebenherlaufen lassen.
    func refresh() async {
        refreshTask?.cancel()
        let task = Task { await self.performRefresh() }
        refreshTask = task
        await task.value
    }

    private func performRefresh() async {
        status = .checking
        do {
            let version = try await get("/api/version")["version"]?.stringValue ?? ""
            installed = try await fetchInstalled()
            loaded = await fetchLoaded()
            status = .online(version: version)
        } catch is CancellationError {
            return
        } catch let error as URLError where error.code == .cancelled {
            // Ein abgebrochener Lauf darf den Zustand nicht überschreiben —
            // sonst blinkt „läuft nicht“ auf, während der neue schon fragt.
            return
        } catch {
            installed = []
            loaded = []
            status = .offline(reason: Self.reason(for: error))
            lastCheckedAt = Date()
            return
        }
        lastCheckedAt = Date()
        await loadDetails()
    }

    /// Zweiter Gang: was in der Liste nicht steht.
    ///
    /// Wie viel Kontext ein Modell hält und ob es Werkzeuge annimmt, weiß nur
    /// `/api/show`, und das eine Anfrage je Modell. Sie laufen deshalb hinter
    /// der Liste her, nicht vor ihr: die Zeilen stehen sofort da und füllen
    /// sich nach. Was nicht antwortet, bleibt ohne Angabe — lieber eine
    /// Zeile, in der nichts steht, als eine, in der etwas Falsches steht.
    private func loadDetails() async {
        let names = installed.map(\.name)
        guard !names.isEmpty else { return }

        var found: [String: Detail] = [:]
        await withTaskGroup(of: (String, Detail?).self) { group in
            for name in names {
                group.addTask { (name, await self.detail(of: name)) }
            }
            for await (name, detail) in group {
                if let detail { found[name] = detail }
            }
        }

        // Die Liste kann sich zwischendurch gedreht haben — ein Wechsel des
        // Hosts, ein zweiter Lauf. Zugeordnet wird deshalb über den Namen,
        // nicht über die Position von vorhin.
        guard !Task.isCancelled else { return }
        for index in installed.indices {
            guard let detail = found[installed[index].name] else { continue }
            installed[index].contextTokens = detail.contextTokens
            installed[index].capabilities = detail.capabilities
        }
    }

    /// Das Kontextfenster eines einzelnen Modells — notfalls frisch gefragt.
    ///
    /// Die Angaben rücken erst hinter der Liste her. Wer schnell genug
    /// anhakt, erwischt ein Modell, dessen Fenster noch niemand gefragt hat;
    /// dann wird hier nachgeholt statt geraten.
    func contextTokens(for name: String) async -> Int? {
        if let known = installed.first(where: { $0.name == name })?.contextTokens {
            return known
        }
        return await detail(of: name)?.contextTokens
    }

    /// Was `/api/show` über die Liste hinaus hergibt.
    private struct Detail: Sendable {
        var contextTokens: Int?
        /// `nil`, wenn das Feld gar nicht kam — ältere Ollama-Fassungen
        /// melden es nicht. Das ist etwas anderes als „kann nichts davon“,
        /// und nur der zweite Fall gehört als Hinweis in die Zeile.
        var capabilities: [String]?
    }

    private func detail(of name: String) async -> Detail? {
        guard let payload = try? await post("/api/show", body: .object(["model": .string(name)]))
        else { return nil }
        return Detail(
            contextTokens: Self.contextTokens(from: payload),
            capabilities: payload["capabilities"]?.arrayValue?.compactMap(\.stringValue))
    }

    /// Wie viel Kontext das Modell tatsächlich hält.
    ///
    /// Zwei Zahlen kommen infrage, und die Reihenfolge ist keine Willkür:
    /// Setzt das Modelfile ein `num_ctx`, lädt Ollama genau damit und
    /// schneidet alles darüber weg — dann gilt diese. Fehlt sie, gilt, was
    /// die Gewichte hergeben. Das Feld heißt je Familie anders
    /// (`qwen3.context_length`, `llama.context_length`), die Endung ist das
    /// Gemeinsame.
    static func contextTokens(from payload: JSONValue) -> Int? {
        if let pinned = numCtx(in: payload["parameters"]?.stringValue) { return pinned }
        // `first` über ein Wörterbuch griffe sich irgendeines heraus. Bei
        // einem Modell mit eingebautem Sehteil steht daneben ein zweites
        // (`…​.vision.context_length`); gemeint ist immer das flachste.
        return payload["model_info"]?.objectValue?
            .filter { $0.key.hasSuffix(".context_length") }
            .min { $0.key.count < $1.key.count }?
            .value.intValue
    }

    /// `parameters` kommt als Textblock, wie ihn `ollama show` ausgibt:
    /// je Zeile ein Name, Leerraum, ein Wert.
    private static func numCtx(in parameters: String?) -> Int? {
        guard let parameters else { return nil }
        for line in parameters.split(separator: "\n") {
            let fields = line.split(whereSeparator: \.isWhitespace)
            guard fields.count >= 2, fields[0] == "num_ctx" else { continue }
            return Int(fields[1])
        }
        return nil
    }

    private func fetchInstalled() async throws -> [OllamaModel] {
        let listing = try await get("/api/tags")
        let models = (listing["models"]?.arrayValue ?? []).compactMap(Self.model(from:))
        // Zuletzt geholt zuerst — danach sucht, wer gerade etwas geladen hat.
        return models.sorted { lhs, rhs in
            switch (lhs.modifiedAt, rhs.modifiedAt) {
            case let (left?, right?) where left != right: return left > right
            case (nil, _?): return false
            case (_?, nil): return true
            default: return lhs.name < rhs.name
            }
        }
    }

    /// Was gerade im Speicher liegt. Nebensache: fehlt der Endpunkt in einer
    /// älteren Fassung, bleibt die Menge leer und sonst alles wie gehabt.
    private func fetchLoaded() async -> Set<String> {
        guard let listing = try? await get("/api/ps") else { return [] }
        let names = (listing["models"]?.arrayValue ?? []).compactMap {
            $0["name"]?.stringValue ?? $0["model"]?.stringValue
        }
        return Set(names)
    }

    private static func model(from entry: JSONValue) -> OllamaModel? {
        guard let name = entry["name"]?.stringValue ?? entry["model"]?.stringValue,
              !name.isEmpty
        else { return nil }
        let details = entry["details"]
        return OllamaModel(
            name: name,
            sizeBytes: entry["size"]?.intValue ?? 0,
            parameterSize: details?["parameter_size"]?.stringValue,
            quantization: details?["quantization_level"]?.stringValue,
            modifiedAt: entry["modified_at"]?.stringValue.flatMap(Self.date(fromISO:)))
    }

    private static func date(fromISO text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: text) ?? ISO8601DateFormatter().date(from: text)
    }

    // MARK: - HTTP

    private func get(_ path: String) async throws -> JSONValue {
        try await send(path, body: nil)
    }

    private func post(_ path: String, body: JSONValue) async throws -> JSONValue {
        try await send(path, body: try JSONEncoder().encode(body))
    }

    private func send(_ path: String, body: Data?) async throws -> JSONValue {
        guard let url = URL(string: host.trimmingTrailingSlash + path) else {
            throw QuarryError.decoding("Invalid Ollama address: \(host)")
        }
        var request = URLRequest(url: url)
        request.httpMethod = body == nil ? "GET" : "POST"
        request.setValue("application/json", forHTTPHeaderField: "accept")
        // Ein Outpost lässt nur mit Schlüssel durch. Das Ollama nebenan will
        // keinen — und einen leeren mitzuschicken, weisen manche lokalen
        // Server sogar ausdrücklich zurück.
        if !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "content-type")
            request.httpBody = body
        }
        // Ein Dienst auf demselben Rechner antwortet sofort oder gar nicht.
        // Lange zu warten hieße nur, den Bereich lange leer zu lassen.
        request.timeoutInterval = 5

        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw QuarryError.http(
                status: http.statusCode,
                body: SSE.errorMessage(from: String(decoding: data, as: UTF8.self)))
        }
        return try JSONValue.from(jsonData: data)
    }

    /// Was zusätzlich zu „läuft nicht“ zu sagen ist — und `nil`, wenn es
    /// nichts gibt: dass dort nichts lauscht, ist der Normalfall auf einem
    /// Rechner ohne laufendes Ollama, und der Hinweis darunter sagt bereits,
    /// was dagegen hilft.
    private static func reason(for error: Error) -> String? {
        // Ein abgelehnter Schlüssel ist kein Netzproblem, sondern eine
        // Auskunft: Drüben wurde neu gekoppelt. Das gehört so gesagt.
        if let quarry = error as? QuarryError,
           case .http(let status, _) = quarry, status == 401 {
            return "This outpost no longer accepts the key. Pair with it again."
        }
        switch (error as? URLError)?.code {
        case .cannotConnectToHost, .networkConnectionLost, .cannotFindHost:
            return nil
        case .timedOut:
            return "No answer within five seconds."
        default:
            return error.localizedDescription
        }
    }
}

// MARK: - Vom Dienst in die Modellliste

extension AppState {

    /// Das Profil zu einem Modell dieser Quelle, falls es schon in der Liste
    /// steht.
    ///
    /// Bei einem Outpost entscheidet seine Kennung, nicht seine Adresse: Die
    /// vergibt der Router, und über Nacht kann sie eine andere sein. Würde
    /// hier die Adresse verglichen, gälte dasselbe Modell danach als nicht
    /// hinzugefügt — der Haken wäre leer, das nächste Anhaken legte es ein
    /// zweites Mal an, und das alte Profil zeigte ins Leere.
    ///
    /// Beim Ollama auf diesem Mac gibt es keine Kennung; dort ist die
    /// Adresse die Quelle.
    func ollamaProfile(named name: String) -> ModelProfile? {
        if let outpostID = ollama.outpostID {
            return models.first { $0.outpostID == outpostID && $0.name == name }
        }
        return models.first {
            $0.isOllama && $0.outpostID == nil && $0.name == name
                && $0.resolvedBaseURL == ollama.apiBaseURL
        }
    }

    /// Nimmt ein lokales Modell in die Modellliste auf.
    ///
    /// Danach ist es ein Profil wie jedes andere: dieselbe Liste, dieselbe
    /// Auswahl in der Leiste, dieselbe Schleife. Nur der Schlüssel fehlt —
    /// den will Ollama nicht.
    @discardableResult
    func addOllamaModel(_ model: OllamaModel) -> Bool {
        guard ollamaProfile(named: model.name) == nil else { return true }
        if ollama.providerID == Provider.outpostID {
            // Das Profil ist nur die momentane Sicht auf den verbundenen PC.
            // Der Schlüssel bleibt am Outpost; `modelKey(for:)` reicht ihn
            // während dieser Verbindung direkt durch.
            let profile = ModelProfile(
                name: model.name,
                displayName: model.label,
                flavor: .openAI,
                baseURL: ollama.apiBaseURL,
                providerID: Provider.outpostID,
                outpostID: ollama.outpostID)
            models.append(profile)
            if selectedModelID == nil { selectedModelID = profile.id }
            persistModels()
            persistSettings()
        } else {
            guard addModel(
                id: model.name,
                // Der Tag `:latest` sagt nichts; in der Leiste stünde er nur im Weg.
                displayName: model.label,
                apiKey: "",
                flavor: .openAI,
                baseURL: ollama.apiBaseURL,
                providerID: ollama.providerID)
            else { return false }
        }

        // Die Fenstergröße ist bei einem Modell im Netz eine Annahme je
        // Familie — hier ist sie keine. Ollama sagt, mit wie viel Kontext es
        // dieses Modell lädt, und eine gewusste Zahl darf nicht als geratene
        // dastehen: der Ring in der Leiste zeigte sonst ein Viertel an, wo
        // das Fenster längst voll ist, und Ollama schnitte still vorne ab.
        if let tokens = model.contextTokens, let profile = ollamaProfile(named: model.name) {
            setContextTokens(tokens, for: profile.id)
        } else {
            // Noch nicht gefragt: Die Angaben kommen kurz nach der Liste, und
            // dazwischen liegt genau der Moment, in dem jemand anhakt. Das
            // Profil steht schon; die Zahl wandert gleich hinterher.
            let name = model.name
            Task {
                guard let tokens = await self.ollama.contextTokens(for: name),
                      let profile = self.ollamaProfile(named: name)
                else { return }
                self.setContextTokens(tokens, for: profile.id)
            }
        }
        return true
    }

    /// Nimmt es wieder heraus. Auf der Platte bleibt es liegen — gelöscht
    /// wird ein Modell mit `ollama rm`, nicht hier.
    func removeOllamaModel(_ model: OllamaModel) {
        guard let profile = ollamaProfile(named: model.name) else { return }
        deleteModel(profile.id)
    }

    /// Die Ollama-Modelle, die gerade in der Liste stehen. Outpost-Profile
    /// sind nur enthalten, solange ihre Verbindung lebt.
    var ollamaModels: [ModelProfile] {
        models.filter { $0.isOllama }
    }

    /// Frischt die sichtbare Quelle auf. Fällt ein Outpost dabei weg, fallen
    /// seine Modelle sofort mit weg — ein nicht erreichbares Modell ist keine
    /// auswählbare Option.
    func refreshOllamaSource() async {
        await ollama.refresh()
        if ollama.outpostID != nil && !ollama.isOnline {
            removeOutpostModels()
        }
    }

    /// Entfernt alle flüchtigen Outpost-Profile und repariert Verweise darauf.
    /// Das geschieht beim Trennen, beim Wechsel auf einen anderen Rechner und
    /// bei einer fehlgeschlagenen Verbindungsprüfung.
    func removeOutpostModels() {
        let removed = Set(models.filter(\.isOutpost).map(\.id))
        guard !removed.isEmpty else { return }

        models.removeAll(where: \.isOutpost)
        agentTeam.subtract(removed)
        let replacement = models.first?.id
        for index in conversations.indices {
            if let modelID = conversations[index].modelID, removed.contains(modelID) {
                conversations[index].modelID = replacement
            }
        }
        if let modelID = defaultModelID, removed.contains(modelID) {
            defaultModelID = replacement
        }
        persistModels()
        persistConversations()
        persistSettings()
    }

    /// Wechselt auf eine frei eingetragene Ollama-Adresse. Kam die bisherige
    /// Liste von einem Outpost, ist sie an dieser Adresse nicht mehr gültig.
    @discardableResult
    func useOllamaHost(_ host: String) -> Bool {
        let leftOutpost = ollama.outpostID != nil
        guard ollama.use(host: host) else { return false }
        selectedOutpostID = nil
        if leftOutpost { removeOutpostModels() }
        return true
    }
}
