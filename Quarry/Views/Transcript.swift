import SwiftUI

/// Ein ausgeführter Werkzeugaufruf samt Ergebnis.
struct ToolCall: Identifiable, Hashable {
    var id: String
    var name: String
    var input: JSONValue
    var outcome: ToolOutcome?

    var isCommand: Bool { ["bash", "exec", "exec_command", "shell", "shell_command", "run_command"].contains(name) }
    var isDelegation: Bool { name == ToolRunner.delegateToolName }
    var isPlugin: Bool { name.hasPrefix(MCPTool.prefix) }

    /// `mcp__github__create_issue` → („github“, „create_issue“).
    var pluginParts: (server: String, tool: String) {
        let rest = name.dropFirst(MCPTool.prefix.count)
        guard let separator = rest.range(of: "__") else { return ("", String(rest)) }
        return (String(rest[..<separator.lowerBound]), String(rest[separator.upperBound...]))
    }

    var command: String { input["command"]?.stringValue ?? input["cmd"]?.stringValue ?? "" }
    var path: String {
        ["path", "file_path", "filePath"].compactMap { input[$0]?.stringValue }.first ?? ""
    }
    var editorCommand: String { input["command"]?.stringValue ?? "" }
    var agent: String { input["agent"]?.stringValue ?? "" }
    var task: String { input["task"]?.stringValue ?? "" }

    /// Was dieser Aufruf am Code geändert hat.
    ///
    /// Quarrys eigenes Werkzeug ist bekannt und wird genau gezählt. Bei
    /// OpenClaw hängen die Feldnamen am Backend — dort werden die gängigen
    /// Schreibweisen abgeklopft, und was nicht passt, zählt nicht mit.
    var diff: CodeDiff {
        // Ein abgebrochener oder fehlgeschlagener Aufruf hat nichts geschrieben.
        guard let outcome, !outcome.isError else { return CodeDiff() }

        switch name {
        case "str_replace_based_edit_tool", "str_replace_editor":
            switch editorCommand {
            case "create":
                return CodeDiff(added: CodeDiff.lines(input["file_text"]?.stringValue ?? ""))
            case "str_replace":
                return CodeDiff(
                    added: CodeDiff.lines(input["new_str"]?.stringValue ?? ""),
                    removed: CodeDiff.lines(input["old_str"]?.stringValue ?? ""))
            case "insert":
                // Anthropic schickt `insert_text`, ein OpenAI-Modell mitunter
                // `new_str` — gezählt wird, was da ist.
                return CodeDiff(added: CodeDiff.lines(
                    input["insert_text"]?.stringValue ?? input["new_str"]?.stringValue ?? ""))
            default:
                return CodeDiff()
            }

        case "apply_patch", "patch":
            return CodeDiff.fromPatch(patchText)

        case "write", "edit", "create_file":
            let added = ["content", "newText", "new_string", "new_str", "file_text"]
                .compactMap { input[$0]?.stringValue }.first
            let removed = ["oldText", "old_string", "old_str"]
                .compactMap { input[$0]?.stringValue }.first
            // Sieht der Inhalt nach einem Patch aus, ist er einer.
            if let added, removed == nil, added.contains("\n@@ ") {
                return CodeDiff.fromPatch(added)
            }
            return CodeDiff(
                added: CodeDiff.lines(added ?? ""),
                removed: CodeDiff.lines(removed ?? ""))

        default:
            return CodeDiff()
        }
    }

    var glyph: Glyph {
        if isDelegation { return .agents }
        if isPlugin { return .plugin }
        if isCommand { return .terminal }
        return editorCommand == "view" ? .file : .pencil
    }

    /// Denselben Schnitt wie `glyph`, nur in Farbe. Lesen ist nicht Schreiben,
    /// und ein Befehl ist beides nicht — im dicht gestapelten Strang ist das
    /// der einzige Unterschied, den man noch im Vorbeischauen sieht.
    var tint: Color {
        if isDelegation { return Theme.Step.agent }
        if isPlugin { return Theme.Step.plugin }
        if isCommand { return Theme.Step.command }
        return editorCommand == "view" ? Theme.Step.read : Theme.Step.write
    }

    var headline: String {
        if isDelegation { return agent.isEmpty ? "Delegated" : agent }
        if isPlugin { return pluginParts.tool }
        if isCommand { return "Command" }
        switch editorCommand {
        case "view": return "Read"
        case "create": return "Wrote"
        case "str_replace": return "Changed"
        case "insert": return "Inserted"
        default: return "File"
        }
    }

    /// Was rechts neben der Überschrift steht.
    ///
    /// Ein Befehl kommt gekürzt: roh ist er meist länger als die Zeile, und
    /// was davon übrig bleibt, sagt nichts mehr. Der ganze Befehl steht im
    /// aufgeklappten Aufruf.
    var detail: String {
        if isDelegation { return task }
        if isPlugin { return pluginParts.server }
        return isCommand ? CommandSummary.short(command) : path
    }
}

struct ToolOutcome: Hashable {
    var text: String
    var isError: Bool
}

// MARK: - Befehle

/// Ein Shell-Befehl, so weit eingedampft, dass die Zeile ihn noch trägt.
///
/// Roh besteht ein Befehl zur Hälfte aus Beiwerk: das `cd` ins
/// Arbeitsverzeichnis, das ohnehin als Chip über dem Verlauf steht; ein
/// Here-Dokument, das ein halbes Skript anhängt; eine Kette aus `&&` und `|`,
/// die zur Ausführung gehört und nicht zur Auskunft. Mittig beschnitten
/// bleiben davon ein Anfang und ein Ende übrig, die nichts miteinander zu tun
/// haben — man sieht, dass etwas lief, aber nicht mehr was.
///
/// Übrig bleibt der erste eigentliche Befehl mit gekürzten Pfaden. Ein
/// angehängtes `…` sagt, dass noch etwas dahinter stand.
enum CommandSummary {
    static func short(_ raw: String) -> String {
        let command = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !command.isEmpty else { return "" }

        // Ein Here-Dokument und ein mehrzeiliges Skript hängen unter dem
        // Befehl, nicht in ihm.
        let line = String(command.prefix { $0 != "\n" })
        var parts = segments(of: line)
        while parts.count > 1, isDirectoryChange(parts[0]) { parts.removeFirst() }

        guard let first = parts.first else { return command }
        let head = withoutHeredoc(first)
        guard !head.isEmpty else { return command }

        let dropped = parts.count > 1 || head != first || line != command
        return shortenPaths(in: head) + (dropped ? " …" : "")
    }

    /// `python3 - <<'EOF'` → `python3 -`. Der Operator kündigt nur an, was
    /// gleich folgt — und das folgt hier nicht mehr.
    private static func withoutHeredoc(_ segment: String) -> String {
        guard let marker = segment.range(of: "<<") else { return segment }
        return String(segment[..<marker.lowerBound]).trimmingCharacters(in: .whitespaces)
    }

    /// Der Wechsel ins Arbeitsverzeichnis ist keine Handlung, über die jemand
    /// etwas erfahren will — er steht schon über dem Verlauf.
    private static func isDirectoryChange(_ segment: String) -> Bool {
        let verb = segment.prefix { $0 != " " }
        return verb == "cd" || verb == "pushd"
    }

    /// Zerlegt an `&&`, `||`, `;`, `|` und `&` — aber nur ausserhalb von
    /// Anführungszeichen, sonst zerfällt ein `grep "a|b"` in zwei Befehle.
    private static func segments(of command: String) -> [String] {
        var parts: [String] = []
        var current = ""
        var quote: Character?
        var escaped = false

        for char in command {
            if escaped {
                current.append(char)
                escaped = false
            } else if let open = quote {
                current.append(char)
                if char == "\\", open == "\"" {
                    escaped = true
                } else if char == open {
                    quote = nil
                }
            } else if char == "\\" {
                current.append(char)
                escaped = true
            } else if char == "\"" || char == "'" {
                quote = char
                current.append(char)
            } else if char == ";" || char == "|" || char == "&" {
                // `&&` und `||` lassen dabei ein leeres Stück zurück; das
                // fällt unten mit den Leerzeichen weg.
                parts.append(current)
                current = ""
            } else {
                current.append(char)
            }
        }
        parts.append(current)
        return parts
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    private static func shortenPaths(in segment: String) -> String {
        words(of: segment).map(shortened).joined(separator: " ")
    }

    /// Ein langer Pfad schrumpft auf seine letzten beiden Bestandteile. Sein
    /// Anfang ist bei jedem Befehl derselbe und steht ohnehin über dem
    /// Verlauf; die Auskunft steckt am Ende.
    private static func shortened(_ word: String) -> String {
        let bare = word.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
        guard bare.count > 40, bare.contains("/") else { return word }
        let components = bare.split(separator: "/")
        guard components.count > 2 else { return word }
        return "…/" + components.suffix(2).joined(separator: "/")
    }

    /// Zerlegt in Wörter, ohne Anführungszeichen zu zerreissen.
    private static func words(of segment: String) -> [String] {
        var words: [String] = []
        var current = ""
        var quote: Character?

        for char in segment {
            if let open = quote {
                current.append(char)
                if char == open { quote = nil }
            } else if char == "\"" || char == "'" {
                quote = char
                current.append(char)
            } else if char == " " || char == "\t" {
                if !current.isEmpty { words.append(current) }
                current = ""
            } else {
                current.append(char)
            }
        }
        if !current.isEmpty { words.append(current) }
        return words
    }
}

// MARK: - Geschriebener Code

/// Wie viele Zeilen ein Zug geschrieben und wie viele er ersetzt hat.
///
/// Gezählt wird nur, was tatsächlich auf die Platte ging — Lesen, Nachdenken
/// und Befehle bleiben aussen vor. Wo die Form eines Aufrufs nicht sicher
/// erkannt wird, bleibt der Zähler leer: keine Zahl ist besser als eine
/// erfundene.
struct CodeDiff: Hashable {
    var added = 0
    var removed = 0

    var isEmpty: Bool { added == 0 && removed == 0 }

    static func + (lhs: CodeDiff, rhs: CodeDiff) -> CodeDiff {
        CodeDiff(added: lhs.added + rhs.added, removed: lhs.removed + rhs.removed)
    }

    static func += (lhs: inout CodeDiff, rhs: CodeDiff) { lhs = lhs + rhs }

    /// Zeilen eines Textblocks. Ein leerer Text hat keine.
    static func lines(_ text: String) -> Int {
        guard !text.isEmpty else { return 0 }
        let count = text.split(separator: "\n", omittingEmptySubsequences: false).count
        return text.hasSuffix("\n") ? count - 1 : count
    }

    /// Zählt die Plus- und Minuszeilen eines Patches im üblichen Diff-Format.
    static func fromPatch(_ text: String) -> CodeDiff {
        let files = FilePatch.parse(text)
        if !files.isEmpty { return files.reduce(CodeDiff()) { $0 + $1.diff } }
        var diff = CodeDiff()
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            // „+++“ und „---“ sind Dateiköpfe, keine Änderungen.
            if line.hasPrefix("+++") || line.hasPrefix("---") { continue }
            if line.hasPrefix("+") { diff.added += 1 }
            if line.hasPrefix("-") { diff.removed += 1 }
        }
        return diff
    }
}

/// Kurze Tokenangaben: „812“, „3.4k“, „1.2M“.
enum Tokens {
    static func short(_ count: Int) -> String {
        func trim(_ value: Double, _ suffix: String) -> String {
            let rounded = (value * 10).rounded() / 10
            return rounded == rounded.rounded()
                ? "\(Int(rounded))\(suffix)"
                : String(format: "%.1f%@", rounded, suffix)
        }
        if count < 1_000 { return "\(count)" }
        // Erst umschalten, wenn das gerundete k auch wirklich unter 1000 bleibt —
        // sonst stünde bei 999.999 ein „1000k“ da.
        let thousands = Double(count) / 1_000
        if thousands < 999.95 { return trim(thousands, "k") }
        return trim(Double(count) / 1_000_000, "M")
    }
}

/// Kurze Zeitangaben für den Verlauf: „8s“, „1:04“, „12:05“.
enum Elapsed {
    static func label(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        if total < 60 { return "\(total)s" }
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// Ein Schritt in einem Arbeitsstrang: ein Gedanke oder eine Handvoll
/// Werkzeugaufrufe.
enum ActivityStep: Identifiable {
    case thought(id: String, text: String)
    case tools(id: String, calls: [ToolCall])

    var id: String {
        switch self {
        case .thought(let id, _): return "r-\(id)"
        case .tools(let id, _): return "g-\(id)"
        }
    }
}

/// Was ein Zug gekostet hat — Dauer, Verbrauch, geschriebener Code.
struct RunSummary: Hashable {
    var seconds: TimeInterval
    var tokens: Int?
    var diff: CodeDiff
}

/// Was im Verlauf tatsächlich gezeichnet wird.
enum TranscriptItem: Identifiable {
    case user(id: UUID, text: String, attachments: [MessageAttachment])
    case assistantText(id: String, text: String)
    /// Alles, was das Modell für diese Antwort getan hat, als ein Block.
    /// Ist der Zug zu Ende, hängt seine Bilanz rechts an der Zeile.
    case activity(id: String, steps: [ActivityStep], summary: RunSummary?)
    /// Zug ohne jede Arbeit — dann steht die Bilanz für sich.
    case runFooter(id: String, summary: RunSummary)

    var id: String {
        switch self {
        case .user(let id, _, _): return "u-\(id.uuidString)"
        case .assistantText(let id, _): return "t-\(id)"
        case .activity(let id, _, _): return "a-\(id)"
        case .runFooter(let id, _): return "d-\(id)"
        }
    }
}

enum Transcript {
    /// Baut aus den Rohnachrichten die Darstellung.
    ///
    /// Zwei Stufen bündeln, weil zwei Dinge unterschiedlich weit reichen:
    /// aufeinanderfolgende Werkzeugaufrufe werden zu einer Gruppe, und
    /// aufeinanderfolgende Gruppen und Denkschritte zu einem Strang. Ohne die
    /// zweite Stufe zerfällt ein Zug in ein Dutzend gleich aussehender
    /// Einzelzeilen, jede mit vollem Abstand nach oben und unten — dann füllt
    /// das bloße Protokoll der Arbeit den Bildschirm, und die Antwort steht
    /// irgendwo dahinter.
    static func build(from messages: [ChatMessage]) -> [TranscriptItem] {
        let results = collectResults(messages)

        var items: [TranscriptItem] = []
        var pending: [ToolCall] = []
        var strand: [ActivityStep] = []
        /// Antworten des laufenden Zuges. Sie werden vor der Arbeit
        /// ausgegeben, nicht dahinter.
        var answers: [TranscriptItem] = []
        var runDiff = CodeDiff()
        var runID: String?

        func closeGroup() {
            guard !pending.isEmpty else { return }
            strand.append(.tools(id: pending[0].id, calls: pending))
            pending = []
        }

        /// Schliesst einen Zug ab: erst das Ergebnis, dann darunter, was dafür
        /// getan wurde — mit der Bilanz rechts an derselben Zeile. Vorher
        /// stand die Arbeit über der Antwort und die Bilanz allein in einer
        /// eigenen Zeile darunter.
        func closeTurn(_ summary: RunSummary?) {
            closeGroup()
            items.append(contentsOf: answers)
            answers = []

            if !strand.isEmpty {
                items.append(.activity(id: strand[0].id, steps: strand, summary: summary))
                strand = []
            } else if let summary {
                items.append(.runFooter(id: runID ?? "empty", summary: summary))
            }
            runDiff = CodeDiff()
            runID = nil
        }

        for message in messages {
            if message.role == .user {
                // Reine Ergebnis-Nachrichten hängen an ihren Aufrufen.
                if isToolResultOnly(message) { continue }
                closeTurn(nil)
                let text = message.plainText.trimmingCharacters(in: .whitespacesAndNewlines)
                let attachments = message.displayAttachments
                if !text.isEmpty || !attachments.isEmpty {
                    items.append(.user(id: message.id, text: text, attachments: attachments))
                }
                continue
            }

            if runID == nil { runID = message.id.uuidString }
            for block in message.displayBlocks {
                switch block.kind {
                case .text(let raw):
                    // Zwischen zwei Werkzeugaufrufen schickt ein Modell gern
                    // einen Block aus nichts als Zeilenumbrüchen. Ungeprüft
                    // übernommen zeichnet der nichts, beansprucht aber den
                    // vollen Abstand nach oben und unten.
                    let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !text.isEmpty else { break }
                    answers.append(.assistantText(id: "\(message.id)-\(block.index)", text: text))
                case .thinking(let raw):
                    let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !text.isEmpty else { break }
                    closeGroup()
                    strand.append(.thought(id: "\(message.id)-\(block.index)", text: text))
                case .toolUse(let id, let name, let input):
                    let call = ToolCall(id: id, name: name, input: input, outcome: results[id])
                    runDiff += call.diff
                    pending.append(call)
                default:
                    break
                }
            }

            // Dauer und Verbrauch stehen am Ende des Zuges, den diese
            // Nachricht abschloss.
            if let seconds = message.duration {
                closeTurn(RunSummary(seconds: seconds, tokens: message.tokens, diff: runDiff))
            }
        }
        closeTurn(nil)
        return items
    }

    private static func isToolResultOnly(_ message: ChatMessage) -> Bool {
        let blocks = message.displayBlocks
        guard !blocks.isEmpty else { return false }
        return blocks.allSatisfy {
            if case .toolResult = $0.kind { return true }
            return false
        }
    }

    private static func collectResults(_ messages: [ChatMessage]) -> [String: ToolOutcome] {
        var map: [String: ToolOutcome] = [:]
        for message in messages {
            for block in message.displayBlocks {
                if case .toolResult(let id, let text, let isError) = block.kind {
                    map[id] = ToolOutcome(text: text, isError: isError)
                }
            }
        }
        return map
    }

    /// Überschrift einer Werkzeuggruppe, z. B. „Ran 3 commands, read 1 file“.
    static func summary(for calls: [ToolCall]) -> String {
        let delegations = calls.filter(\.isDelegation).count
        let plugins = calls.filter(\.isPlugin).count
        let commands = calls.filter(\.isCommand).count
        let reads = calls.filter {
            !$0.isCommand && !$0.isDelegation && !$0.isPlugin && $0.editorCommand == "view"
        }.count
        let edits = calls.count - commands - reads - delegations - plugins

        var parts: [String] = []
        if delegations > 0 {
            let names = calls.filter(\.isDelegation).map(\.agent)
                .filter { !$0.isEmpty }
            parts.append(
                names.isEmpty
                    ? "Delegated \(delegations) subtasks"
                    : "Delegated to " + names.joined(separator: ", "))
        }
        if commands > 0 {
            parts.append(commands == 1 ? "Ran 1 command" : "Ran \(commands) commands")
        }
        if reads > 0 {
            parts.append(reads == 1 ? "read 1 file" : "read \(reads) files")
        }
        if edits > 0 {
            parts.append(edits == 1 ? "changed 1 file" : "changed \(edits) files")
        }
        if plugins > 0 {
            parts.append(plugins == 1 ? "used 1 plugin tool" : "used \(plugins) plugin tools")
        }
        guard var first = parts.first else { return "Used tools" }
        // Nur der erste Teil trägt das Verb — der Rest hängt sich an.
        if commands == 0, delegations == 0 {
            first = first.prefix(1).uppercased() + first.dropFirst()
            parts[0] = first
        }
        return parts.joined(separator: ", ")
    }
}
