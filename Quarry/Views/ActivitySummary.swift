import Foundation

/// A projection of recorded tool results, not a live working-tree diff. Repeated
/// edits to one path share a row; failed or unfinished writes never count.
struct ActivitySummary {
    let thoughtCount: Int
    let calls: [ToolCall]
    let files: [ChangedFile]

    init(steps: [ActivityStep], workingDirectory: URL? = nil) {
        var thoughts = 0
        var calls: [ToolCall] = []
        var seen = Set<String>()
        for step in steps {
            switch step {
            case .thought: thoughts += 1
            case .tools(_, let group):
                calls.append(contentsOf: group.filter { seen.insert($0.id).inserted })
            }
        }
        thoughtCount = thoughts
        self.calls = calls

        var files: [ChangedFile] = []
        var indices: [String: Int] = [:]
        for call in calls {
            for record in call.fileChanges {
                var path = (record.path as NSString).standardizingPath
                if let workingDirectory, !path.hasPrefix("/") {
                    path = workingDirectory.appendingPathComponent(path).standardizedFileURL.path
                }
                if let index = indices[path] {
                    files[index].records.append(record)
                } else {
                    indices[path] = files.count
                    files.append(ChangedFile(path: path, records: [record]))
                }
            }
        }
        self.files = files
    }

    var stepCount: Int { thoughtCount + calls.count }
    var errorCount: Int { calls.filter { $0.outcome?.isError == true }.count }
    var diff: CodeDiff { files.reduce(CodeDiff()) { $0 + $1.diff } }
}

struct ChangedFile: Identifiable, Hashable {
    var path: String
    var records: [RecordedFileChange]
    var id: String { path }
    var diff: CodeDiff { records.reduce(CodeDiff()) { $0 + $1.diff } }

    func displayPath(relativeTo directory: URL?) -> String {
        guard let directory else { return path }
        let prefix = directory.standardizedFileURL.path + "/"
        return path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) : path
    }
}

struct RecordedFileChange: Identifiable, Hashable {
    let path: String
    let call: ToolCall
    let diff: CodeDiff
    var patch: String? = nil
    var id: String { call.id + "|" + path }

    /// Only recorded content is shown. A write without an old snapshot cannot
    /// honestly show removals, and a patch must stay scoped to its own file.
    var preview: String {
        if let patch { return patch }
        let input = call.input
        let old = ["old_str", "oldText", "old_string"].compactMap { input[$0]?.stringValue }.first ?? ""
        let new = ["new_str", "newText", "new_string", "insert_text", "content", "file_text"]
            .compactMap { input[$0]?.stringValue }.first ?? ""
        func prefixed(_ text: String, with prefix: String) -> [String] {
            var lines = text.components(separatedBy: "\n")
            if lines.last == "" { lines.removeLast() }
            return lines.map { prefix + $0 }
        }
        return (prefixed(old, with: "− ") + prefixed(new, with: "+ ")).joined(separator: "\n")
    }
}

extension ToolCall {
    var fileChanges: [RecordedFileChange] {
        guard let outcome, !outcome.isError else { return [] }
        if ["apply_patch", "patch"].contains(name) {
            return FilePatch.parse(patchText).map {
                RecordedFileChange(path: $0.path, call: self, diff: $0.diff, patch: $0.text)
            }
        }
        let editor = ["str_replace_based_edit_tool", "str_replace_editor"].contains(name)
        let write = ["write", "edit", "create_file"].contains(name)
        guard (editor && ["create", "str_replace", "insert"].contains(editorCommand)) || write,
              !path.isEmpty else { return [] }
        let content = input["content"]?.stringValue ?? ""
        if content.contains("\n@@ ") {
            return [RecordedFileChange(path: path, call: self, diff: diff, patch: content)]
        }
        return [RecordedFileChange(path: path, call: self, diff: diff)]
    }

    var patchText: String {
        ["patch", "diff", "input", "content"].compactMap { input[$0]?.stringValue }.first
            ?? input.stringValue ?? ""
    }
}

/// Handles both apply_patch envelopes and unified patches, with a separate
/// count for each file. Headers never count as lines of source code.
struct FilePatch {
    var path: String
    var diff = CodeDiff()
    var text = ""

    static func parse(_ text: String) -> [FilePatch] {
        var files: [FilePatch] = []
        var current: FilePatch?
        var oldPath: String?
        var inHunk = false
        var envelope = false
        var oldRemaining: Int?
        var newRemaining: Int?

        func close() {
            if let current, !current.path.isEmpty, current.path != "/dev/null" { files.append(current) }
            current = nil
            inHunk = false
            oldRemaining = nil
            newRemaining = nil
        }
        func path(_ raw: String, stripPrefix: Bool = false) -> String {
            var value = String(raw.split(separator: "\t", maxSplits: 1).first ?? "")
                .trimmingCharacters(in: .whitespaces)
            if value.hasPrefix("\""), value.hasSuffix("\""),
               let data = value.data(using: .utf8), let decoded = try? JSONDecoder().decode(String.self, from: data) {
                value = decoded
            }
            if stripPrefix && (value.hasPrefix("a/") || value.hasPrefix("b/")) { value.removeFirst(2) }
            return value
        }

        for raw in text.components(separatedBy: "\n") {
            if let prefix = ["*** Update File: ", "*** Add File: ", "*** Delete File: "].first(where: { raw.hasPrefix($0) }) {
                close()
                envelope = true
                current = FilePatch(path: path(String(raw.dropFirst(prefix.count))))
                inHunk = true
            } else if raw.hasPrefix("*** Move to: ") {
                current?.path = path(String(raw.dropFirst("*** Move to: ".count)))
            } else if raw.hasPrefix("diff --git ") {
                close()
                envelope = false
                oldPath = nil
            } else if !envelope && raw.hasPrefix("--- ") && !inHunk {
                close()
                oldPath = path(String(raw.dropFirst(4)), stripPrefix: true)
            } else if !envelope && raw.hasPrefix("+++ ") && !inHunk {
                let newPath = path(String(raw.dropFirst(4)), stripPrefix: true)
                current = FilePatch(path: newPath == "/dev/null" ? (oldPath ?? newPath) : newPath)
            } else if raw.hasPrefix("@@") {
                inHunk = true
                let ranges = raw.split(separator: " ")
                func count(_ range: Substring) -> Int? {
                    let parts = range.dropFirst().split(separator: ",")
                    guard let start = parts.first, Int(start) != nil else { return nil }
                    return parts.count > 1 ? Int(parts[1]) : 1
                }
                if !envelope, ranges.count >= 3 {
                    oldRemaining = count(ranges[1])
                    newRemaining = count(ranges[2])
                }
            } else if raw.hasPrefix("*** End") {
                if raw == "*** End Patch" { close() }
            } else if inHunk {
                if raw.hasPrefix("+") {
                    current?.diff.added += 1
                    newRemaining = newRemaining.map { $0 - 1 }
                } else if raw.hasPrefix("-") {
                    current?.diff.removed += 1
                    oldRemaining = oldRemaining.map { $0 - 1 }
                } else if raw.hasPrefix(" ") {
                    oldRemaining = oldRemaining.map { $0 - 1 }
                    newRemaining = newRemaining.map { $0 - 1 }
                }
                if oldRemaining == 0 && newRemaining == 0 { inHunk = false }
            }
            if current != nil { current?.text += raw + "\n" }
        }
        close()
        return files
    }
}
