import Foundation

// What a client watching a session is sent: the header strip, the messages, the queue and
// the open question, and the patches that move them along. The phone reads these as JSON and
// another Mac decodes them, so a change to any type here is a change every client has to
// understand.

struct RemoteHeader: Codable, Equatable {
    let title: String
    let project: String
    let agent: String
    let branch: String?
    let state: String
    // What the elapsed time on the strip counts from: the start of the turn while one is
    // running, and the last thing that happened otherwise.
    let since: Date
    let failure: String?
    let isBusy: Bool
    let added: Int
    let removed: Int
    let context: Double?
    let queuedPrompts: Int
    let hasEarlierMessages: Bool
}

// Only the parts that moved. An absent field means the client should keep what it has, which
// is why a cleared permission needs a flag of its own rather than a missing one.
struct RemoteUpdate: Codable {
    var type = "update"
    var version = 1
    var header: RemoteHeader?
    var order: [String]?
    var changed: [RemoteChange]?
    var queued: [RemoteQueuedPrompt]?
    var permission: RemotePermission?
    var permissionCleared: Bool?

    var isEmpty: Bool {
        header == nil && order == nil && changed == nil && queued == nil
            && permission == nil && permissionCleared == nil
    }
}

struct RemoteQueuedPrompt: Codable, Equatable {
    let id: String
    let text: String
    let attachments: [String]

    init(_ prompt: SessionRunner.QueuedPrompt) {
        id = prompt.id.uuidString
        text = prompt.text
        attachments = prompt.attachments.map(\.name)
    }
}

// A "full" change replaces the message outright. A "patch" carries only the fields it names:
// text to add to the end, and the tools whose contents moved.
struct RemoteChange: Codable, Equatable {
    let kind: String
    let id: String
    var role: String?
    var date: Date?
    var text: String?
    var textAppend: String?
    var attachments: [String]?
    var blocks: [RemoteBlock]?
    var tools: [RemoteTool]?

    static func full(_ message: RemoteMessage) -> RemoteChange {
        RemoteChange(kind: "full", id: message.id, role: message.role, date: message.date,
                     text: message.text, attachments: message.attachments,
                     blocks: message.blocks)
    }

    static func patch(id: String, textAppend: String?, tools: [RemoteTool]?) -> RemoteChange {
        RemoteChange(kind: "patch", id: id, textAppend: textAppend, tools: tools)
    }
}

struct RemoteMessage: Codable {
    let id: String
    let role: String
    var text: String
    let date: Date
    let attachments: [String]
    var blocks: [RemoteBlock]

    var tools: [RemoteTool] { blocks.flatMap { $0.tools ?? [] } }

    // Prose is already covered by the text digest. This only records the layout around
    // it, so an answer can still stream as small append patches while its last prose block
    // grows.
    var structureDigest: Int {
        var hasher = Hasher()
        for block in blocks {
            hasher.combine(block.kind)
            if block.kind == "thinking" { hasher.combine(block.text) }
            if block.kind == "tools" { block.tools?.forEach { hasher.combine($0.id) } }
        }
        return hasher.finalize()
    }

    init(id: String, role: String, text: String, date: Date, attachments: [String],
         blocks: [RemoteBlock]) {
        self.id = id
        self.role = role
        self.text = text
        self.date = date
        self.attachments = attachments
        self.blocks = blocks
    }

    init(_ message: ChatMessage, projectPath: String = "") {
        id = message.id.uuidString
        role = message.role.rawValue
        text = message.text
        date = message.date
        attachments = (message.attachments ?? []).map { URL(fileURLWithPath: $0).lastPathComponent }
        blocks = message.blocks.map { RemoteBlock($0, projectPath: projectPath) }
    }
}

// The Mac has already rebuilt the separate text, thought and tool streams in their true
// order. Sending that result keeps every client on the same ordering rules, including Unicode
// text offsets and calls made by child agents.
struct RemoteBlock: Codable, Equatable {
    let kind: String
    var text: String?
    var tools: [RemoteTool]?

    init(kind: String, text: String?, tools: [RemoteTool]?) {
        self.kind = kind
        self.text = text
        self.tools = tools
    }

    init(_ block: MessageBlock, projectPath: String) {
        switch block {
        case .prose(_, let text, _):
            kind = "prose"
            self.text = text
            tools = nil
        case .thinking(_, let text, _):
            kind = "thinking"
            self.text = text
            tools = nil
        case .tools(_, let nodes):
            kind = "tools"
            text = nil
            tools = nodes
                .flatMap(Self.flatten)
                .sorted { $0.order < $1.order }
                .map { RemoteTool($0.tool, projectPath: projectPath) }
        }
    }

    private static func flatten(_ node: ToolNode) -> [ToolNode] {
        [node] + node.children.flatMap(flatten)
    }
}

struct RemoteTool: Codable, Equatable {
    let id: String
    let name: String
    // The one argument the row is about, read the way the desktop spine reads it, so a
    // call names itself the same on both screens.
    let argument: String
    let added: Int?
    let input: String
    let result: String?
    let isError: Bool
    let isRunning: Bool

    var digest: Int {
        var hasher = Hasher()
        hasher.combine(name)
        hasher.combine(input)
        hasher.combine(result)
        hasher.combine(isError)
        hasher.combine(isRunning)
        return hasher.finalize()
    }

    init(_ tool: ToolUse, projectPath: String = "") {
        let presentation = ToolPresentation(tool: tool, projectPath: projectPath)
        id = tool.id
        name = tool.name
        argument = presentation.argument
        added = presentation.added
        input = tool.input
        result = tool.result
        isError = tool.isError
        isRunning = tool.isRunning
    }
}

struct RemotePermission: Codable, Equatable {
    struct Question: Codable, Equatable {
        struct Option: Codable, Equatable {
            let label: String
            let description: String
        }

        let header: String
        let text: String
        let multiSelect: Bool
        let options: [Option]
    }

    let id: String
    // Which of the two asks this is, since the sheet names itself after it.
    let kind: String
    let toolName: String
    let title: String
    let lead: String
    let subject: String
    let detail: String
    // The branch the call would run on, or the project when the session has no worktree.
    let runsIn: String
    let alwaysTitle: String?
    let questions: [Question]

    init(_ request: PermissionRequest, runsIn: String) {
        id = request.id
        kind = request.isQuestion ? "question" : "permission"
        toolName = request.toolName
        title = request.title
        lead = request.toolName == "Bash"
            ? "The agent wants to run:"
            : "The agent wants to use \(request.title):"
        subject = request.subject
        detail = request.detail
        self.runsIn = runsIn
        alwaysTitle = request.alwaysTitle
        questions = request.questions.map {
            Question(header: $0.header, text: $0.text, multiSelect: $0.multiSelect,
                     options: $0.options.map {
                         Question.Option(label: $0.label, description: $0.description)
                     })
        }
    }
}
