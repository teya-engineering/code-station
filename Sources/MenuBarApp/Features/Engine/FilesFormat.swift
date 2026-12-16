import Foundation

// What a client is sent when it browses a session's folder: one folder's entries at a
// time, and one file when it is opened. Paths are written relative to the session's
// folder, so a client never learns or names anything outside it.

struct RemoteFolder: Codable, Equatable {
    var type = "folder"
    let sessionID: String
    // Empty for the session's folder itself.
    let path: String
    let entries: [RemoteFileEntry]
    // Set instead of entries when the folder cannot be read.
    let note: String?
}

struct RemoteFileEntry: Codable, Equatable {
    let name: String
    let isDirectory: Bool
    let isLink: Bool
    let size: Int64

    init(name: String, isDirectory: Bool, isLink: Bool, size: Int64) {
        self.name = name
        self.isDirectory = isDirectory
        self.isLink = isLink
        self.size = size
    }

    init(_ node: FileNode) {
        name = node.name
        isDirectory = node.isDirectory
        isLink = node.isLink
        size = node.size
    }
}

struct RemoteFile: Codable, Equatable {
    var type = "file"
    let sessionID: String
    let path: String
    let size: Int64
    let text: String?
    // A picture's bytes as base64, since the message is JSON.
    let image: String?
    // Says why there is neither text nor a picture.
    let note: String?
}
