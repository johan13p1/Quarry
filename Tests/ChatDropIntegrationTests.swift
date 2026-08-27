import AppKit
import SwiftUI

/// Exercises the installed native destination, not just the payload decoder.
/// A private pasteboard and synthetic NSDraggingInfo avoid moving the mouse,
/// changing the user's clipboard, or touching the running app's conversations.
@MainActor
enum ChatDropIntegrationTests {
    static func run() async throws -> Int {
        _ = NSApplication.shared
        let state = AppState()
        state.conversations = [Conversation(title: "Original"), Conversation(title: "Dragged")]
        let first = state.conversations[0].id
        let second = state.conversations[1].id
        state.selectLocal(first)
        let host = NSHostingView(rootView: ChatWorkspaceView().environment(state).quarryScheme())
        host.frame = NSRect(x: 0, y: 0, width: 1_000, height: 650)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.close() }
        window.layoutIfNeeded()
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()
        await Task.yield()
        let background = cornerColor(host)

        var passed = 0
        var pasteboards: [NSPasteboard] = []
        defer { pasteboards.forEach { $0.releaseGlobally() } }
        let item = NSPasteboardItem()
        item.setData(try JSONEncoder().encode(ChatReference.local(second)),
                     forType: NSPasteboard.PasteboardType("com.johan.Quarry.chat"))
        pasteboards.append(try await drop(item, in: host, window: window, at: NSPoint(x: 500, y: 300)))
        try await eventually { state.workspace.panes.count == 2 }
        precondition(state.workspace.openChats == [.local(first), .local(second)])
        passed += 1
        print("PASS native chat-area drop opens the dragged chat beside the original")
        try await settle(host)
        precondition(cornerColor(host) == background, "Chat drop hint stayed visible after inserting a pane")
        passed += 1
        print("PASS native chat drop clears its hint after late drag updates and pane insertion")

        let file = Persistence.directory.appendingPathComponent("native-drop.txt")
        let fileData = Data("Native attachment fixture".utf8)
        try fileData.write(to: file)
        let fileItem = NSPasteboardItem()
        fileItem.setString(file.absoluteString, forType: .fileURL)
        try await settle(host)
        // The right pane is active, but the file lands in the left pane.
        pasteboards.append(try await drop(fileItem, in: host, window: window, at: NSPoint(x: 200, y: 300)))
        try await eventually { state.localChat(first).attachments.count == 1 }
        precondition(state.localChat(first).attachments[0].data == fileData)
        precondition(state.localChat(second).attachments.isEmpty && state.workspace.panes.count == 2)
        passed += 1
        print("PASS native file drop adds an attachment only to the target pane")

        state.localChat(first).isRunning = true
        try await settle(host)
        pasteboards.append(try await drop(fileItem, in: host, window: window, at: NSPoint(x: 200, y: 300), accepted: false))
        precondition(state.localChat(first).attachments.count == 1)
        passed += 1
        print("PASS native file drop is rejected while the target chat is running")

        let third = Conversation(title: "Another dragged chat")
        state.conversations.append(third)
        let another = NSPasteboardItem()
        another.setData(try JSONEncoder().encode(ChatReference.local(third.id)),
                        forType: NSPasteboard.PasteboardType("com.johan.Quarry.chat"))
        // Directly over the composer: it must not swallow an internal chat as
        // text or reject it just because file attachments are disabled.
        pasteboards.append(try await drop(another, in: host, window: window, at: NSPoint(x: 200, y: 70)))
        try await eventually { state.workspace.panes.count == 3 }
        precondition(state.workspace.openChats == [.local(first), .local(third.id), .local(second)])
        precondition(state.localChat(first).isRunning)
        passed += 1
        print("PASS native chat drop over a running composer's area still opens a pane")
        try await settle(host)
        precondition(cornerColor(host) == background, "Repeated chat drop left a stale hint")
        return passed
    }

    private static func settle(_ host: NSView) async throws {
        try await Task.sleep(for: .milliseconds(30))
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()
    }

    private static func eventually(_ condition: () -> Bool) async throws {
        for _ in 0..<200 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        preconditionFailure("The native drop did not update the intended chat")
    }

    private static func drop(_ item: NSPasteboardItem, in host: NSView, window: NSWindow,
                             at point: NSPoint, accepted: Bool = true) async throws -> NSPasteboard {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("quarry-drop-test-\(UUID().uuidString)"))
        let copy = NSPasteboardItem()
        for type in item.types {
            if let data = item.data(forType: type) { copy.setData(data, forType: type) }
        }
        precondition(pasteboard.writeObjects([copy]))
        let drag = FixtureDraggingInfo(window: window, pasteboard: pasteboard, location: point)
        guard let target = destination(in: host, at: point) else {
            preconditionFailure("No native drop destination is installed at \(point)")
        }
        let background = cornerColor(host)
        let entered = target.draggingEntered(drag)
        if accepted {
            precondition(entered == .copy, "Native drop was rejected at \(point)")
            _ = target.draggingUpdated(drag)
            try await settle(host)
            if item.types.contains(.init("com.johan.Quarry.chat")) {
                precondition(cornerColor(host) != background,
                             "Chat hover must display its drop hint, including on a later drag")
            }
            precondition(target.prepareForDragOperation(drag))
            precondition(target.performDragOperation(drag))
            // AppKit can still update the destination while drop completion
            // changes SwiftUI's layout. This used to relight the overlay.
            _ = target.draggingUpdated(drag)
            target.concludeDragOperation(drag)
        } else {
            precondition(entered.isEmpty, "An invalid file drop was accepted")
            target.draggingExited(drag)
        }
        target.draggingEnded(drag)
        return pasteboard
    }

    private static func destination(in view: NSView, at point: NSPoint) -> NSView? {
        for child in view.subviews.reversed() {
            if let match = destination(in: child, at: point) { return match }
        }
        let local = view.convert(point, from: nil)
        return view.bounds.contains(local)
            && view.registeredDraggedTypes.contains(.init("public.data")) ? view : nil
    }

    /// The hint tints the entire pane. Sample its empty upper-left inset before,
    /// during and after dragging; no accessibility service or visible window is
    /// needed. Keep this point away from the rounded border and pane controls.
    private static func cornerColor(_ host: NSView) -> NSColor {
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
            preconditionFailure("Could not render the native drop destination")
        }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let x = Int(20 * CGFloat(bitmap.pixelsWide) / host.bounds.width)
        let y = Int(20 * CGFloat(bitmap.pixelsHigh) / host.bounds.height)
        guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else {
            preconditionFailure("Could not sample drop feedback")
        }
        return color
    }
}

@MainActor
final class FixtureDraggingInfo: NSObject, NSDraggingInfo {
    var draggingDestinationWindow: NSWindow?
    var draggingPasteboard: NSPasteboard
    var draggingLocation: NSPoint
    var draggingSourceOperationMask: NSDragOperation { .copy }
    var draggedImageLocation: NSPoint { draggingLocation }
    var draggedImage: NSImage? { nil }
    var draggingSource: Any? { nil }
    let draggingSequenceNumber = Int.random(in: 1...Int.max)
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }

    init(window: NSWindow, pasteboard: NSPasteboard, location: NSPoint) {
        draggingDestinationWindow = window
        draggingPasteboard = pasteboard
        draggingLocation = location
    }

    func slideDraggedImage(to screenPoint: NSPoint) {}
    override func namesOfPromisedFilesDropped(atDestination dropDestination: URL) -> [String]? { nil }
    func resetSpringLoading() {}
    func enumerateDraggingItems(options enumOpts: NSDraggingItemEnumerationOptions,
                                for view: NSView?, classes classArray: [AnyClass],
                                searchOptions: [NSPasteboard.ReadingOptionKey: Any],
                                using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {
        for (index, item) in (draggingPasteboard.pasteboardItems ?? []).enumerated() {
            var stop = ObjCBool(false)
            block(NSDraggingItem(pasteboardWriter: item), index, &stop)
            if stop.boolValue { break }
        }
    }
}
