import AppKit
import CoreTransferable
import SwiftUI

@MainActor
enum ModelManagementTests {
    private static var passed = 0

    static func run() async throws -> Int {
        test("models move down and up without changing chat selections or teams") { state in
            let order = state.models.map(\.id)
            let selected = state.selectedModelID
            let team = state.agentTeam
            let chats = state.conversations.map(\.modelID)
            precondition(state.moveModel(order[0], to: order[2]))
            precondition(state.models.map(\.id) == [order[1], order[2], order[0]])
            precondition(state.moveModel(order[0], to: order[1]))
            precondition(state.models.map(\.id) == order)
            precondition(state.selectedModelID == selected && state.agentTeam == team)
            precondition(state.conversations.map(\.modelID) == chats)
        }
        test("model ordering survives reloading") { state in
            state.moveModel(state.models[0].id, to: state.models[2].id)
            precondition(AppState().models == state.models)
        }
        test("invalid and self drops leave model order unchanged") { state in
            let original = state.models
            precondition(!state.moveModel(original[0].id, to: original[0].id))
            precondition(!state.moveModel(UUID(), to: original[1].id))
            precondition(!state.moveModel(original[0].id, to: UUID()))
            precondition(state.models == original)
        }
        test("editing preserves profile identity, context, selections and key account") { state in
            let original = state.models[0]
            let chat = state.localChat(state.conversations[0].id)
            let team = state.agentTeam
            precondition(edit(state, name: " corrected-id ", label: " Correct name "))
            let saved = state.models[0]
            precondition(saved.name == "corrected-id" && saved.displayName == "Correct name")
            precondition(saved.id == original.id && saved.keychainAccount == original.keychainAccount)
            precondition(saved.contextTokens == original.contextTokens && state.models.count == 3)
            precondition(chat.selectedModel?.label == "Correct name" && state.agentTeam == team)
            precondition(AppState().models == state.models)
        }
        test("editing a reordered model updates its identity, not its old position") { state in
            let id = state.models[0].id
            state.moveModel(id, to: state.models[2].id)
            precondition(edit(state, id: id, label: "Moved and edited"))
            precondition(state.models[2].id == id && state.models[2].label == "Moved and edited")
            precondition(state.models[0].label == "Model B")
        }
        test("blank display names restore the automatic label") { state in
            precondition(edit(state, name: "test-model-3", label: "  "))
            precondition(state.models[0].displayName == nil)
            precondition(state.models[0].label == ModelProfile.shortLabel(for: "test-model-3"))
        }
        test("invalid edits do not touch profiles or stored keys") { state in
            let original = state.models
            for endpoint in ["invalid", "ftp://example.invalid", "https://user:pass@example.invalid"] {
                precondition(!edit(state, endpoint: endpoint, key: "replacement"))
            }
            precondition(!edit(state, name: "  ", key: "replacement"))
            precondition(!edit(state, id: UUID(), key: "replacement"))
            precondition(state.models == original)
        }
        test("a saved key cannot silently follow an endpoint change") { state in
            let original = state.models
            for endpoint in ["https://other.invalid/v1", "http://example.invalid/v1", "https://example.invalid:444/v1"] {
                precondition(!edit(state, endpoint: endpoint))
            }
            precondition(state.models == original)
            precondition(edit(state, endpoint: "https://EXAMPLE.invalid:443/v2"))
        }
        test("replacing a key writes to the existing profile account") { state in
            let account = state.models[0].keychainAccount
            var writes = 0
            precondition(edit(state, endpoint: "https://new.invalid/v1", key: " new-key ") { key, target in
                precondition(key == "new-key" && target == account)
                writes += 1
                return nil
            })
            precondition(writes == 1 && state.models[0].resolvedBaseURL == "https://new.invalid/v1")
        }
        test("a failed key replacement leaves the old profile intact") { state in
            let original = state.models
            precondition(!edit(state, label: "Do not save", key: "replacement") { _, _ in "Fixture failure" })
            precondition(state.models == original && state.lastError?.contains("Fixture failure") == true)
        }
        test("editing into a keyless endpoint never resolves an old remote credential") { state in
            let provider = Provider.all.first { $0.kind == .local && !$0.needsKey }!
            let model = state.models[0]
            precondition(state.updateModel(model.id, modelID: "local", displayName: "Local", apiKey: "",
                                          flavor: provider.flavor, baseURL: provider.baseURL, providerID: provider.id))
            precondition(state.resolvedKey(for: state.models[0]) == "")
        }
        test("a local model brings the window Ollama reports, not the family guess") { state in
            let model = OllamaModel(name: "qwen3:14b", sizeBytes: 9_300_000_000,
                                    parameterSize: "14.8B", quantization: "Q4_K_M",
                                    contextTokens: 40_960, capabilities: ["completion", "tools"])
            precondition(state.addOllamaModel(model))
            let profile = state.ollamaProfile(named: "qwen3:14b")!
            // Die Annahme läge bei 128k — mehr als das Dreifache des Fensters,
            // das dieses Modell wirklich hält.
            precondition(profile.assumedContextTokens == 128_000)
            precondition(profile.contextTokens == 40_960 && !profile.isContextAssumed)
            precondition(profile.isOllama && profile.label == "qwen3:14b")
            precondition(state.resolvedKey(for: profile) == "")
            precondition(AppState().models == state.models)
        }
        test("a local model without a reported window keeps the assumption") { state in
            precondition(state.addOllamaModel(OllamaModel(name: "mystery:latest", sizeBytes: 0)))
            let profile = state.ollamaProfile(named: "mystery:latest")!
            // Nichts gewusst heißt nichts gesetzt: das Profil zieht später von
            // selbst nach, wenn sich die Annahme ändert.
            precondition(profile.contextTokens == nil && profile.isContextAssumed)
            precondition(profile.label == "mystery")
        }
        test("the same local model on another machine is a separate entry") { state in
            let model = OllamaModel(name: "qwen3:8b", sizeBytes: 0, contextTokens: 40_960)
            precondition(state.addOllamaModel(model))
            precondition(state.addOllamaModel(model), "Adding twice must not add twice")
            precondition(state.ollamaModels.count == 1)
            precondition(state.ollama.use(host: "gpu.invalid:11434"))
            precondition(state.ollama.host == "http://gpu.invalid:11434")
            // Vom neuen Rechner aus ist der alte Eintrag keiner: derselbe Name,
            // aber eine andere Adresse.
            precondition(state.ollamaProfile(named: "qwen3:8b") == nil)
            precondition(state.addOllamaModel(model) && state.ollamaModels.count == 2)
            state.removeOllamaModel(model)
            precondition(state.ollamaModels.count == 1 && state.models.count == 4)
        }
        test("an address Ollama could not listen on leaves the old one standing") { state in
            let service = state.ollama
            precondition(service.host == OllamaService.defaultHost)
            for bad in ["ftp://box.invalid", "http://", "not a url", "://11434"] {
                precondition(!service.use(host: bad), "\(bad) must not be accepted")
                precondition(service.host == OllamaService.defaultHost)
            }
            // Leer heißt zurück zur Vorgabe, nicht abgelehnt.
            precondition(service.use(host: "  ") && service.host == OllamaService.defaultHost)
            precondition(service.use(host: "https://gpu.invalid:443"))
            precondition(service.apiBaseURL == "https://gpu.invalid:443/v1")
        }
        test("a pinned num_ctx beats what the weights would allow") { _ in
            let show = try! JSONValue.from(jsonString: """
                {"parameters": "num_ctx  32768\\nstop  \\"<|im_end|>\\"\\ntemperature  0.6",
                 "model_info": {"qwen3.context_length": 40960, "qwen3.block_count": 36}}
                """)
            // Was das Modelfile festnagelt, lädt Ollama — alles darüber
            // schneidet es weg, also gilt diese Zahl und nicht die größere.
            precondition(OllamaService.contextTokens(from: show) == 32_768)
        }
        test("without a pinned window the weights answer, whatever the family is called") { _ in
            for (family, expected) in [("llama", 131_072), ("qwen35", 262_144)] {
                let show = try! JSONValue.from(jsonString: """
                    {"model_info": {"\(family).context_length": \(expected)}}
                    """)
                precondition(OllamaService.contextTokens(from: show) == expected)
            }
            // Ein Modell mit eingebautem Sehteil führt zwei solche Felder.
            // Gemeint ist das des Modells, nicht das des Teils — und ein
            // Wörterbuch hat keine Reihenfolge, die das von selbst träfe.
            let vision = try! JSONValue.from(jsonString: """
                {"model_info": {"qwen35.vision.context_length": 4096,
                                "qwen35.context_length": 262144}}
                """)
            precondition(OllamaService.contextTokens(from: vision) == 262_144)
            precondition(OllamaService.contextTokens(from: .object(["model_info": .object([:])])) == nil)
            precondition(OllamaService.contextTokens(from: .object([:])) == nil)
        }
        test("a local Ollama needs no key, an outpost does") { state in
            // Der ganze Grund für zwei Anbieter statt einem: Das Ollama auf
            // diesem Mac will keinen Schlüssel, das hinter einem Outpost
            // verlangt einen. Fiele beides zusammen, bekäme der Outpost den
            // Freibrief des lokalen — und schickte gar nichts mit.
            precondition(Provider.find(Provider.ollamaID)?.needsKey == false)
            precondition(Provider.find(Provider.outpostID)?.needsKey == true)

            let local = ModelProfile(name: "qwen3:8b", flavor: .openAI,
                                     baseURL: "http://localhost:11434/v1",
                                     providerID: Provider.ollamaID)
            let remote = ModelProfile(name: "qwen3:8b", flavor: .openAI,
                                      baseURL: "http://192.168.178.20:11435/v1",
                                      providerID: Provider.outpostID)
            state.models = [local, remote]

            // Leerer Schlüssel heißt „will keinen“, nil heißt „braucht einen
            // und hat keinen“. Der Unterschied ist hier die ganze Aussage.
            precondition(state.resolvedKey(for: local) == "")
            precondition(state.resolvedKey(for: remote) == nil)
            precondition(local.isOllama && !local.isOutpost)
            precondition(remote.isOllama && remote.isOutpost)
            // Die Quelle bleibt auch in gemischten Modelllisten sofort
            // sichtbar: lokales Ollama und Quarry Outpost sind eigene Marken.
            precondition(local.glyph == .ollama && remote.glyph == .outpost)
        }
        test("a paired outpost survives reloading") { state in
            let outpost = StoredOutpost(id: "abc123", name: "Johans PC",
                                        host: "http://192.168.178.20:11435")
            state.remember(outpost)
            precondition(state.outposts == [outpost])
            precondition(outpost.keychainAccount == "outpost-abc123")
            precondition(AppState().outposts == [outpost])

            // Zweimal merken darf nicht zweimal eintragen.
            state.remember(outpost)
            precondition(state.outposts.count == 1)
        }
        test("an outpost that moved is recognised by its id, not its address") { state in
            state.remember(StoredOutpost(id: "abc123", name: "Johans PC",
                                         host: "http://192.168.178.20:11435"))
            // Genau der Fall, für den die Kennung da ist: Der Router hat über
            // Nacht neu verteilt, und der Rechner heißt jetzt anders.
            state.reconcile(FoundOutpost(id: "abc123", name: "Johans neuer PC",
                                         host: "192.168.178.44", port: 11435,
                                         ollamaUp: true, modelCount: 3))
            precondition(state.outposts[0].host == "http://192.168.178.44:11435")
            precondition(state.outposts[0].name == "Johans neuer PC")
            precondition(AppState().outposts == state.outposts)

            // Ein Fund ohne aufgelöste Adresse darf die gute nicht ersetzen.
            state.reconcile(FoundOutpost(id: "abc123", name: "Johans neuer PC",
                                         host: "", port: 11435,
                                         ollamaUp: true, modelCount: 3))
            precondition(state.outposts[0].host == "http://192.168.178.44:11435")

            // Und ein fremder Rechner geht die Liste nichts an.
            state.reconcile(FoundOutpost(id: "other", name: "Fremd", host: "10.0.0.9",
                                         port: 11435, ollamaUp: true, modelCount: 1))
            precondition(state.outposts.count == 1)
        }
        test("outpost models are session-only and old saved copies are migrated away") { state in
            let remote = ModelProfile(
                name: "qwen3:8b", flavor: .openAI,
                baseURL: "http://192.168.178.20:11435/v1",
                providerID: Provider.outpostID, outpostID: "pc-a")
            let durable = state.models
            state.models.append(remote)
            state.conversations[0].modelID = remote.id
            state.agentTeam.insert(remote.id)

            // So sah die Datei einer älteren Fassung aus. Beim nächsten Start
            // verschwindet das flüchtige Profil samt ungültigen Verweisen.
            Persistence.save(state.models, to: Persistence.modelsFile)
            Persistence.save(state.conversations, to: Persistence.conversationsFile)
            state.persistSettings()

            let reloaded = AppState()
            precondition(reloaded.models == durable)
            precondition(reloaded.models.allSatisfy { !$0.isOutpost })
            precondition(reloaded.conversations.allSatisfy { conversation in
                conversation.modelID == nil
                    || reloaded.models.contains { $0.id == conversation.modelID }
            })
            precondition(!reloaded.agentTeam.contains(remote.id))
        }
        test("reconnecting an outpost cannot duplicate its models") { state in
            let model = OllamaModel(name: "qwen3:8b", sizeBytes: 0, contextTokens: 40_960)
            state.ollama.use(host: "http://192.168.178.20:11435", token: "first",
                             outpostID: "pc-a", outpostName: "A")
            precondition(state.addOllamaModel(model))
            precondition(state.addOllamaModel(model))
            precondition(state.models.filter(\.isOutpost).count == 1)

            state.removeOutpostModels()
            state.ollama.use(host: "http://192.168.178.44:11435", token: "second",
                             outpostID: "pc-a", outpostName: "A")
            precondition(state.addOllamaModel(model))
            precondition(state.models.filter(\.isOutpost).count == 1)
            precondition(state.ollamaProfile(named: model.name)?.resolvedBaseURL
                         == "http://192.168.178.44:11435/v1")
            precondition(AppState().models.allSatisfy { !$0.isOutpost })
        }
        test("disconnecting removes outpost models from chats and agent teams") { state in
            let model = OllamaModel(name: "qwen3:8b", sizeBytes: 0)
            state.ollama.use(host: "http://192.168.178.20:11435", token: "secret",
                             outpostID: "pc-a", outpostName: "A")
            precondition(state.addOllamaModel(model))
            let remoteID = state.ollamaProfile(named: model.name)!.id
            state.conversations[0].modelID = remoteID
            state.defaultModelID = remoteID
            state.agentTeam.insert(remoteID)

            state.removeOutpostModels()
            precondition(state.models.allSatisfy { !$0.isOutpost })
            precondition(state.conversations[0].modelID != remoteID)
            precondition(state.defaultModelID != remoteID)
            precondition(!state.agentTeam.contains(remoteID))
        }
        test("an outpost that quits and comes back leaves no second copy") { state in
            // Der gemeldete Fall: Outpost beenden, neu starten, neu verbinden —
            // und das Modell stand danach zweimal in der Liste.
            let outpost = StoredOutpost(id: "restart-\(UUID().uuidString)",
                                        name: "PC", host: "http://192.168.178.20:11435")
            state.remember(outpost)
            // Wie nach dem Koppeln: Quelle samt Schlüssel, ohne Netzverkehr.
            state.ollama.use(host: outpost.host, token: "token-1",
                             outpostID: outpost.id, outpostName: outpost.name)
            state.selectedOutpostID = outpost.id

            let model = OllamaModel(name: "qwen3:8b", sizeBytes: 5_230_000_000,
                                    parameterSize: "8.2B", quantization: "Q4_K_M",
                                    modifiedAt: nil, contextTokens: 41_000,
                                    capabilities: ["tools"])
            precondition(state.addOllamaModel(model))
            precondition(state.models.filter { $0.name == "qwen3:8b" }.count == 1)

            // Outpost geht aus: Seine Modelle sind flüchtig und verschwinden.
            state.removeOutpostModels()
            precondition(!state.models.contains { $0.isOutpost })

            // Er kommt zurück — unter neuer Adresse, wie nach einem Neustart
            // des Routers, und mit neuem Token, wie nach erneutem Koppeln.
            state.reconcile(FoundOutpost(id: outpost.id, name: "PC",
                                         host: "192.168.178.44", port: 11435,
                                         ollamaUp: true, modelCount: 1))
            state.ollama.use(host: state.outposts[0].host, token: "token-2",
                             outpostID: outpost.id, outpostName: "PC")
            precondition(state.addOllamaModel(model))
            precondition(state.addOllamaModel(model))

            // Einmal, nicht zweimal — und mit der neuen Adresse.
            let entries = state.models.filter { $0.name == "qwen3:8b" }
            precondition(entries.count == 1)
            precondition(entries[0].resolvedBaseURL == "http://192.168.178.44:11435/v1")
            precondition(entries[0].outpostID == outpost.id)

            // Aufräumen: Dieses Profil trägt einen Schlüssel in der Keychain.
            for profile in state.models where profile.isOutpost { state.deleteModel(profile.id) }
            state.forgetOutpost(outpost)
        }
        test("forgetting an outpost takes it out and lets go of the source") { state in
            let outpost = StoredOutpost(id: "gone-\(UUID().uuidString)", name: "Alt",
                                        host: "http://192.168.178.20:11435")
            state.remember(outpost)
            state.selectedOutpostID = outpost.id
            state.forgetOutpost(outpost)
            precondition(state.outposts.isEmpty)
            // Der Bereich darf nicht auf einen Rechner zeigen, den es hier
            // nicht mehr gibt — sonst klopfte er weiter an eine Tür ohne
            // Schlüssel.
            precondition(state.selectedOutpostID == nil)
            precondition(state.ollama.host == OllamaService.defaultHost)
            precondition(state.ollama.token.isEmpty)
            precondition(state.ollama.providerID == Provider.ollamaID)
            precondition(AppState().outposts.isEmpty)
        }
        test("pointing at an outpost switches endpoint, key and provider together") { state in
            let service = state.ollama
            precondition(service.providerID == Provider.ollamaID && service.sourceLabel == "This Mac")
            precondition(service.use(host: "http://192.168.178.20:11435", token: "secret",
                                     outpostID: "abc123", outpostName: "Johans PC"))
            precondition(service.apiBaseURL == "http://192.168.178.20:11435/v1")
            precondition(service.providerID == Provider.outpostID)
            precondition(service.sourceLabel == "Johans PC")
            // Zurück heißt wirklich zurück: Der Schlüssel des fremden
            // Rechners darf nicht am hiesigen Ollama hängen bleiben.
            service.useThisMac()
            precondition(service.token.isEmpty && service.outpostID == nil)
            precondition(service.providerID == Provider.ollamaID)
            precondition(service.apiBaseURL == "http://localhost:11434/v1")
        }
        let reference = ModelDragReference(id: UUID())
        let provider = NSItemProvider()
        provider.register(reference)
        let decoded = try await withCheckedThrowingContinuation { continuation in
            _ = provider.loadTransferable(type: ModelDragReference.self) { continuation.resume(with: $0) }
        }
        precondition(decoded.id == reference.id)
        precondition(!provider.hasItemConformingToTypeIdentifier("com.johan.Quarry.chat"))
        passed += 1
        print("PASS model drag payload round trips separately from chat and file payloads")

        try await nativeReordering()
        return passed
    }

    private static func fixture() -> AppState {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("quarry-model-tests-\(UUID().uuidString)", isDirectory: true)
        try! FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        Persistence.directory = directory
        let state = AppState()
        state.models = ["A", "B", "C"].map {
            ModelProfile(name: "model-\($0.lowercased())", displayName: "Model \($0)",
                         flavor: .openAI, baseURL: "https://example.invalid/v1",
                         providerID: Provider.customOpenAI.id, contextTokens: 64_000)
        }
        state.conversations = state.models.map { Conversation(title: $0.label, modelID: $0.id) }
        state.selectLocal(state.conversations[0].id)
        state.agentTeam = [state.models[1].id]
        return state
    }

    private static func test(_ name: String, _ body: (AppState) -> Void) {
        body(fixture())
        passed += 1
        print("PASS \(name)")
    }

    private static func edit(
        _ state: AppState, id: UUID? = nil, name: String = "corrected-model",
        label: String = "Corrected", endpoint: String? = nil, key: String = "",
        storeKey: @MainActor (String, String) -> String? = { _, _ in
            preconditionFailure("This edit must not write to the keychain")
        }
    ) -> Bool {
        state.updateModel(id ?? state.models[0].id, modelID: name, displayName: label, apiKey: key,
                          flavor: .openAI, baseURL: endpoint ?? "https://example.invalid/v1",
                          providerID: Provider.customOpenAI.id, storeKey: storeKey)
    }

    private static func nativeReordering() async throws {
        _ = NSApplication.shared
        let state = fixture()
        let original = state.models.map(\.id)
        var selections = 0
        let host = NSHostingView(rootView:
            VStack(alignment: .leading, spacing: 1) {
                ModelPickerList(selectedID: original[0]) { _ in selections += 1 }
            }.padding(6).frame(width: 250).environment(state).quarryScheme())
        host.frame = NSRect(x: 0, y: 0, width: 250, height: 120)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.close() }
        window.layoutIfNeeded()
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()
        var boards: [NSPasteboard] = []
        defer { boards.forEach { $0.releaseGlobally() } }

        for (targetIndex, expected) in [(2, [original[1], original[2], original[0]]), (0, original)] {
            let targets = destinations(in: host).sorted {
                $0.convert($0.bounds, to: host).minY < $1.convert($1.bounds, to: host).minY
            }
            precondition(targets.count == 3, "Each model row must accept model drops")
            let target = targets[targetIndex]
            let point = target.convert(NSPoint(x: target.bounds.midX, y: target.bounds.midY), to: nil)
            let board = NSPasteboard(name: .init("quarry-model-drop-\(UUID().uuidString)"))
            boards.append(board)
            let item = NSPasteboardItem()
            item.setData(try JSONEncoder().encode(ModelDragReference(id: original[0])),
                         forType: .init("com.johan.Quarry.model"))
            precondition(board.writeObjects([item]))
            let drag = FixtureDraggingInfo(window: window, pasteboard: board, location: point)
            precondition(!target.draggingEntered(drag).isEmpty)
            _ = target.draggingUpdated(drag)
            precondition(target.prepareForDragOperation(drag))
            precondition(target.performDragOperation(drag))
            target.concludeDragOperation(drag)
            target.draggingEnded(drag)
            for _ in 0..<200 where state.models.map(\.id) != expected {
                try await Task.sleep(for: .milliseconds(10))
            }
            precondition(state.models.map(\.id) == expected)
            precondition(selections == 0 && state.selectedModelID == original[0])
            host.layoutSubtreeIfNeeded()
            host.displayIfNeeded()
        }
        passed += 1
        print("PASS native model-menu drops reorder in both directions without selecting a model")
    }

    private static func destinations(in view: NSView) -> [NSView] {
        let children = view.subviews.flatMap { destinations(in: $0) }
        if !children.isEmpty { return children }
        return view.registeredDraggedTypes.contains(.init("public.data")) ? [view] : []
    }

    static func render(in directory: URL) throws {
        let state = fixture()
        try render(ModelSettingsView().environment(state), size: NSSize(width: 680, height: 540),
                   to: directory.appendingPathComponent("model-settings.png"))
        state.settingsSection = .ollama
        try render(ModelSettingsView(startsSettingsServices: false).environment(state),
                   size: NSSize(width: 680, height: 540),
                   to: directory.appendingPathComponent("ollama-settings.png"))
        state.settingsSection = .models
        try render(AddModelSheet(model: state.models[0]).environment(state), size: NSSize(width: 460, height: 710),
                   to: directory.appendingPathComponent("model-editor.png"))
        try render(VStack(alignment: .leading, spacing: 1) {
            QuarryMenuSection(title: "Models")
            ModelPickerList(selectedID: state.models[0].id) { _ in }
        }.padding(6).environment(state), size: NSSize(width: 250, height: 160),
                   to: directory.appendingPathComponent("model-picker.png"))
    }

    private static func render<V: View>(_ view: V, size: NSSize, to url: URL) throws {
        let host = NSHostingView(rootView: view.background(Theme.surface).quarryScheme())
        host.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.close() }
        window.layoutIfNeeded()
        host.layoutSubtreeIfNeeded()
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
            preconditionFailure("Could not render the model controls")
        }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])!.write(to: url)
        print("Rendered \(url.path)")
    }
}
