import AppKit
import Foundation
import Observation

@Observable
@MainActor
final class OutpostController {
    private(set) var state: EngineSnapshot
    private(set) var isRefreshing = false
    private(set) var isPulling = false
    private(set) var pullProgress: PullProgress?
    private(set) var notice: String?
    private(set) var errorMessage: String?
    var modelDraft = ""
    var nameDraft: String

    private let engine: OutpostEngine
    private let startsService: Bool
    private var started = false
    private var refreshLoop: Task<Void, Never>?
    private var pullTask: Task<Void, Never>?
    private var noticeTask: Task<Void, Never>?

    init(preview: Bool = false) {
        let configuration: OutpostConfiguration
        var initialError: String?
        if preview {
            configuration = Self.previewConfiguration
        } else {
            do {
                configuration = try OutpostConfiguration.load()
            } catch {
                configuration = Self.fallbackConfiguration
                initialError = "Could not load settings: \(error.localizedDescription)"
            }
        }
        startsService = !preview
        nameDraft = configuration.name
        state = preview ? Self.previewState : EngineSnapshot(
            configuration: configuration,
            hardware: .current,
            ollama: OllamaSnapshot(isOnline: false, version: "", models: []),
            addresses: SystemInfo.addresses(port: configuration.port),
            isListening: false,
            serverError: nil)
        engine = OutpostEngine(configuration: configuration)
        errorMessage = initialError
    }

    var statusTitle: String {
        if !state.isListening { return "Outpost is not available" }
        if state.ollama.isOnline {
            return state.ollama.version.isEmpty ? "Ollama is running" : "Ollama \(state.ollama.version)"
        }
        return "Ollama is not running"
    }

    var statusDetail: String {
        let modelText = state.ollama.models.count == 1 ? "1 model" : "\(state.ollama.models.count) models"
        let memory = max(1, Int((Double(state.hardware.memoryMB) / 1024).rounded()))
        return "\(state.configuration.name) · \(modelText) · \(memory) GB RAM"
    }

    func start() async {
        guard !started, startsService else { return }
        started = true
        do {
            try await engine.start()
            await refreshNow()
            refreshLoop = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(5))
                    guard let self, !self.isPulling else { continue }
                    let next = await self.engine.refresh()
                    self.apply(next)
                }
            }
        } catch {
            errorMessage = "Could not start Outpost: \(error.localizedDescription)"
            state = await engine.snapshot()
        }
    }

    func refresh() {
        guard !isRefreshing else { return }
        Task { await refreshNow() }
    }

    func copy(_ value: String, notice message: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
        showNotice(message)
    }

    func createCode() {
        Task {
            do {
                apply(try await engine.newCode())
                showNotice("New pairing code")
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func saveName() {
        Task {
            do {
                let next = try await engine.rename(nameDraft)
                apply(next)
                nameDraft = next.configuration.name
                showNotice("Outpost renamed")
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func replaceKey() {
        Task {
            do {
                apply(try await engine.replaceToken())
                showNotice("New key created")
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func togglePull() {
        if isPulling {
            pullTask?.cancel()
            pullTask = nil
            isPulling = false
            pullProgress = nil
            showNotice("Download stopped")
            return
        }
        let name = modelDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            errorMessage = "Enter a model name first."
            return
        }
        isPulling = true
        pullProgress = PullProgress(status: "Starting", completed: 0, total: 0)
        pullTask = Task { [weak self] in
            guard let self else { return }
            do {
                let controller = self
                let next = try await engine.pull(name) { progress in
                    await controller.updatePullProgress(progress)
                }
                guard !Task.isCancelled else { return }
                apply(next)
                modelDraft = ""
                isPulling = false
                pullProgress = nil
                showNotice("Model fetched")
            } catch is CancellationError {
                isPulling = false
                pullProgress = nil
            } catch {
                isPulling = false
                pullProgress = nil
                errorMessage = error.localizedDescription
            }
        }
    }

    func delete(_ model: OutpostModel) {
        Task {
            do {
                apply(try await engine.deleteModel(model.name))
                showNotice("Model removed")
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func retryServer() {
        Task {
            await engine.stop()
            do {
                try await engine.start()
                await refreshNow()
            } catch {
                errorMessage = "Could not start Outpost: \(error.localizedDescription)"
                state = await engine.snapshot()
            }
        }
    }

    func quit() {
        Task {
            await shutdown()
            NSApplication.shared.terminate(nil)
        }
    }

    func shutdown() async {
        refreshLoop?.cancel()
        refreshLoop = nil
        pullTask?.cancel()
        pullTask = nil
        await engine.stop()
    }

    func dismissError() {
        errorMessage = nil
    }

    private func refreshNow() async {
        isRefreshing = true
        let next = await engine.refresh()
        apply(next)
        isRefreshing = false
    }

    private func apply(_ next: EngineSnapshot) {
        state = next
        if let serverError = next.serverError { errorMessage = serverError }
    }

    private func updatePullProgress(_ progress: PullProgress) {
        pullProgress = progress
    }

    private func showNotice(_ message: String) {
        noticeTask?.cancel()
        notice = message
        noticeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.4))
            guard !Task.isCancelled else { return }
            self?.notice = nil
        }
    }

    private static let fallbackConfiguration = OutpostConfiguration(
        id: UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased(),
        name: "Mac",
        port: OutpostConfiguration.defaultPort,
        token: UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased(),
        code: "------")

    private static let previewConfiguration = OutpostConfiguration(
        id: "preview",
        name: "Studio Mac",
        port: OutpostConfiguration.defaultPort,
        token: "preview-token",
        code: "7KMQ4P")

    private static let previewState = EngineSnapshot(
        configuration: previewConfiguration,
        hardware: OutpostHardware(os: "darwin", arch: "arm64", cpus: 12, memoryMB: 36_864),
        ollama: OllamaSnapshot(
            isOnline: true,
            version: "0.12.3",
            models: [
                OutpostModel(name: "qwen3:14b", size: 9_300_000_000, parameterSize: "14.8B", quantization: "Q4_K_M", modifiedAt: nil, contextTokens: 40_960, capabilities: ["completion", "tools"], loaded: true),
                OutpostModel(name: "gemma3:4b", size: 3_300_000_000, parameterSize: "4.3B", quantization: "Q4_K_M", modifiedAt: nil, contextTokens: 131_072, capabilities: ["completion", "vision"], loaded: false),
            ]),
        addresses: ["http://192.168.178.42:11435"],
        isListening: true,
        serverError: nil)
}
