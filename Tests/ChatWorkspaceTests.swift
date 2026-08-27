import AppKit
import CoreTransferable
import SwiftUI

// The app entry point is excluded when this standalone regression suite is built.
enum QuarryWindow { static let store = "clawhub-store" }

@main
@MainActor
enum ChatWorkspaceTests {
    private static var passed = 0
    private static var testDirectory: URL!

    static func main() async throws {
        testDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("quarry-workspace-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: testDirectory, withIntermediateDirectories: true)
        // Redirect before constructing any app objects. No real chats, settings,
        // credentials, gateway connections or model requests are touched.
        Persistence.directory = testDirectory

        test("completed drop cannot be highlighted by late hover updates") {
            let feedback = ChatDropFeedback()
            feedback.begin()
            feedback.target(.chat)
            expect(feedback.kind == .chat)
            feedback.finish()
            feedback.target(.chat)
            expect(feedback.kind == nil)
        }
        test("new drag can show feedback after the previous drop ended") {
            let feedback = ChatDropFeedback()
            feedback.finish()
            feedback.begin()
            feedback.target(.file)
            expect(feedback.kind == .file)
        }
        test("late completion cannot clear feedback for a newer drag") {
            let feedback = ChatDropFeedback()
            feedback.begin()
            let old = feedback.generation
            feedback.finish()
            feedback.begin()
            feedback.target(.chat)
            feedback.finish(generation: old)
            expect(feedback.kind == .chat)
        }
        test("leaving and reentering a pane within a drag restores feedback") {
            let feedback = ChatDropFeedback()
            feedback.begin()
            feedback.target(.chat)
            feedback.clear()
            expect(feedback.kind == nil)
            feedback.target(.chat)
            expect(feedback.kind == .chat)
        }
        test("initial empty pane") {
            let workspace = ChatWorkspace()
            expect(workspace.panes.count == 1 && workspace.activeChat == nil)
        }
        test("drop fills an empty pane") {
            let workspace = ChatWorkspace()
            let chat = ChatReference.local(UUID())
            workspace.openBeside(chat, paneID: workspace.activePaneID)
            expect(workspace.panes.count == 1 && workspace.activeChat == chat)
        }
        test("drop inserts beside the target, not beside the active pane") {
            let workspace = populatedWorkspace(3)
            let first = workspace.panes[0]
            let chat = ChatReference.openClaw("agent:main:fourth")
            workspace.openBeside(chat, paneID: first.id)
            expect(workspace.panes[1].chat == chat && workspace.activeChat == chat)
        }
        test("no arbitrary pane limit") {
            let workspace = populatedWorkspace(25)
            expect(workspace.panes.count == 25)
            expect(Set(workspace.openChats).count == 25)
        }
        test("dropping an already visible chat focuses it without a duplicate") {
            let workspace = populatedWorkspace(3)
            let first = workspace.panes[0]
            workspace.openBeside(first.chat!, paneID: workspace.activePaneID)
            expect(workspace.panes.count == 3 && workspace.activePaneID == first.id)
        }
        test("sidebar selection replaces only the active pane") {
            let workspace = populatedWorkspace(3)
            let previous = workspace.panes
            let replacement = ChatReference.local(UUID())
            workspace.select(replacement)
            expect(Array(workspace.panes.prefix(2)) == Array(previous.prefix(2)))
            expect(workspace.activeChat == replacement)
        }
        test("sidebar selection of an open chat focuses its pane") {
            let workspace = populatedWorkspace(3)
            let before = workspace.panes
            workspace.select(before[0].chat)
            expect(workspace.panes == before && workspace.activePaneID == before[0].id)
        }
        test("closing active pane chooses an adjacent pane") {
            let workspace = populatedWorkspace(3)
            let previous = workspace.panes
            workspace.close(previous[2].id)
            expect(workspace.panes.count == 2 && workspace.activePaneID == previous[1].id)
        }
        test("closing an inactive pane keeps focus") {
            let workspace = populatedWorkspace(3)
            let active = workspace.activePaneID
            workspace.close(workspace.panes[0].id)
            expect(workspace.activePaneID == active && workspace.panes.count == 2)
        }
        test("last pane remains open") {
            let workspace = populatedWorkspace(1)
            workspace.close(workspace.activePaneID)
            expect(workspace.panes.count == 1)
        }
        test("deleting the last displayed chat leaves an empty pane") {
            let workspace = populatedWorkspace(1)
            workspace.remove(workspace.activeChat!)
            expect(workspace.panes.count == 1 && workspace.activeChat == nil)
        }
        test("invalid pane IDs cannot change focus or layout") {
            let workspace = populatedWorkspace(2)
            let before = workspace.panes
            let active = workspace.activePaneID
            workspace.focus(UUID())
            workspace.close(UUID())
            workspace.openBeside(.local(UUID()), paneID: UUID())
            expect(workspace.panes == before && workspace.activePaneID == active)
        }
        test("panes initially share the available width") {
            let widths = populatedWorkspace(2).widths(in: 1_207)
            expect(widths == [600, 600])
        }
        test("many panes overflow horizontally rather than becoming unusable") {
            let widths = populatedWorkspace(8).widths(in: 1_000)
            expect(widths.count == 8 && widths.allSatisfy { $0 == 380 })
        }
        test("divider grows one pane and shrinks its neighbour") {
            let workspace = populatedWorkspace(2)
            workspace.resize(after: 0, translation: 150, startingWidths: workspace.widths(in: 1_207))
            expect(workspace.widths(in: 1_207) == [750, 450])
        }
        test("resizing preserves other columns") {
            let workspace = populatedWorkspace(3)
            workspace.resize(after: 1, translation: -100, startingWidths: workspace.widths(in: 1_814))
            expect(workspace.widths(in: 1_814) == [600, 500, 700])
        }
        test("minimum widths survive extreme drags") {
            let workspace = populatedWorkspace(2)
            workspace.resize(after: 0, translation: -2_000, startingWidths: workspace.widths(in: 1_207))
            expect(workspace.widths(in: 1_207).allSatisfy { $0 >= 380 })
            workspace.resize(after: 0, translation: 2_000, startingWidths: workspace.widths(in: 1_207))
            expect(workspace.widths(in: 1_207).allSatisfy { $0 >= 380 })
        }
        test("double-click reset equalizes widths") {
            let workspace = populatedWorkspace(2)
            workspace.resize(after: 0, translation: 150, startingWidths: [600, 600])
            workspace.equalizeWidths()
            expect(workspace.widths(in: 1_207) == [600, 600])
        }
        test("stale drag snapshots and nonfinite translations are ignored") {
            let workspace = populatedWorkspace(2)
            workspace.resize(after: 2, translation: 100, startingWidths: [600, 600])
            workspace.resize(after: 0, translation: .nan, startingWidths: [600, 600])
            workspace.resize(after: 0, translation: 100, startingWidths: [600])
            expect(workspace.widths(in: 1_207) == [600, 600])
        }
        test("drag payload distinguishes local and gateway chats") {
            let original: [ChatReference] = [.local(UUID()), .openClaw("agent:main:quarry-fixture")]
            let data = try! JSONEncoder().encode(original)
            expect(try! JSONDecoder().decode([ChatReference].self, from: data) == original)
        }
        test("cached local sessions preserve drafts and attachments across focus changes") {
            let state = fixture()
            let first = state.localChat(state.conversations[0].id)
            let second = state.localChat(state.conversations[1].id)
            first.draft = "Left draft"
            second.draft = "Right draft"
            first.attachments = [MessageAttachment(fileName: "example.txt", mimeType: "text/plain", data: Data())]
            state.selectLocal(first.conversationID)
            state.selectLocal(second.conversationID)
            expect(first === state.localChat(first.conversationID))
            expect(first.draft == "Left draft" && second.draft == "Right draft")
            expect(first.attachments.count == 1 && second.attachments.isEmpty)
        }
        test("editing inactive chat settings never edits the focused chat") {
            let state = fixture()
            let first = state.localChat(state.conversations[0].id)
            let second = state.localChat(state.conversations[1].id)
            state.selectLocal(second.conversationID)
            first.selectedModelID = state.models[1].id
            first.permissionLevel = .allowAll
            first.agentModeEnabled = true
            expect(second.selectedModelID == state.models[0].id)
            expect(second.permissionLevel == .readOnly && !second.agentModeEnabled)
            expect(first.permissionLevel == .allowAll && first.agentModeEnabled)
        }
        test("live run counters belong to their chat") {
            let state = fixture()
            let first = state.localChat(state.conversations[0].id)
            let second = state.localChat(state.conversations[1].id)
            first.isRunning = true
            first.runInputTokens = 123
            second.runInputTokens = 456
            state.selectLocal(first.conversationID)
            expect(state.isRunning && state.runInputTokens == 123)
            state.selectLocal(second.conversationID)
            expect(!state.isRunning && state.runInputTokens == 456 && first.isRunning)
        }
        test("closing a pane keeps the conversation, draft and running state") {
            let state = fixture()
            let id = state.conversations[1].id
            let session = state.localChat(id)
            let count = state.conversations.count
            session.draft = "Still here"
            session.isRunning = true
            expect(state.openBeside(.local(id), paneID: state.workspace.activePaneID))
            state.closePane(state.workspace.activePaneID)
            expect(state.conversations.count == count && session.draft == "Still here" && session.isRunning)
        }
        test("chat drops validate IDs without moving the chat to another project") {
            let state = fixture()
            let id = state.conversations[1].id
            let project = state.conversations[1].projectID
            expect(!state.openBeside(.local(UUID()), paneID: state.workspace.activePaneID))
            expect(!state.openBeside(.openClaw("missing"), paneID: state.workspace.activePaneID))
            expect(!state.openBeside(.local(id), paneID: UUID()))
            expect(state.openBeside(.local(id), paneID: state.workspace.activePaneID))
            expect(state.localChat(id).currentConversation?.projectID == project)
        }
        test("deleting a displayed chat removes only its pane") {
            let state = fixture()
            let first = state.conversations[0].id
            let second = state.conversations[1].id
            _ = state.openBeside(.local(second), paneID: state.workspace.activePaneID)
            state.deleteConversation(second)
            expect(state.workspace.openChats == [.local(first)])
            expect(!state.containsChat(.local(second)))
        }
        test("new chats replace only the active pane") {
            let state = fixture()
            let first = state.conversations[0].id
            _ = state.openBeside(.local(state.conversations[1].id), paneID: state.workspace.activePaneID)
            let newChat = state.newConversation()
            expect(state.workspace.openChats == [.local(first), .local(newChat.id)])
        }
        test("OpenClaw drafts and errors are per session") {
            let hub = fixture().openClaw
            let left = hub.chatSession("left")
            let right = hub.chatSession("right")
            left.draft = "Left"
            right.draft = "Right"
            left.lastError = "Only left"
            expect(left === hub.chatSession("left"))
            expect(left.draft == "Left" && right.draft == "Right" && right.lastError == nil)
        }
        test("OpenClaw thinking levels do not leak into other panes") {
            let hub = fixture().openClaw
            let left = hub.chatSession(hub.newSession())
            let right = hub.chatSession(hub.newSession())
            let previous = right.activeThinkingStrength
            left.setThinkingStrength(.low)
            expect(left.activeThinkingStrength == .low && right.activeThinkingStrength == previous)
        }
        test("OpenClaw model changes target their own session, not the focused one") {
            let hub = fixture().openClaw
            let left = hub.chatSession(hub.newSession())
            let right = hub.chatSession(hub.newSession())
            let model = OpenClawModel(raw: .object(["id": .string("fixture/model")]))!
            left.setModel(model)
            expect(left.isActiveModel(model) && !right.isActiveModel(model))
            expect(hub.selectedKey == right.key)
        }
        test("mixed local and OpenClaw panes preserve each other") {
            let state = fixture()
            let first = state.conversations[0].id
            let key = state.openClaw.newSession()
            expect(state.openBeside(.openClaw(key), paneID: state.workspace.activePaneID))
            expect(state.workspace.openChats == [.local(first), .openClaw(key)])
            state.selectLocal(first)
            expect(!state.showsOpenClaw && state.workspace.panes.count == 2)
        }

        await cancellationOnlyResolvesOwnApprovals()
        try await transferPayloadRoundTrips()
        await dropRouting()
        passed += try await ChatDropIntegrationTests.run()
        passed += try await ModelManagementTests.run()
        passed += try TranscriptPresentationTests.run()
        print("\(passed) workspace, model and transcript regression tests passed.")

        if let index = Swift.CommandLine.arguments.firstIndex(of: "--render"),
           Swift.CommandLine.arguments.indices.contains(index + 1) {
            let url = URL(fileURLWithPath: Swift.CommandLine.arguments[index + 1])
            try render(to: url)
            try render(to: url.deletingLastPathComponent().appendingPathComponent("workspace-narrow.png"), narrow: true)
            try ModelManagementTests.render(in: url.deletingLastPathComponent())
            try TranscriptPresentationTests.render(in: url.deletingLastPathComponent())
        }
    }

    private static func transferPayloadRoundTrips() async throws {
        for original in [ChatReference.local(UUID()), .openClaw("agent:main:quarry-test")] {
            let provider = NSItemProvider()
            provider.register(original)
            let loaded = try await withCheckedThrowingContinuation { continuation in
                _ = provider.loadTransferable(type: ChatReference.self) { result in
                    continuation.resume(with: result)
                }
            }
            expect(loaded == original)
        }
        passed += 1
        print("PASS native drag-and-drop payload round trips for both chat types")
    }

    private static func dropRouting() async {
        let state = fixture()
        let paneID = state.workspace.activePaneID
        let chat = ChatReference.local(state.conversations[1].id)
        let chatProvider = NSItemProvider()
        chatProvider.register(chat)
        let fileURL = testDirectory.appendingPathComponent("attachment.txt")
        let fileProvider = NSItemProvider(object: fileURL as NSURL)
        var files: [URL] = []
        var errors: [String] = []
        var receiver = ChatDropReceiver(
            canAcceptFiles: true,
            onChats: { chats in
                chats.reduce(false) { accepted, chat in
                    state.openBeside(chat, paneID: paneID) || accepted
                }
            },
            onFiles: { files = $0; return true },
            onError: { errors.append($0) })

        expect(receiver.kind(of: [chatProvider]) == .chat)
        expect(await receiver.receive([chatProvider]))
        expect(state.workspace.panes.count == 2 && files.isEmpty)
        passed += 1
        print("PASS chat drop opens another pane through the shared drop receiver")

        expect(receiver.kind(of: [fileProvider]) == .file)
        expect(await receiver.receive([fileProvider]))
        expect(files == [fileURL] && state.workspace.panes.count == 2)
        passed += 1
        print("PASS file drop imports an attachment without opening a pane")

        files = []
        expect(await receiver.receive([fileProvider, chatProvider]))
        expect(files.isEmpty)
        passed += 1
        print("PASS chat payload wins over a file fallback")

        receiver.canAcceptFiles = false
        expect(receiver.kind(of: [fileProvider]) == nil)
        expect(!(await receiver.receive([fileProvider])))
        expect(await receiver.receive([chatProvider]))
        passed += 1
        print("PASS chat drops remain enabled when attachments are blocked")

        receiver.canAcceptFiles = true
        let textProvider = NSItemProvider(object: "just text" as NSString)
        let webProvider = NSItemProvider(object: URL(string: "https://example.invalid")! as NSURL)
        expect(receiver.kind(of: [textProvider, webProvider]) == nil)
        expect(!(await receiver.receive([textProvider, webProvider])))
        passed += 1
        print("PASS unrelated text and web URLs are not treated as attachments")

        let broken = NSItemProvider()
        broken.registerDataRepresentation(forTypeIdentifier: "com.johan.Quarry.chat", visibility: .all) { completion in
            completion(Data("not a chat".utf8), nil)
            return nil
        }
        expect(!(await receiver.receive([broken])))
        expect(errors.count == 1 && files.isEmpty)
        passed += 1
        print("PASS malformed chat drops cannot fall through into file import")
    }

    private static func cancellationOnlyResolvesOwnApprovals() async {
        let state = fixture()
        let first = state.conversations[0].id
        let second = state.conversations[1].id
        func request(_ id: UUID) async -> Bool {
            await withCheckedContinuation { continuation in
                state.requestApproval(ApprovalRequest(
                    title: "Fixture", detail: "No tool executes", glyph: .terminal,
                    isDestructiveHint: false, conversationID: id, continuation: continuation))
            }
        }
        let left = Task { await request(first) }
        let right = Task { await request(second) }
        while state.approvalQueue.count < 2 { await Task.yield() }
        state.localChat(first).cancelRun()
        expect(state.approvalQueue.count == 1 && state.approvalQueue[0].conversationID == second)
        expect(await left.value == false)
        state.resolveApproval(state.approvalQueue[0], allow: true)
        expect(await right.value == true)
        passed += 1
        print("PASS cancel only this chat's approvals")
    }

    private static func populatedWorkspace(_ count: Int) -> ChatWorkspace {
        let workspace = ChatWorkspace()
        for _ in 0..<count { workspace.openBeside(.local(UUID()), paneID: workspace.activePaneID) }
        return workspace
    }

    private static func fixture() -> AppState {
        let directory = testDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try! FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        Persistence.directory = directory
        let state = AppState()
        state.models = [ModelProfile(name: "fixture-model", displayName: "Model A"),
                        ModelProfile(name: "fixture-model-2", displayName: "Model B")]
        state.conversations = (0..<3).map { number in
            Conversation(title: "Chat \(number + 1)", modelID: state.models[0].id,
                         permissionLevel: .readOnly, agentModeEnabled: false)
        }
        state.selectLocal(state.conversations[0].id)
        return state
    }

    private static func test(_ name: String, _ body: () -> Void) {
        body()
        passed += 1
        print("PASS \(name)")
    }

    private static func expect(_ condition: Bool, file: StaticString = #file, line: UInt = #line) {
        precondition(condition, "Regression failed", file: file, line: line)
    }

    /// Native offscreen layout QA: no startup tasks from ContentView, hence no
    /// gateway, plugin process, permissions dialog or model API is started.
    private static func render(to url: URL, narrow: Bool = false) throws {
        _ = NSApplication.shared
        let state = fixture()
        if narrow {
            state.models[0].displayName = "A deliberately long model name"
            state.conversations[0].permissionLevel = .askOnWrite
        }
        let titles = ["Planning", "Implementation", "Review"]
        for index in state.conversations.indices {
            state.conversations[index].title = titles[index]
            state.conversations[index].messages = [
                .userText("Keep this conversation open beside the others."),
                ChatMessage(role: .assistant, content: [.object([
                    "type": .string("text"),
                    "text": .string("This is the \(titles[index].lowercased()) chat. Each column keeps its own messages, draft and model. Drag the divider to give a conversation more room."),
                ])]),
            ]
            state.localChat(state.conversations[index].id).draft = "Draft for \(titles[index].lowercased())"
        }
        _ = state.openBeside(.local(state.conversations[1].id), paneID: state.workspace.activePaneID)
        _ = state.openBeside(.local(state.conversations[2].id), paneID: state.workspace.activePaneID)
        let size = NSSize(width: narrow ? 780 : 1_240, height: 680)
        let view = NSHostingView(rootView: ChatWorkspaceView().environment(state).quarryScheme())
        view.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.layoutIfNeeded()
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            throw NSError(domain: "WorkspaceRender", code: 1)
        }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        guard let data = bitmap.representation(using: .png, properties: [:]) else {
            throw NSError(domain: "WorkspaceRender", code: 2)
        }
        try data.write(to: url)
        print("Rendered \(url.path)")
        window.close()
    }
}
