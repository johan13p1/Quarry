import Foundation
import Observation

/// Der Codegraph eines Projektordners.
///
/// Graphify liest einen Ordner einmal aus und legt daneben einen Graphen ab:
/// Knoten für Typen, Funktionen und Dateien, Kanten für ihre Beziehungen.
/// Danach beantwortet es Fragen daraus — lokal, ohne Modell, mit gedeckelter
/// Ausgabe.
///
/// Genau das ist der Grund, warum es hier steht. Wer wissen will, wo etwas
/// passiert, lässt das Modell sonst dreimal `grep` laufen und zwei Dateien
/// ganz lesen; das sind schnell zwanzigtausend Token, und sie werden in jeder
/// weiteren Runde des Zuges erneut mitgeschickt. Dieselbe Frage an den Graphen
/// kostet nichts und liefert höchstens `queryBudget` Token.
///
/// Quarry installiert nichts und lädt nichts nach. Ist der Befehl nicht da,
/// arbeitet die App wie zuvor — nur teurer.
@Observable
@MainActor
final class Graphify {

    /// Ob der Befehl auf diesem Rechner liegt.
    enum Availability: Equatable {
        /// Noch nicht nachgesehen.
        case unknown
        case missing
        case ready(version: String)

        var isReady: Bool { if case .ready = self { return true }; return false }

        var version: String? {
            if case .ready(let version) = self { return version }
            return nil
        }
    }

    /// Stand des Graphen eines Ordners.
    enum GraphState: Equatable {
        case none
        case building
        case ready
        case failed(String)

        var isBusy: Bool { self == .building }
    }

    private(set) var availability: Availability = .unknown
    /// Ordnerpfad → Stand. Ein Graph gehört zum Ordner, nicht zum Chat: Alle
    /// Chats eines Projekts teilen ihn sich.
    private(set) var graphs: [String: GraphState] = [:]

    /// Wie viele Token eine Antwort aus dem Graphen höchstens kosten darf.
    ///
    /// Der Deckel steht hier und nicht beim Modell: Ein Werkzeug, das seine
    /// eigene Ausgabegröße bestimmt, kann die Ersparnis wieder auffressen.
    static let queryBudget = 1_500

    /// Der Befehl, mit dem man Graphify bekommt. Steht an einer Stelle, damit
    /// Hinweis und Einstellungen nicht auseinanderlaufen.
    static let installCommand = "pipx install graphifyy"

    // MARK: - Vorhandensein

    /// Sieht nach, ob der Befehl da ist. Beim zweiten Aufruf nur noch, wenn
    /// beim ersten nichts gefunden wurde — installiert wird ja im Zweifel
    /// nachträglich, deinstalliert selten.
    func refresh(force: Bool = false) async {
        if case .ready = availability, !force { return }
        do {
            let output = try await Self.run(["--version"], in: nil)
            let version = output
                .split(separator: "\n").first
                .map { String($0).trimmingCharacters(in: .whitespaces) } ?? "installed"
            availability = .ready(version: version)
        } catch {
            availability = .missing
        }
    }

    // MARK: - Graphen

    func state(for folder: URL) -> GraphState {
        graphs[folder.standardizedFileURL.path] ?? (Self.hasGraph(in: folder) ? .ready : .none)
    }

    /// Liegt neben dem Ordner schon ein Graph?
    nonisolated static func hasGraph(in folder: URL) -> Bool {
        FileManager.default.fileExists(
            atPath: folder.appendingPathComponent("graphify-out/graph.json").path)
    }

    /// Legt den Graphen an oder zieht einen bestehenden nach.
    ///
    /// Beides ist derselbe Knopf, weil es für den Aufrufer dieselbe Absicht
    /// ist: „sorge dafür, dass hier ein aktueller Graph liegt“. Der Unterschied
    /// liegt nur im Preis, und der ist in beiden Fällen null.
    @discardableResult
    func ensureGraph(in folder: URL, force: Bool = false) async -> Bool {
        let key = folder.standardizedFileURL.path
        // Der Ordner kann gesetzt werden, bevor die Prüfung durch ist —
        // dann wird sie hier nachgeholt statt den Bau stillschweigend
        // fallenzulassen.
        if availability == .unknown { await refresh() }
        guard availability.isReady else { return false }
        guard graphs[key] != .building else { return false }
        // Ein Graph über das Home-Verzeichnis wäre riesig, langsam und
        // nutzlos. Ordner ohne erkennbares Projekt bleiben aussen vor.
        guard Self.isWorthGraphing(folder) else { return false }
        // Die Veraltungsprüfung läuft durch den ganzen Dateibaum. Auf dem
        // Main-Actor hiesse das: Das Fenster steht, während jemand nur einen
        // neuen Chat aufgemacht hat.
        if !force, Self.hasGraph(in: folder) {
            let stale = await Task.detached(priority: .utility) {
                Self.isStale(folder)
            }.value
            if !stale {
                graphs[key] = .ready
                return true
            }
        }

        graphs[key] = .building
        do {
            // `update` ist beides: Liegt schon ein Graph da, zieht Graphify ihn
            // nach; sonst legt es ihn an. Gemessen an Quarrys Agent-Ordner
            // dauert der Bau von null unter einer Sekunde.
            //
            // `--force` ist nötig, weil Graphify sonst abbricht, sobald der
            // neue Graph weniger Knoten hätte als der alte. Als Schutz vor
            // einer verunglückten Extraktion ist das sinnvoll; für eine
            // stille Aktualisierung im Hintergrund wäre es falsch — genau
            // nach dem Löschen von Code hat der Graph weniger Knoten, und ein
            // Fehler, den niemand sieht, hiesse hier: der Graph veraltet
            // heimlich für immer.
            _ = try await Self.run(["update", ".", "--force"], in: folder)
            graphs[key] = Self.hasGraph(in: folder) ? .ready : .failed("No graph was written.")
        } catch {
            graphs[key] = .failed(error.localizedDescription)
        }
        return graphs[key] == .ready
    }

    /// Ein Ordner lohnt sich, wenn er nach Arbeit aussieht und nicht nach
    /// Zuhause. Das Home-Verzeichnis selbst ist immer ausgeschlossen.
    nonisolated static func isWorthGraphing(_ folder: URL) -> Bool {
        let path = folder.standardizedFileURL.path
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        guard path != home, path != "/" else { return false }
        return true
    }

    /// Ob sich seit dem letzten Bau etwas geändert hat.
    ///
    /// Verglichen wird gegen den Zeitstempel des Graphen, nicht gegen einen
    /// Commit: Ein Graph veraltet durch Tippen, nicht durch Committen.
    nonisolated static func isStale(_ folder: URL) -> Bool {
        let graph = folder.appendingPathComponent("graphify-out/graph.json")
        guard let built = try? graph.resourceValues(forKeys: [.contentModificationDateKey])
            .contentModificationDate
        else { return true }
        return newestSource(in: folder, after: built) != nil
    }

    /// Die erste Quelldatei, die jünger ist als der Graph — mehr wird nicht
    /// gesucht, denn eine genügt als Antwort.
    private nonisolated static func newestSource(in folder: URL, after date: Date) -> URL? {
        let skipped: Set<String> = [
            "graphify-out", ".git", "node_modules", ".build", "DerivedData", "Pods", ".venv",
        ]
        guard let walker = FileManager.default.enumerator(
            at: folder,
            includingPropertiesForKeys: [.contentModificationDateKey, .isDirectoryKey],
            options: [.skipsHiddenFiles])
        else { return nil }

        var seen = 0
        for case let url as URL in walker {
            if skipped.contains(url.lastPathComponent) {
                walker.skipDescendants()
                continue
            }
            // Eine Obergrenze, damit das Nachsehen auf einem grossen Baum
            // nicht teurer wird als der Bau selbst.
            seen += 1
            if seen > 20_000 { return nil }

            let values = try? url.resourceValues(
                forKeys: [.contentModificationDateKey, .isDirectoryKey])
            guard values?.isDirectory != true,
                  let modified = values?.contentModificationDate
            else { continue }
            if modified > date { return url }
        }
        return nil
    }

    // MARK: - Fragen

    /// Eine Frage an den Graphen. Die Antwort ist bereits gedeckelt.
    static func ask(_ arguments: [String], in folder: URL) async throws -> String {
        try await run(arguments, in: folder)
    }

    // MARK: - Ausführen

    enum Failure: LocalizedError {
        case notInstalled
        case failed(String)

        var errorDescription: String? {
            switch self {
            case .notInstalled:
                return "graphify is not installed. Run “\(Graphify.installCommand)” in a terminal."
            case .failed(let output):
                return output.isEmpty ? "graphify failed." : output
            }
        }
    }

    /// Startet `graphify` über eine Login-Shell.
    ///
    /// Über die Shell, nicht direkt: Eine App aus dem Finder erbt ein karges
    /// `PATH` ohne `~/.local/bin`, und genau dort liegt der Befehl. `zsh -lc`
    /// liest das Profil und findet ihn — derselbe Weg, den auch das
    /// bash-Werkzeug nimmt.
    /// API-Schlüssel, die Graphify in der Umgebung finden könnte.
    ///
    /// Sie werden für jeden Aufruf entfernt. Graphify bietet an, mit einem
    /// gefundenen Schlüssel „semantische Extraktion“ zu fahren und Communities
    /// von einem Modell benennen zu lassen — beides kostet Geld. Bei einem
    /// Werkzeug, dessen einziger Zweck das Sparen ist, darf das nicht davon
    /// abhängen, was zufällig im Profil des Nutzers exportiert ist. Wer die
    /// teure Variante will, ruft Graphify im Terminal selbst auf.
    private static let strippedKeys = [
        "ANTHROPIC_API_KEY", "OPENAI_API_KEY", "GEMINI_API_KEY", "GOOGLE_API_KEY",
    ]

    nonisolated static func run(_ arguments: [String], in folder: URL?) async throws -> String {
        let cleared = strippedKeys.map { "-u \($0)" }.joined(separator: " ")
        let command = "env \(cleared) "
            + (["graphify"] + arguments.map(shellQuoted)).joined(separator: " ")
        return try await Task.detached(priority: .utility) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/zsh")
            process.arguments = ["-lc", command]
            if let folder { process.currentDirectoryURL = folder }

            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe
            process.standardInput = FileHandle.nullDevice

            do {
                try process.run()
            } catch {
                throw Failure.notInstalled
            }

            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let output = String(decoding: data, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)

            // 127 ist die Antwort der Shell auf einen Befehl, den es nicht
            // gibt — das ist keine Störung, sondern die Auskunft, dass
            // Graphify hier fehlt.
            if process.terminationStatus == 127 { throw Failure.notInstalled }
            guard process.terminationStatus == 0 else { throw Failure.failed(output) }
            return output
        }.value
    }

    /// Ein Argument so, dass die Shell es unversehrt weiterreicht.
    private nonisolated static func shellQuoted(_ argument: String) -> String {
        "'" + argument.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
