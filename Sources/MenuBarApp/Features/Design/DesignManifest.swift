import Foundation

enum DesignPhase: String, Codable, Equatable, Sendable {
    case designing
    case implementing
}

struct DesignManifest: Codable, Equatable, Sendable {
    var screens: [DesignScreen]

    static let singleScreen = DesignManifest(screens: [.canvas])

    static func read(from directory: URL) -> DesignManifest {
        let url = directory.appendingPathComponent("design.json")
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(DesignManifest.self, from: data) else {
            return .singleScreen
        }
        let screens = decoded.screens.filter { screen in
            guard !screen.id.isEmpty, !screen.title.isEmpty else { return false }
            return safeURL(for: screen, in: directory) != nil
        }
        return screens.isEmpty ? .singleScreen : DesignManifest(screens: screens)
    }

    static func safeURL(for screen: DesignScreen, in directory: URL) -> URL? {
        let root = directory.standardizedFileURL
        let candidate = root.appendingPathComponent(screen.path).standardizedFileURL
        guard candidate.path.pathRelative(to: root.path) != nil,
              candidate.pathExtension.lowercased() == "html",
              FileManager.default.fileExists(atPath: candidate.path) else { return nil }
        return candidate
    }
}

struct DesignRevision: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    let number: Int
    let createdAt: Date
    let sourceRevisions: [String: String]
    let screens: [DesignScreen]
    // The prompt whose turn produced this version, so the version can sit next to the
    // words that made it. Nil for versions saved by hand before every turn kept one.
    var promptID: UUID? = nil

    var title: String { "Design v\(number)" }
}

struct DesignArtifactRevision: Equatable, Sendable {
    struct FileRevision: Equatable, Sendable {
        let path: String
        let modified: Date
        let size: Int
    }

    let files: [FileRevision]

    static func read(_ directory: URL) -> DesignArtifactRevision? {
        let keys: [URLResourceKey] = [
            .isRegularFileKey, .contentModificationDateKey, .fileSizeKey,
        ]
        guard let enumerator = FileManager.default.enumerator(
            at: directory,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles],
            errorHandler: { _, _ in true }
        ) else { return nil }

        var files: [FileRevision] = []
        for case let url as URL in enumerator {
            let relative = url.path.pathRelative(to: directory.path) ?? url.lastPathComponent
            if relative == "revisions" || relative.hasPrefix("revisions/")
                || relative == "reference" || relative.hasPrefix("reference/") {
                enumerator.skipDescendants()
                continue
            }
            guard let values = try? url.resourceValues(forKeys: Set(keys)),
                  values.isRegularFile == true,
                  let modified = values.contentModificationDate else { continue }
            files.append(FileRevision(path: relative,
                                      modified: modified,
                                      size: values.fileSize ?? 0))
        }
        guard !files.isEmpty else { return nil }
        return DesignArtifactRevision(files: files.sorted { $0.path < $1.path })
    }
}

struct DesignScreen: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let title: String
    let path: String
    var width: Int?
    var height: Int?

    static let canvas = DesignScreen(id: "canvas", title: "Canvas", path: "index.html")
}
