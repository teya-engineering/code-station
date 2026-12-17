#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import Foundation
import Observation

// Both sides matter: reading a small commit must not tick off a larger branch diff.
package struct ViewedChange: Codable, Equatable, Sendable {
    package struct Version: Codable, Equatable, Sendable {
        package var mode: String
        package var blob: String

        package init(mode: String, blob: String) {
            self.mode = mode
            self.blob = mode == "000000" ? FileVersion.deleted : blob
        }

        package static let absent = Version(mode: "000000", blob: FileVersion.deleted)
    }

    package var before: Version
    package var after: Version
    package var originalPath: String?

    package func hasSameBase(as other: ViewedChange) -> Bool {
        before == other.before && originalPath == other.originalPath
    }
}

package enum ViewedState: Equatable {
    case notViewed
    case viewed
    // An earlier version was ticked off, at this time, and the agent has changed it since.
    case edited(since: Date)

    package var isViewed: Bool { self == .viewed }

    package var isEdited: Bool {
        if case .edited = self { return true }
        return false
    }

    // What a screen reader says after the file's name.
    package var spoken: String {
        switch self {
        case .notViewed: "Not viewed"
        case .viewed: "Viewed"
        case .edited: "Edited since you viewed it"
        }
    }
}

package enum FileVersion {
    // A deleted file has no content, and stays the same deletion until it comes back.
    package static let deleted = "deleted"

    package static func entry(at url: URL) -> ViewedChange.Version? {
        let attributes: [FileAttributeKey: Any]
        do {
            attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        } catch let error as NSError {
            return error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoSuchFileError ? .absent : nil
        }
        if attributes[.type] as? FileAttributeType == .typeSymbolicLink {
            guard let target = try? FileManager.default.destinationOfSymbolicLink(atPath: url.path) else { return nil }
            return .init(mode: "120000", blob: blobID(Data(target.utf8)))
        }
        guard attributes[.type] as? FileAttributeType == .typeRegular else { return nil }
        let permissions = (attributes[.posixPermissions] as? NSNumber)?.intValue ?? 0
        let mode = permissions & 0o111 == 0 ? "100644" : "100755"
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        return .init(mode: mode, blob: blobID(data))
    }

    // Git's own id for the content, so a version seen on disk is the same version as the
    // blob a later commit stores, and a file committed as it was read is still read.
    package static func blobID(_ data: Data) -> String {
        var hasher = Insecure.SHA1()
        hasher.update(data: Data("blob \(data.count)\0".utf8))
        hasher.update(data: data)
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    // The text of a version read from disk now, for finding the lines added after it was
    // viewed. Nil for anything that is not plain text or is too big to keep.
    package static func text(at path: String, root: String) async -> (version: String, text: String)? {
        let url = URL(fileURLWithPath: root).appendingPathComponent(path)
        return await Git.offMain(lane: .interactive) {
            guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
                  data.count <= ViewedFileStore.textLimit,
                  let text = String(data: data, encoding: .utf8) else { return nil }
            return (blobID(data), text)
        }
    }
}

package enum ViewedLines {
    // Past this many lines the comparison is skipped rather than made to wait on.
    package static let limit = 40_000

    // The lines of the current text, numbered from 1, that were not in the text viewed.
    package static func added(since viewed: String, in current: String) -> Set<Int> {
        let before = viewed.components(separatedBy: "\n")
        let after = current.components(separatedBy: "\n")
        guard before.count + after.count <= limit else { return [] }
        var added = Set<Int>()
        for change in after.difference(from: before) {
            if case .insert(let offset, _, _) = change { added.insert(offset + 1) }
        }
        return added
    }

    // The lines of the version the diff compares with that the text viewed still held and
    // the current text has lost, numbered as the diff numbers its removed lines. A line
    // already gone when the file was viewed was read as removed, so it is left out.
    package static func removed(since viewed: String, in current: String, base: String) -> Set<Int> {
        let original = base.components(separatedBy: "\n")
        let before = viewed.components(separatedBy: "\n")
        let after = current.components(separatedBy: "\n")
        guard original.count + before.count <= limit, original.count + after.count <= limit else { return [] }
        return removals(after.difference(from: original)).subtracting(removals(before.difference(from: original)))
    }

    private static func removals(_ difference: CollectionDifference<String>) -> Set<Int> {
        var removed = Set<Int>()
        for change in difference {
            if case .remove(let offset, _, _) = change { removed.insert(offset + 1) }
        }
        return removed
    }

    // The keys of the diff's lines that changed after the version viewed: added lines by
    // their new number, removed ones by their old. That is how the diff views name a line.
    package static func freshKeys(added: Set<Int>, removed: Set<Int> = [], in lines: [DiffLine]) -> Set<String> {
        guard !added.isEmpty || !removed.isEmpty else { return [] }
        let kinds = Dictionary(lines.map { ($0.id, $0.kind) }, uniquingKeysWith: { first, _ in first })
        return Set(NumberedDiffLine.lines(lines)
            .filter { line in
                switch (line.side, kinds[line.id]) {
                case (.new, .addition): added.contains(line.number)
                case (.old, .deletion): removed.contains(line.number)
                default: false
                }
            }
            .map { DiffComments.key($0.anchor) })
    }
}

package struct ViewedMark: Codable, Equatable, Sendable {
    package var version: String
    package var at: Date
    // Older marks did not record the comparison, so they cannot prove a diff was read.
    package var change: ViewedChange? = nil
}

// The file Changes opens on when it is entered. A file asked for comes first. Otherwise
// the review picks up where it stands: the file left open while it is still to be read,
// else the first one not viewed yet. With every file viewed, the one left open stays.
package enum OpeningFile {
    package static func pick(in files: [GitChange], requested: String?, open: String?,
                     isViewed: (GitChange) -> Bool) -> GitChange? {
        if let requested, let file = files.first(where: { $0.id == requested }) { return file }
        let left = open.flatMap { id in files.first { $0.id == id } }
        if let left, !isViewed(left) { return left }
        return files.first { !isViewed($0) } ?? left ?? files.first
    }
}

// How far through the changed files the reviewer is, for the progress ring and the
// line in the turn's footer.
package struct ViewedTally: Equatable {
    package var viewed: Int
    package var total: Int
    // The files of one commit, which the footer says so it is not read as the whole change.
    package var inCommit = false

    package init(viewed: Int, total: Int, inCommit: Bool = false) {
        self.viewed = viewed
        self.total = total
        self.inCommit = inCommit
    }

    package var left: Int { total - viewed }
    package var isDone: Bool { total > 0 && viewed == total }
    package var label: String { isDone ? "All \(total) viewed" : "\(viewed) of \(total) viewed" }
    package var footnote: String {
        let place = inCommit ? " in this commit" : ""
        return left == 0 ? "All \(counted(total, "file"))\(place) viewed" : "\(counted(left, "file"))\(place) not viewed yet"
    }
}

// Every session's viewed files. Kept on disk with the review, so a file ticked off before
// quitting is still ticked off after. The text of each version viewed is kept beside it,
// so the lines the agent adds later can be picked out.
@MainActor
@Observable
package final class ViewedFileStore {
    // A file whose text is bigger than this is still ticked off, but its new lines are not
    // picked out, so a generated file cannot fill the disk.
    package nonisolated static let textLimit = 1 << 20
    // The versions remembered for one file. A file read in a few commits and then on disk
    // keeps each of them, so reading an old commit does not untick the newest.
    package static let keptVersions = 8

    package private(set) var loadError: String?
    package private(set) var saveError: String?
    // Session, then file (git root, a slash and the path), then the versions ticked off,
    // oldest first.
    private var marks: [UUID: [String: [ViewedMark]]] = [:]
    @ObservationIgnored private let url: URL?
    @ObservationIgnored private let textsURL: URL?
    @ObservationIgnored private let files: PersistentFileClient
    @ObservationIgnored private var texts: [String: String] = [:]
    @ObservationIgnored private var saver: DebouncedSaver?

    package init(url: URL?, files: PersistentFileClient = .live) {
        self.url = url
        self.files = files
        textsURL = url.map { $0.deletingPathExtension().appendingPathExtension("texts") }
        if let url {
            do {
                if let data = try files.readIfPresent(url) {
                    marks = try PersistentFile.makeDecoder().decode([UUID: [String: [ViewedMark]]].self, from: data)
                }
            } catch let error as DecodingError {
                loadError = PersistentFile.decodeMessage(for: url, error: error)
            } catch {
                loadError = PersistentFile.loadMessage(for: url, error: error)
            }
        }
        saver = DebouncedSaver { [weak self] in self?.save() }
    }

    // The same key the file's comments are kept under: its git root, a slash and the path.
    package static func key(root: String, path: String) -> String { root + "/" + path }

    package func state(_ key: String, change: ViewedChange?, in session: UUID) -> ViewedState {
        guard let change, let list = marks[session]?[key],
              let last = list.last(where: { $0.change?.hasSameBase(as: change) == true }) else { return .notViewed }
        return list.contains { $0.change == change } ? .viewed : .edited(since: last.at)
    }

    package func latest(_ key: String, change: ViewedChange, in session: UUID) -> ViewedMark? {
        marks[session]?[key]?.last { $0.change?.hasSameBase(as: change) == true }
    }

    package func hasMarks(_ session: UUID) -> Bool { !(marks[session]?.isEmpty ?? true) }

    // Every tick in a session, to put back if clearing them was a slip.
    package func marks(in session: UUID) -> [String: [ViewedMark]] { marks[session] ?? [:] }

    package struct Checkpoint {
        package var marks: [String: [ViewedMark]]
        package var texts: [String: String]

        package init(marks: [String: [ViewedMark]], texts: [String: String]) {
            self.marks = marks
            self.texts = texts
        }
    }

    package func checkpoint(in session: UUID) -> Checkpoint {
        let saved = marks(in: session)
        let versions = Set(saved.values.flatMap { $0.map(\.version) })
        return Checkpoint(marks: saved, texts: Dictionary(uniqueKeysWithValues: versions.compactMap { version in
            text(of: version).map { (version, $0) }
        }))
    }

    package func restore(_ checkpoint: Checkpoint, in session: UUID) {
        marks[session] = checkpoint.marks.isEmpty ? nil : checkpoint.marks
        for (version, text) in checkpoint.texts { keepText(text, for: version) }
        changed()
    }

    package func mark(_ key: String, change: ViewedChange, text: String? = nil, in session: UUID, at date: Date = Date()) {
        var list = marks[session]?[key] ?? []
        let version = change.after.blob
        list.removeAll { $0.change == change }
        list.append(ViewedMark(version: version, at: date, change: change))
        if list.count > Self.keptVersions { list.removeFirst(list.count - Self.keptVersions) }
        marks[session, default: [:]][key] = list
        if let text, text.utf8.count <= Self.textLimit { keepText(text, for: version) }
        changed()
    }

    package func unmark(_ key: String, change: ViewedChange, in session: UUID) {
        guard var list = marks[session]?[key] else { return }
        list.removeAll { $0.change == change }
        marks[session]?[key] = list.isEmpty ? nil : list
        if marks[session]?.isEmpty == true { marks[session] = nil }
        changed()
    }

    package func clear(_ session: UUID) {
        guard marks[session] != nil else { return }
        marks[session] = nil
        changed()
    }

    // The session is gone, so are its ticks.
    package func remove(_ session: UUID) { clear(session) }

    // The text of a version viewed, if it was kept.
    package func text(of version: String) -> String? {
        if let text = texts[version] { return text }
        guard let location = textLocation(version),
              let data = try? files.readIfPresent(location),
              let text = String(data: data, encoding: .utf8) else { return nil }
        texts[version] = text
        return text
    }

    @discardableResult
    package func flush() -> Bool {
        if saver?.isPending == true { saver?.flush() }
        else if saveError != nil { save() }
        return loadError == nil && saveError == nil
    }

    private func textLocation(_ version: String) -> URL? {
        // Only a blob id names a file; anything else is not a name to put on disk.
        guard version.count == 40, version.allSatisfy(\.isHexDigit) else { return nil }
        return textsURL?.appendingPathComponent(version)
    }

    // Keeps the text of a version already ticked off. The text is read after the tick, so
    // the click answers at once; one that arrives after the tick was taken back is dropped.
    package func keep(_ text: String, for version: String) {
        let ticked = marks.values.contains { $0.values.contains { $0.contains { $0.version == version } } }
        guard ticked, text.utf8.count <= Self.textLimit else { return }
        keepText(text, for: version)
    }

    private func keepText(_ text: String, for version: String) {
        texts[version] = text
        guard let location = textLocation(version) else { return }
        try? files.write(Data(text.utf8), location)
    }

    private func changed() {
        prune()
        saver?.schedule()
    }

    // Drops the kept texts of versions no session remembers any more.
    private func prune() {
        let kept = Set(marks.values.flatMap { $0.values.flatMap { $0.map(\.version) } })
        for version in texts.keys where !kept.contains(version) {
            texts[version] = nil
            if let location = textLocation(version) { try? files.removeIfPresent(location) }
        }
        guard let textsURL,
              let stored = try? FileManager.default.contentsOfDirectory(atPath: textsURL.path) else { return }
        for name in stored where !kept.contains(name) {
            try? files.removeIfPresent(textsURL.appendingPathComponent(name))
        }
    }

    private func save() {
        guard let url else { return }
        guard loadError == nil else {
            saveError = "Viewed files were not saved because the existing file could not be loaded."
            return
        }
        do {
            if marks.isEmpty { try files.removeIfPresent(url) }
            else { try files.write(PersistentFile.makeEncoder().encode(marks), url) }
            saveError = nil
        } catch {
            saveError = "Viewed files could not be saved: \(error.localizedDescription)"
            SessionLog.note("could not save viewed files: \(error.localizedDescription)")
        }
    }
}
