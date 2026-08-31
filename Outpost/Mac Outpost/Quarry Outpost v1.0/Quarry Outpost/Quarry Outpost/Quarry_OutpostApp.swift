import AppKit
import SwiftUI

@main
struct Quarry_OutpostApp: App {
    @NSApplicationDelegateAdaptor(OutpostAppDelegate.self) private var delegate
    @State private var controller = OutpostController()

    var body: some Scene {
        Window("Quarry Outpost", id: "outpost") {
            ContentView(controller: controller)
                .task { delegate.controller = controller }
        }
        .defaultSize(width: 620, height: 760)
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {}
        }
    }
}

@MainActor
final class OutpostAppDelegate: NSObject, NSApplicationDelegate {
    var controller: OutpostController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.applicationIconImage = OutpostIcon.image
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationShouldTerminate(
        _ sender: NSApplication
    ) -> NSApplication.TerminateReply {
        guard let controller else { return .terminateNow }
        self.controller = nil
        Task {
            await controller.shutdown()
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
