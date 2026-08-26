import Foundation
import UniformTypeIdentifiers

/// Was eine gelesene Anhangs-Datei enthält. Bewusst roh gehalten: Welcher
/// Nachrichten-Typ daraus wird, entscheidet der Bereich — der lokale Chat
/// hält `MessageAttachment`, OpenClaw sein eigenes Pendant.
struct LoadedAttachment: Sendable {
    let fileName: String
    let mimeType: String
    let data: Data
}

extension MessageAttachment {
    init(_ loaded: LoadedAttachment) {
        self.init(fileName: loaded.fileName, mimeType: loaded.mimeType, data: loaded.data)
    }
}

extension OpenClawAttachment {
    init(_ loaded: LoadedAttachment) {
        self.init(fileName: loaded.fileName, mimeType: loaded.mimeType, data: loaded.data)
    }
}

/// Eine gemeinsame Schleuse für Dateidialog und Drag & Drop — im lokalen
/// Chat wie in OpenClaw. So gelten auf beiden Wegen und in beiden Bereichen
/// dieselben Typ- und Größenlimits, statt dass der Drop-Pfad die bereits
/// vorhandenen Schutzprüfungen umgeht.
enum AttachmentImport {
    nonisolated static let maximumCount = 6
    nonisolated static let maximumImageBytes = 6 * 1_024 * 1_024
    nonisolated static let maximumDocumentBytes = 10 * 1_024 * 1_024
    nonisolated static let maximumTotalBytes = 20 * 1_024 * 1_024

    /// Die Typen, die der Dateidialog anbietet. Der Drop-Weg prüft stattdessen
    /// über `isAllowed` — dort kann man beliebiges hereinziehen.
    nonisolated static var allowedContentTypes: [UTType] {
        [.image, .pdf, .plainText, .sourceCode, .json, .xml, .commaSeparatedText, .rtf]
    }

    nonisolated static func isAllowed(_ type: UTType) -> Bool {
        type.conforms(to: .image)
            || type.conforms(to: .pdf)
            || type.conforms(to: .plainText)
            || type.conforms(to: .sourceCode)
            || type.conforms(to: .json)
            || type.conforms(to: .xml)
            || type.conforms(to: .commaSeparatedText)
            || type.conforms(to: .rtf)
    }

    /// Liest die Dateien von Platte und wendet alle Limits an. Läuft bewusst
    /// außerhalb des Main-Actors: Das Lesen größerer Dateien gehört nicht in
    /// die Oberfläche.
    nonisolated static func load(
        _ urls: [URL],
        startingAt startingBytes: Int
    ) -> (attachments: [LoadedAttachment], errors: [String]) {
        var result: [LoadedAttachment] = []
        var errors: [String] = []
        var totalBytes = startingBytes

        for url in urls {
            do {
                let values = try url.resourceValues(forKeys: [
                    .contentTypeKey, .fileSizeKey, .isRegularFileKey,
                ])
                guard values.isRegularFile == true else {
                    throw AttachmentImportFailure.unreadable(url.lastPathComponent)
                }

                let type = values.contentType
                    ?? UTType(filenameExtension: url.pathExtension)
                guard let type, isAllowed(type) else {
                    throw AttachmentImportFailure.unsupported(url.lastPathComponent)
                }

                let maximumBytes = type.conforms(to: .image)
                    ? maximumImageBytes : maximumDocumentBytes
                if let fileSize = values.fileSize, fileSize > maximumBytes {
                    throw AttachmentImportFailure.tooLarge(
                        url.lastPathComponent, maximumBytes / 1_024 / 1_024)
                }

                let hasSecurityScope = url.startAccessingSecurityScopedResource()
                defer {
                    if hasSecurityScope { url.stopAccessingSecurityScopedResource() }
                }

                let data: Data
                do {
                    data = try Data(contentsOf: url, options: .mappedIfSafe)
                } catch {
                    throw AttachmentImportFailure.unreadable(url.lastPathComponent)
                }

                guard data.count <= maximumBytes else {
                    throw AttachmentImportFailure.tooLarge(
                        url.lastPathComponent, maximumBytes / 1_024 / 1_024)
                }
                guard totalBytes + data.count <= maximumTotalBytes else {
                    errors.append("\(url.lastPathComponent) was skipped: attachments may total at most 20 MB.")
                    continue
                }

                let mimeType = type.preferredMIMEType
                    ?? (type.conforms(to: .text) ? "text/plain" : "application/octet-stream")
                result.append(LoadedAttachment(
                    fileName: url.lastPathComponent,
                    mimeType: mimeType,
                    data: data))
                totalBytes += data.count
            } catch {
                errors.append((error as? LocalizedError)?.errorDescription
                    ?? "\(url.lastPathComponent) could not be added.")
            }
        }

        return (result, errors)
    }
}

private enum AttachmentImportFailure: LocalizedError {
    case unsupported(String)
    case tooLarge(String, Int)
    case unreadable(String)

    var errorDescription: String? {
        switch self {
        case .unsupported(let name):
            return "\(name) is not a supported image, PDF, text, or code file."
        case .tooLarge(let name, let megabytes):
            return "\(name) is too large (maximum \(megabytes) MB)."
        case .unreadable(let name):
            return "\(name) could not be read."
        }
    }
}
