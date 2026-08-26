import Foundation

/// Client für die Messages-API. Es gibt kein offizielles Swift-SDK,
/// also URLSession plus eigener SSE-Parser.
struct AnthropicClient: ModelClient {
    var apiKey: String
    var model: String
    var baseURL: String
    var tools: [JSONValue]
    /// Was der Anbieter über den Schlüssel hinaus erwartet.
    var extraHeaders: [String: String] = [:]

    private static let apiVersion = "2023-06-01"

    // MARK: - Anfrage

    private struct RequestBody: Encodable {
        var model: String
        var maxTokens: Int
        var stream: Bool
        var system: String?
        var messages: [WireMessage]
        var tools: [JSONValue]?

        enum CodingKeys: String, CodingKey {
            case model
            case maxTokens = "max_tokens"
            case stream, system, messages, tools
        }
    }

    private struct WireMessage: Encodable {
        var role: String
        var content: [JSONValue]
    }

    /// Streamt einen Modellzug.
    ///
    /// `onUpdate` wird bei jedem Delta mit dem aktuellen, vollständigen Blockstand
    /// aufgerufen — die View ersetzt damit einfach die laufende Nachricht.
    func streamTurn(
        system: String,
        messages: [ChatMessage],
        onUpdate: ([JSONValue]) -> Void,
        onUsage: (Int, Int) -> Void
    ) async throws -> AssistantTurn {
        let body = RequestBody(
            model: model,
            maxTokens: 16000,
            stream: true,
            system: system,
            messages: messages.map {
                WireMessage(role: $0.role.rawValue, content: Self.wireContent($0))
            },
            tools: tools)

        guard let url = URL(string: baseURL.trimmingTrailingSlash + "/v1/messages") else {
            throw QuarryError.decoding("Invalid base URL: \(baseURL)")
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue(Self.apiVersion, forHTTPHeaderField: "anthropic-version")
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue("text/event-stream", forHTTPHeaderField: "accept")
        request.apply(extraHeaders: extraHeaders)
        request.httpBody = try JSONEncoder().encode(body)
        request.timeoutInterval = 600

        for attempt in 0..<Backoff.maxAttempts {
            try Task.checkCancellation()
            let (bytes, response) = try await URLSession.shared.bytes(for: request)

            if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                var raw = ""
                for try await line in bytes.lines { raw += line }
                let isLast = attempt == Backoff.maxAttempts - 1
                guard Backoff.isTransient(status: http.statusCode), !isLast else {
                    throw QuarryError.http(
                        status: http.statusCode, body: SSE.errorMessage(from: raw))
                }
                try await Task.sleep(
                    for: Backoff.delay(
                        attempt: attempt,
                        retryAfter: http.value(forHTTPHeaderField: "Retry-After")))
                continue
            }

            // Ab hier wird nicht mehr wiederholt: Teile der Antwort stehen
            // bereits im Verlauf, ein zweiter Versuch würde sie verdoppeln.
            var accumulator = TurnAccumulator()

            for try await line in bytes.lines {
                try Task.checkCancellation()
                guard let payload = SSE.payload(of: line),
                      let event = try? JSONValue.from(jsonString: payload)
                else { continue }

                if let error = accumulator.consume(event) {
                    throw error
                }
                onUpdate(accumulator.blocks)
                onUsage(accumulator.usage.input, accumulator.usage.output)
            }

            return accumulator.turn
        }

        throw QuarryError.http(status: 429, body: "Rate limited, gave up after retries.")
    }


    /// Anhänge werden zu echten Inhaltsblöcken: Bilder als `image` mit
    /// Base64-Daten, PDFs als `document`, Text- und Code-Dateien als
    /// zusätzliche Textblöcke. So liest das Modell die Datei selbst mit,
    /// statt dass der Umweg über ein Werkzeug sie erst abholen müsste.
    private static func wireContent(_ message: ChatMessage) -> [JSONValue] {
        guard !message.displayAttachments.isEmpty else { return message.content }

        var blocks = message.content
        for attachment in message.displayAttachments {
            if attachment.mimeType.hasPrefix("image/") {
                blocks.append(.object([
                    "type": .string("image"),
                    "source": .object([
                        "type": .string("base64"),
                        "media_type": .string(attachment.mimeType),
                        "data": .string(attachment.data.base64EncodedString()),
                    ]),
                ]))
            } else if attachment.mimeType == "application/pdf" {
                blocks.append(.object([
                    "type": .string("document"),
                    "source": .object([
                        "type": .string("base64"),
                        "media_type": .string("application/pdf"),
                        "data": .string(attachment.data.base64EncodedString()),
                    ]),
                ]))
            } else if let text = String(data: attachment.data, encoding: .utf8) {
                blocks.append(.object([
                    "type": .string("text"),
                    "text": .string("Attached file \(attachment.fileName):\n\n\(text)"),
                ]))
            }
        }
        return blocks
    }

}

extension String {
    var trimmingTrailingSlash: String {
        hasSuffix("/") ? String(dropLast()) : self
    }
}

// MARK: - Akkumulation der Streaming-Events

/// Setzt die Blocks aus den SSE-Events zusammen.
///
/// Der fummelige Teil: Tool-Argumente kommen als JSON-Fragmente über
/// `input_json_delta` und dürfen erst beim `content_block_stop` geparst werden.
private struct TurnAccumulator {
    private var partials: [Int: Partial] = [:]
    private var order: [Int] = []
    private var stopReason: String?
    private var inputTokens = 0
    private var outputTokens = 0

    private struct Partial {
        /// Der Block wie er in `content_block_start` ankam — erhält unbekannte Felder.
        var base: [String: JSONValue]
        var type: String
        var text = ""
        var signature = ""
        var partialJSON = ""
    }

    var blocks: [JSONValue] {
        order.compactMap { index in
            guard let partial = partials[index] else { return nil }
            return Self.finalize(partial)
        }
    }

    /// Zwischenstand der Zählung — die Messages-API meldet die Eingabe beim
    /// Start und die Ausgabe fortlaufend, das reicht für eine mitlaufende Anzeige.
    var usage: (input: Int, output: Int) { (inputTokens, outputTokens) }

    var turn: AssistantTurn {
        AssistantTurn(
            content: blocks,
            stopReason: stopReason,
            inputTokens: inputTokens,
            outputTokens: outputTokens)
    }
    /// Verarbeitet ein Event. Gibt einen Fehler zurück, wenn die API einen meldet.
    mutating func consume(_ event: JSONValue) -> Error? {
        guard let type = event["type"]?.stringValue else { return nil }

        switch type {
        case "error":
            let message = event["error"]?["message"]?.stringValue ?? "Unknown streaming error"
            return QuarryError.http(status: 0, body: message)

        case "message_start":
            if let usage = event["message"]?["usage"] {
                inputTokens = usage["input_tokens"]?.intValue ?? 0
            }

        case "content_block_start":
            guard let index = event["index"]?.intValue,
                  let block = event["content_block"]?.objectValue
            else { break }
            let blockType = block["type"]?.stringValue ?? "unknown"
            partials[index] = Partial(base: block, type: blockType)
            order.append(index)

        case "content_block_delta":
            guard let index = event["index"]?.intValue,
                  let delta = event["delta"],
                  var partial = partials[index]
            else { break }
            switch delta["type"]?.stringValue {
            case "text_delta":
                partial.text += delta["text"]?.stringValue ?? ""
            case "thinking_delta":
                partial.text += delta["thinking"]?.stringValue ?? ""
            case "input_json_delta":
                partial.partialJSON += delta["partial_json"]?.stringValue ?? ""
            case "signature_delta":
                partial.signature += delta["signature"]?.stringValue ?? ""
            default:
                break
            }
            partials[index] = partial

        case "message_delta":
            if let reason = event["delta"]?["stop_reason"]?.stringValue {
                stopReason = reason
            }
            if let usage = event["usage"] {
                outputTokens = usage["output_tokens"]?.intValue ?? outputTokens
            }

        default:
            break
        }
        return nil
    }

    /// Baut den fertigen Block — ausgehend vom Original, damit unbekannte
    /// Felder erhalten bleiben.
    private static func finalize(_ partial: Partial) -> JSONValue {
        var object = partial.base
        switch partial.type {
        case "text":
            object["text"] = .string(partial.text)
        case "thinking":
            object["thinking"] = .string(partial.text)
            if !partial.signature.isEmpty {
                object["signature"] = .string(partial.signature)
            }
        case "tool_use":
            // Leeres Fragment heißt: Werkzeug ohne Argumente.
            let trimmed = partial.partialJSON.trimmingCharacters(in: .whitespacesAndNewlines)
            object["input"] = trimmed.isEmpty
                ? .object([:])
                : ((try? JSONValue.from(jsonString: trimmed)) ?? .object([:]))
        default:
            break
        }
        return .object(object)
    }
}
