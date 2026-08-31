import AppKit
import SwiftUI

struct ComposerView: View {
    @Environment(AppState.self) private var state
    @Environment(LocalChatSession.self) private var chat
    @Environment(\.isChatPaneActive) private var isPaneActive
    @Environment(\.chatPaneID) private var paneID
    var readingWidth: CGFloat = Theme.readingWidth
    private var input: String {
        get { chat.draft }
        nonmutating set { chat.draft = newValue }
    }
    /// Anhänge des nächsten Zugs. Das Halten im Chat statt im Composer
    /// bedeutet: ein Seitenwechsel wirft sie nicht weg — und der Drop-Ziel-
    /// Rahmen kann sie befüllen, ohne die Eingabezeile zu kennen.
    @Binding var attachments: [MessageAttachment]
    @State private var speech = SpeechService()
    @State private var dictationBase = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            GraphifySuggestion()
            inputCapsule
            controlRow
        }
        .padding(.horizontal, 26)
        // Gleiche Spalte und gleiche Ausrichtung wie der Verlauf — sonst
        // steht das Feld unter dem Text statt hinter ihm.
        .frame(maxWidth: readingWidth, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.bottom, 16)
        // Der Dialog nennt die Freigabe, die fehlt, und „Open Settings“ macht
        // genau deren Bereich auf. Vorher führte jeder Weg zum Mikrofon — auch
        // dann, wenn in Wahrheit die Spracherkennung blockierte.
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
        // Der Anschlag wird an der Flanke der Aufnahme festgehalten, nicht
        // beim Knopfdruck: Dazwischen liegt ein `await` — und beim ersten Mal
        // zwei Systemdialoge, während derer weitergetippt werden kann.
        .onChange(of: speech.isRecording) { _, recording in
            if recording { dictationBase = input }
        }
        .onChange(of: speech.transcript) { _, newValue in
            guard !newValue.isEmpty else { return }
            let separator = dictationBase.isEmpty || dictationBase.last?.isWhitespace == true ? "" : " "
            input = dictationBase + separator + newValue
        }
        .onChange(of: speech.errorMessage) { _, newValue in
            if let newValue { chat.lastError = newValue }
        }
        .onDisappear { speech.stop() }
        .onAppear { focused = isPaneActive }
        .onChange(of: isPaneActive) { _, active in focused = active }
        .onChange(of: focused) { _, focused in
            if focused, let paneID { state.focusPane(paneID) }
        }
    }

    // MARK: - Eingabefeld

    private var inputCapsule: some View {
        VStack(alignment: .leading, spacing: 7) {
            if !attachments.isEmpty {
                attachmentStrip
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            HStack(alignment: .bottom, spacing: 4) {
                TextField(placeholder, text: Binding(get: { input }, set: { input = $0 }), axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.body)
                    .lineLimit(1...12)
                    .focused($focused)
                    .onSubmit(send)
                    // Auf Knopfhöhe gebracht: die Zeile sitzt damit mittig im
                    // Feld statt am unteren Rand zu kleben.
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

    private var placeholder: String {
        if state.models.isEmpty { return "Add a model in Settings first …" }
        return "Ask something or hand over a task"
    }

    // MARK: - Zeile darunter

    /// Kapseln gleicher Höhe, links angeschlagen. Das Mikrofon ist hoch ins
    /// Eingabefeld gewandert, wo es neben dem Senden-Knopf steht.
    ///
    /// Der Kontextring steht am Ende der Reihe: Er ist das einzige Element
    /// hier, das nichts einstellt, sondern nur meldet — und das einzige, das
    /// sich von allein ändert, während man arbeitet.
    private var controlRow: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                modelMenu
                permissionPill
                if state.models.count > 1 { AgentModeChip() }
                ChatContextButton()
                Spacer(minLength: 0)
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    modelMenu
                    Spacer(minLength: 0)
                }
                HStack(spacing: 6) {
                    permissionPill
                    if state.models.count > 1 { AgentModeChip() }
                    ChatContextButton()
                    Spacer(minLength: 0)
                }
            }
        }
    }

    // MARK: - Berechtigungen

    private var permissionPill: some View {
        let level = chat.permissionLevel
        let isRisky = level == .allowAll

        return QuarryMenu(width: 250) {
            HStack(spacing: 6) {
                QuarryIcon(glyph: isRisky ? .warning : level.glyph, size: 11)
                Text(level.label)
                    .fontWeight(isRisky ? .semibold : .regular)
            }
            .quarryChip(
                tint: isRisky ? Theme.warning : Theme.textSecondary,
                fill: isRisky ? Theme.warningSoft : Theme.raised,
                stroke: isRisky ? Theme.warning.opacity(0.45) : .clear)
            .contentShape(Capsule())
        } content: {
            QuarryMenuSection(title: "Permission")
            ForEach(PermissionLevel.allCases) { option in
                QuarryMenuRow(
                    title: option.label,
                    glyph: option.glyph,
                    selected: option == level
                ) {
                    withAnimation(Theme.glide) {
                        chat.permissionLevel = option
                        state.persistSettings()
                    }
                }
            }
            Text(level.explanation)
                .font(.system(size: 10.5))
                .foregroundStyle(Theme.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 8)
                .padding(.top, 5)
                .padding(.bottom, 3)
        }
        .animation(Theme.glide, value: level)
    }

    // MARK: - Modelle

    private var modelMenu: some View {
        QuarryMenu(width: 250) {
            HStack(spacing: 6) {
                QuarryIcon(glyph: chat.selectedModel?.glyph ?? .model, size: 11)
                Text(chat.selectedModel?.label ?? "Choose model")
                    .lineLimit(1)
                QuarryIcon(glyph: .chevron, size: 8, weight: 2)
                    .rotationEffect(.degrees(90))
                    .foregroundStyle(Theme.textTertiary)
            }
            .quarryChip()
            .contentShape(Capsule())
        } content: {
            // Hier wird gewählt, nicht eingerichtet. Ein „Add Model …“ stand
            // hier einmal darunter und führte in denselben Dialog wie die
            // Einstellungen — nur ohne Schlüsselfeld daneben, ohne Modellliste
            // des Anbieters und ohne den Rest, der zu einem Modell gehört.
            // Wer eines anlegt, ist dort ohnehin besser aufgehoben.
            if state.models.isEmpty {
                Text("No model yet — add one in Settings › Models.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 7)
            } else {
                QuarryMenuSection(title: "Models")
                ModelPickerList(selectedID: chat.selectedModelID) { id in
                    chat.selectedModelID = id
                    state.persistSettings()
                }
            }
        }
    }

    // MARK: - Knöpfe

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
            QuarryIcon(glyph: recording ? .waveform : .mic, size: 15)
                .foregroundStyle(recording ? Theme.warning : Theme.textSecondary)
                .frame(width: 26, height: 26)
                .contentShape(Rectangle())
                .scaleEffect(recording ? 1.08 : 1)
        }
        .buttonStyle(.plain)
        .animation(Theme.snap, value: recording)
        .contextMenu { DictationLanguageMenu() }
        .help(recording
              ? "Stop recording"
              : "Dictate in \(DictationLanguage.shared.currentName) — right-click to change")
    }

    private var sendButton: some View {
        let running = chat.isRunning
        let enabled = canSend || running
        let tint: Color = enabled ? Theme.accent : Color.secondary.opacity(0.35)
        return Button {
            if running {
                chat.cancelRun()
            } else {
                send()
            }
        } label: {
            QuarryIcon(glyph: running ? .stop : .send, size: 14, weight: 1.8)
                .foregroundStyle(enabled ? Color.white : tint)
                .frame(width: 26, height: 26)
                .background(enabled ? tint : Color.clear)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                // Der Wechsel Senden↔Stoppen dreht sich, statt zu springen.
                .rotationEffect(.degrees(running ? 90 : 0))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .animation(Theme.snap, value: running)
        .animation(Theme.fade, value: enabled)
        .keyboardShortcut(isPaneActive ? KeyboardShortcut(.return, modifiers: .command) : nil)
        .help(running ? "Cancel" : "Send (⌘⏎)")
    }

    private var canSend: Bool {
        (!input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attachments.isEmpty)
            && !state.models.isEmpty
    }

    private func send() {
        guard canSend, !chat.isRunning else { return }
        if speech.isRecording { speech.stop() }
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let files = attachments
        input = ""
        attachments = []
        AgentLoop(state: state, chat: chat.readyForSending()).send(text, attachments: files)
    }

    // MARK: - Anhänge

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
        .disabled(attachments.count >= AttachmentImport.maximumCount || chat.isRunning)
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

    /// Gleiche Karte wie im OpenClaw-Composer — ein Look für beide Bereiche.
    private func attachmentChip(_ attachment: MessageAttachment) -> some View {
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

    /// Dateidialog mit denselben Limits wie der Drop-Weg — beides läuft über
    /// `AttachmentImport`, der Dialog wählt nur aus.
    private func chooseAttachments() {
        let remainingSlots = AttachmentImport.maximumCount - attachments.count
        guard remainingSlots > 0 else { return }

        let panel = NSOpenPanel()
        panel.title = "Add to chat"
        panel.message = "Choose up to six images, PDFs, text, or code files."
        panel.prompt = "Add"
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = AttachmentImport.allowedContentTypes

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
                attachments.append(contentsOf: result.attachments.map(MessageAttachment.init))
            }
            notices.append(contentsOf: result.errors)
            if !notices.isEmpty {
                chat.lastError = notices.joined(separator: "\n")
            }
            focused = true
        }
    }
}
