import Foundation

// The wire format between the Mac and its clients: what a phone or another Mac is sent, and
// the commands it sends back. A change to any type here is a change every client has to
// understand, which is why they are kept apart from the code that fills them in.

// What the phone asks for. The type names the command and says which of the other
// fields matter; a command the Mac does not know fails to decode rather than being
// guessed at.
struct RemoteCommand: Codable, Equatable {
    enum Kind: String, Codable {
        case authenticate, openSession, closeSession, createSession, resync
        case sendPrompt, stopTurn, answerPermission, openConversation
        case readChanges, readDiff, readFolder, readFile
        case openTerminal, terminalInput, resizeTerminal, closeTerminal
    }

    enum Answer: String, Codable {
        case allowOnce, allowAlways, deny, answers
    }

    enum Conversation: String, Codable { case main, design }

    // A file picked or pasted on the phone. The browser cannot hand over a path, so the
    // bytes travel inside the command as base64 and are written to disk on the Mac.
    struct Upload: Codable, Equatable {
        let name: String
        let data: String
    }

    var conversation: Conversation?
    let type: Kind
    var version: Int?
    var secret: String?
    var prompt: String?
    var attachments: [Upload]?
    var requestID: String?
    var answer: Answer?
    var answers: [String: String]?
    var sessionID: String?
    var projectID: String?
    var worktree: Bool?
    // The file or folder asked for. A diff names it as the list of changes did; a folder or
    // file names it relative to the session's folder.
    var path: String?
    // Keys typed into a shell, as base64, since they can be any bytes.
    var data: String?
    // A shell's size in characters.
    var columns: Int?
    var rows: Int?
}

// The list a phone opens on. It is compared with the last one sent before it goes out, so
// a phone sitting on the list costs nothing until something in it moves.
struct RemoteDirectory: Codable, Equatable {
    var type = "directory"
    var version = 1
    let projects: [RemoteProject]
}

struct RemoteProject: Codable, Equatable {
    let id: String
    let name: String
    let path: String
    let tint: String
    let tintInk: String
    // Whether a session here can have a checkout of its own, which is the one choice the
    // phone offers when starting one.
    let isGit: Bool
    let isMissing: Bool
    let sessions: [RemoteSessionRow]
}

struct RemoteSessionRow: Codable, Equatable {
    let id: String
    let title: String
    let agent: String
    let workspace: String?
    let branch: String?
    let state: String
    var conversation: RemoteCommand.Conversation = .main
    let lastActivity: Date
    let added: Int
    let removed: Int
}

struct RemoteSnapshot: Codable {
    var type = "snapshot"
    var version = 1
    let sessionID: String
    var conversation: RemoteCommand.Conversation = .main
    let header: RemoteHeader
    let messages: [RemoteMessage]
    let queued: [RemoteQueuedPrompt]
    let permission: RemotePermission?
}

struct RemoteError: Codable {
    var type = "error"
    let message: String
    var code: String = "commandFailed"
}

struct RemoteDesign: Encodable, Equatable {
    let type = "design"
    let sessionID: String
    let title: String
    let revision: String
    let hasConversation: Bool
    let screens: [Screen]

    struct Screen: Encodable, Equatable {
        let id: String
        let title: String
        let url: String
    }
}
