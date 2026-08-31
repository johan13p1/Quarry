import SwiftUI

struct ContentView: View {
    @Bindable var controller: OutpostController
    @State private var settingsOpen = false
    @State private var replaceKeyConfirmation = false
    @State private var deleteCandidate: OutpostModel?

    var body: some View {
        ZStack(alignment: .bottom) {
            OutpostPalette.surface.ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header

                    if let error = controller.errorMessage {
                        errorCard(error)
                    }

                    statusCard
                    pairingCard
                    modelsSection
                    settingsCard
                    securityNote
                }
                .padding(.horizontal, 18)
                .padding(.top, 42)
                .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)

            if let notice = controller.notice {
                Text(notice)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(OutpostPalette.accent, in: Capsule())
                    .shadow(color: .black.opacity(0.18), radius: 14, y: 5)
                    .padding(.bottom, 18)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .frame(minWidth: 560, minHeight: 520)
        .background(WindowChrome().frame(width: 0, height: 0))
        .task { await controller.start() }
        .animation(.easeOut(duration: 0.18), value: controller.notice)
        .animation(.easeOut(duration: 0.18), value: settingsOpen)
        .alert("Replace the pairing key?", isPresented: $replaceKeyConfirmation) {
            Button("Cancel", role: .cancel) {}
            Button("Replace Key", role: .destructive) { controller.replaceKey() }
        } message: {
            Text("Every Quarry currently paired with this Outpost will need to pair again.")
        }
        .alert("Remove this model?", isPresented: Binding(
            get: { deleteCandidate != nil },
            set: { if !$0 { deleteCandidate = nil } })) {
                Button("Cancel", role: .cancel) { deleteCandidate = nil }
                Button("Remove", role: .destructive) {
                    if let model = deleteCandidate { controller.delete(model) }
                    deleteCandidate = nil
                }
            } message: {
                Text(deleteCandidate.map { "\($0.label) will be deleted from this Mac." } ?? "The model will be deleted from this Mac.")
            }
    }

    private var header: some View {
        HStack(spacing: 11) {
            OutpostAppIcon(size: 42)

            VStack(alignment: .leading, spacing: 2) {
                Text("Quarry Outpost")
                    .font(.system(size: 18, weight: .semibold))
                Text("This Mac")
                    .font(.system(size: 11))
                    .foregroundStyle(OutpostPalette.secondary)
            }

            Spacer()

            HStack(spacing: 6) {
                Circle()
                    .fill(controller.state.isListening ? OutpostPalette.accent : OutpostPalette.warning)
                    .frame(width: 6, height: 6)
                Text(controller.state.isListening ? "On the network" : "Not available")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(OutpostPalette.secondary)
            }
        }
    }

    private var statusCard: some View {
        OutpostCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 7, height: 7)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(controller.statusTitle)
                            .font(.system(size: 13.5, weight: .medium))
                        Text(controller.statusDetail)
                            .font(.system(size: 10.5))
                            .foregroundStyle(OutpostPalette.secondary)
                    }
                    Spacer()
                    Button(controller.isRefreshing ? "Looking …" : "Refresh") { controller.refresh() }
                        .outpostButton(.quiet)
                        .disabled(controller.isRefreshing)
                }

                if !controller.state.ollama.isOnline {
                    Text("Start Ollama on this Mac, then refresh. Outpost itself can stay running.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(OutpostPalette.warning)
                }

                if !controller.state.addresses.isEmpty {
                    Divider().opacity(0.45)
                    HStack(spacing: 6) {
                        ForEach(controller.state.addresses.prefix(2), id: \.self) { address in
                            Button(address) { controller.copy(address, notice: "Address copied") }
                                .font(.system(size: 10.5, design: .monospaced))
                                .buttonStyle(.plain)
                                .foregroundStyle(OutpostPalette.secondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(OutpostPalette.sunken, in: Capsule())
                        }
                        Spacer()
                    }
                }
            }
        }
    }

    private var pairingCard: some View {
        OutpostCard {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Pair with Quarry")
                        .font(.system(size: 13.5, weight: .semibold))
                    Text("Open Quarry → Settings → Ollama, choose this Mac and enter the code.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(OutpostPalette.secondary)
                }

                HStack(spacing: 8) {
                    Text(controller.state.configuration.code)
                        .font(.system(size: 27, weight: .semibold, design: .monospaced))
                        .tracking(5)
                        .foregroundStyle(OutpostPalette.accent)
                        .textSelection(.enabled)
                        .padding(.leading, 14)
                        .padding(.trailing, 9)
                        .padding(.vertical, 8)
                        .background(OutpostPalette.accentSoft, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    Button("Copy") {
                        controller.copy(controller.state.configuration.code, notice: "Code copied")
                    }
                    .outpostButton(.secondary)
                    Button("New code") { controller.createCode() }
                        .outpostButton(.quiet)
                    Spacer()
                }
            }
        }
    }

    private var modelsSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("Models")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                Text("\(controller.state.ollama.models.count) on this Mac")
                    .font(.system(size: 10.5))
                    .foregroundStyle(OutpostPalette.tertiary)
            }
            .padding(.horizontal, 2)

            if controller.state.ollama.models.isEmpty {
                OutpostCard {
                    Text(controller.state.ollama.isOnline
                         ? "No models yet. Fetch one below."
                         : "Models appear here when Ollama is running.")
                        .font(.system(size: 11))
                        .foregroundStyle(OutpostPalette.secondary)
                }
            } else {
                ForEach(controller.state.ollama.models) { model in
                    modelRow(model)
                }
            }

            OutpostCard {
                VStack(alignment: .leading, spacing: 9) {
                    HStack(spacing: 8) {
                        TextField("model:tag", text: $controller.modelDraft)
                            .font(.system(size: 12, design: .monospaced))
                            .outpostField()
                            .disabled(controller.isPulling)
                            .onSubmit { controller.togglePull() }
                        Button(controller.isPulling ? "Stop" : "Fetch") { controller.togglePull() }
                            .outpostButton(controller.isPulling ? .secondary : .primary)
                    }

                    if let progress = controller.pullProgress {
                        if let fraction = progress.fraction {
                            ProgressView(value: fraction)
                                .tint(OutpostPalette.accent)
                        } else {
                            ProgressView()
                                .controlSize(.small)
                        }
                        Text(progressText(progress))
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(OutpostPalette.secondary)
                    } else {
                        Text("Use a name from ollama.com/library, for example qwen3:8b.")
                            .font(.system(size: 10.5))
                            .foregroundStyle(OutpostPalette.tertiary)
                    }
                }
            }
        }
    }

    private func modelRow(_ model: OutpostModel) -> some View {
        HStack(spacing: 10) {
            ModelMark()
                .stroke(OutpostPalette.tertiary, style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
                .frame(width: 15, height: 15)
            VStack(alignment: .leading, spacing: 2) {
                Text(model.label)
                    .font(.system(size: 13, weight: .medium))
                Text(model.detail)
                    .font(.system(size: 10.5))
                    .foregroundStyle(OutpostPalette.secondary)
            }
            Spacer()
            if model.supportsTools == false {
                chip("no tools", color: OutpostPalette.warning)
            }
            if model.loaded {
                chip("in memory", color: OutpostPalette.accent)
            }
            Button { deleteCandidate = model } label: {
                Image(systemName: "trash")
                    .font(.system(size: 11.5))
                    .foregroundStyle(OutpostPalette.tertiary)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .help("Remove from this Mac")
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background(OutpostPalette.raised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(OutpostPalette.line, lineWidth: 1))
    }

    private var settingsCard: some View {
        OutpostCard {
            VStack(alignment: .leading, spacing: 0) {
                Button {
                    settingsOpen.toggle()
                } label: {
                    HStack {
                        Text("Settings")
                            .font(.system(size: 12.5, weight: .medium))
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(OutpostPalette.tertiary)
                            .rotationEffect(.degrees(settingsOpen ? 90 : 0))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if settingsOpen {
                    VStack(alignment: .leading, spacing: 11) {
                        Divider().opacity(0.45)

                        Text("Name in Quarry")
                            .font(.system(size: 10.5))
                            .foregroundStyle(OutpostPalette.tertiary)
                        HStack(spacing: 8) {
                            TextField("Mac", text: $controller.nameDraft)
                                .outpostField()
                                .onSubmit { controller.saveName() }
                            Button("Save") { controller.saveName() }
                                .outpostButton(.secondary)
                        }

                        Divider().opacity(0.45)

                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Pairing key")
                                    .font(.system(size: 11.5, weight: .medium))
                                Text("Replacing it disconnects every paired Quarry.")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(OutpostPalette.tertiary)
                            }
                            Spacer()
                            Button("Replace") { replaceKeyConfirmation = true }
                                .outpostButton(.destructive)
                        }

                        Divider().opacity(0.45)

                        VStack(alignment: .leading, spacing: 4) {
                            detail("Port", "\(controller.state.configuration.port)")
                            detail("Settings", OutpostConfiguration.fileURL.path)
                        }

                        Divider().opacity(0.45)

                        HStack {
                            Text("Closing this window keeps Outpost running.")
                                .font(.system(size: 10.5))
                                .foregroundStyle(OutpostPalette.tertiary)
                            Spacer()
                            Button("Quit Outpost") { controller.quit() }
                                .outpostButton(.secondary)
                        }
                    }
                    .padding(.top, 10)
                }
            }
        }
    }

    private var securityNote: some View {
        Text("Ollama stays on this Mac. Only Outpost is reachable, protected by the pairing key. Traffic on your local network is not encrypted.")
            .font(.system(size: 10.5))
            .foregroundStyle(OutpostPalette.tertiary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 2)
    }

    private func errorCard(_ message: String) -> some View {
        HStack(spacing: 9) {
            Image(systemName: "exclamationmark.triangle")
                .foregroundStyle(OutpostPalette.warning)
            Text(message)
                .font(.system(size: 11))
                .foregroundStyle(OutpostPalette.secondary)
            Spacer()
            if !controller.state.isListening {
                Button("Retry") { controller.retryServer() }
                    .outpostButton(.quiet)
            }
            Button { controller.dismissError() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(OutpostPalette.tertiary)
            }
            .buttonStyle(.plain)
        }
        .padding(11)
        .background(OutpostPalette.warning.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(OutpostPalette.warning.opacity(0.25), lineWidth: 1))
    }

    private func chip(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(color.opacity(0.12), in: Capsule())
    }

    private func detail(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(label)
                .font(.system(size: 10.5))
                .foregroundStyle(OutpostPalette.tertiary)
                .frame(width: 52, alignment: .leading)
            Text(value)
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(OutpostPalette.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
        }
    }

    private func progressText(_ progress: PullProgress) -> String {
        if progress.total > 0 {
            return "\(progress.status) · \(OutpostModel.fileSize(progress.completed)) of \(OutpostModel.fileSize(progress.total))"
        }
        return progress.status
    }

    private var statusColor: Color {
        if !controller.state.isListening { return OutpostPalette.warning }
        return controller.state.ollama.isOnline ? OutpostPalette.accent : OutpostPalette.warning
    }
}

#Preview {
    ContentView(controller: OutpostController(preview: true))
        .frame(width: 620, height: 760)
}
