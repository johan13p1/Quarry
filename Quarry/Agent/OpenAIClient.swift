import Foundation

/// Client für OpenAI-kompatible Chat-Completions-Endpunkte.
///
/// Deckt alles ab, was diese API spricht: OpenAI selbst, NVIDIA, Groq,
/// OpenRouter, Together, lokale Server. Nach außen liefert er dieselben
/// Blöcke wie der Anthropic-Client, damit Schleife und Verlauf nichts
/// von der Unterscheidung mitbekommen.
struct OpenAIClient: ModelClient {
    var apiKey: String
    var model: String
    var baseURL: String
    var tools: [JSONValue]
    /// Was der Anbieter über den Schlüssel hinaus erwartet — OpenRouter etwa
    /// bittet um eine Kennung für seine Bestenliste.
    var extraHeaders: [String: String] = [:]

    private struct RequestBody: Encodable {
        var model: String
        var messages: [JSONValue]
        var tools: [JSONValue]?
        var stream: Bool
        var streamOptions: JSONValue?
        var maxTokens: Int

        enum CodingKeys: String, CodingKey {
            case model, messages, tools, stream
            case streamOptions = "stream_options"
            case maxTokens = "max_tokens"
        }
    }

    func streamTurn(
        system: String,
        messages: [ChatMessage],
        onUpdate: ([JSONValue]) -> Void,
        onUsage: (Int, Int) -> Void
    ) async throws -> AssistantTurn {
        let body = RequestBody(
            model: model,
            messages: Self.wireMessages(system: system, messages: messages),
            tools: tools,
            stream: true,
            // Ohne das schickt die Chat-Completions-API im Stream gar keine
            // Zählung mit. Anbieter, die es nicht kennen, überlesen es.
            streamOptions: .object(["include_usage": .bool(true)]),
            maxTokens: 16000)

        guard let url = URL(string: baseURL.trimmingTrailingSlash + "/chat/completions") else {
            throw QuarryError.decoding("Invalid base URL: \(baseURL)")
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        if !apiKey.isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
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
            var accumulator = OpenAIAccumulator()

            for try await line in bytes.lines {
                try Task.checkCancellation()
                guard let payload = SSE.payload(of: line),
                      let event = try? JSONValue.from(jsonString: payload)
                else { continue }

                if let message = event["error"]?["message"]?.stringValue {
                    throw QuarryError.http(status: 0, body: message)
                }
                accumulator.consume(event)
                onUpdate(accumulator.blocks)
                onUsage(accumulator.usage.input, accumulator.usage.output)
            }

            return accumulator.turn
        }

        throw QuarryError.http(status: 429, body: "Rate limited, gave up after retries.")
    }

    // MARK: - Nachrichten übersetzen

    /// Chat-Completions-Teile fuer Anhaenge. Bilder wandern als Data-URI in
    /// einen `image_url`-Teil, Text- und Code-Dateien als eigener Textteil;
    /// fuer alles andere bleibt eine benannte Notiz, damit der Zug nicht an
    /// einem nicht darstellbaren Anhang scheitert.
    private static func attachmentParts(_ attachments: [MessageAttachment]) -> [JSONValue] {
        attachments.map { attachment -> JSONValue in
            if attachment.isImage {
                return .object([
                    "type": .string("image_url"),
                    "image_url": .object([
                        "url": .string(
                            "data:\(attachment.mimeType);base64,\(attachment.data.base64EncodedString())"),
                    ]),
                ])
            }
            if let text = String(data: attachment.data, encoding: .utf8) {
                return .object([
                    "type": .string("text"),
                    "text": .string("Attached file \(attachment.fileName):\n\n\(text)"),
                ])
            }
            return .object([
                "type": .string("text"),
                "text": .string("Attached file \(attachment.fileName) could not be displayed."),
            ])
        }
    }

    /// Interne Blockform → OpenAI-Nachrichtenliste.
    static func wireMessages(system: String, messages: [ChatMessage]) -> [JSONValue] {
        var out: [JSONValue] = [
            .object(["role": .string("system"), "content": .string(system)])
        ]

        for message in messages {
            switch message.role {
            case .user:
                var texts: [String] = []
                var results: [JSONValue] = []
                for block in message.content {
                    switch block["type"]?.stringValue {
                    case "text":
                        texts.append(block["text"]?.stringValue ?? "")
                    case "tool_result":
                        results.append(.object([
                            "role": .string("tool"),
                            "tool_call_id": .string(block["tool_use_id"]?.stringValue ?? ""),
                            "content": .string(flattenResult(block["content"])),
                        ]))
                    default:
                        break
                    }
                }
                // Werkzeugergebnisse müssen direkt auf den Aufruf folgen.
                out.append(contentsOf: results)
                let joined = texts.joined(separator: "\n")
                let attachments = message.displayAttachments
                if !attachments.isEmpty {
                    // Chat Completions haengt Dateien als Teile an den
                    // Inhalt, nicht als eigene Nachricht.
                    var parts: [JSONValue] = []
                    if !joined.isEmpty {
                        parts.append(.object([
                            "type": .string("text"), "text": .string(joined)]))
                    }
                    parts.append(contentsOf: attachmentParts(attachments))
                    out.append(.object([
                        "role": .string("user"),
                        "content": .array(parts),
                    ]))
                } else if !joined.isEmpty {
                    out.append(.object([
                        "role": .string("user"),
                        "content": .string(joined),
                    ]))
                }

            case .assistant:
                var text = ""
                var calls: [JSONValue] = []
                for block in message.content {
                    switch block["type"]?.stringValue {
                    case "text":
                        text += block["text"]?.stringValue ?? ""
                    case "tool_use":
                        calls.append(.object([
                            "id": .string(block["id"]?.stringValue ?? ""),
                            "type": .string("function"),
                            "function": .object([
                                "name": .string(block["name"]?.stringValue ?? ""),
                                "arguments": .string((block["input"] ?? .object([:])).jsonString),
                            ]),
                        ]))
                    default:
                        // Denkschritte gehen nicht zurück — die API erwartet sie nicht.
                        break
                    }
                }
                var object: [String: JSONValue] = ["role": .string("assistant")]
                object["content"] = text.isEmpty ? .null : .string(text)
                if !calls.isEmpty { object["tool_calls"] = .array(calls) }
                // Eine Nachricht ohne Inhalt und ohne Aufrufe würde die API stören.
                if !text.isEmpty || !calls.isEmpty {
                    out.append(.object(object))
                }
            }
        }
        return out
    }

    static func flattenResult(_ value: JSONValue?) -> String {
        guard let value else { return "" }
        if let text = value.stringValue { return text }
        if let blocks = value.arrayValue {
            return blocks.compactMap { $0["text"]?.stringValue }.joined(separator: "\n")
        }
        return value.compactDescription
    }
}

// MARK: - Akkumulation der Streaming-Events

/// Sammelt Text, Denkschritte und Werkzeugaufrufe aus den Deltas.
/// Die Argumente kommen — wie bei Anthropic — als JSON-Fragmente.
struct OpenAIAccumulator {
    private(set) var text = ""
    private var reasoning = ""
    private var calls: [Int: PartialCall] = [:]
    private var order: [Int] = []
    private var finishReason: String?
    private var inputTokens = 0
    private var outputTokens = 0

    private struct PartialCall {
        var id = ""
        var name = ""
        var arguments = ""
    }

    var blocks: [JSONValue] {
        var out: [JSONValue] = []
        if !reasoning.isEmpty {
            out.append(.object([
                "type": .string("thinking"),
                "thinking": .string(reasoning),
            ]))
        }
        if !text.isEmpty {
            out.append(.object(["type": .string("text"), "text": .string(text)]))
        }
        for index in order {
            guard let call = calls[index] else { continue }
            let trimmed = call.arguments.trimmingCharacters(in: .whitespacesAndNewlines)
            // Solange das Fragment unvollständig ist, bleibt der Aufruf leer.
            let input = trimmed.isEmpty
                ? JSONValue.object([:])
                : ((try? JSONValue.from(jsonString: trimmed)) ?? .object([:]))
            out.append(.object([
                "type": .string("tool_use"),
                "id": .string(call.id.isEmpty ? "call_\(index)" : call.id),
                "name": .string(call.name),
                "input": input,
            ]))
        }
        return out
    }

    /// Zwischenstand der Zählung. Die meisten Anbieter liefern sie erst im
    /// letzten Ereignis — bis dahin steht hier null.
    var usage: (input: Int, output: Int) { (inputTokens, outputTokens) }

    var turn: AssistantTurn {
        AssistantTurn(
            content: blocks,
            stopReason: calls.isEmpty ? "end_turn" : "tool_use",
            inputTokens: inputTokens,
            outputTokens: outputTokens)
    }

    mutating func consume(_ event: JSONValue) {
        if let usage = event["usage"] {
            inputTokens = usage["prompt_tokens"]?.intValue ?? inputTokens
            outputTokens = usage["completion_tokens"]?.intValue ?? outputTokens
        }
        guard let choice = event["choices"]?.arrayValue?.first else { return }
        if let reason = choice["finish_reason"]?.stringValue { finishReason = reason }
        guard let delta = choice["delta"] else { return }

        if let content = delta["content"]?.stringValue { text += content }
        // Manche Anbieter liefern die Überlegung getrennt mit.
        if let thought = delta["reasoning_content"]?.stringValue { reasoning += thought }
        if let thought = delta["reasoning"]?.stringValue { reasoning += thought }

        guard let toolCalls = delta["tool_calls"]?.arrayValue else { return }
        for entry in toolCalls {
            let index = entry["index"]?.intValue ?? 0
            if calls[index] == nil {
                calls[index] = PartialCall()
                order.append(index)
            }
            var partial = calls[index]!
            // ID und Name kommen nur im ersten Fragment.
            if let id = entry["id"]?.stringValue, !id.isEmpty { partial.id = id }
            if let name = entry["function"]?["name"]?.stringValue, !name.isEmpty {
                partial.name = name
            }
            if let args = entry["function"]?["arguments"]?.stringValue {
                partial.arguments += args
            }
            calls[index] = partial
        }
    }
}
