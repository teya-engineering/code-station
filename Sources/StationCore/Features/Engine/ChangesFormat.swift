import Foundation

// What a client is sent when it asks what a session has changed: the files that differ
// from the last commit in the folder the agent works in, and then one file's diff at a
// time. A client only gets these by asking, so the phone, which never asks, never sees
// them.

package struct RemoteChanges: Codable, Equatable {
    package var type = "changes"
    package let sessionID: String
    package let branch: String?
    package let files: [RemoteChangedFile]
    // Set instead of files when the folder cannot be read as a repository.
    package let note: String?

    package init(type: String = "changes", sessionID: String, branch: String?, files: [RemoteChangedFile], note: String?) {
        self.type = type
        self.sessionID = sessionID
        self.branch = branch
        self.files = files
        self.note = note
    }
}

package struct RemoteChangedFile: Codable, Equatable {
    package let path: String
    package let originalPath: String?
    // The one letter the Changes list shows, such as M or U.
    package let status: String
    package let added: Int?
    package let removed: Int?
    package let isBinary: Bool

    package init(_ change: GitChange) {
        path = change.path
        originalPath = change.originalPath
        status = change.kind.letter
        added = change.added
        removed = change.removed
        isBinary = change.isBinary
    }
}

package struct RemoteDiff: Codable, Equatable {
    package var type = "diff"
    package let sessionID: String
    package let path: String
    package let lines: [RemoteDiffLine]
    package let truncated: Bool
    package let note: String?

    package init(type: String = "diff", sessionID: String, path: String, lines: [RemoteDiffLine], truncated: Bool, note: String?) {
        self.type = type
        self.sessionID = sessionID
        self.path = path
        self.lines = lines
        self.truncated = truncated
        self.note = note
    }
}

// One row of a diff, as the Mac's own diff reader made it. A gap row only carries its
// words: opening the hidden lines needs the other machine's checkout.
package struct RemoteDiffLine: Codable, Equatable {
    package let kind: String
    package let text: String

    package init(kind: String, text: String) {
        self.kind = kind
        self.text = text
    }

    package init(_ line: DiffLine) {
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

    package func line(id: Int) -> DiffLine {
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
