import Foundation
import Observation

/// Zentraler Zustand der App. Hält Projekte, Konversationen, Modelle und
/// Einstellungen und schreibt Änderungen zurück auf die Platte.
@Observable
@MainActor
final class AppState {
    var projects: [Project] = []
    var conversations: [Conversation] = []
    var models: [ModelProfile] = []
    let workspace = ChatWorkspace()
    var selectedConversationID: UUID? {
        get {
            guard case .local(let id) = workspace.activeChat else { return nil }
            return id
        }
        set { workspace.select(newValue.map(ChatReference.local)) }
    }
    @ObservationIgnored private var localChats: [UUID: LocalChatSession] = [:]
    @ObservationIgnored private lazy var emptyChat = LocalChatSession(state: self, conversationID: nil)

    // Modell, Berechtigung und Agent-Modus gehören je Chat. Die drei
    // folgenden Variablen sind Durchgriffe auf den ausgewählten Chat, damit
    // bestehender Code weiterliest wie zuvor — geschrieben wird aber in den
    // Chat, nicht in eine globale Einstellung.
    var selectedModelID: UUID? {
        get { currentConversation?.modelID ?? defaultModelID }
        set {
            if let idx = conversations.firstIndex(where: { $0.id == selectedConversationID }) {
                conversations[idx].modelID = newValue
                persistConversations()
            }
            defaultModelID = newValue
        }
    }
    /// Träger des Modells, solange kein Chat gewählt ist — im Betrieb kaum
    /// erreichbar, da immer ein Chat offen ist.
    var defaultModelID: UUID?

    var permissionLevel: PermissionLevel {
        get { currentConversation?.resolvedPermissionLevel ?? .askOnWrite }
        set {
            guard let idx = conversations.firstIndex(where: { $0.id == selectedConversationID })
            else { return }
            conversations[idx].permissionLevel = newValue
            persistConversations()
        }
    }

    var agentModeEnabled: Bool {
        get { currentConversation?.resolvedAgentMode ?? false }
        set {
            guard let idx = conversations.firstIndex(where: { $0.id == selectedConversationID })
            else { return }
            conversations[idx].agentModeEnabled = newValue
            persistConversations()
        }
    }

    /// Läuft gerade eine Agent-Schleife?
    var isRunning: Bool { localChat(selectedConversationID).isRunning }
    /// Startzeit des laufenden Zuges — Grundlage für die Uhr im Verlauf.
    var runStartedAt: Date? { localChat(selectedConversationID).runStartedAt }
    /// Token des laufenden Zuges, laufend nachgeführt.
    var runInputTokens: Int { localChat(selectedConversationID).runInputTokens }
    var runOutputTokens: Int { localChat(selectedConversationID).runOutputTokens }

    /// Was die Modelle bisher gekostet haben.
    let usage = UsageStore()

    /// Werkzeuge aus Plugin-Servern.
    let mcp = MCPHub()

    /// Die Leitung zu einem laufenden OpenClaw. Steht neben dem lokalen
    /// Agenten, nicht an seiner Stelle: derselbe Verlauf, dieselbe Leiste,
    /// aber die Arbeit macht drüben das Gateway.
    let openClaw = OpenClawHub()

    /// Das Ollama auf diesem Rechner. Steht neben den Anbietern im Netz,
    /// nicht über ihnen: was von hier in die Modellliste wandert, ist danach
    /// ein Profil wie jedes andere.
    let ollama = OllamaService()

    /// Die Suche nach Outposts im Heimnetz. Sie läuft nur, solange der
    /// Ollama-Bereich offen ist — im Hintergrund zu horchen, während niemand
    /// hinsieht, hätte keinen Zweck.
    let outpostBrowser = OutpostBrowser()
    /// Rechner, mit denen schon gekoppelt wurde.
    var outposts: [StoredOutpost] = []
    /// Welcher davon gerade dranhängt. `nil` heißt: das Ollama auf diesem Mac.
    var selectedOutpostID: String?

    let graphify = Graphify()

    /// Agent-Modus: das gewählte Modell führt, die Mannschaft bekommt
    /// Teilaufgaben ab. Der Schalter liegt je Chat — der Durchgriff darauf
    /// steht oben bei den anderen Weiterleitungen; `agentTeam` bleibt als
    /// Besetzung global.
    var agentTeam: Set<UUID> = []
    /// Anstehende Freigaben. Eine Warteschlange, kein Einzelplatz: laufen
    /// mehrere Sub-Agents nebeneinander, fragen auch mehrere gleichzeitig —
    /// mit einem Platz überschriebe der zweite den ersten, dessen Schleife
    /// dann für immer wartet.
    var approvalQueue: [ApprovalRequest] = []
    /// Zuletzt aufgetretener Fehler, für das Banner.
    var lastError: String?
    /// Dialog „Modell hinzufügen“. Liegt hier statt in einer View, damit er
    /// aus Menüs heraus zuverlässig aufgeht.
    var showAddModel = false
    /// Ob das Einstellungsblatt offen ist. Es liegt im Fenster, nicht in einer
    /// eigenen `Settings`-Szene — siehe `SettingsButton`.
    var showSettings = false
    /// Der einmalige Hinweis auf Graphify. Steht offen, bis er weggeklickt
    /// wurde — danach nie wieder.
    var showGraphifyHint = false

    /// Ob der OpenClaw-Bereich überhaupt da ist.
    ///
    /// Aus als Vorgabe, und das ist keine Vorsicht, sondern die Lage: OpenClaw
    /// ist ein zweites Programm, das auf diesem Rechner laufen muss. Wer es
    /// nicht hat, sah bisher trotzdem einen Abschnitt in der Leiste, der nie
    /// etwas zeigt, und eine Verbindung, die im Hintergrund erfolglos wieder
    /// und wieder versucht wurde.
    ///
    /// Über den Speicher gelegt, nicht als `didSet`: Beim Laden wird der
    /// Wert gesetzt, und dabei darf weder etwas geschrieben noch etwas
    /// geschlossen werden. Nur die Umschaltung durch den Nutzer hat Folgen.
    var openClawEnabled: Bool {
        get { storedOpenClawEnabled }
        set {
            guard newValue != storedOpenClawEnabled else { return }
            storedOpenClawEnabled = newValue
            openClaw.isSuspended = !newValue
            persistSettings()
            if !newValue { closeOpenClaw() }
        }
    }

    private var storedOpenClawEnabled = false

    /// Ob der Graphify-Hinweis schon einmal dastand.
    private(set) var sawGraphifyHint = false

    /// Sieht nach, ob Graphify da ist, und zeigt den Hinweis genau einmal —
    /// und nur, wenn es fehlt. Wer es hat, braucht keine Einladung.
    func checkGraphify() async {
        await graphify.refresh()
        guard !sawGraphifyHint, graphify.availability == .missing else { return }
        showGraphifyHint = true
    }

    func dismissGraphifyHint() {
        showGraphifyHint = false
        guard !sawGraphifyHint else { return }
        sawGraphifyHint = true
        persistSettings()
    }

    /// Sorgt dafür, dass für diesen Ordner ein aktueller Graph liegt.
    ///
    /// Läuft im Hintergrund und meldet nichts: Gelingt es, merkt man es an
    /// billigeren Zügen; gelingt es nicht, arbeitet Quarry wie zuvor. Ein
    /// Dialog für etwas, das nur die Kosten senkt, wäre lauter als sein Nutzen.
    func prepareGraph(for folder: URL?) {
        guard let folder else { return }
        Task { await graphify.ensureGraph(in: folder) }
    }

    /// Beim Abschalten bleibt nichts stehen: offene OpenClaw-Spalten gehen zu
    /// und die Leitung wird gekappt. Ein Chat, dessen Bereich es nicht mehr
    /// gibt, wäre sonst weiter zu sehen — und weiter zu bedienen.
    private func closeOpenClaw() {
        for chat in workspace.openChats {
            if case .openClaw = chat { workspace.remove(chat) }
        }
        syncActiveChat()
        Task { await openClaw.disconnect() }
    }
    /// Welcher Bereich im Einstellungsfenster oben steht. Liegt ebenfalls
    /// hier, damit das Menü oben links gezielt einen aufschlagen kann — das
    /// Fenster gehört der Szene, nicht dem Menü.
    var settingsSection: SettingsSection = .models

    init() {
        projects = Persistence.load([Project].self, from: Persistence.projectsFile) ?? []
        conversations = Persistence.load([Conversation].self, from: Persistence.conversationsFile) ?? []
        let storedModels = Persistence.load([ModelProfile].self, from: Persistence.modelsFile) ?? []
        // Ein Outpost ist eine laufende Verbindung, kein dauerhaft erreichbarer
        // Anbieter. Alte Fassungen haben seine Modelle trotzdem gespeichert;
        // nach einem IP-Wechsel erschien derselbe Name deshalb noch einmal.
        // Beim Start bleiben nur dauerhafte Profile übrig.
        models = storedModels.filter { !$0.isOutpost }
        let availableModelIDs = Set(models.map(\.id))
        let fallbackModelID = models.first?.id
        var repairedConversations = false
        for index in conversations.indices {
            guard let modelID = conversations[index].modelID,
                  !availableModelIDs.contains(modelID)
            else { continue }
            conversations[index].modelID = fallbackModelID
            repairedConversations = true
        }
        if storedModels.count != models.count {
            Persistence.save(models, to: Persistence.modelsFile)
        }
        if repairedConversations {
            Persistence.save(conversations, to: Persistence.conversationsFile)
        }
        let settings = Persistence.load(Persistence.Settings.self, from: Persistence.settingsFile)
            ?? Persistence.Settings()
        selectedModelID = settings.selectedModelID.flatMap {
            availableModelIDs.contains($0) ? $0 : nil
        } ?? fallbackModelID
        agentTeam = Set(settings.agentTeam ?? []).intersection(availableModelIDs)
        storedOpenClawEnabled = settings.openClaw ?? false
        openClaw.isSuspended = !storedOpenClawEnabled
        sawGraphifyHint = settings.sawGraphifyHint ?? false
        outposts = settings.outposts ?? []
        // Erst der gekoppelte Rechner, dann eine frei eingetragene Adresse:
        // Wer zuletzt einen Outpost benutzt hat, soll ihn wiederfinden, samt
        // Schlüssel. Ist der Schlüssel weg, fällt es auf dieses Ollama
        // zurück, statt an eine Adresse zu klopfen, die einen verlangt.
        if let savedID = settings.selectedOutpost,
           let outpost = outposts.first(where: { $0.id == savedID }),
           let token = Keychain.get(account: outpost.keychainAccount) {
            ollama.use(
                host: outpost.host, token: token,
                outpostID: outpost.id, outpostName: outpost.name)
            selectedOutpostID = outpost.id
        } else if let savedHost = settings.ollamaHost {
            ollama.use(host: savedHost)
        }
        // Einmalige Übernahme: Chats aus älteren Fassungen kennen weder
        // Berechtigung noch Agent-Modus — beide hingen bisher global hier in
        // den Settings. Sie erben die bislang geltenden Werte, danach gilt
        // alles je Chat. Ohne gespeicherte Settings (frische Installation)
        // startet jeder Chat bei Read only und aus.
        if let savedPermission = settings.permissionLevel {
            for idx in conversations.indices where conversations[idx].permissionLevel == nil {
                conversations[idx].permissionLevel = savedPermission
            }
        }
        if let savedAgentMode = settings.agentMode, savedAgentMode {
            for idx in conversations.indices where conversations[idx].agentModeEnabled == nil {
                conversations[idx].agentModeEnabled = true
            }
        } else {
            for idx in conversations.indices where conversations[idx].agentModeEnabled == nil {
                conversations[idx].agentModeEnabled = false
            }
        }
        selectedConversationID = conversations
            .sorted { $0.updatedAt > $1.updatedAt }.first?.id
    }

    // MARK: - Abgeleitet

    var selectedModel: ModelProfile? {
        models.first { $0.id == selectedModelID }
    }

    /// Der fokussierte Chat; andere Spalten behalten ihren eigenen Zustand.
    var showsOpenClaw: Bool {
        if case .openClaw = workspace.activeChat { return true }
        return false
    }

    /// Die Auswahl betrifft nur die aktive Spalte. Andere Chats bleiben offen.
    func selectLocal(_ id: UUID?) {
        workspace.select(id.map(ChatReference.local))
        syncActiveChat()
    }

    func selectOpenClaw(_ key: String) {
        workspace.select(.openClaw(key))
        syncActiveChat()
    }

    func deleteOpenClaw(_ key: String) async {
        workspace.remove(.openClaw(key))
        await openClaw.delete(key)
        syncActiveChat()
    }

    func focusPane(_ id: UUID) {
        guard workspace.activePaneID != id else { return }
        workspace.focus(id)
        syncActiveChat()
    }

    func closePane(_ id: UUID) {
        workspace.close(id)
        syncActiveChat()
    }

    func openBeside(_ chat: ChatReference, paneID: UUID) -> Bool {
        guard containsChat(chat), workspace.panes.contains(where: { $0.id == paneID }) else { return false }
        workspace.openBeside(chat, paneID: paneID)
        syncActiveChat()
        return true
    }

    func containsChat(_ chat: ChatReference) -> Bool {
        switch chat {
        case .local(let id): return conversations.contains { $0.id == id }
        case .openClaw(let key): return openClaw.sessions.contains { $0.key == key }
        }
    }

    private func syncActiveChat() {
        if case .openClaw(let key) = workspace.activeChat {
            Task {
                guard workspace.activeChat == .openClaw(key), openClaw.selectedKey != key else { return }
                await openClaw.open(key)
            }
        } else if openClaw.selectedKey != nil {
            openClaw.closeSession()
        }
    }

    func localChat(_ id: UUID?) -> LocalChatSession {
        guard let id else { return emptyChat }
        if let chat = localChats[id] { return chat }
        let chat = LocalChatSession(state: self, conversationID: id)
        localChats[id] = chat
        return chat
    }

    var currentConversation: Conversation? {
        conversations.first { $0.id == selectedConversationID }
    }

    var currentProject: Project? {
        guard let projectID = currentConversation?.projectID else { return nil }
        return projects.first { $0.id == projectID }
    }

    /// Arbeitsverzeichnis für Befehle und relative Pfade.
    /// Es begrenzt nichts — absolute Pfade gehen überallhin.
    var workingDirectory: URL {
        currentProject?.folderURL ?? FileManager.default.homeDirectoryForCurrentUser
    }

    var workingDirectoryLabel: String {
        let url = workingDirectory
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return url.path == home ? "~" : url.lastPathComponent
    }

    /// Chats eines Projekts, neueste zuerst.
    func conversations(in projectID: UUID?) -> [Conversation] {
        conversations
            .filter { $0.projectID == projectID }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    /// Chats ohne Projekt — nur sichtbar, wenn es welche gibt.
    var looseConversations: [Conversation] {
        conversations(in: nil)
    }

    var sortedProjects: [Project] {
        projects.sorted { $0.createdAt < $1.createdAt }
    }

    // MARK: - Projekte

    @discardableResult
    func newProject(name: String = Project.defaultName) -> Project {
        let project = Project(name: name)
        projects.append(project)
        persistProjects()
        return project
    }

    func renameProject(_ id: UUID, to name: String) {
        guard let idx = projects.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        projects[idx].name = trimmed
        persistProjects()
    }

    func setFolder(_ url: URL?, for projectID: UUID) {
        guard let idx = projects.firstIndex(where: { $0.id == projectID }) else { return }
        projects[idx].folderPath = url?.path
        persistProjects()
        // Der Ordner ist der Auslöser, nicht das Projekt: Ein Projekt ohne
        // Ordner hat nichts, worüber sich ein Graph legen liesse.
        prepareGraph(for: url)
    }

    func toggleExpansion(_ projectID: UUID) {
        guard let idx = projects.firstIndex(where: { $0.id == projectID }) else { return }
        projects[idx].isExpanded.toggle()
        persistProjects()
    }

    /// Löscht das Projekt und alle Chats darin.
    func deleteProject(_ id: UUID) {
        let doomed = conversations.filter { $0.projectID == id }.map(\.id)
        for conversationID in doomed {
            localChats[conversationID]?.cancelRun()
            workspace.remove(.local(conversationID))
            localChats[conversationID] = nil
        }
        conversations.removeAll { $0.projectID == id }
        projects.removeAll { $0.id == id }
        if workspace.activeChat == nil {
            selectedConversationID = conversations.first?.id
        }
        syncActiveChat()
        persistProjects()
        persistConversations()
    }

    // MARK: - Konversationen

    @discardableResult
    func newConversation(in projectID: UUID? = nil) -> Conversation {
        var convo = Conversation()
        convo.modelID = selectedModelID
        // Neue Chats fangen klein an: nichts schreiben, keine Mannschaft.
        // Beides liegt je Chat und wird hier bewusst nicht geerbt.
        convo.permissionLevel = .readOnly
        convo.agentModeEnabled = false
        convo.projectID = projectID ?? currentConversation?.projectID
        conversations.insert(convo, at: 0)
        selectLocal(convo.id)
        if let projectID = convo.projectID,
           let idx = projects.firstIndex(where: { $0.id == projectID }),
           !projects[idx].isExpanded {
            projects[idx].isExpanded = true
            persistProjects()
        }
        persistConversations()
        // Ein neuer Chat im selben Projekt baut nichts neu, er zieht nur nach —
        // das kostet nichts und hält den Graphen auf dem Stand der Dateien.
        prepareGraph(for: projects.first { $0.id == convo.projectID }?.folderURL)
        return convo
    }

    func deleteConversation(_ id: UUID) {
        localChats[id]?.cancelRun()
        workspace.remove(.local(id))
        localChats[id] = nil
        conversations.removeAll { $0.id == id }
        if workspace.activeChat == nil {
            selectedConversationID = conversations.first?.id
        }
        syncActiveChat()
        persistConversations()
    }

    /// Benennt einen Chat um. Danach lässt `retitleIfNeeded` den Titel in Ruhe.
    func renameConversation(_ id: UUID, to title: String) {
        guard let idx = conversations.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        conversations[idx].title = trimmed
        persistConversations()
    }

    func move(_ conversationID: UUID, to projectID: UUID?) {
        guard let idx = conversations.firstIndex(where: { $0.id == conversationID }) else { return }
        conversations[idx].projectID = projectID
        persistConversations()
    }

    func append(_ message: ChatMessage, to conversationID: UUID) {
        guard let idx = conversations.firstIndex(where: { $0.id == conversationID }) else { return }
        conversations[idx].messages.append(message)
        conversations[idx].updatedAt = Date()
        conversations[idx].retitleIfNeeded()
        persistConversations()
    }

    /// Ersetzt die letzte Assistenten-Nachricht oder hängt eine neue an.
    /// Wird beim Streaming pro Aktualisierung aufgerufen.
    func upsertStreamingAssistant(_ message: ChatMessage, in conversationID: UUID) {
        guard let idx = conversations.firstIndex(where: { $0.id == conversationID }) else { return }
        if let last = conversations[idx].messages.indices.last,
           conversations[idx].messages[last].id == message.id {
            conversations[idx].messages[last] = message
        } else {
            conversations[idx].messages.append(message)
        }
        conversations[idx].updatedAt = Date()
    }

    /// Anzahl Nachrichten in einer Konversation — Marke für `stampRunSummary`.
    func messageCount(in conversationID: UUID) -> Int {
        conversations.first { $0.id == conversationID }?.messages.count ?? 0
    }

    /// Schreibt Dauer und Token eines Zuges an die Nachricht, mit der er endete.
    /// Läuft auch nach Abbruch und Fehler — dann steht dort eben, wie lange
    /// es bis dahin gedauert hat.
    ///
    /// `after` ist die Marke vom Anfang des Zuges. Ohne sie bekäme bei einem
    /// Fehler vor der ersten Antwort der vorherige Zug eine falsche Dauer
    /// verpasst.
    func stampRunSummary(
        seconds: TimeInterval, tokens: Int, in conversationID: UUID, after mark: Int
    ) {
        guard let idx = conversations.firstIndex(where: { $0.id == conversationID }),
              let last = conversations[idx].messages
                .lastIndex(where: { $0.role == .assistant }),
              last >= mark
        else { return }
        conversations[idx].messages[last].duration = seconds
        conversations[idx].messages[last].tokens = tokens > 0 ? tokens : nil
    }

    /// Hält fest, wie groß der zuletzt verschickte Prompt war. Das ist der
    /// Füllstand des Kontextfensters, den der Ring in der Leiste zeigt.
    func stampPromptTokens(_ tokens: Int, in conversationID: UUID) {
        guard tokens > 0,
              let idx = conversations.firstIndex(where: { $0.id == conversationID }),
              conversations[idx].promptTokens != tokens
        else { return }
        conversations[idx].promptTokens = tokens
    }

    /// Schliesst Werkzeugaufrufe, auf die nie ein Ergebnis folgte.
    ///
    /// Beide APIs verlangen, dass unmittelbar auf jeden `tool_use` sein
    /// `tool_result` folgt. Bricht ein Zug dazwischen ab — Stopp-Knopf,
    /// Netzfehler, abgebrochene Leitung —, bleibt der Aufruf offen stehen,
    /// und danach scheitert *jede* weitere Nachricht in diesem Chat mit einem
    /// 400. Der Verlauf ist dauerhaft unbrauchbar, ohne dass man sähe warum:
    /// Der Stopp-Knopf zerstört den Chat, den er anhalten sollte.
    ///
    /// Nachgetragen wird deshalb, was fehlt — im ganzen Verlauf, nicht nur am
    /// Ende: Chats, die vor dieser Reparatur schon zerbrochen sind, werden
    /// beim nächsten Zug wieder brauchbar. Für das Modell steht dort dann,
    /// was auch stimmt: Der Aufruf ist nicht durchgelaufen.
    func closeOpenToolCalls(in conversationID: UUID, note: String = "Cancelled.") {
        guard let idx = conversations.firstIndex(where: { $0.id == conversationID }) else { return }

        var messages = conversations[idx].messages
        var index = 0
        var repaired = false

        while index < messages.count {
            guard messages[index].role == .assistant else {
                index += 1
                continue
            }
            let calls = Self.blockIDs(in: messages[index], type: "tool_use", key: "id")
            guard !calls.isEmpty else {
                index += 1
                continue
            }

            let answered = index + 1 < messages.count
                ? Self.blockIDs(in: messages[index + 1], type: "tool_result", key: "tool_use_id")
                : []
            let missing = calls.filter { !answered.contains($0) }
            guard !missing.isEmpty else {
                index += 1
                continue
            }

            let fillIn = missing.map { ToolRunner.result(id: $0, text: note, isError: true) }
            if !answered.isEmpty {
                // Steht dort schon eine Ergebnisnachricht, gehören die
                // fehlenden hinein und nicht davor: Werkzeugergebnisse müssen
                // am Anfang ihrer Nachricht stehen, und zwei Nachrichten
                // hintereinander wären auf zwei Wegen zu verstehen.
                messages[index + 1].content.insert(contentsOf: fillIn, at: 0)
            } else {
                messages.insert(ChatMessage(role: .user, content: fillIn), at: index + 1)
            }
            repaired = true
            index += 2
        }

        guard repaired else { return }
        conversations[idx].messages = messages
        conversations[idx].updatedAt = Date()
    }

    private static func blockIDs(in message: ChatMessage, type: String, key: String) -> [String] {
        message.content.compactMap { block in
            guard block["type"]?.stringValue == type,
                  let id = block[key]?.stringValue, !id.isEmpty
            else { return nil }
            return id
        }
    }

    // MARK: - Modelle

    /// Legt ein Modell an. Gibt `false` zurück, wenn der Key nicht in die
    /// Keychain geschrieben werden konnte — dann wird auch kein Eintrag
    /// angelegt, sonst stünde da ein Modell ohne Schlüssel.
    @discardableResult
    func addModel(
        id modelID: String,
        displayName: String,
        apiKey: String,
        flavor: APIFlavor = .anthropic,
        baseURL: String = "",
        providerID: String? = nil,
        outpostID: String? = nil
    ) -> Bool {
        let trimmedID = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedLabel = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedURL = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        // Ein Ollama auf diesem Rechner will keinen Schlüssel. Ihn trotzdem
        // zu verlangen, hielte den ganzen lokalen Teil der Landschaft draußen.
        let needsKey = Provider.find(providerID)?.needsKey ?? true

        guard !trimmedID.isEmpty else {
            lastError = "The model ID must not be empty."
            return false
        }
        guard !trimmedKey.isEmpty || !needsKey else {
            lastError = "This provider needs an API key."
            return false
        }
        let effectiveURL = trimmedURL.isEmpty
            ? (Provider.find(providerID)?.baseURL ?? "")
            : trimmedURL
        if !effectiveURL.isEmpty, URL(string: effectiveURL)?.scheme == nil {
            lastError = "The base URL needs a scheme, e.g. https://…"
            return false
        }

        let profile = ModelProfile(
            name: trimmedID,
            displayName: trimmedLabel.isEmpty ? nil : trimmedLabel,
            flavor: flavor,
            baseURL: effectiveURL.isEmpty ? nil : effectiveURL,
            providerID: providerID,
            outpostID: outpostID)

        if !trimmedKey.isEmpty,
           let failure = Keychain.set(trimmedKey, account: profile.keychainAccount) {
            lastError = "Could not store the API key: \(failure)"
            return false
        }

        models.append(profile)
        if selectedModelID == nil { selectedModelID = profile.id }
        persistModels()
        persistSettings()
        return true
    }

    func deleteModel(_ id: UUID) {
        guard let profile = models.first(where: { $0.id == id }) else { return }
        if let failure = Keychain.delete(account: profile.keychainAccount) {
            lastError = failure
            return
        }
        models.removeAll { $0.id == id }
        if selectedModelID == id { selectedModelID = models.first?.id }
        persistModels()
        persistSettings()
    }

    /// Stellt ein bestehendes Profil auf ein anderes Modell desselben
    /// Endpunkts um. Der Schlüssel bleibt, wo er ist — er hängt am Profil,
    /// nicht am Modell, und für den Anbieter ändert sich nichts.
    /// Setzt die Fenstergröße eines Modells. `nil` gibt es der Annahme zurück.
    func setContextTokens(_ tokens: Int?, for id: UUID) {
        guard let index = models.firstIndex(where: { $0.id == id }),
              models[index].contextTokens != tokens
        else { return }
        models[index].contextTokens = tokens.map {
            min(ModelProfile.contextRange.upperBound, max(ModelProfile.contextRange.lowerBound, $0))
        }
        persistModels()
    }

    func retarget(_ id: UUID, to modelID: String, displayName: String?) {
        guard let index = models.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        models[index].name = trimmed
        // Einen mitgelieferten Klartextnamen übernehmen wir, einen leeren
        // löschen wir — dann kürzt `label` die neue ID wieder selbst. Einen
        // selbst vergebenen Namen fassen wir nicht an.
        if let displayName {
            let name = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
            models[index].displayName = name.isEmpty ? nil : name
        }
        persistModels()
    }

    func apiKey(for profile: ModelProfile) -> String? {
        Keychain.get(account: profile.keychainAccount)
    }

    /// Der Schlüssel, mit dem dieses Profil losfahren kann.
    ///
    /// `nil` heißt: einer wird gebraucht und fehlt. Ein leerer String heißt:
    /// der Anbieter will gar keinen — lokale Server etwa weisen einen
    /// mitgeschickten leeren Bearer teils sogar zurück.
    func resolvedKey(for profile: ModelProfile) -> String? {
        modelKey(for: profile).value
    }

    func modelKey(for profile: ModelProfile) -> Keychain.Lookup {
        // Outpost-Modelle leben nur, solange genau diese Leitung online ist.
        // Ihr Schlüssel gehört dem gekoppelten Rechner und wird nicht noch
        // einmal je flüchtigem Modellprofil in die Keychain kopiert.
        if profile.isOutpost {
            guard profile.outpostID == ollama.outpostID,
                  profile.resolvedBaseURL == ollama.apiBaseURL,
                  !ollama.token.isEmpty
            else { return .missing }
            return .found(ollama.token)
        }
        // Editing a remote profile into a keyless local endpoint must never
        // send its previous provider's saved credential to that endpoint.
        if profile.provider?.needsKey == false { return .found("") }
        return Keychain.lookup(account: profile.keychainAccount)
    }

    // MARK: - Mannschaft

    /// Modelle, an die delegiert werden darf: alle aus der Mannschaft, die es
    /// noch gibt und die nicht selbst das Lead-Modell sind.
    var teamModels: [ModelProfile] {
        guard agentModeEnabled else { return [] }
        return models.filter { agentTeam.contains($0.id) && $0.id != selectedModelID }
    }

    func toggleTeamMembership(_ id: UUID) {
        if agentTeam.contains(id) {
            agentTeam.remove(id)
        } else {
            agentTeam.insert(id)
        }
        persistSettings()
    }

    // MARK: - Laufsteuerung

    func setRunTask(_ task: Task<Void, Never>?) {
        localChat(selectedConversationID).setRunTask(task)
    }

    func cancelRun() {
        localChat(selectedConversationID).cancelRun()
    }

    // MARK: - Freigaben

    /// Die Freigabe, die gerade im Dialog steht.
    var pendingApproval: ApprovalRequest? { approvalQueue.first }

    func requestApproval(_ request: ApprovalRequest) {
        approvalQueue.append(request)
    }

    func resolveApproval(_ request: ApprovalRequest, allow: Bool) {
        request.decide(allow)
        approvalQueue.removeAll { $0 === request }
    }

    func denyAllApprovals() {
        let waiting = approvalQueue
        approvalQueue = []
        for request in waiting { request.decide(false) }
    }

    func denyApprovals(for conversationID: UUID) {
        let waiting = approvalQueue.filter { $0.conversationID == conversationID }
        approvalQueue.removeAll { $0.conversationID == conversationID }
        for request in waiting { request.decide(false) }
    }

    // MARK: - Persistenz

    func persistProjects() {
        Persistence.save(projects, to: Persistence.projectsFile)
    }

    func persistConversations() {
        Persistence.save(conversations, to: Persistence.conversationsFile)
    }

    func persistModels() {
        // Modelle eines Outposts sind die momentane Sicht auf einen anderen
        // Rechner. Sie würden nach einem Neustart oder einer neuen IP zu
        // veralteten, doppelten Einträgen werden und gehören nicht auf Platte.
        Persistence.save(models.filter { !$0.isOutpost }, to: Persistence.modelsFile)
    }

    func persistSettings() {
        let durableSelectedModelID = selectedModel.flatMap { model in
            model.isOutpost ? models.first(where: { !$0.isOutpost })?.id : model.id
        }
        Persistence.save(
            Persistence.Settings(
                selectedModelID: durableSelectedModelID,
                permissionLevel: permissionLevel,
                agentMode: agentModeEnabled,
                agentTeam: Array(agentTeam),
                openClaw: openClawEnabled,
                ollamaHost: ollama.outpostID == nil && ollama.host != OllamaService.defaultHost
                    ? ollama.host : nil,
                outposts: outposts.isEmpty ? nil : outposts,
                selectedOutpost: selectedOutpostID,
                sawGraphifyHint: sawGraphifyHint),
            to: Persistence.settingsFile)
    }
}
