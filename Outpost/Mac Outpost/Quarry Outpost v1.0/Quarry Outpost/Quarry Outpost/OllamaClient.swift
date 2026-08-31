import Foundation

final class OllamaClient: @unchecked Sendable {
    let baseURL = URL(string: "http://127.0.0.1:11434")!
    private let shortSession: URLSession

    init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 10
        configuration.timeoutIntervalForResource = 30
        shortSession = URLSession(configuration: configuration)
    }

    func snapshot() async -> OllamaSnapshot {
        do {
            let version: VersionResponse = try await get("/api/version")
            var models = try await list()
            let running = await runningModels()
            await withTaskGroup(of: (String, ModelDetail?).self) { group in
                for model in models {
                    group.addTask { [self] in
                        (model.name, try? await describe(model.name))
                    }
                }
                var details: [String: ModelDetail] = [:]
                for await (name, detail) in group {
                    if let detail { details[name] = detail }
                }
                for index in models.indices {
                    models[index].contextTokens = details[models[index].name]?.contextTokens
                    models[index].capabilities = details[models[index].name]?.capabilities
                    models[index].loaded = running.contains(models[index].name)
                }
            }
            return OllamaSnapshot(isOnline: true, version: version.version, models: models)
        } catch {
            return OllamaSnapshot(isOnline: false, version: "", models: [])
        }
    }

    func pull(_ name: String, progress: @escaping @Sendable (PullProgress) async -> Void) async throws {
        var request = URLRequest(url: baseURL.appending(path: "/api/pull"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["model": name, "stream": true])
        request.timeoutInterval = 604_800
        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw OutpostError.message("Ollama refused the download.")
        }
        for try await line in bytes.lines {
            try Task.checkCancellation()
            guard let data = line.data(using: .utf8), !data.isEmpty else { continue }
            let step = try JSONDecoder().decode(PullResponse.self, from: data)
            if let error = step.error, !error.isEmpty { throw OutpostError.message(error) }
            await progress(PullProgress(
                status: step.status,
                completed: step.completed ?? 0,
                total: step.total ?? 0))
        }
    }

    func delete(_ name: String) async throws {
        var request = URLRequest(url: baseURL.appending(path: "/api/delete"))
        request.httpMethod = "DELETE"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["model": name])
        let (_, response) = try await shortSession.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw OutpostError.message("Ollama refused to remove the model.")
        }
    }

    private func list() async throws -> [OutpostModel] {
        let response: TagsResponse = try await get("/api/tags")
        return response.models.compactMap { raw in
            let name = raw.name ?? raw.model ?? ""
            guard !name.isEmpty else { return nil }
            return OutpostModel(
                name: name,
                size: raw.size ?? 0,
                parameterSize: raw.details?.parameterSize,
                quantization: raw.details?.quantization,
                modifiedAt: raw.modifiedAt,
                contextTokens: nil,
                capabilities: nil,
                loaded: false)
        }.sorted {
            if $0.modifiedAt != $1.modifiedAt { return ($0.modifiedAt ?? "") > ($1.modifiedAt ?? "") }
            return $0.name < $1.name
        }
    }

    private func runningModels() async -> Set<String> {
        guard let response: RunningResponse = try? await get("/api/ps") else { return [] }
        return Set(response.models.flatMap { [$0.name, $0.model].compactMap { $0 } })
    }

    private func describe(_ name: String) async throws -> ModelDetail {
        var request = URLRequest(url: baseURL.appending(path: "/api/show"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["model": name])
        let (data, response) = try await shortSession.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              let payload = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { throw OutpostError.message("Ollama did not describe the model.") }
        let parameters = payload["parameters"] as? String
        let capabilities = payload["capabilities"] as? [String]
        let modelInfo = payload["model_info"] as? [String: Any]
        return ModelDetail(
            contextTokens: Self.contextTokens(parameters: parameters, info: modelInfo),
            capabilities: capabilities)
    }

    private static func contextTokens(parameters: String?, info: [String: Any]?) -> Int? {
        if let parameters {
            for line in parameters.split(separator: "\n") {
                let fields = line.split(whereSeparator: \.isWhitespace)
                if fields.count >= 2, fields[0] == "num_ctx", let value = Int(fields[1]) { return value }
            }
        }
        return info?
            .filter { $0.key.hasSuffix(".context_length") }
            .min { $0.key.count < $1.key.count }
            .flatMap { entry in
                if let value = entry.value as? Int { return value }
                if let value = entry.value as? Double { return Int(value) }
                if let value = entry.value as? NSNumber { return value.intValue }
                return nil
            }
    }

    private func get<T: Decodable>(_ path: String) async throws -> T {
        try await send(path, method: "GET", body: nil)
    }

    private func send<T: Decodable>(_ path: String, method: String, body: Data?) async throws -> T {
        var request = URLRequest(url: baseURL.appending(path: path))
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        let (data, response) = try await shortSession.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw OutpostError.message("Ollama did not answer this request.")
        }
        return try JSONDecoder().decode(T.self, from: data)
    }
}

enum OutpostError: LocalizedError, Sendable {
    case message(String)

    var errorDescription: String? {
        switch self {
        case .message(let value): return value
        }
    }
}

private struct VersionResponse: Decodable { var version: String }
private struct TagsResponse: Decodable { var models: [TagModel] }
private struct TagModel: Decodable {
    var name: String?
    var model: String?
    var size: Int64?
    var modifiedAt: String?
    var details: TagDetails?
    enum CodingKeys: String, CodingKey {
        case name, model, size, details
        case modifiedAt = "modified_at"
    }
}
private struct TagDetails: Decodable {
    var parameterSize: String?
    var quantization: String?
    enum CodingKeys: String, CodingKey {
        case parameterSize = "parameter_size"
        case quantization = "quantization_level"
    }
}
private struct RunningResponse: Decodable { var models: [RunningModel] }
private struct RunningModel: Decodable { var name: String?; var model: String? }
private struct ModelDetail: Sendable { var contextTokens: Int?; var capabilities: [String]? }
private struct PullResponse: Decodable {
    var status: String
    var completed: Int64?
    var total: Int64?
    var error: String?
}
