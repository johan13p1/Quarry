import SwiftUI

struct ChatView: View {
    @Environment(AppState.self) private var state
    var readingWidth: CGFloat = Theme.readingWidth
    /// Anhänge des nächsten Zugs — sie leben im Chat, nicht im Composer,
    /// damit Drag & Drop sie befüllen kann und ein Seitenwechsel sie hält.
    @State private var attachments: [MessageAttachment] = []
    @State private var fileDropTargeted = false

    var body: some View {
        VStack(spacing: 0) {
            // Der Verlauf erscheint erst, wenn tatsächlich etwas drinsteht.
            // Ein frisch angelegter Chat ist leer — und leer heißt Startseite.
            if let conversation = state.currentConversation, !conversation.messages.isEmpty {
                transcript(conversation)
            } else {
                startPage
            }

            if let error = state.lastError {
                errorBanner(error)
            }

            ComposerView(readingWidth: readingWidth, attachments: $attachments)
        }
        .animation(Theme.fade, value: state.lastError == nil)
        .background(Theme.surface)
        .contentShape(Rectangle())
        .overlay {
            if fileDropTargeted {
                fileDropOverlay
                    .transition(.opacity.combined(with: .scale(scale: 0.97)))
            }
        }
        // Derselbe Weg wie im OpenClaw-Chat: Ziel-Rahmen über der ganzen
        // Fläche, Import über die gemeinsame Schleuse.
        .dropDestination(for: URL.self) { urls, _ in
            acceptDroppedFiles(urls)
        } isTargeted: { targeted in
            let shouldShow = targeted && canAcceptFileDrop
            guard shouldShow != fileDropTargeted else { return }
            withAnimation(Theme.snap) {
                fileDropTargeted = shouldShow
            }
        }
    }

    // MARK: - Drag & Drop

    private var canAcceptFileDrop: Bool {
        !state.isRunning && attachments.count < AttachmentImport.maximumCount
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

    /// Lädt die fallen gelassenen Dateien über dieselbe Schleuse wie der
    /// Dateidialog und hängt sie an die Eingabe. Rückgabewert `false` lässt
    /// SwiftUI den Drop ablehnen — dann wandert die Datei zurück.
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
                attachments.append(contentsOf: result.attachments.map(MessageAttachment.init))
            }
            notices.append(contentsOf: result.errors)
            if !notices.isEmpty {
                state.lastError = notices.joined(separator: "\n")
            }
        }
        return true
    }

    // MARK: - Startseite

    private var startPage: some View {
        VStack(spacing: 18) {
            ThinkingGlyph(size: 48)
                .opacity(0.8)
            VStack(spacing: 8) {
                Text("Quarry")
                    .font(.system(size: 28, weight: .medium))
                    .tracking(0.5)
                Text(startHint)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(.center)
            }
            if !state.models.isEmpty {
                workingDirectoryChip
            }
        }
        .padding(.horizontal, 40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var startHint: String {
        if state.models.isEmpty {
            return "Add a model below to get started."
        }
        if let project = state.currentProject {
            return "Project “\(project.name)” — ask something or hand over a task."
        }
        return "Ask something or hand over a task."
    }

    private var workingDirectoryChip: some View {
        HStack(spacing: 6) {
            QuarryIcon(glyph: .folder, size: 12)
            Text(state.workingDirectory.path)
                .font(.system(.caption, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.head)
        }
        .foregroundStyle(Theme.textTertiary)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Theme.raised, in: Capsule())
        // Ein langer Pfad darf die Seite nicht breiter machen als das Fenster.
        .frame(maxWidth: 460)
        .help("Working directory for commands and relative paths")
    }

    // MARK: - Verlauf

    private func transcript(_ conversation: Conversation) -> some View {
        let items = Transcript.build(from: conversation.messages)

        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Theme.transcriptSpacing) {
                    ForEach(items) { item in
                        TranscriptItemView(item: item)
                    }
                    if state.isRunning {
                        ThinkingRow(
                            label: label(for: items),
                            startedAt: state.runStartedAt,
                            tokens: state.runInputTokens + state.runOutputTokens,
                            inputTokens: state.runInputTokens,
                            outputTokens: state.runOutputTokens)
                    }
                    Color.clear
                        .frame(height: 1)
                        .id(Self.bottomAnchor)
                }
                .padding(.horizontal, 26)
                .padding(.top, Theme.titleBarHeight + 8)
                .padding(.bottom, 12)
                // Lesbare Breite, im Fenster mittig. Der Text bleibt in der
                // Spalte linksbündig — nur die Spalte selbst wandert mit,
                // wenn das Fenster breiter wird. Verlauf und Eingabefeld
                // benutzen dieselbe Ausrichtung, sonst stünden sie versetzt.
                .frame(maxWidth: readingWidth, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .center)
            }
            // Hält den unteren Rand fest, wenn sich die Inhaltshöhe ändert —
            // also auch beim Ziehen am Fenster, wo der Text neu umbricht.
            .defaultScrollAnchor(.bottom)
            .onChange(of: items.count) { scrollToBottom(proxy) }
            .onChange(of: conversation.messages.last?.content.count) { scrollToBottom(proxy) }
            .onChange(of: state.isRunning) { scrollToBottom(proxy) }
            .onChange(of: conversation.id) { scrollToBottom(proxy) }
        }
    }

    /// Kleine Ehrlichkeit im Label: arbeitet ≠ denkt.
    private func label(for items: [TranscriptItem]) -> String {
        if case .activity(_, let steps, _)? = items.last,
           case .tools(_, let calls)? = steps.last,
           calls.contains(where: { $0.outcome == nil }) {
            return "working …"
        }
        return "thinking …"
    }

    private static let bottomAnchor = "quarry-bottom"

    private func scrollToBottom(_ proxy: ScrollViewProxy) {
        withAnimation(.easeOut(duration: 0.2)) {
            proxy.scrollTo(Self.bottomAnchor, anchor: .bottom)
        }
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
                state.lastError = nil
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
