import SwiftUI

struct ChangedFilesCard: View {
    let files: [ChangedFile]
    var workingDirectory: URL? = nil
    @State private var showAll = false
    @State private var showReview = false
    @State private var selectedPath: String?

    private var visibleFiles: [ChangedFile] { showAll ? files : Array(files.prefix(3)) }
    private var total: CodeDiff { files.reduce(CodeDiff()) { $0 + $1.diff } }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                QuarryIcon(glyph: .pencil, size: 16)
                    .foregroundStyle(Theme.textSecondary)
                    .frame(width: 34, height: 34)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(files.count) \(files.count == 1 ? "file" : "files") changed")
                        .font(.system(size: 12.5, weight: .medium))
                        .lineLimit(1)
                    CodeDiffLabel(diff: total)
                        .help("Recorded edits in this task, not a live Git diff. Repeated edits are added together.")
                }
                Spacer(minLength: 4)
                Button("Review") {
                    selectedPath = nil
                    showReview = true
                }
                .quarryButton(.quiet)
                .help("Review the recorded file changes")
            }
            .padding(11)
            .background(Theme.raised)

            Divider().overlay(Theme.hairline)
            VStack(spacing: 0) {
                ForEach(visibleFiles) { file in
                    Button {
                        selectedPath = file.path
                        showReview = true
                    } label: {
                        HStack(spacing: 10) {
                            Text(file.displayPath(relativeTo: workingDirectory))
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.textPrimary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer(minLength: 4)
                            CodeDiffLabel(diff: file.diff).fixedSize()
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(file.path)
                    .accessibilityLabel("Review changes to \(file.path)")
                }
            }

            if files.count > 3 {
                Button {
                    withAnimation(Theme.unfold) { showAll.toggle() }
                } label: {
                    HStack(spacing: 7) {
                        Text(showAll ? "Show fewer files" : "Show \(files.count - 3) more files")
                            .font(.system(size: 11.5))
                        QuarryIcon(glyph: .chevron, size: 8, weight: 1.8)
                            .rotationEffect(.degrees(showAll ? -90 : 90))
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(Theme.textSecondary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(Theme.raised)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .background(Theme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .quarryBorder(cornerRadius: 12)
        .sheet(isPresented: $showReview) {
            FileChangesReview(files: files, selectedPath: selectedPath, workingDirectory: workingDirectory)
        }
    }
}

/// Review uses the recorded inputs/results, never today's file contents. It
/// cannot undo changes safely without a checkpoint, so no undo action is shown.
struct FileChangesReview: View {
    @Environment(\.dismiss) private var dismiss
    let files: [ChangedFile]
    var workingDirectory: URL?
    @State private var selectedPath: String

    init(files: [ChangedFile], selectedPath: String? = nil, workingDirectory: URL? = nil) {
        self.files = files
        self.workingDirectory = workingDirectory
        _selectedPath = State(initialValue: selectedPath ?? files.first?.path ?? "")
    }

    private var selected: ChangedFile? { files.first { $0.path == selectedPath } ?? files.first }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                SheetTitle(glyph: .pencil, text: "Changes in this task")
                Spacer()
                IconButton(glyph: .close, size: 12, help: "Close review") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            Text("Recorded tool edits, not the current Git diff. Repeated edits are shown separately; commands without recorded file changes are in the activity log.")
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            if let file = selected {
                QuarryMenu(width: 480) {
                    HStack(spacing: 8) {
                        Text(file.displayPath(relativeTo: workingDirectory))
                            .font(.system(size: 12, weight: .medium))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 8)
                        CodeDiffLabel(diff: file.diff)
                        QuarryIcon(glyph: .chevron, size: 8)
                            .rotationEffect(.degrees(90))
                    }
                    .padding(10)
                    .background(Theme.raised, in: RoundedRectangle(cornerRadius: 8))
                    .contentShape(Rectangle())
                } content: {
                    ScrollView {
                        VStack(spacing: 1) {
                            ForEach(files) { candidate in
                                QuarryMenuRow(title: candidate.displayPath(relativeTo: workingDirectory),
                                              glyph: .file, selected: candidate.id == file.id) {
                                    selectedPath = candidate.path
                                }
                            }
                        }
                    }
                    .frame(maxHeight: 280)
                }

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        ForEach(Array(file.records.enumerated()), id: \.offset) { index, record in
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text("Edit \(index + 1)")
                                        .font(.system(size: 11.5, weight: .medium))
                                        .foregroundStyle(Theme.textSecondary)
                                    Spacer()
                                    CodeDiffLabel(diff: record.diff)
                                }
                                if record.preview.isEmpty {
                                    Text("File change recorded without a text diff.")
                                        .font(.system(size: 12))
                                        .foregroundStyle(Theme.textTertiary)
                                } else {
                                    ScrollView([.horizontal, .vertical]) {
                                        Text(colored(record.preview))
                                            .font(.system(size: 11.5, design: .monospaced))
                                            .textSelection(.enabled)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .padding(10)
                                    }
                                    .defaultScrollAnchor(.topLeading)
                                    .frame(height: min(250, CGFloat(CodeDiff.lines(record.preview) + 1) * 16 + 20))
                                    .background(Theme.sunken, in: RoundedRectangle(cornerRadius: 8))
                                }
                                ToolCallRow(call: record.call)
                            }
                        }
                    }
                }
                .id(file.id)
            }
        }
        .padding(20)
        .frame(width: 660, height: 560)
        .background(Theme.surface)
        .quarryScheme()
    }

    private func colored(_ text: String) -> AttributedString {
        var result = AttributedString()
        for line in text.components(separatedBy: "\n") {
            var span = AttributedString(line + "\n")
            if line.hasPrefix("+") && !line.hasPrefix("+++ ") {
                span.foregroundColor = Theme.added
            } else if (line.hasPrefix("-") && !line.hasPrefix("--- ")) || line.hasPrefix("− ") {
                span.foregroundColor = Theme.removed
            } else {
                span.foregroundColor = Theme.textSecondary
            }
            result.append(span)
        }
        return result
    }
}
