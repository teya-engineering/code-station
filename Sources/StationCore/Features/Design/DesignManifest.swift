import Foundation

package enum DesignPhase: String, Codable, Equatable, Sendable {
    case designing
    case implementing
}

package struct DesignManifest: Codable, Equatable, Sendable {
    package var screens: [DesignScreen]

    package init(screens: [DesignScreen]) {
        self.screens = screens
    }

    package static let singleScreen = DesignManifest(screens: [.canvas])

    package static func read(from directory: URL) -> DesignManifest {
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

    package static func safeURL(for screen: DesignScreen, in directory: URL) -> URL? {
        let root = directory.standardizedFileURL
        let candidate = root.appendingPathComponent(screen.path).standardizedFileURL
        guard candidate.path.pathRelative(to: root.path) != nil,
              candidate.pathExtension.lowercased() == "html",
              FileManager.default.fileExists(atPath: candidate.path) else { return nil }
        return candidate
    }
}

package struct DesignRevision: Codable, Equatable, Identifiable, Sendable {
    package let id: UUID
    package let number: Int
    package let createdAt: Date
    package let sourceRevisions: [String: String]
    package let screens: [DesignScreen]
    // The prompt whose turn produced this version, so the version can sit next to the
    // words that made it. Nil for versions saved by hand before every turn kept one.
    package var promptID: UUID? = nil

    package init(id: UUID, number: Int, createdAt: Date, sourceRevisions: [String: String], screens: [DesignScreen], promptID: UUID? = nil) {
        self.id = id
        self.number = number
        self.createdAt = createdAt
        self.sourceRevisions = sourceRevisions
        self.screens = screens
        self.promptID = promptID
    }

    package var title: String { "Design v\(number)" }
}

package struct DesignArtifactRevision: Equatable, Sendable {
    package struct FileRevision: Equatable, Sendable {
        package let path: String
        package let modified: Date
        package let size: Int

        package init(path: String, modified: Date, size: Int) {
            self.path = path
            self.modified = modified
            self.size = size
        }
    }

    package let files: [FileRevision]

    package init(files: [FileRevision]) {
        self.files = files
    }

    package static func read(_ directory: URL) -> DesignArtifactRevision? {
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

package struct DesignScreen: Codable, Equatable, Identifiable, Sendable {
    package let id: String
    package let title: String
    package let path: String
    package var width: Int?
    package var height: Int?

    package init(id: String, title: String, path: String, width: Int? = nil, height: Int? = nil) {
        self.id = id
        self.title = title
        self.path = path
        self.width = width
        self.height = height
    }

    package static let canvas = DesignScreen(id: "canvas", title: "Canvas", path: "index.html")
}
