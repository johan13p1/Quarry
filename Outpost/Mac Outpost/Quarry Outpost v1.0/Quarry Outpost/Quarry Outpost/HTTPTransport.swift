import Foundation
import Network

struct IncomingRequest: Sendable {
    var method: String
    var target: String
    var version: String
    var headers: [String: String]
    var body: Data

    var path: String { target.split(separator: "?", maxSplits: 1).first.map(String.init) ?? target }
}

final class HTTPConnection: @unchecked Sendable {
    private static let queue = DispatchQueue(label: "com.johan.quarry-outpost.http", qos: .userInitiated, attributes: .concurrent)
    private let connection: NWConnection
    private let engine: OutpostEngine
    private var buffer = Data()
    private var handled = false
    private let lock = NSLock()
    private var proxy: ProxyStream?

    init(connection: NWConnection, engine: OutpostEngine) {
        self.connection = connection
        self.engine = engine
    }

    func start() {
        connection.stateUpdateHandler = { [self] state in
            switch state {
            case .ready: receive()
            case .failed, .cancelled: close()
            default: break
            }
        }
        connection.start(queue: Self.queue)
    }

    func sendJSON<T: Encodable>(_ value: T, status: Int = 200, extraHeaders: [String: String] = [:]) {
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            var data = try encoder.encode(value)
            data.append(0x0A)
            sendResponse(status: status, headers: ["Content-Type": "application/json; charset=utf-8"].merging(extraHeaders) { _, new in new }, body: data)
        } catch {
            sendResponse(status: 500, headers: ["Content-Type": "application/json; charset=utf-8"], body: Data("{\"error\":\"Could not encode the response.\"}\n".utf8))
        }
    }

    func sendError(_ message: String, status: Int, extraHeaders: [String: String] = [:]) {
        sendJSON(ErrorPayload(error: message), status: status, extraHeaders: extraHeaders)
    }

    func startProxy(_ request: IncomingRequest) {
        let stream = ProxyStream(request: request, downstream: self)
        lock.lock()
        proxy = stream
        lock.unlock()
        stream.start()
    }

    func beginChunked(status: Int, headers: [AnyHashable: Any]) {
        var lines = "HTTP/1.1 \(status) \(HTTPURLResponse.localizedString(forStatusCode: status))\r\n"
        let excluded = Set(["content-length", "transfer-encoding", "connection", "keep-alive"])
        for (key, value) in headers {
            let name = String(describing: key)
            if !excluded.contains(name.lowercased()) { lines += "\(name): \(value)\r\n" }
        }
        lines += "Transfer-Encoding: chunked\r\nConnection: close\r\n\r\n"
        send(Data(lines.utf8), final: false)
    }

    func sendChunk(_ data: Data) {
        guard !data.isEmpty else { return }
        var packet = Data(String(data.count, radix: 16).utf8)
        packet.append(Data("\r\n".utf8))
        packet.append(data)
        packet.append(Data("\r\n".utf8))
        send(packet, final: false)
    }

    func finishChunks() {
        send(Data("0\r\n\r\n".utf8), final: true)
    }

    func close() {
        connection.stateUpdateHandler = nil
        connection.cancel()
        lock.lock()
        proxy = nil
        lock.unlock()
    }

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [self] data, _, complete, error in
            if let data { buffer.append(data) }
            if buffer.count > 67_108_864 {
                sendError("The request is too large.", status: 413)
                return
            }
            if !handled, let request = parseRequest() {
                handled = true
                Task { await engine.route(request, connection: self) }
                return
            }
            if error != nil || complete {
                close()
                return
            }
            receive()
        }
    }

    private func parseRequest() -> IncomingRequest? {
        let marker = Data("\r\n\r\n".utf8)
        guard let range = buffer.range(of: marker) else { return nil }
        guard range.lowerBound <= 65_536 else {
            sendError("The request headers are too large.", status: 431)
            handled = true
            return nil
        }
        let head = buffer[..<range.lowerBound]
        guard let text = String(data: head, encoding: .utf8) else {
            sendError("Malformed request.", status: 400)
            handled = true
            return nil
        }
        let lines = text.components(separatedBy: "\r\n")
        let first = lines.first?.split(separator: " ", maxSplits: 2).map(String.init) ?? []
        guard first.count == 3 else {
            sendError("Malformed request.", status: 400)
            handled = true
            return nil
        }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let separator = line.firstIndex(of: ":") else { continue }
            let name = line[..<separator].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: separator)...].trimmingCharacters(in: .whitespaces)
            headers[name] = value
        }
        let contentLength = Int(headers["content-length"] ?? "0") ?? 0
        let bodyStart = range.upperBound
        guard buffer.count >= bodyStart + contentLength else { return nil }
        let body = contentLength > 0 ? buffer.subdata(in: bodyStart..<(bodyStart + contentLength)) : Data()
        return IncomingRequest(method: first[0], target: first[1], version: first[2], headers: headers, body: body)
    }

    private func sendResponse(status: Int, headers: [String: String], body: Data) {
        var head = "HTTP/1.1 \(status) \(HTTPURLResponse.localizedString(forStatusCode: status))\r\n"
        for (name, value) in headers { head += "\(name): \(value)\r\n" }
        head += "Content-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        var packet = Data(head.utf8)
        packet.append(body)
        send(packet, final: true)
    }

    private func send(_ data: Data, final: Bool) {
        connection.send(content: data, completion: .contentProcessed { [weak self] error in
            if error != nil || final { self?.close() }
        })
    }
}

final class ProxyStream: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let request: IncomingRequest
    private weak var downstream: HTTPConnection?
    private var session: URLSession?
    private var startedResponse = false

    init(request: IncomingRequest, downstream: HTTPConnection) {
        self.request = request
        self.downstream = downstream
    }

    func start() {
        guard let url = URL(string: "http://127.0.0.1:11434\(request.target)") else {
            downstream?.sendError("Invalid Ollama request.", status: 400)
            return
        }
        var outbound = URLRequest(url: url)
        outbound.httpMethod = request.method
        outbound.httpBody = request.body.isEmpty ? nil : request.body
        let excluded = Set(["authorization", "host", "connection", "content-length", "transfer-encoding"])
        for (name, value) in request.headers where !excluded.contains(name) {
            outbound.setValue(value, forHTTPHeaderField: name)
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 604_800
        configuration.timeoutIntervalForResource = 604_800
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .userInitiated
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: queue)
        self.session = session
        session.dataTask(with: outbound).resume()
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        if let http = response as? HTTPURLResponse {
            startedResponse = true
            downstream?.beginChunked(status: http.statusCode, headers: http.allHeaderFields)
            completionHandler(.allow)
        } else {
            downstream?.sendError("Ollama returned an invalid response.", status: 502)
            completionHandler(.cancel)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        downstream?.sendChunk(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            if startedResponse {
                downstream?.close()
            } else {
                downstream?.sendError("Ollama is not answering on this machine: \(error.localizedDescription)", status: 502)
            }
        } else {
            downstream?.finishChunks()
        }
        session.finishTasksAndInvalidate()
        self.session = nil
    }
}

private struct ErrorPayload: Codable { var error: String }
