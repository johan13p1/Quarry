import Foundation

/// Führt die Werkzeugaufrufe des Modells lokal aus.
///
/// Wir nutzen die von Anthropic vordefinierten Client-Tools `bash` und
/// `text_editor` — die kennt das Modell bereits, das spart Prompt-Tuning.
/// Ausgeführt wird trotzdem hier, auf diesem Rechner.
@MainActor
struct ToolRunner {
    var gate: PermissionGate
    /// Plugin-Server. `nil` heißt: nur die eingebauten Werkzeuge.
    var mcp: MCPHub?

    /// Werkzeugausgaben werden gedeckelt, bevor sie in den Verlauf wandern.
    /// Eine 4-MB-Logdatei würde sonst jede weitere Runde mitbezahlt.
    static let outputLimit = 30_000
    nonisolated static let commandTimeout: TimeInterval = 120

    /// Anthropic kennt diese Werkzeuge aus dem Training — kein Schema nötig.
    private static let anthropicBase: [JSONValue] = [
        .object(["type": .string("bash_20250124"), "name": .string("bash")]),
        .object([
            "type": .string("text_editor_20250728"),
            "name": .string("str_replace_based_edit_tool"),
        ]),
    ]

    /// OpenAI-kompatible Endpunkte brauchen ausgeschriebene Schemata.
    /// Die Namen bleiben gleich, damit `run(id:name:input:)` unverändert passt.
    private static let openAIBase: [JSONValue] = [
        function(
            name: "bash",
            description: "Runs a shell command in the working directory and returns its output.",
            properties: [
                "command": .object([
                    "type": .string("string"),
                    "description": .string("The command to run."),
                ]),
            ],
            required: ["command"]),
        function(
            name: "str_replace_based_edit_tool",
            description: "Views or changes files and folders. `view` reads, `create` writes a new "
                + "file, `str_replace` replaces exactly one occurrence, `insert` adds "
                + "after a line.",
            properties: [
                "command": .object([
                    "type": .string("string"),
                    "enum": .array([
                        .string("view"), .string("create"),
                        .string("str_replace"), .string("insert"),
                    ]),
                ]),
                "path": .object([
                    "type": .string("string"),
                    "description": .string("Path to the file or folder."),
                ]),
                "file_text": .object([
                    "type": .string("string"),
                    "description": .string("Full contents, only for `create`."),
                ]),
                "old_str": .object([
                    "type": .string("string"),
                    "description": .string("Text to replace, must be unique."),
                ]),
                "new_str": .object([
                    "type": .string("string"),
                    "description": .string("Replacement text."),
                ]),
                "insert_line": .object([
                    "type": .string("integer"),
                    "description": .string("Line number to insert after."),
                ]),
                "insert_text": .object([
                    "type": .string("string"),
                    "description": .string("Text to insert, only for `insert`."),
                ]),
                "view_range": .object([
                    "type": .string("array"),
                    "items": .object(["type": .string("integer")]),
                    "description": .string("Optional line range [from, to]."),
                ]),
            ],
            required: ["command", "path"]),
    ]

    /// Werkzeuge für einen Zug. `agents` ist die Mannschaft, an die delegiert
    /// werden darf — ist sie leer, kennt das Modell `delegate` gar nicht erst.
    /// `graph` ebenso: Ohne Graphen im Arbeitsverzeichnis wäre seine
    /// Beschreibung nur ein Hinweis auf etwas, das es nicht gibt — und die
    /// zahlt man in jeder Runde mit.
    static func definitions(
        for flavor: APIFlavor,
        agents: [String] = [],
        mcp: MCPHub? = nil,
        graph: Bool = false
    ) -> [JSONValue] {
        var tools = flavor == .anthropic ? anthropicBase : openAIBase
        if graph {
            tools.append(graphDefinition(for: flavor))
        }
        if !agents.isEmpty {
            tools.append(delegateDefinition(for: flavor, agents: agents))
        }
        if let mcp {
            tools.append(contentsOf: mcp.definitions(for: flavor))
        }
        return tools
    }

    static let graphToolName = "graph"
    static let delegateToolName = "delegate"

    /// Der Codegraph des Arbeitsverzeichnisses als Werkzeug.
    ///
    /// Die Beschreibung sagt bewusst, *wann* es zu benutzen ist und nicht nur,
    /// was es tut: Ein Modell, das die Wahl zwischen `grep` und einer Frage an
    /// den Graphen hat, greift sonst zu dem, was es aus tausend Verläufen
    /// kennt. Der Unterschied sind zwei Größenordnungen im Verbrauch.
    private static func graphDefinition(for flavor: APIFlavor) -> JSONValue {
        let description = """
        Answers questions about this codebase from a prebuilt graph of its         symbols and their relationships. Prefer it over grepping or reading         whole files when you need to find where something lives, what uses it,         or how two things connect — it is local, costs no tokens to run and         returns a short answer instead of file dumps. Read the actual files         once the graph has told you which ones matter.
        """
        let properties: [String: JSONValue] = [
            "action": .object([
                "type": .string("string"),
                "enum": .array([
                    .string("query"), .string("affected"),
                    .string("path"), .string("explain"), .string("hubs"),
                ]),
                "description": .string(
                    "`query` answers a question in plain words. `affected` lists what breaks "
                    + "if `subject` changes. `path` shows how `subject` and `other` connect. "
                    + "`explain` describes one symbol and its neighbours. `hubs` lists the "
                    + "most connected symbols — the core abstractions."),
            ]),
            "subject": .object([
                "type": .string("string"),
                "description": .string(
                    "The question for `query`, otherwise the exact symbol name."),
            ]),
            "other": .object([
                "type": .string("string"),
                "description": .string("The second symbol, only for `path`."),
            ]),
        ]

        switch flavor {
        case .anthropic:
            return .object([
                "name": .string(graphToolName),
                "description": .string(description),
                "input_schema": .object([
                    "type": .string("object"),
                    "properties": .object(properties),
                    "required": .array([.string("action")]),
                ]),
            ])
        case .openAI:
            return function(
                name: graphToolName, description: description,
                properties: properties, required: ["action"])
        }
    }

    private static func delegateDefinition(
        for flavor: APIFlavor, agents: [String]
    ) -> JSONValue {
        let description = """
        Hand a self-contained subtask to another model, which works on this \
        same machine with the same tools and reports back a summary. Use it to \
        split work that can run independently — several calls in one turn run \
        side by side. The other model sees only what you write in `task`, so \
        state the goal, the relevant paths and what you expect back. Do not \
        delegate work you can finish yourself in a step or two.
        """
        let properties: [String: JSONValue] = [
            "agent": .object([
                "type": .string("string"),
                "enum": .array(agents.map { .string($0) }),
                "description": .string("Which model should take the subtask."),
            ]),
            "task": .object([
                "type": .string("string"),
                "description": .string(
                    "The subtask, self-contained and with all context it needs."),
            ]),
        ]

        switch flavor {
        case .anthropic:
            return .object([
                "name": .string(delegateToolName),
                "description": .string(description),
                "input_schema": .object([
                    "type": .string("object"),
                    "properties": .object(properties),
                    "required": .array([.string("agent"), .string("task")]),
                ]),
            ])
        case .openAI:
            return function(
                name: delegateToolName, description: description,
                properties: properties, required: ["agent", "task"])
        }
    }

    private static func function(
        name: String, description: String,
        properties: [String: JSONValue], required: [String]
    ) -> JSONValue {
        .object([
            "type": .string("function"),
            "function": .object([
                "name": .string(name),
                "description": .string(description),
                "parameters": .object([
                    "type": .string("object"),
                    "properties": .object(properties),
                    "required": .array(required.map { .string($0) }),
                ]),
            ]),
        ])
    }

    /// Führt einen Aufruf aus und liefert den fertigen `tool_result`-Block.
    func run(id: String, name: String, input: JSONValue) async -> JSONValue {
        do {
            let output: String
            switch name {
            case "bash":
                output = try await runBash(input)
            case "str_replace_based_edit_tool":
                output = try await runTextEditor(input)
            case Self.graphToolName:
                output = try await runGraph(input)
            case let plugin where plugin.hasPrefix(MCPTool.prefix):
                return try await runPlugin(id: id, name: plugin, input: input)
            default:
                throw QuarryError.permissionDenied("Unknown tool “\(name)”")
            }
            return Self.result(id: id, text: Self.cap(output), isError: false)
        } catch is CancellationError {
            return Self.result(id: id, text: "Cancelled.", isError: true)
        } catch {
            // Fehler gehen als tool_result zurück, nicht als Absturz —
            // das Modell soll sich davon erholen können.
            return Self.result(id: id, text: error.localizedDescription, isError: true)
        }
    }

    // MARK: - Plugins

    /// Was ein Plugin-Werkzeug tut, steht nirgends nachprüfbar — `create_issue`
    /// kann lesen oder schreiben. Deshalb gilt es als `execute` und landet bei
    /// der Nachfrage, es sei denn, der Server ist ausdrücklich vertraut.
    private func runPlugin(id: String, name: String, input: JSONValue) async throws -> JSONValue {
        guard let mcp else {
            throw QuarryError.permissionDenied("No plugin servers connected")
        }
        guard let tool = mcp.tool(named: name) else {
            throw QuarryError.permissionDenied("Unknown plugin tool “\(name)”")
        }
        let server = mcp.server(for: tool)
        let serverName = server?.name ?? "plugin"

        if server?.isTrusted == true {
            // Vertrauen nimmt die Rückfrage weg, nicht die Grenze: „Read only“
            // hält weiterhin alles auf.
            if gate.level == .readOnly {
                throw QuarryError.permissionDenied(
                    "\(tool.rawName) — the level is set to “Read only”.")
            }
        } else {
            try await gate.authorize(
                action: .execute,
                title: "Run \(tool.rawName)",
                detail: "\(serverName) · \(tool.rawName)\n\n\(input.compactDescription)")
        }

        let outcome = try await mcp.call(qualifiedName: name, arguments: input)
        return Self.result(id: id, text: Self.cap(outcome.text), isError: outcome.isError)
    }

    // MARK: - Graph

    /// Eine Frage an den Codegraphen.
    ///
    /// Gilt als `read`: Der Graph liegt fertig auf der Platte, gelesen wird
    /// eine JSON-Datei, geschrieben wird nichts. Deshalb läuft das Werkzeug
    /// auch auf der Stufe „Read only“ ohne Nachfrage — dort, wo es am meisten
    /// nützt, weil dem Modell sonst nur Lesen und Suchen bleibt.
    private func runGraph(_ input: JSONValue) async throws -> String {
        let action = input["action"]?.stringValue ?? "query"
        let subject = (input["subject"]?.stringValue ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let other = (input["other"]?.stringValue ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let arguments: [String]
        switch action {
        case "query":
            guard !subject.isEmpty else { throw QuarryError.decoding("graph query without a question") }
            arguments = ["query", subject, "--budget", "\(Graphify.queryBudget)"]
        case "affected":
            guard !subject.isEmpty else { throw QuarryError.decoding("graph affected without a symbol") }
            arguments = ["affected", subject]
        case "path":
            guard !subject.isEmpty, !other.isEmpty else {
                throw QuarryError.decoding("graph path needs both `subject` and `other`")
            }
            arguments = ["path", subject, other]
        case "explain":
            guard !subject.isEmpty else { throw QuarryError.decoding("graph explain without a symbol") }
            arguments = ["explain", subject]
        case "hubs":
            arguments = ["god-nodes"]
        default:
            throw QuarryError.decoding("Unknown graph action “\(action)”")
        }

        try await gate.authorize(
            action: .read,
            title: "Ask the graph",
            detail: arguments.joined(separator: " "))

        return try await Graphify.ask(arguments, in: gate.workingDirectory)
    }

    // MARK: - bash

    private func runBash(_ input: JSONValue) async throws -> String {
        if input["restart"]?.boolValue == true {
            return "Shell reset."
        }
        guard let command = input["command"]?.stringValue, !command.isEmpty else {
            throw QuarryError.decoding("bash without a command")
        }

        // Ein Befehl lässt sich nicht zuverlässig statisch analysieren —
        // deshalb ist er immer „execute“ und landet bei der Nachfrage.
        try await gate.authorize(
            action: .execute,
            title: "Run command",
            detail: "\(command)\n\nin \(gate.displayPath(gate.workingDirectory))")

        return try await Self.shell(
            command: command, workingDirectory: gate.workingDirectory)
    }

    /// Blockierende Process-Arbeit gehört nicht auf den Main-Actor.
    ///
    /// Gelesen wird, *während* der Befehl läuft, und nicht erst danach. Eine
    /// Pipe fasst rund 64 KB; ist sie voll, blockiert der schreibende Befehl,
    /// bis jemand liest. Wer also auf sein Ende wartet, bevor er liest, wartet
    /// bei jeder grösseren Ausgabe vergebens — gemessen blieb `seq 1 200000`
    /// bis zum Zeitlimit stehen und lieferte 65 KB statt 1,2 MB. Ein Build-Log
    /// oder ein `git log` genügt dafür.
    private nonisolated static func shell(command: String, workingDirectory: URL) async throws -> String {
        try await Task.detached(priority: .userInitiated) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/zsh")
            process.arguments = ["-lc", command]
            process.currentDirectoryURL = workingDirectory

            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe
            // Ohne eigene Eingabe: ein Befehl, der etwas abfragt, bekäme sonst
            // Quarrys Eingabe und stünde bis zum Zeitlimit da.
            process.standardInput = FileHandle.nullDevice

            let output = OutputCollector()
            let reader = pipe.fileHandleForReading
            reader.readabilityHandler = { handle in
                let chunk = handle.availableData
                if chunk.isEmpty {
                    handle.readabilityHandler = nil
                    output.noteEndOfFile()
                } else {
                    output.append(chunk)
                }
            }

            do {
                try process.run()
            } catch {
                reader.readabilityHandler = nil
                throw error
            }

            /// Was nach dem Ende des Prozesses noch unterwegs ist, kommt einen
            /// Wimpernschlag später an. Kurz darauf warten, aber nicht ewig.
            func collect() async -> String {
                let drainDeadline = Date().addingTimeInterval(2)
                while !output.isAtEnd, Date() < drainDeadline {
                    try? await Task.sleep(nanoseconds: 20_000_000)
                }
                reader.readabilityHandler = nil
                return output.text
            }

            let deadline = Date().addingTimeInterval(commandTimeout)
            while process.isRunning {
                if Date() > deadline {
                    process.terminate()
                    return await collect() + "\n[stopped after \(Int(commandTimeout))s]"
                }
                if Task.isCancelled {
                    process.terminate()
                    reader.readabilityHandler = nil
                    throw CancellationError()
                }
                try? await Task.sleep(nanoseconds: 50_000_000)
            }

            let text = await collect()
            let status = process.terminationStatus
            if status != 0 {
                return text.isEmpty
                    ? "Exited with status \(status)."
                    : text + "\n[status \(status)]"
            }
            return text.isEmpty ? "(no output)" : text
        }.value
    }

    // MARK: - text_editor

    private func runTextEditor(_ input: JSONValue) async throws -> String {
        guard let command = input["command"]?.stringValue else {
            throw QuarryError.decoding("text_editor without a command")
        }
        guard let rawPath = input["path"]?.stringValue else {
            throw QuarryError.decoding("text_editor without a path")
        }
        let url = gate.resolve(path: rawPath)
        let shown = gate.displayPath(url)

        switch command {
        case "view":
            return try view(url: url, range: input["view_range"]?.arrayValue)

        case "create":
            let text = input["file_text"]?.stringValue ?? ""
            let exists = FileManager.default.fileExists(atPath: url.path)
            try await gate.authorize(
                action: .write,
                title: exists ? "Overwrite file" : "Create file",
                detail: shown)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
            return "Wrote \(shown) (\(text.count) characters)"

        case "str_replace":
            guard let oldStr = input["old_str"]?.stringValue else {
                throw QuarryError.decoding("str_replace without old_str")
            }
            let newStr = input["new_str"]?.stringValue ?? ""
            let contents = try String(contentsOf: url, encoding: .utf8)
            let matches = contents.components(separatedBy: oldStr).count - 1
            guard matches != 0 else {
                throw QuarryError.decoding("Text not found in \(shown)")
            }
            guard matches == 1 else {
                throw QuarryError.decoding("Text occurs \(matches) times in \(shown) — make it unique")
            }
            try await gate.authorize(action: .write, title: "Edit file", detail: shown)
            try contents.replacingOccurrences(of: oldStr, with: newStr)
                .write(to: url, atomically: true, encoding: .utf8)
            return "Replaced in \(shown)"

        case "insert":
            guard let line = input["insert_line"]?.intValue else {
                throw QuarryError.decoding("insert without insert_line")
            }
            // Anthropic nennt das Feld `insert_text`, und so steht es auch im
            // eigenen Schema für die OpenAI-Seite. Wer stattdessen `new_str`
            // schickt — die Beschreibung daneben legt das nahe —, hat vorher
            // stillschweigend eine leere Zeile eingefügt und ein „Inserted“
            // zurückbekommen. Beide Namen gelten deshalb.
            let text = input["insert_text"]?.stringValue
                ?? input["new_str"]?.stringValue ?? ""
            let contents = try String(contentsOf: url, encoding: .utf8)
            var lines = contents.components(separatedBy: "\n")
            let clamped = max(0, min(line, lines.count))
            lines.insert(text, at: clamped)
            try await gate.authorize(action: .write, title: "Insert line", detail: shown)
            try lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
            return "Inserted into \(shown) after line \(clamped)"

        default:
            throw QuarryError.decoding("Unknown text_editor command “\(command)”")
        }
    }

    private func view(url: URL, range: [JSONValue]?) throws -> String {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            throw QuarryError.decoding("Not found: \(url.path)")
        }
        if isDirectory.boolValue {
            let entries = try FileManager.default.contentsOfDirectory(atPath: url.path)
                .filter { !$0.hasPrefix(".") }
                .sorted()
            return entries.isEmpty ? "(empty folder)" : entries.joined(separator: "\n")
        }

        let contents = try String(contentsOf: url, encoding: .utf8)
        let lines = contents.components(separatedBy: "\n")

        var start = 1
        var end = lines.count
        if let range, range.count == 2 {
            start = max(1, range[0].intValue ?? 1)
            let requested = range[1].intValue ?? -1
            end = requested == -1 ? lines.count : min(lines.count, requested)
        }
        guard start <= end else { return "(empty range)" }

        // Zeilennummern helfen dem Modell beim gezielten Ersetzen.
        return lines[(start - 1)..<end]
            .enumerated()
            .map { "\($0.offset + start)\t\($0.element)" }
            .joined(separator: "\n")
    }

    // MARK: - Hilfen

    /// Deckelt eine Ausgabe — vorne *und* hinten.
    ///
    /// Nur vorne abzuschneiden warf bei einem Befehl regelmässig das Wichtigste
    /// weg: Fehlermeldung und Exit-Status stehen am Ende, nicht am Anfang. Das
    /// Modell sah dann tausend Zeilen Fortschrittsbalken und nicht, woran es
    /// gescheitert war. Der Deckel selbst bleibt gross — was eine Runde später
    /// noch davon im Verlauf liegen muss, entscheidet `ContextWindow`.
    private static func cap(_ text: String) -> String {
        guard text.count > outputLimit else { return text }
        let head = outputLimit * 2 / 3
        let tail = outputLimit - head
        let dropped = text.count - outputLimit
        return String(text.prefix(head))
            + "\n\n[… \(dropped) characters truncated …]\n\n"
            + String(text.suffix(tail))
    }

    static func result(id: String, text: String, isError: Bool) -> JSONValue {
        .object([
            "type": .string("tool_result"),
            "tool_use_id": .string(id),
            "content": .array([.object(["type": .string("text"), "text": .string(text)])]),
            "is_error": .bool(isError),
        ])
    }
}


/// Sammelt die Ausgabe eines laufenden Befehls.
///
/// Der Lesehandler ruft aus einer eigenen Warteschlange herein, während der
/// Aufrufer nebenan auf das Ende des Prozesses wartet — deshalb das Schloss.
///
/// Gehalten wird Kopf und Schwanz, nicht alles: Ein Befehl, der Gigabyte
/// ausgibt, soll den Speicher nicht mitnehmen, und was dazwischen wegfällt,
/// würde `cap` gleich danach ohnehin wegschneiden.
private nonisolated final class OutputCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var head = Data()
    private var tail = Data()
    private var dropped = 0
    private var endOfFile = false

    private static let headLimit = 1_000_000
    private static let tailLimit = 1_000_000

    func append(_ chunk: Data) {
        lock.lock()
        defer { lock.unlock() }

        var rest = chunk
        if head.count < Self.headLimit {
            let take = min(Self.headLimit - head.count, rest.count)
            head.append(rest.prefix(take))
            rest = rest.dropFirst(take)
        }
        guard !rest.isEmpty else { return }

        tail.append(rest)
        if tail.count > Self.tailLimit {
            let overflow = tail.count - Self.tailLimit
            tail.removeFirst(overflow)
            dropped += overflow
        }
    }

    func noteEndOfFile() {
        lock.lock()
        endOfFile = true
        lock.unlock()
    }

    var isAtEnd: Bool {
        lock.lock()
        defer { lock.unlock() }
        return endOfFile
    }

    var text: String {
        lock.lock()
        defer { lock.unlock() }
        guard dropped > 0 else { return String(decoding: head + tail, as: UTF8.self) }
        return String(decoding: head, as: UTF8.self)
            + "\n\n[… \(dropped) bytes elided …]\n\n"
            + String(decoding: tail, as: UTF8.self)
    }
}
