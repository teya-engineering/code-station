import Foundation

// The wire format between the Mac and its clients: what a phone or another machine is sent, and
// the commands it sends back. A change to any type here is a change every client has to
// understand, which is why they are kept apart from the code that fills them in.

// What the phone asks for. The type names the command and says which of the other
// fields matter; a command the Mac does not know fails to decode rather than being
// guessed at.
package struct RemoteCommand: Codable, Equatable {
    package enum Kind: String, Codable {
        case authenticate, openSession, closeSession, createSession, resync
        case sendPrompt, stopTurn, answerPermission, openConversation, startDesign, implementDesign
        case readChanges, readDiff, readFolder, readFile
        case openTerminal, terminalInput, resizeTerminal, closeTerminal
    }

    package enum Answer: String, Codable {
        case allowOnce, allowAlways, deny, answers
    }

    package enum Conversation: String, Codable { case main, design }

    // A file picked or pasted on the phone. The browser cannot hand over a path, so the
    // bytes travel inside the command as base64 and are written to disk on the Mac.
    package struct Upload: Codable, Equatable {
        package let name: String
        package let data: String
    }

    package var conversation: Conversation?
    package let type: Kind
    package var version: Int?
    package var secret: String?
    package var prompt: String?
    package var attachments: [Upload]?
    package var requestID: String?
    package var answer: Answer?
    package var answers: [String: String]?
    package var sessionID: String?
    package var projectID: String?
    // A new session in a workspace names the workspace here instead of a project.
    package var workspaceID: String?
    package var worktree: Bool?
    // What a new session is for. A plain chat when left out.
    package var mode: SessionMode?
    // The file or folder asked for. A diff names it as the list of changes did; a folder or
    // file names it relative to the session's folder.
    package var path: String?
    // Keys typed into a shell, as base64, since they can be any bytes.
    package var data: String?
    // A shell's size in characters.
    package var columns: Int?
    package var rows: Int?

    package init(conversation: Conversation? = nil, type: Kind, version: Int? = nil, secret: String? = nil, prompt: String? = nil, attachments: [Upload]? = nil, requestID: String? = nil, answer: Answer? = nil, answers: [String: String]? = nil, sessionID: String? = nil, projectID: String? = nil, workspaceID: String? = nil, worktree: Bool? = nil, mode: SessionMode? = nil, path: String? = nil, data: String? = nil, columns: Int? = nil, rows: Int? = nil) {
        self.conversation = conversation
        self.type = type
        self.version = version
        self.secret = secret
        self.prompt = prompt
        self.attachments = attachments
        self.requestID = requestID
        self.answer = answer
        self.answers = answers
        self.sessionID = sessionID
        self.projectID = projectID
        self.workspaceID = workspaceID
        self.worktree = worktree
        self.mode = mode
        self.path = path
        self.data = data
        self.columns = columns
        self.rows = rows
    }
}

// The list a phone opens on. It is compared with the last one sent before it goes out, so
// a phone sitting on the list costs nothing until something in it moves.
package struct RemoteDirectory: Codable, Equatable {
    package var type = "directory"
    package var version = 1
    // The name the person gave the machine the sessions run on, so a phone can say which
    // Mac it is reading. Optional so a Mac on an older version can still be read.
    package var host: String?
    package let projects: [RemoteProject]

    package init(type: String = "directory", version: Int = 1, host: String? = nil, projects: [RemoteProject]) {
        self.type = type
        self.version = version
        self.host = host
        self.projects = projects
    }
}

// A place sessions run in: a project, or a workspace that groups several. Workspaces sit in
// the same list so a client can show and start sessions in either the same way.
package struct RemoteProject: Codable, Equatable {
    package enum Kind: String, Codable { case project, workspace }

    package let id: String
    // Optional so a Mac on an older version, which sends only projects, can still be read.
    package var kind: Kind?
    package let name: String
    package let path: String
    package let tint: String
    package let tintInk: String
    // Whether a session here can have a checkout of its own, which is the one choice the
    // phone offers when starting one. In a workspace, any Git member is enough.
    package let isGit: Bool
    package let isMissing: Bool
    package let sessions: [RemoteSessionRow]

    package init(id: String, kind: Kind? = .project, name: String, path: String, tint: String, tintInk: String, isGit: Bool, isMissing: Bool, sessions: [RemoteSessionRow]) {
        self.id = id
        self.kind = kind
        self.name = name
        self.path = path
        self.tint = tint
        self.tintInk = tintInk
        self.isGit = isGit
        self.isMissing = isMissing
        self.sessions = sessions
    }
}

package struct RemoteSessionRow: Codable, Equatable {
    package let id: String
    package let title: String
    package let agent: String
    package let workspace: String?
    package let branch: String?
    package let state: String
    package var conversation: RemoteCommand.Conversation = .main
    // Optional so a Mac on an older version, which sends no kind, can still be read.
    package var kind: RemoteSessionKind?
    package let lastActivity: Date
    package let added: Int
    package let removed: Int
    // What the session is waiting on, in full, so a client can answer it from the list
    // without opening the session first.
    package var request: RemotePermission?
    // When the turn now running began, so a list can say how long it has been at work.
    package var since: Date?

    package init(id: String, title: String, agent: String, workspace: String?, branch: String?, state: String, conversation: RemoteCommand.Conversation = .main, kind: RemoteSessionKind? = nil, lastActivity: Date, added: Int, removed: Int, request: RemotePermission? = nil, since: Date? = nil) {
        self.id = id
        self.title = title
        self.agent = agent
        self.workspace = workspace
        self.branch = branch
        self.state = state
        self.conversation = conversation
        self.kind = kind
        self.lastActivity = lastActivity
        self.added = added
        self.removed = removed
        self.request = request
        self.since = since
    }
}

package struct RemoteSnapshot: Codable {
    package var type = "snapshot"
    package var version = 1
    package let sessionID: String
    package var conversation: RemoteCommand.Conversation = .main
    package let header: RemoteHeader
    package let messages: [RemoteMessage]
    package let queued: [RemoteQueuedPrompt]
    package let permission: RemotePermission?

    package init(type: String = "snapshot", version: Int = 1, sessionID: String, conversation: RemoteCommand.Conversation = .main, header: RemoteHeader, messages: [RemoteMessage], queued: [RemoteQueuedPrompt], permission: RemotePermission?) {
        self.type = type
        self.version = version
        self.sessionID = sessionID
        self.conversation = conversation
        self.header = header
        self.messages = messages
        self.queued = queued
        self.permission = permission
    }
}

package struct RemoteError: Codable {
    package var type = "error"
    package let message: String
    package var code: String = "commandFailed"

    package init(type: String = "error", message: String, code: String = "commandFailed") {
        self.type = type
        self.message = message
        self.code = code
    }
}

package struct RemoteDesign: Encodable, Equatable {
    package let type = "design"
    package let sessionID: String
    package let title: String
    package let revision: String
    package let hasConversation: Bool
    // Whether a Design can be started beside this session, as the Mac's Design tab does.
    package let canStartDesign: Bool
    package let build: DesignBuildState?
    package let kind: RemoteSessionKind
    // How the Design's own conversation stands, so a phone reading the main conversation
    // still sees the Design working or waiting on an answer.
    package let designState: DesignActivity?
    // The approved version a build was handed, and the Design session to go back to when
    // the Design is a session of its own rather than a conversation behind this one.
    package let handedOff: String?
    package let designSessionID: String?
    package let screens: [Screen]

    package init(sessionID: String, title: String, revision: String, hasConversation: Bool,
                 canStartDesign: Bool, build: DesignBuildState?, kind: RemoteSessionKind,
                 designState: DesignActivity?, handedOff: String?, designSessionID: String?,
                 screens: [Screen]) {
        self.sessionID = sessionID
        self.title = title
        self.revision = revision
        self.hasConversation = hasConversation
        self.canStartDesign = canStartDesign
        self.build = build
        self.kind = kind
        self.designState = designState
        self.handedOff = handedOff
        self.designSessionID = designSessionID
        self.screens = screens
    }

    package struct Screen: Encodable, Equatable {
        package let id: String
        package let title: String
        package let url: String
        // A fixed-size artboard's own size, so the phone can scale it to fit the way the Mac
        // canvas does. A responsive screen has none and follows the frame instead.
        package let width: Int?
        package let height: Int?

        package init(id: String, title: String, url: String, width: Int? = nil, height: Int? = nil) {
            self.id = id
            self.title = title
            self.url = url
            self.width = width
            self.height = height
        }
    }
}

// What a Design's build step offers: the first implementation, sending a changed Design to
// the build there is, or nothing while the build already has the latest.
package enum DesignBuildState: String, Encodable, Equatable {
    case implement, update, current
}

package enum DesignActivity: String, Encodable, Equatable {
    case working, needsYou
}

// What a session is for, as the Mac names its tab: a chat, a Design, or the build of one.
package enum RemoteSessionKind: String, Codable, Equatable {
    case chat, design, build

    package init(_ session: ChatSession) {
        self = session.isActivelyDesigning ? .design : session.isImplementingDesign ? .build : .chat
    }
}
