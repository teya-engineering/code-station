import Foundation

package enum DesignArtifacts {
    package enum Failure: LocalizedError, Equatable {
        case noDesign
        case couldNotSave(String)

        package var errorDescription: String? {
            switch self {
            case .noDesign:
                "There is no Design to hand over yet."
            case .couldNotSave(let detail):
                "The Design revision could not be saved: \(detail)"
            }
        }
    }

    // Whether the live canvas holds exactly the files this version saved. A saved
    // version may carry a handoff note the live canvas never had, so that one file
    // only counts when the live canvas has it too.
    package static func matchesLive(_ revision: DesignRevision, designDirectory: URL) -> Bool {
        guard let live = DesignArtifactRevision.read(designDirectory),
              let saved = DesignArtifactRevision.read(
                materialsDirectory(revision, designDirectory: designDirectory))
        else { return false }
        let liveHasHandoff = live.files.contains { $0.path == "handoff.md" }
        let savedFiles = saved.files.filter { liveHasHandoff || $0.path != "handoff.md" }
        guard savedFiles.map(\.path) == live.files.map(\.path) else { return false }
        let materials = materialsDirectory(revision, designDirectory: designDirectory)
        // A copy normally keeps its file dates, which settles most files without reading
        // them. Where a date differs, the bytes decide.
        return zip(savedFiles, live.files).allSatisfy { savedFile, liveFile in
            if savedFile == liveFile { return true }
            guard savedFile.size == liveFile.size else { return false }
            let savedData = try? Data(contentsOf: materials.appendingPathComponent(savedFile.path))
            let liveData = try? Data(contentsOf: designDirectory.appendingPathComponent(liveFile.path))
            return savedData != nil && savedData == liveData
        }
    }

    package static func revisionDirectory(_ revision: DesignRevision,
                                  designDirectory: URL) -> URL {
        designDirectory
            .appendingPathComponent("revisions", isDirectory: true)
            .appendingPathComponent(revision.id.uuidString, isDirectory: true)
    }

    package static func materialsDirectory(_ revision: DesignRevision,
                                   designDirectory: URL) -> URL {
        revisionDirectory(revision, designDirectory: designDirectory)
            .appendingPathComponent("materials", isDirectory: true)
    }

    package static func previewURL(_ revision: DesignRevision,
                           designDirectory: URL) -> URL {
        revisionDirectory(revision, designDirectory: designDirectory)
            .appendingPathComponent("preview.png")
    }

    package static func saveRevision(_ revision: DesignRevision,
                             from designDirectory: URL,
                             screenshot: Data?,
                             fallbackHandoff: String) throws {
        let files = FileManager.default
        guard files.fileExists(atPath: designDirectory.appendingPathComponent("index.html").path)
        else { throw Failure.noDesign }

        let revisionDirectory = revisionDirectory(revision, designDirectory: designDirectory)
        let materials = materialsDirectory(revision, designDirectory: designDirectory)
        do {
            try files.createDirectory(at: materials, withIntermediateDirectories: true)
            for entry in try files.contentsOfDirectory(
                at: designDirectory,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) where !reservedLiveEntry(entry.lastPathComponent) {
                try files.copyItem(at: entry,
                                   to: materials.appendingPathComponent(entry.lastPathComponent))
            }
            let handoff = materials.appendingPathComponent("handoff.md")
            if !files.fileExists(atPath: handoff.path) {
                try fallbackHandoff.write(to: handoff, atomically: true, encoding: .utf8)
            }
            if let screenshot {
                try screenshot.write(to: previewURL(revision, designDirectory: designDirectory),
                                     options: .atomic)
            }
        } catch let failure as Failure {
            try? files.removeItem(at: revisionDirectory)
            throw failure
        } catch {
            try? files.removeItem(at: revisionDirectory)
            throw Failure.couldNotSave(error.localizedDescription)
        }
    }

    package static func restore(_ revision: DesignRevision, in designDirectory: URL) throws {
        let files = FileManager.default
        let materials = materialsDirectory(revision, designDirectory: designDirectory)
        guard files.fileExists(atPath: materials.path) else { throw Failure.noDesign }
        do {
            for entry in try files.contentsOfDirectory(
                at: designDirectory,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ) where !reservedLiveEntry(entry.lastPathComponent) {
                try files.removeItem(at: entry)
            }
            for entry in try files.contentsOfDirectory(
                at: materials,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ) {
                try files.copyItem(at: entry,
                                   to: designDirectory.appendingPathComponent(entry.lastPathComponent))
            }
        } catch {
            throw Failure.couldNotSave(error.localizedDescription)
        }
    }

    package static func copyReference(_ revision: DesignRevision,
                              from designDirectory: URL,
                              to destination: URL) throws {
        let files = FileManager.default
        let source = materialsDirectory(revision, designDirectory: designDirectory)
        guard files.fileExists(atPath: source.path) else { throw Failure.noDesign }
        let temporary = destination.deletingLastPathComponent()
            .appendingPathComponent("reference-copy-\(UUID().uuidString)", isDirectory: true)
        let backup = destination.deletingLastPathComponent()
            .appendingPathComponent("reference-backup-\(UUID().uuidString)", isDirectory: true)
        do {
            try files.createDirectory(at: destination.deletingLastPathComponent(),
                                      withIntermediateDirectories: true)
            try files.copyItem(at: source, to: temporary)
            let preview = previewURL(revision, designDirectory: designDirectory)
            if files.fileExists(atPath: preview.path) {
                try files.copyItem(at: preview,
                                   to: temporary.appendingPathComponent("preview.png"))
            }
            if files.fileExists(atPath: destination.path) {
                try files.moveItem(at: destination, to: backup)
            }
            try files.moveItem(at: temporary, to: destination)
            try? files.removeItem(at: backup)
        } catch {
            try? files.removeItem(at: temporary)
            if files.fileExists(atPath: backup.path),
               !files.fileExists(atPath: destination.path) {
                try? files.moveItem(at: backup, to: destination)
            }
            throw Failure.couldNotSave(error.localizedDescription)
        }
    }

    private static func reservedLiveEntry(_ name: String) -> Bool {
        name == "revisions" || name == "reference"
    }
}
