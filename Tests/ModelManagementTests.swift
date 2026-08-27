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
        try render(ModelSettingsView().environment(state), size: NSSize(width: 560, height: 430),
                   to: directory.appendingPathComponent("model-settings.png"))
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
