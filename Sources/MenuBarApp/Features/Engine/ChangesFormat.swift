import Foundation

// What a client is sent when it asks what a session has changed: the files that differ
// from the last commit in the folder the agent works in, and then one file's diff at a
// time. A client only gets these by asking, so the phone, which never asks, never sees
// them.

struct RemoteChanges: Codable, Equatable {
    var type = "changes"
    let sessionID: String
    let branch: String?
    let files: [RemoteChangedFile]
    // Set instead of files when the folder cannot be read as a repository.
    let note: String?
}

struct RemoteChangedFile: Codable, Equatable {
    let path: String
    let originalPath: String?
    // The one letter the Changes list shows, such as M or U.
    let status: String
    let added: Int?
    let removed: Int?
    let isBinary: Bool

    init(_ change: GitChange) {
        path = change.path
        originalPath = change.originalPath
        status = change.kind.letter
        added = change.added
        removed = change.removed
        isBinary = change.isBinary
    }
}

struct RemoteDiff: Codable, Equatable {
    var type = "diff"
    let sessionID: String
    let path: String
    let lines: [RemoteDiffLine]
    let truncated: Bool
    let note: String?
}

// One row of a diff, as the Mac's own diff reader made it. A gap row only carries its
// words: opening the hidden lines needs the other Mac's checkout.
struct RemoteDiffLine: Codable, Equatable {
    let kind: String
    let text: String

    init(kind: String, text: String) {
        self.kind = kind
        self.text = text
    }

    init(_ line: DiffLine) {
        kind = switch line.kind {
        case .addition: "addition"
        case .deletion: "deletion"
        case .hunk: "hunk"
        case .context: "context"
        case .meta: "meta"
        case .section: "section"
        case .gap: "gap"
        }
        text = line.text
    }

    func line(id: Int) -> DiffLine {
        let kind: DiffLine.Kind = switch self.kind {
        case "addition": .addition
        case "deletion": .deletion
        case "hunk": .hunk
        case "meta": .meta
        case "section": .section
        case "gap": .gap
        default: .context
        }
        return DiffLine(id: id, kind: kind, text: text)
    }
}
