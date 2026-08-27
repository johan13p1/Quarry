import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Der Chat einer OpenClaw-Sitzung.
///
/// Sieht aus wie der lokale Chat und ist es doch nicht: hier führt das Gateway
/// den Agenten. Quarry zeichnet nur. Die Verlaufsdarstellung ist dieselbe —
/// die Nachrichten sind vorher in Quarrys Form übersetzt worden.
struct OpenClawChatView: View {
    @Environment(AppState.self) private var state
    var readingWidth: CGFloat = Theme.readingWidth
    private var attachments: [OpenClawAttachment] {
        get { hub.attachments }
        nonmutating set { hub.attachments = newValue }
    }
    @State private var fileDropTargeted = false

    @Environment(OpenClawChatSession.self) private var hub

    var body: some View {
        VStack(spacing: 0) {
            if keepsChatVisible {
                if hub.selectedKey == nil {
                    startPage
                } else {
                    transcript
                }
            } else if hub.status == .connecting {
                connectingPage
            } else {
                connectPage
            }

            if hub.isRecovering, keepsChatVisible {
                recoveryStrip
            }

            if let error = hub.lastError {
                errorBanner(error)
            }

            if keepsChatVisible {
                OpenClawComposer(attachments: Binding(get: { attachments }, set: { attachments = $0 }), readingWidth: readingWidth)
            }
        }
        .animation(Theme.fade, value: hub.isRecovering)
        .background(Theme.surface)
        .contentShape(Rectangle())
        .overlay {
            if fileDropTargeted {
                fileDropOverlay
                    .transition(.opacity.combined(with: .scale(scale: 0.97)))
            }
        }
        .chatDropTarget(
            canAcceptFiles: canAcceptFileDrop,
            fileTargeted: $fileDropTargeted,
            onFiles: acceptDroppedFiles,
            onError: { hub.lastError = $0 })
    }

    /// Bleibt der Chat stehen, obwohl gerade keine Leitung steht?
    ///
    /// Ein Abriss dauert oft zwei Sekunden. Wer in dieser Zeit auf die
    /// Verbindungsseite geworfen wird, verliert die Ansicht, die Stelle im
    /// Verlauf und den halb getippten Satz im Feld — und bekommt gleich
    /// darauf alles wieder. Das war das Zucken, nicht der Abriss.
    private var keepsChatVisible: Bool {
        hub.status.isOnline || (hub.isRecovering && hub.selectedKey != nil)
    }

    // MARK: - Drag & Drop

    private var canAcceptFileDrop: Bool {
        hub.status.isOnline
            && !hub.isRunning
            && attachments.count < AttachmentImport.maximumCount
    }

    private var fileDropOverlay: some View {
        ZStack {
            Theme.surface.opacity(0.82)

            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Theme.accentSoft)
                .overlay {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .stroke(
                            Theme.accent,
                            style: StrokeStyle(lineWidth: 2, dash: [8, 7]))
                }

            VStack(spacing: 12) {
                QuarryIcon(glyph: .file, size: 30, weight: 1.6)
                    .foregroundStyle(Theme.accent)
                    .padding(17)
                    .background(Theme.surface, in: Circle())
                    .shadow(color: Theme.accentGlow, radius: 18)

                VStack(spacing: 5) {
                    Text("Drop files to add them")
                        .font(.system(size: 17, weight: .semibold))
                    Text("Images, PDFs, text and code · up to six files")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textSecondary)
                }
            }
        }
        .padding(.top, Theme.titleBarHeight + 10)
        .padding(.horizontal, 18)
        .padding(.bottom, 14)
        .allowsHitTesting(false)
    }

    private func acceptDroppedFiles(_ urls: [URL]) -> Bool {
        guard canAcceptFileDrop, !urls.isEmpty else { return false }

        withAnimation(Theme.snap) {
            fileDropTargeted = false
        }

        let remainingSlots = AttachmentImport.maximumCount - attachments.count
        var notices: [String] = []
        if urls.count > remainingSlots {
            notices.append(
                "Only the first \(remainingSlots) dropped files were added (maximum six).")
        }

        let acceptedURLs = Array(urls.prefix(remainingSlots))
        let currentBytes = attachments.reduce(0) { $0 + $1.data.count }

        Task {
            let result = await Task.detached(priority: .userInitiated) {
                AttachmentImport.load(acceptedURLs, startingAt: currentBytes)
            }.value

            withAnimation(Theme.snap) {
                attachments.append(contentsOf: result.attachments.map(OpenClawAttachment.init))
            }
            notices.append(contentsOf: result.errors)
            if !notices.isEmpty {
                hub.lastError = notices.joined(separator: "\n")
            }
        }
        return true
    }

    // MARK: - Verlauf

    private var transcript: some View {
        let items = buildItems()

        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Theme.transcriptSpacing) {
                    ForEach(items) { item in
                        TranscriptItemView(item: item)
                    }
                    if hub.isRunning {
                        // Was der Agent gerade tut, in genau der Darstellung,
                        // die der fertige Zug auch bekommt. Bisher stand hier
                        // nur „thinking …“, und alles Getane erschien erst,
                        // wenn nach dem Lauf der Verlauf nachgeladen wurde —
                        // daher der Eindruck, es sei einmal mehr gewesen.
                        if !hub.runCalls.isEmpty {
                            ActivityStrand(steps: [.tools(id: "live", calls: hub.runCalls)], isRunning: true)
                                .riseIn()
                        }
                        ThinkingRow(
                            label: hub.streamingText.isEmpty ? "thinking …" : "writing …",
                            startedAt: hub.runStartedAt,
                            tokens: hub.runTokens,
                            tokensAreEstimated: hub.runTokensAreEstimated)
                    }
                    Color.clear
                        .frame(height: 1)
                        .id(Self.bottomAnchor)
                }
                .padding(.horizontal, 26)
                .padding(.top, Theme.titleBarHeight + 8)
                .padding(.bottom, 12)
                .frame(maxWidth: readingWidth, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .center)
            }
            .defaultScrollAnchor(.bottom)
            .onChange(of: items.count) { scrollToBottom(proxy) }
            .onChange(of: hub.streamingText) { scrollToBottom(proxy) }
            .onChange(of: hub.isRunning) { scrollToBottom(proxy) }
            .onChange(of: hub.runCalls.count) { scrollToBottom(proxy) }
            .onChange(of: hub.selectedKey) { scrollToBottom(proxy) }
        }
    }

    /// Der laufende Text hängt als eigener Eintrag hinten dran, bis der Zug
    /// fertig ist und der Verlauf ihn in seiner endgültigen Form nachliefert.
    private func buildItems() -> [TranscriptItem] {
        var items = Transcript.build(from: hub.messages)
        let streaming = hub.streamingText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !streaming.isEmpty {
            items.append(.assistantText(id: "live", text: streaming))
        }
        return items
    }

    private static let bottomAnchor = "openclaw-bottom"

    private func scrollToBottom(_ proxy: ScrollViewProxy) {
        withAnimation(.easeOut(duration: 0.2)) {
            proxy.scrollTo(Self.bottomAnchor, anchor: .bottom)
        }
    }

    // MARK: - Startseite

    private var startPage: some View {
        VStack(spacing: 18) {
            ThinkingGlyph(size: 48)
                .opacity(0.8)
            VStack(spacing: 8) {
                Text("OpenClaw")
                    .font(.system(size: 28, weight: .medium))
                    .tracking(0.5)
                Text("Your gateway runs the agent — Quarry is the window.")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(.center)
            }
            gatewayChip
        }
        .padding(.horizontal, 40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var gatewayChip: some View {
        HStack(spacing: 6) {
            QuarryIcon(glyph: .plugin, size: 12)
            Text(hub.config?.label ?? "—")
                .font(.system(.caption, design: .monospaced))
            if let version = hub.serverVersion {
                Text("· \(version)")
                    .font(.system(size: 11))
            }
        }
        .foregroundStyle(Theme.textTertiary)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Theme.raised, in: Capsule())
        .help("Connected OpenClaw gateway")
    }

    // MARK: - Verbinden

    private var connectingPage: some View {
        VStack(spacing: 14) {
            ThinkingGlyph(size: 40)
            Text("Connecting to OpenClaw …")
                .font(.system(size: 13))
                .foregroundStyle(Theme.textSecondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var connectPage: some View {
        VStack(spacing: 16) {
            QuarryIcon(glyph: .plugin, size: 34)
                .foregroundStyle(Theme.textTertiary)
            VStack(spacing: 7) {
                Text("Not connected")
                    .font(.system(size: 17, weight: .medium))
                Text(hint)
                    .font(.system(size: 12.5))
                    .foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 400)
            }
            Button(hub.isConnectionBusy ? hub.statusLabel : "Connect") {
                Task { await hub.reconnect() }
            }
            .quarryButton(.primary)
            .disabled(hub.isConnectionBusy)
        }
        .padding(.horizontal, 40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var hint: String {
        if case .failed(let reason) = hub.status { return reason }
        return hub.isConfigured
            ? "Quarry found an OpenClaw setup on this Mac."
            : """
            No OpenClaw setup found. Install it and run “openclaw onboard”, \
            or enter a gateway address in Settings.
            """
    }

    /// Ein schmaler Streifen statt einer ganzen Seite: Die Leitung ist weg,
    /// der Chat bleibt. Senden ist derweil ohnehin gesperrt.
    private var recoveryStrip: some View {
        HStack(spacing: 8) {
            ThinkingGlyph(size: 11)
            Text("Reconnecting to OpenClaw …")
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.textSecondary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 7)
        .background(Theme.raised)
        .quarryBorder(cornerRadius: 9)
        .padding(.horizontal, 26)
        .frame(maxWidth: readingWidth, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.bottom, 4)
        .transition(.opacity)
    }

    // MARK: - Fehlerbanner

    private func errorBanner(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            QuarryIcon(glyph: .warning, size: 15)
                .foregroundStyle(Theme.warning)
            Text(text)
                .font(.callout)
                .textSelection(.enabled)
            Spacer(minLength: 0)
            Button {
                state.openClaw.lastError = nil
            } label: {
                QuarryIcon(glyph: .close, size: 12)
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.textSecondary)
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 9)
        .background(Theme.warningSoft)
        .quarryBorder(cornerRadius: 9)
        .padding(.horizontal, 26)
        .frame(maxWidth: readingWidth, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.bottom, 4)
    }
}

// MARK: - Eingabe

/// Eigener Composer für OpenClaw. Er teilt die Form mit dem lokalen, nicht die
/// Bedienelemente: Modell, Werkzeuge und Freigaben verwaltet drüben das
/// Gateway, hier stünden nur Schalter ohne Wirkung.
struct OpenClawComposer: View {
    @Environment(AppState.self) private var state
    @Binding var attachments: [OpenClawAttachment]
    var readingWidth: CGFloat = Theme.readingWidth
    @Environment(\.isChatPaneActive) private var isPaneActive
    @Environment(\.chatPaneID) private var paneID
    private var input: String {
        get { hub.draft }
        nonmutating set { hub.draft = newValue }
    }
    @State private var speech = SpeechService()
    @State private var dictationBase = ""
    /// Die Stufe unter dem Finger, solange am Regler gezogen wird. Sie steht
    /// nur in der Zeile über dem Regler; gesetzt ist weiterhin erst, was beim
    /// Loslassen übergeben wird.
    @State private var thinkingPreview: OpenClawHub.ThinkingStrength?
    @FocusState private var focused: Bool

    @Environment(OpenClawChatSession.self) private var hub

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            inputCapsule
            controlRow
        }
        .padding(.horizontal, 26)
        .frame(maxWidth: readingWidth, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.bottom, 16)
        .alert(
            speech.missing?.title ?? "",
            isPresented: Binding(
                get: { speech.missing != nil },
                set: { if !$0 { speech.missing = nil } }),
            presenting: speech.missing
        ) { permission in
            Button("Open Settings") { speech.openSettings(for: permission) }
            Button("Cancel", role: .cancel) {}
        } message: { permission in
            Text(permission.explanation)
        }
        // Siehe `ComposerView`: der Anschlag gehört an die Flanke der Aufnahme.
        .onChange(of: speech.isRecording) { _, recording in
            if recording { dictationBase = input }
        }
        .onChange(of: speech.transcript) { _, transcript in
            // Das finale Ergebnis kann im selben Main-Actor-Durchlauf wie
            // `isRecording = false` eintreffen; deshalb nicht daran filtern.
            guard !transcript.isEmpty else { return }
            let separator = dictationBase.isEmpty || dictationBase.last?.isWhitespace == true ? "" : " "
            input = dictationBase + separator + transcript
        }
        .onChange(of: speech.errorMessage) { _, message in
            if let message { hub.lastError = message }
        }
        .onDisappear { speech.stop() }
        .onAppear { focused = isPaneActive }
        .onChange(of: isPaneActive) { _, active in focused = active }
        .onChange(of: focused) { _, focused in
            if focused, let paneID { state.focusPane(paneID) }
        }
    }

    private var inputCapsule: some View {
        VStack(alignment: .leading, spacing: 7) {
            if !attachments.isEmpty {
                attachmentStrip
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            HStack(alignment: .bottom, spacing: 4) {
                TextField("Ask your OpenClaw", text: Binding(get: { input }, set: { input = $0 }), axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.body)
                    .lineLimit(1...12)
                    .focused($focused)
                    .onSubmit(send)
                    .frame(minHeight: 26)
                    .padding(.leading, 6)
                attachmentButton
                micButton
                sendButton
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
        .background(Theme.sunken)
        .quarryBorder(cornerRadius: Theme.corner)
        .animation(Theme.snap, value: attachments.isEmpty)
    }

    private var attachmentButton: some View {
        Button(action: chooseAttachments) {
            ZStack(alignment: .topTrailing) {
                QuarryIcon(glyph: .file, size: 15)
                    .foregroundStyle(Theme.textSecondary)

                if !attachments.isEmpty {
                    Text("\(attachments.count)")
                        .font(.system(size: 7, weight: .bold, design: .rounded))
                        .foregroundStyle(Color.white)
                        .frame(minWidth: 10, minHeight: 10)
                        .background(Theme.accent)
                        .clipShape(Circle())
                        .offset(x: 5, y: -5)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .frame(width: 26, height: 26)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(attachments.count >= AttachmentImport.maximumCount || hub.isRunning)
        .animation(Theme.snap, value: attachments.count)
        .help("Add images or files")
    }

    private var attachmentStrip: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                ForEach(attachments) { attachment in
                    attachmentChip(attachment)
                }
            }
        }
        .scrollIndicators(.hidden)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func attachmentChip(_ attachment: OpenClawAttachment) -> some View {
        HStack(spacing: 7) {
            Group {
                if attachment.isImage, let preview = NSImage(data: attachment.data) {
                    Image(nsImage: preview)
                        .resizable()
                        .scaledToFill()
                } else {
                    QuarryIcon(glyph: .file, size: 14)
                        .foregroundStyle(Theme.accent)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(width: attachment.isImage ? 52 : 30, height: 34)
            .background(Theme.surface)
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))

            VStack(alignment: .leading, spacing: 1) {
                Text(attachment.fileName)
                    .font(.system(size: 10.5, weight: .medium))
                    .lineLimit(1)
                Text(ByteCountFormatter.string(
                    fromByteCount: Int64(attachment.data.count), countStyle: .file))
                    .font(.system(size: 9))
                    .foregroundStyle(Theme.textTertiary)
            }
            .frame(width: 92, alignment: .leading)

            Button {
                withAnimation(Theme.snap) {
                    attachments.removeAll { $0.id == attachment.id }
                }
            } label: {
                QuarryIcon(glyph: .close, size: 9, weight: 1.8)
                    .foregroundStyle(Theme.textTertiary)
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(.plain)
            .help("Remove \(attachment.fileName)")
        }
        .padding(4)
        .background(Theme.surface.opacity(0.72))
        .quarryBorder(cornerRadius: 9)
    }

    private var controlRow: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                modelMenu
                thinkingMenu
                contextMenu
                Spacer(minLength: 0)
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    modelMenu
                    Spacer(minLength: 0)
                }
                HStack(spacing: 6) {
                    thinkingMenu
                    contextMenu
                    Spacer(minLength: 0)
                }
            }
        }
    }

    /// Das Gateway ist die Quelle der Wahrheit: Im Menü stehen ausschließlich
    /// Modelle, die es für diese OpenClaw-Installation aktuell erlaubt. Im
    /// Code stehen deshalb weder Modellnamen noch Anbieter-Presets.
    private var modelMenu: some View {
        QuarryMenu(
            width: 250,
            edge: .bottom,
            onOpen: { Task { await hub.refreshModels() } }
        ) {
            HStack(spacing: 6) {
                QuarryIcon(glyph: .model, size: 11)
                Text(hub.activeModelLabel)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: 220)
                if hub.isModelSwitching {
                    ThinkingGlyph(size: 10)
                        .frame(width: 10, height: 10)
                } else {
                    QuarryIcon(glyph: .chevron, size: 8, weight: 2)
                        .rotationEffect(.degrees(-90))
                }
            }
            .quarryChip()
            .fixedSize(horizontal: true, vertical: false)
            .contentShape(Capsule())
            .animation(Theme.snap, value: hub.activeModelLabel)
        } content: {
            QuarryMenuSection(title: "OpenClaw model")
            QuarryMenuRow(
                title: "Gateway default",
                glyph: .model,
                detail: compactModelReference(hub.primaryModel),
                selected: hub.isUsingGatewayDefaultModel
            ) {
                hub.setModel(nil)
            }

            if hub.models.isEmpty, hub.isRefreshingModels {
                HStack(spacing: 7) {
                    ThinkingGlyph(size: 11)
                    Text("Asking the gateway for models …")
                }
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.textTertiary)
                .padding(.horizontal, 8)
                .padding(.vertical, 7)
            } else if hub.models.isEmpty {
                Text("No allowed models reported by the gateway.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 7)
            } else {
                QuarryMenuDivider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 1) {
                        ForEach(hub.models) { model in
                            QuarryMenuRow(
                                title: model.label,
                                glyph: .model,
                                detail: modelDetail(model),
                                selected: !hub.isUsingGatewayDefaultModel
                                    && hub.isActiveModel(model)
                            ) {
                                hub.setModel(model)
                            }
                        }
                    }
                }
                .frame(maxHeight: 260)
            }

            if hub.isRunning {
                Text("During a run, OpenClaw switches at its next safe point.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 8)
                    .padding(.top, 4)
                    .padding(.bottom, 3)
            }
        }
        .disabled(hub.isModelSwitching)
        .help(hub.isRunning
            ? "Choose a model for this chat; OpenClaw will switch safely while it runs."
            : "Choose a model for this OpenClaw chat.")
    }

    private func modelDetail(_ model: OpenClawModel) -> String? {
        if let contextTokens = model.contextTokens {
            return "\(Tokens.short(contextTokens)) context"
        }
        return model.label == model.id ? nil : model.id
    }

    private func compactModelReference(_ reference: String?) -> String? {
        guard let reference else { return nil }
        return reference.split(separator: "/").last.map(String.init) ?? reference
    }

    /// Platz für das längste Wort der Skala.

    private var thinkingMenu: some View {
        // Der Composer sitzt am unteren Fensterrand; das Menü gehört deshalb
        // immer über den Knopf und sein Pfeil zeigt ebenfalls dorthin.
        QuarryMenu(width: 260, edge: .bottom) {
            HStack(spacing: 6) {
                QuarryIcon(glyph: .spark, size: 11)
                    .foregroundStyle(Theme.Step.thought)
                    .rotationEffect(.degrees(Double(hub.thinkingStrengthIndex) * 24))
                    .scaleEffect(0.86 + Double(hub.thinkingStrengthIndex) * 0.045)
                // Feste Breite für das Wort. Ohne sie wächst die Kapsel von
                // „Quick“ auf „UltraCode“, und der daran verankerte Balken
                // wandert unter dem Finger weg, während man ihn zieht.
                WidestStrengthLabel(text: hub.activeThinkingStrength.label)
                QuarryIcon(glyph: .chevron, size: 8, weight: 2)
                    .rotationEffect(.degrees(-90))
            }
            // Die höchste Stufe färbt schon die Kapsel. Wer sie eingeschaltet
            // hat, soll das sehen, ohne das Menü aufzuklappen.
            .quarryChip(tint: isUltraThinking ? Theme.Step.thought : Theme.textSecondary)
            .contentShape(Capsule())
            .animation(Theme.snap, value: hub.activeThinkingStrength)
        } content: {
            QuarryMenuSection(title: "Thinking strength")
            VStack(alignment: .leading, spacing: 9) {
                // Diese Zeile folgt dem Regler, nicht dem Gateway: Wer zieht,
                // schaut hierher und nicht auf den Griff. Die Kapsel unten in
                // der Leiste bleibt derweil stehen — sie sagt, was gilt.
                HStack(spacing: 6) {
                    QuarryIcon(glyph: .spark, size: 11)
                        .foregroundStyle(Theme.Step.thought)
                        .rotationEffect(.degrees(Double(shownThinkingIndex) * 24))
                        .scaleEffect(0.86 + Double(shownThinkingIndex) * 0.045)
                    WidestStrengthLabel(text: shownThinking.label)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(
                            shownThinking == .ultra ? Theme.Step.thought : Theme.textPrimary)
                    Spacer()
                    Text("\(shownThinkingIndex + 1)/\(hub.availableThinkingStrengths.count)")
                        .monospacedDigit()
                        .foregroundStyle(Theme.textTertiary)
                        .frame(width: 28, alignment: .trailing)
                }
                .font(.system(size: 11.5))
                .animation(Theme.snap, value: shownThinking)

                // Was die Enden bedeuten, nicht wie sie heissen: „Off“ und
                // „UltraCode“ stehen ohnehin in der Zeile darüber, sobald man
                // dort ist. Hier ist die Frage, wohin man zieht.
                HStack {
                    Text("Faster")
                    Spacer()
                    Text("Smarter")
                }
                .font(.system(size: 10.5))
                .foregroundStyle(Theme.textTertiary)

                ThinkingStrengthSlider(
                    steps: hub.availableThinkingStrengths,
                    selected: hub.activeThinkingStrength,
                    onPreview: { thinkingPreview = $0 }) { strength in
                        hub.setThinkingStrength(strength)
                    }
            }
            .padding(.horizontal, 8)
            .padding(.top, 2)
            .padding(.bottom, 6)
        }
    }

    private var isUltraThinking: Bool { hub.activeThinkingStrength == .ultra }

    /// Was die Zeile über dem Regler zeigt: beim Ziehen die Stufe unter dem
    /// Finger, sonst die gesetzte.
    private var shownThinking: OpenClawHub.ThinkingStrength {
        thinkingPreview ?? hub.activeThinkingStrength
    }

    private var shownThinkingIndex: Int {
        hub.availableThinkingStrengths.firstIndex(of: shownThinking)
            ?? hub.thinkingStrengthIndex
    }

    /// Der Knopf in der Leiste: ein Ring, der zeigt, wie voll das
    /// Kontextfenster dieses Chats ist — nicht, wie viel die Sitzung
    /// insgesamt verbraucht hat. Beides ist leicht zu verwechseln, weil das
    /// Gateway den Kontextstand ausgerechnet unter `totalTokens` führt.
    private var contextMenu: some View {
        QuarryMenu(width: 300) {
            ContextRing(fraction: contextUsedFraction, tint: contextUsageColor)
                .frame(width: 24, height: 24)
                .background(Theme.raised, in: Circle())
                .contentShape(Circle())
                .help("Context window: \(contextUsedPercentLabel) full")
        } content: {
            ContextPopover()
        }
    }

    private var selectedSession: OpenClawSession? {
        hub.sessions.first { $0.key == hub.selectedKey }
    }

    /// Wie voll das Fenster ist. Vorrang hat der Stand des Gateways; solange
    /// der fehlt, rechnet der Verlauf selbst.
    private var contextUsedFraction: Double {
        guard let used = ContextReading(hub: hub, session: selectedSession).usedTokens,
              let full = hub.activeContextTokens, full > 0
        else { return 0 }
        return max(0, min(1, Double(used) / Double(full)))
    }

    private var contextUsageColor: Color {
        if selectedSession?.totalTokensFresh == false { return Theme.textSecondary }
        return contextUsedFraction >= 0.85 ? Theme.warning : Theme.accent
    }

    private var contextUsedPercentLabel: String {
        ContextReading(hub: hub, session: selectedSession).percentLabel
    }

    private var micButton: some View {
        let recording = speech.isRecording
        return Button {
            if recording {
                speech.stop()
                focused = true
            } else {
                Task { await speech.start() }
            }
        } label: {
            ZStack {
                if recording {
                    Circle()
                        .fill(Theme.warningSoft)
                    TimelineView(.animation) { timeline in
                        let seconds = timeline.date.timeIntervalSinceReferenceDate
                        let pulse = seconds.truncatingRemainder(dividingBy: 1.15) / 1.15
                        Circle()
                            .stroke(Theme.warning.opacity(0.8), lineWidth: 1.2)
                            .scaleEffect(0.72 + pulse * 0.62)
                            .opacity(1 - pulse)
                    }
                }
                QuarryIcon(glyph: recording ? .waveform : .mic, size: 15)
                    .foregroundStyle(recording ? Theme.warning : Theme.textSecondary)
                    .scaleEffect(recording ? 1.08 : 1)
            }
            .frame(width: 26, height: 26)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .animation(Theme.snap, value: recording)
        .contextMenu { DictationLanguageMenu() }
        .help(recording
              ? "Stop dictation"
              : "Dictate in \(DictationLanguage.shared.currentName) — right-click to change")
    }

    private var sendButton: some View {
        let running = hub.isRunning
        // Ein neuer Zug darf nicht zwischen `sessions.patch` und dessen
        // Bestätigung rutschen, sonst könnte er noch mit dem alten Modell
        // starten. Abbrechen bleibt währenddessen selbstverständlich möglich.
        let enabled = running || (canSend && !hub.isModelSwitching)
        let tint: Color = enabled ? Theme.accent : Color.secondary.opacity(0.35)
        return Button {
            if running {
                Task { await hub.abort() }
            } else {
                send()
            }
        } label: {
            QuarryIcon(glyph: running ? .stop : .send, size: 14, weight: 1.8)
                .foregroundStyle(enabled ? Color.white : tint)
                .frame(width: 26, height: 26)
                .background(enabled ? tint : Color.clear)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .rotationEffect(.degrees(running ? 90 : 0))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .animation(Theme.snap, value: running)
        .animation(Theme.fade, value: enabled)
        .keyboardShortcut(isPaneActive ? KeyboardShortcut(.return, modifiers: .command) : nil)
        .help(running ? "Cancel" : (hub.isModelSwitching
            ? "Waiting for the model switch"
            : "Send (⌘⏎)"))
    }

    private func chooseAttachments() {
        let remainingSlots = AttachmentImport.maximumCount - attachments.count
        guard remainingSlots > 0 else { return }

        let panel = NSOpenPanel()
        panel.title = "Add to OpenClaw chat"
        panel.message = "Choose up to six images, PDFs, text, or code files."
        panel.prompt = "Add"
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [
            .image, .pdf, .plainText, .sourceCode, .json, .xml,
            .commaSeparatedText, .rtf,
        ]

        guard panel.runModal() == .OK else { return }

        var notices: [String] = []
        if panel.urls.count > remainingSlots {
            notices.append("Only the first \(remainingSlots) selected files were added (maximum six).")
        }
        let urls = Array(panel.urls.prefix(remainingSlots))
        let currentBytes = attachments.reduce(0) { $0 + $1.data.count }

        Task {
            let result = await Task.detached(priority: .userInitiated) {
                AttachmentImport.load(urls, startingAt: currentBytes)
            }.value

            withAnimation(Theme.snap) {
                attachments.append(contentsOf: result.attachments.map(OpenClawAttachment.init))
            }
            notices.append(contentsOf: result.errors)
            if !notices.isEmpty {
                hub.lastError = notices.joined(separator: "\n")
            }
            focused = true
        }
    }

    private var canSend: Bool {
        (!input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attachments.isEmpty)
            && hub.status.isOnline
    }

    private func send() {
        guard canSend, !hub.isRunning, !hub.isModelSwitching else { return }
        if speech.isRecording { speech.stop() }
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let files = attachments
        input = ""
        attachments = []
        Task {
            let didSend = await hub.send(text, attachments: files)
            guard !didSend else { return }

            // Bei einem unmittelbaren Gatewayfehler bleibt die Eingabe erhalten.
            if input.isEmpty { input = text }
            let currentIDs = Set(attachments.map(\.id))
            attachments.insert(contentsOf: files.filter { !currentIDs.contains($0.id) }, at: 0)
        }
    }
}


/// Zeigt eine Denkstufe, ist aber immer so breit wie die längste.
///
/// Feste Breite braucht es hier: Ohne sie wächst die Kapsel von „Quick“ auf
/// „UltraCode“, und der daran verankerte Regler wandert unter dem Finger weg,
/// während man ihn zieht. Eine geratene Zahl reicht dafür aber nicht — bei 62
/// Punkten stand „Extra High“ abgeschnitten da, und bei jeder Schriftgrösse
/// wäre es eine andere Zahl. Also legen wir alle Wörter unsichtbar
/// übereinander und lassen die Schrift selbst sagen, wie breit sie sein muss.
private struct WidestStrengthLabel: View {
    var text: String

    var body: some View {
        ZStack(alignment: .leading) {
            ForEach(OpenClawHub.ThinkingStrength.allCases) { strength in
                Text(strength.label).hidden()
            }
            Text(text)
        }
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
    }
}
