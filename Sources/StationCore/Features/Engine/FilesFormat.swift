import Foundation

// What a client is sent when it browses a session's folder: one folder's entries at a
// time, and one file when it is opened. Paths are written relative to the session's
// folder, so a client never learns or names anything outside it.

package struct RemoteFolder: Codable, Equatable {
    package var type = "folder"
    package let sessionID: String
    // Empty for the session's folder itself.
    package let path: String
    package let entries: [RemoteFileEntry]
    // Set instead of entries when the folder cannot be read.
    package let note: String?

    package init(type: String = "folder", sessionID: String, path: String, entries: [RemoteFileEntry], note: String?) {
        self.type = type
        self.sessionID = sessionID
        self.path = path
        self.entries = entries
        self.note = note
    }
}

package struct RemoteFileEntry: Codable, Equatable {
    package let name: String
    package let isDirectory: Bool
    package let isLink: Bool
    package let size: Int64

    package init(name: String, isDirectory: Bool, isLink: Bool, size: Int64) {
        self.name = name
        self.isDirectory = isDirectory
        self.isLink = isLink
        self.size = size
    }

    package init(_ node: FileNode) {
        name = node.name
        isDirectory = node.isDirectory
        isLink = node.isLink
        size = node.size
    }
}

package struct RemoteFile: Codable, Equatable {
    package var type = "file"
    package let sessionID: String
    package let path: String
    package let size: Int64
    package let text: String?
    // A picture's bytes as base64, since the message is JSON.
    package let image: String?
    // Says why there is neither text nor a picture.
    package let note: String?

    package init(type: String = "file", sessionID: String, path: String, size: Int64, text: String?, image: String?, note: String?) {
        self.type = type
        self.sessionID = sessionID
        self.path = path
        self.size = size
        self.text = text
        self.image = image
        self.note = note
    }
}
