import Foundation

/// Was tatsächlich über die Leitung geht.
///
/// Der Verlauf auf der Platte bleibt vollständig — er ist das Protokoll, das
/// der Nutzer liest, und er darf nichts verlieren. Was das Modell in jeder
/// Runde erneut zu sehen bekommt, ist eine andere Frage.
///
/// Ein `tool_use`, mit dem eine 25-KB-Datei geschrieben wurde, trägt deren
/// kompletten Inhalt als Argument. Ungekürzt geht der in jeder weiteren Runde
/// und in jedem weiteren Zug wieder mit — bei dreißig Runden also dreißigmal.
/// An echten Sitzungen gemessen machen diese Argumente über achtzig Prozent
/// des Verlaufs aus; die Werkzeug*ergebnisse* dagegen nur drei bis vier.
///
/// Gekürzt wird deshalb genau dort, und nur was das Modell nicht mehr braucht:
/// Der geschriebene Dateiinhalt liegt auf der Platte und ist mit `view` wieder
/// zu haben, der Befehl ist gelaufen. Die jüngsten Nachrichten bleiben
/// unangetastet — dort steht, woran gerade gearbeitet wird, und ohne sie
/// könnte sich das Modell nicht mehr selbst korrigieren.
enum ContextWindow {

    /// So viele Nachrichten am Ende bleiben unverändert: zwei volle Runden aus
    /// je einer Antwort und einer Ergebnisnachricht.
    ///
    /// Das ist die Stellschraube, an der alles hängt — an echten Verläufen
    /// gemessen bringt sie ein Vielfaches der Argumentgrenze. Zwei Runden
    /// decken den Fall ab, der wirklich zählt: schreiben, Ergebnis lesen,
    /// nachbessern. Was älter ist, holt sich das Modell mit einem `view`
    /// zurück — das kostet eine Runde, aber nur wenn es sie wirklich braucht.
    static let intactTail = 4

    /// Ab dieser Länge ist ein Argument keine Absicht mehr, sondern Nutzlast.
    /// Ein Pfad, ein Suchmuster, ein kurzer Befehl bleiben darunter; ein
    /// Dateiinhalt oder ein Here-Dokument liegt darüber.
    static let argumentLimit = 600

    /// Wieviel von einem älteren Werkzeugergebnis stehen bleibt. Grosszügiger
    /// als nötig: Ergebnisse sind ohnehin der kleine Teil, und was hier
    /// wegfällt, kann das Modell nicht ohne einen weiteren Aufruf zurückholen.
    static let staleResultLimit = 4_000

    /// Dünnt den Verlauf für den Versand aus. Rein — der gespeicherte Verlauf
    /// wird nicht angefasst.
    static func trimmed(_ messages: [ChatMessage]) -> [ChatMessage] {
        guard messages.count > intactTail else { return messages }
        let cutoff = messages.count - intactTail

        return messages.enumerated().map { index, message in
            guard index < cutoff else { return message }
            var condensed = message
            condensed.content = message.content.map(shrink)
            return condensed
        }
    }

    // MARK: - Einzelne Blocks

    private static func shrink(_ block: JSONValue) -> JSONValue {
        switch block["type"]?.stringValue {
        case "tool_use":
            return shrinkToolUse(block)
        case "tool_result":
            return shrinkToolResult(block)
        default:
            // Text und Denkschritte bleiben. Denkschritte tragen bei Anthropic
            // eine Signatur, die nur gültig bleibt, wenn der Block unverändert
            // zurückgeht — daran wird hier grundsätzlich nicht gerührt.
            return block
        }
    }

    /// Lange Zeichenketten in den Argumenten kürzen. Welches Feld die Nutzlast
    /// trägt, hängt vom Werkzeug ab — `file_text`, `new_str`, `insert_text`,
    /// bei einem Befehl das Here-Dokument mitten in `command`, bei einem
    /// Plugin etwas ganz anderes. Deshalb entscheidet die Länge, nicht der Name.
    private static func shrinkToolUse(_ block: JSONValue) -> JSONValue {
        guard var object = block.objectValue,
              let input = block["input"]?.objectValue
        else { return block }
        object["input"] = .object(input.mapValues(elide))
        return .object(object)
    }

    private static func shrinkToolResult(_ block: JSONValue) -> JSONValue {
        guard var object = block.objectValue, let content = block["content"] else { return block }

        if let text = content.stringValue {
            object["content"] = .string(clamp(text, to: staleResultLimit))
        } else if let blocks = content.arrayValue {
            object["content"] = .array(blocks.map { entry in
                guard var inner = entry.objectValue,
                      let text = entry["text"]?.stringValue
                else { return entry }
                inner["text"] = .string(clamp(text, to: staleResultLimit))
                return .object(inner)
            })
        }
        return .object(object)
    }

    // MARK: - Kürzen

    private static func elide(_ value: JSONValue) -> JSONValue {
        guard let text = value.stringValue, text.count > argumentLimit else { return value }
        return .string(clamp(text, to: argumentLimit))
    }

    /// Kürzt auf `limit` und sagt dazu, was fehlt und wie es zurückzuholen ist.
    /// Der Anfang bleibt stehen: bei einer Datei ist das der Kopf, bei einem
    /// Befehl das eigentliche Kommando — in beiden Fällen das, woran sich ein
    /// Modell erinnert, worum es ging.
    private static func clamp(_ text: String, to limit: Int) -> String {
        guard text.count > limit else { return text }
        let dropped = text.count - limit
        return String(text.prefix(limit))
            + "\n\n[… \(dropped) characters elided from this earlier call. "
            + "Read the file or re-run the command if you need the full text.]"
    }
}
