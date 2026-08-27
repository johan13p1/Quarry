import AppKit
import SwiftUI

@MainActor
enum TranscriptPresentationTests {
    private static var passed = 0
    private static let directory = URL(fileURLWithPath: "/tmp/quarry-transcript-fixture", isDirectory: true)

    static func run() throws -> Int {
        test("repeated edits are grouped by file without losing their records") {
            let first = edit("first", path: "Quarry/Model.swift")
            let second = edit("second", path: "./Quarry/Model.swift")
            let summary = ActivitySummary(steps: [.tools(id: "group", calls: [first, second])])
            precondition(summary.files.count == 1 && summary.files[0].records.count == 2)
            precondition(summary.diff == CodeDiff(added: 4, removed: 2))
        }
        test("relative and absolute references to the same project file share a row") {
            let summary = ActivitySummary(steps: [.tools(id: "group", calls: [
                edit("a", path: "Quarry/Model.swift"),
                edit("b", path: directory.appendingPathComponent("Quarry/Model.swift").path)
            ])], workingDirectory: directory)
            precondition(summary.files.count == 1)
            precondition(summary.files[0].displayPath(relativeTo: directory) == "Quarry/Model.swift")
        }
        test("failed and unfinished edits stay in the activity count, not the file totals") {
            var failed = edit("failed", path: "failed.swift")
            failed.outcome = ToolOutcome(text: "Denied", isError: true)
            var pending = edit("pending", path: "pending.swift")
            pending.outcome = nil
            let summary = ActivitySummary(steps: [.tools(id: "group", calls: [failed, pending])])
            precondition(summary.stepCount == 2 && summary.errorCount == 1)
            precondition(summary.files.isEmpty && summary.diff.isEmpty)
        }
        test("reads and arbitrary commands are never guessed to be file changes") {
            let calls = [
                ToolCall(id: "read", name: "str_replace_based_edit_tool",
                         input: .object(["command": .string("view"), "path": .string("file.swift")]),
                         outcome: ToolOutcome(text: "contents", isError: false)),
                ToolCall(id: "exec", name: "exec", input: .object(["command": .string("echo changed")]),
                         outcome: ToolOutcome(text: "changed", isError: false))
            ]
            let summary = ActivitySummary(steps: [.tools(id: "group", calls: calls)])
            precondition(summary.files.isEmpty && summary.stepCount == 2 && calls[1].isCommand)
        }
        test("duplicate call identities are not counted twice") {
            let call = edit("same", path: "one.swift")
            let summary = ActivitySummary(steps: [.tools(id: "a", calls: [call]), .tools(id: "b", calls: [call])])
            precondition(summary.calls.count == 1 && summary.files[0].records.count == 1)
        }
        test("apply_patch changes are separated by file, including renames and deletions") {
            let patch = """
            *** Begin Patch
            *** Add File: a/new.swift
            +one
            +two
            *** Update File: old.swift
            *** Move to: renamed.swift
            @@
            -old
            +new
            *** Delete File: removed.swift
            *** End Patch
            """
            let parsed = FilePatch.parse(patch)
            precondition(parsed.map(\.path) == ["a/new.swift", "renamed.swift", "removed.swift"])
            precondition(parsed[0].diff == CodeDiff(added: 2))
            precondition(parsed[1].diff == CodeDiff(added: 1, removed: 1))
            precondition(parsed[2].diff.isEmpty)
            precondition(CodeDiff.fromPatch(patch) == CodeDiff(added: 3, removed: 1))
            let call = ToolCall(id: "patch", name: "apply_patch", input: .string(patch),
                                outcome: ToolOutcome(text: "Success", isError: false))
            precondition(call.fileChanges.count == 3)
            precondition(!call.fileChanges[0].preview.contains("renamed.swift"))
        }
        test("unified patches count source lines, not headers, across multiple files") {
            let patch = """
            --- a/one.swift
            +++ b/one.swift
            @@ -1 +1 @@
            --- old content
            +++ new content
            --- a/two.swift
            +++ /dev/null
            @@ -1,2 +0,0 @@
            -one
            -two
            """
            let parsed = FilePatch.parse(patch)
            precondition(parsed.map(\.path) == ["one.swift", "two.swift"])
            precondition(parsed[0].diff == CodeDiff(added: 1, removed: 1))
            precondition(parsed[1].diff == CodeDiff(removed: 2))
        }
        test("a trailing newline does not add a phantom source line") {
            precondition(CodeDiff.lines("") == 0)
            precondition(CodeDiff.lines("\n") == 1)
            precondition(CodeDiff.lines("a\n") == 1)
            precondition(CodeDiff.lines("a\n\n") == 2)
            precondition(CodeDiff.lines("a\nb") == 2)
        }
        test("gateway file aliases retain their recorded before and after content") {
            let call = ToolCall(id: "gateway", name: "edit", input: .object([
                "file_path": .string("gateway.swift"), "oldText": .string("old\n"), "newText": .string("new\n")
            ]), outcome: ToolOutcome(text: "Done", isError: false))
            precondition(call.fileChanges.first?.path == "gateway.swift")
            precondition(call.fileChanges.first?.preview == "− old\n+ new")
        }
        test("transcript turns stay separate and their summaries have stable identities") {
            let first = messages(for: "one")
            let second = messages(for: "two")
            let items = Transcript.build(from: first + second)
            let again = Transcript.build(from: first + second)
            precondition(items.map(\.id) == again.map(\.id))
            let activities = items.compactMap { item -> [ActivityStep]? in
                if case .activity(_, let steps, _) = item { return steps }
                return nil
            }
            precondition(activities.count == 2)
            precondition(activities.allSatisfy { ActivitySummary(steps: $0).files.count == 1 })
            let answers = items.compactMap { item -> String? in
                if case .assistantText(_, let text) = item { return text }
                return nil
            }
            precondition(answers == ["Finished one", "Finished two"])
            let plain = [ChatMessage(role: .assistant, content: [.object([
                "type": .string("text"), "text": .string("Hello")
            ])], duration: 2, tokens: 20)]
            precondition(Transcript.build(from: plain).map(\.id) == Transcript.build(from: plain).map(\.id))
        }
        test("native long-run layout stays compact in wide and split panes") {
            let steps = longRun()
            let summary = ActivitySummary(steps: steps, workingDirectory: directory)
            precondition(summary.files.count == 12 && summary.stepCount == 240)
            for width: CGFloat in [740, 328] {
                let host = NSHostingView(rootView:
                    ActivityStrand(steps: steps,
                                   summary: RunSummary(seconds: 1504, tokens: 2_000_000, diff: summary.diff),
                                   workingDirectory: directory)
                    .frame(width: width).fixedSize(horizontal: false, vertical: true).quarryScheme())
                let size = host.fittingSize
                precondition(size.height < 275, "Collapsed activity must not grow with the number of tool calls")
                precondition(size.width <= width + 1, "The compact card must fit a split chat pane")
            }
        }
        return passed
    }

    private static func test(_ name: String, _ body: () -> Void) {
        body()
        passed += 1
        print("PASS \(name)")
    }

    private static func edit(_ id: String, path: String) -> ToolCall {
        ToolCall(id: id, name: "str_replace_based_edit_tool", input: .object([
            "command": .string("str_replace"), "path": .string(path),
            "old_str": .string("let previous = true\n"),
            "new_str": .string("let updated = true\nlet verified = true\n")
        ]), outcome: ToolOutcome(text: "Replaced in \(path)", isError: false))
    }

    private static func longRun() -> [ActivityStep] {
        (0..<80).flatMap { index -> [ActivityStep] in
            let call = edit("edit-\(index)", path: directory.appendingPathComponent("Quarry/File\(index % 12 + 1).swift").path)
            let command = ToolCall(id: "command-\(index)", name: "bash",
                                   input: .object(["command": .string("swift test --filter RegressionTests")]),
                                   outcome: ToolOutcome(text: index == 0 ? "Test failed, corrected in the next step" : "Tests passed",
                                                        isError: index == 0))
            return [.thought(id: "thought-\(index)", text: "Check the next part of the implementation."),
                    .tools(id: "tools-\(index)", calls: [call, command])]
        }
    }

    private static func messages(for suffix: String) -> [ChatMessage] {
        let call = edit("call-\(suffix)", path: "\(suffix).swift")
        return [
            .userText("Please update \(suffix)"),
            ChatMessage(role: .assistant, content: [.object([
                "type": .string("tool_use"), "id": .string(call.id), "name": .string(call.name), "input": call.input
            ])]),
            ChatMessage(role: .user, content: [.object([
                "type": .string("tool_result"), "tool_use_id": .string(call.id), "content": .string("Done")
            ])]),
            ChatMessage(role: .assistant, content: [.object([
                "type": .string("text"), "text": .string("Finished \(suffix)")
            ])], duration: 45, tokens: 800)
        ]
    }

    static func render(in output: URL) throws {
        let steps = longRun()
        let activity = ActivitySummary(steps: steps, workingDirectory: directory)
        for width: CGFloat in [740, 328] {
            let view = VStack(alignment: .leading, spacing: 18) {
                MarkdownText(text: "Finished. The changes are in place and the regression tests pass.")
                ActivityStrand(steps: steps,
                               summary: RunSummary(seconds: 1504, tokens: 2_000_000, diff: activity.diff),
                               workingDirectory: directory)
            }.padding(20).frame(width: width + 40).background(Theme.surface).quarryScheme()
            try render(view, to: output.appendingPathComponent(width > 400 ? "activity-compact.png" : "activity-narrow.png"))
        }
        try render(FileChangesReview(files: activity.files, workingDirectory: directory),
                   to: output.appendingPathComponent("file-changes-review.png"))
    }

    private static func render<V: View>(_ view: V, to url: URL) throws {
        let host = NSHostingView(rootView: view)
        host.frame = NSRect(origin: .zero, size: host.fittingSize)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.close() }
        window.layoutIfNeeded()
        host.layoutSubtreeIfNeeded()
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
            preconditionFailure("Could not render activity summary")
        }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])!.write(to: url)
        print("Rendered \(url.path)")
    }
}
