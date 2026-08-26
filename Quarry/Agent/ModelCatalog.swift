import Foundation

/// Ein Modell, so wie der Anbieter es meldet.
struct CatalogModel: Identifiable, Hashable, Sendable {
    /// Die Modell-ID, exakt wie sie später an die API geht.
    var id: String
    /// Der Klartextname, wenn der Anbieter einen mitschickt.
    var displayName: String?
    var releasedAt: Date?

    var label: String {
        if let displayName, !displayName.isEmpty { return displayName }
        return ModelProfile.shortLabel(for: id)
    }
}

/// Fragt beim Anbieter nach, welche Modelle ein Schlüssel überhaupt öffnet.
///
/// Eine fest eingebaute Liste veraltet mit jedem Modellwechsel, und vor allem
/// weiß sie nichts darüber, was für *diesen* Schlüssel freigeschaltet ist —
/// zwei Konten beim selben Anbieter sehen unterschiedliche Modelle. Beide
/// Anbieter haben dafür einen Endpunkt, er kostet nichts und braucht denselben
/// Schlüssel wie die Anfragen danach. Also fragen wir.
enum ModelCatalog {

    /// Grenze gegen einen Endpunkt, der endlos weiterblättert. Zehn Seiten à
    /// hundert Einträge übersteigt jeden realen Anbieter deutlich.
    private static let maxPages = 10

    static func fetch(
        flavor: APIFlavor,
        baseURL: String,
        apiKey: String,
        extraHeaders: [String: String] = [:],
        // Lokale Server laufen ohne Schlüssel — dort ist ein leeres Feld
        // kein Versäumnis, sondern der Normalfall.
        requiresKey: Bool = true
    ) async throws -> [CatalogModel] {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty || !requiresKey else {
            throw QuarryError.missingAPIKey(model: "this endpoint")
        }
        let models = switch flavor {
        case .anthropic:
            try await anthropic(baseURL: baseURL, apiKey: key, extraHeaders: extraHeaders)
        case .openAI:
            try await openAI(baseURL: baseURL, apiKey: key, extraHeaders: extraHeaders)
        }
        return sorted(models)
    }

    /// Dasselbe für ein bereits angelegtes Profil: Endpunkt, Sprache und
    /// Eigenheiten des Anbieters stehen dort schon.
    static func fetch(for profile: ModelProfile, apiKey: String) async throws -> [CatalogModel] {
        try await fetch(
            flavor: profile.flavor,
            baseURL: profile.resolvedBaseURL,
            apiKey: apiKey,
            extraHeaders: profile.extraHeaders,
            requiresKey: profile.provider?.needsKey ?? true)
    }

    // MARK: - Anthropic

    /// `GET /v1/models`, geblättert über `after_id`, solange `has_more` steht.
    private static func anthropic(
        baseURL: String, apiKey: String, extraHeaders: [String: String]
    ) async throws -> [CatalogModel] {
        var collected: [CatalogModel] = []
        var after: String?

        for _ in 0..<maxPages {
            var path = baseURL.trimmingTrailingSlash + "/v1/models?limit=100"
            if let after { path += "&after_id=\(after)" }
            guard let url = URL(string: path) else {
                throw QuarryError.decoding("Invalid base URL: \(baseURL)")
            }

            var request = URLRequest(url: url)
            request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            request.apply(extraHeaders: extraHeaders)
            let page = try await get(request)

            for entry in page["data"]?.arrayValue ?? [] {
                guard let id = entry["id"]?.stringValue, !id.isEmpty else { continue }
                collected.append(
                    CatalogModel(
                        id: id,
                        displayName: entry["display_name"]?.stringValue,
                        releasedAt: entry["created_at"]?.stringValue.flatMap(date(fromISO:))))
            }

            guard page["has_more"]?.boolValue == true,
                  let last = page["last_id"]?.stringValue, !last.isEmpty
            else { break }
            after = last
        }
        return collected
    }

    // MARK: - OpenAI-kompatibel

    /// `GET /models`. Eine Seite, kein Blättern — so hält es die Chat-
    /// Completions-Welt, von OpenAI selbst bis zu den Nachbauten.
    private static func openAI(
        baseURL: String, apiKey: String, extraHeaders: [String: String]
    ) async throws -> [CatalogModel] {
        guard let url = URL(string: baseURL.trimmingTrailingSlash + "/models") else {
            throw QuarryError.decoding("Invalid base URL: \(baseURL)")
        }
        var request = URLRequest(url: url)
        if !apiKey.isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        request.apply(extraHeaders: extraHeaders)
        let listing = try await get(request)

        return (listing["data"]?.arrayValue ?? []).compactMap { entry in
            guard let id = entry["id"]?.stringValue, !id.isEmpty else { return nil }
            return CatalogModel(
                id: id,
                // Manche Nachbauten schicken einen Namen mit, die meisten nicht.
                displayName: entry["display_name"]?.stringValue ?? entry["name"]?.stringValue,
                releasedAt: entry["created"]?.intValue.map {
                    Date(timeIntervalSince1970: TimeInterval($0))
                })
        }
    }

    // MARK: - Gemeinsames

    private static func get(_ base: URLRequest) async throws -> JSONValue {
        var request = base
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "accept")
        request.timeoutInterval = 30

        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw QuarryError.http(
                status: http.statusCode,
                body: SSE.errorMessage(from: String(decoding: data, as: UTF8.self)))
        }
        return try JSONValue.from(jsonData: data)
    }

    /// Neueste zuerst, wenn ein Datum dabei ist — sonst alphabetisch. Wer ein
    /// Modell sucht, sucht meist das neue.
    private static func sorted(_ models: [CatalogModel]) -> [CatalogModel] {
        models.sorted { lhs, rhs in
            switch (lhs.releasedAt, rhs.releasedAt) {
            case let (left?, right?) where left != right: return left > right
            case (nil, _?): return false
            case (_?, nil): return true
            default: return lhs.id < rhs.id
            }
        }
    }

    private static func date(fromISO text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: text) ?? ISO8601DateFormatter().date(from: text)
    }
}
