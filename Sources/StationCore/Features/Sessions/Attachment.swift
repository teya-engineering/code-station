import Foundation
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif

// A file that goes out with a prompt. Claude Code takes files by path, so anything that
// arrives as raw bytes - a screenshot on the clipboard - has to be written to disk
// before the turn can start.
package struct Attachment: Identifiable, Equatable {
    package let id = UUID()
    package let url: URL

    package init(url: URL) {
        self.url = url
    }

    package var name: String { url.lastPathComponent }

    package var isImage: Bool {
        #if canImport(UniformTypeIdentifiers)
        let type = (try? url.resourceValues(forKeys: [.contentTypeKey]).contentType)
            ?? UTType(filenameExtension: url.pathExtension)
        return type?.conforms(to: .image) ?? false
        #else
        return Self.imageExtensions.contains(url.pathExtension.lowercased())
        #endif
    }

    // Linux has no type registry, so the common picture formats are named.
    private static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "tif", "tiff", "bmp", "svg", "ico"
    ]
}

package enum Attachments {
    // Pasted files only matter for as long as the conversation does, so they stay out of
    // backups and are removed after old conversations have had time to resume.
    package static var folder: URL { AppPaths.directory("attachments", backedUp: false) }

    package static func fromDrop(_ urls: [URL]) -> [Attachment] {
        urls.filter(\.isFileURL).map { Attachment(url: $0) }
    }

    package static func fromPastedText(_ text: String) -> Attachment? {
        let name = "pasted-text-\(UUID().uuidString.prefix(8)).txt"
        let url = folder.appendingPathComponent(name)
        guard (try? text.write(to: url, atomically: true, encoding: .utf8)) != nil else { return nil }
        return Attachment(url: url)
    }

    // A file sent from the paired phone. It keeps the name it had there, since that is what
    // the agent and the transcript show, so each one gets a folder of its own rather than a
    // name that could clash with another upload. Only the last part of the name is kept, so
    // a crafted name cannot write outside that folder.
    package static func fromUpload(name: String, data: Data) -> Attachment? {
        let cleaned = (name as NSString).lastPathComponent
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let safeName = cleaned.isEmpty || cleaned.hasPrefix(".") ? "phone-upload\(cleaned)" : cleaned
        let directory = folder.appendingPathComponent("phone-\(UUID().uuidString.prefix(8))")
        let url = directory.appendingPathComponent(safeName)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        } catch {
            return nil
        }
        return Attachment(url: url)
    }

    // A pasted file is referenced by path in a conversation that can be resumed later,
    // so it has to outlive the turn that sent it. A week is long enough for that and
    // short enough that the folder does not grow forever.
    package static func pruneOldPastes(olderThan days: Int = 7) {
        let files = FileManager.default
        let cutoff = Date().addingTimeInterval(-Double(days) * 24 * 60 * 60)
        let contents = (try? files.contentsOfDirectory(at: folder,
                                                       includingPropertiesForKeys: [.contentModificationDateKey],
                                                       options: .skipsHiddenFiles)) ?? []
        for file in contents {
            let modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            if let modified, modified < cutoff { try? files.removeItem(at: file) }
        }
    }
}
