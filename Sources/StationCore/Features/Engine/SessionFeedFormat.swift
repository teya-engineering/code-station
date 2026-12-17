import Foundation

// What a client watching a session is sent: the header strip, the messages, the queue and
// the open question, and the patches that move them along. The phone reads these as JSON and
// another machine decodes them, so a change to any type here is a change every client has to
// understand.

package struct RemoteHeader: Codable, Equatable {
    package let title: String
    package let project: String
    package let agent: String
    package let branch: String?
    package let state: String
    // What the elapsed time on the strip counts from: the start of the turn while one is
    // running, and the last thing that happened otherwise.
    package let since: Date
    package let failure: String?
    package let isBusy: Bool
    package let added: Int
    package let removed: Int
    package let context: Double?
    package let queuedPrompts: Int
    package let hasEarlierMessages: Bool

    package init(title: String, project: String, agent: String, branch: String?, state: String, since: Date, failure: String?, isBusy: Bool, added: Int, removed: Int, context: Double?, queuedPrompts: Int, hasEarlierMessages: Bool) {
        self.title = title
        self.project = project
        self.agent = agent
        self.branch = branch
        self.state = state
        self.since = since
        self.failure = failure
        self.isBusy = isBusy
        self.added = added
        self.removed = removed
        self.context = context
        self.queuedPrompts = queuedPrompts
        self.hasEarlierMessages = hasEarlierMessages
    }
}

// Only the parts that moved. An absent field means the client should keep what it has, which
// is why a cleared permission needs a flag of its own rather than a missing one.
package struct RemoteUpdate: Codable {
    package var type = "update"
    package var version = 1
    package var header: RemoteHeader?
    package var order: [String]?
    package var changed: [RemoteChange]?
    package var queued: [RemoteQueuedPrompt]?
    package var permission: RemotePermission?
    package var permissionCleared: Bool?

    package init(type: String = "update", version: Int = 1, header: RemoteHeader? = nil, order: [String]? = nil, changed: [RemoteChange]? = nil, queued: [RemoteQueuedPrompt]? = nil, permission: RemotePermission? = nil, permissionCleared: Bool? = nil) {
        self.type = type
        self.version = version
        self.header = header
        self.order = order
        self.changed = changed
        self.queued = queued
        self.permission = permission
        self.permissionCleared = permissionCleared
    }

    package var isEmpty: Bool {
        header == nil && order == nil && changed == nil && queued == nil
            && permission == nil && permissionCleared == nil
    }
}

package struct RemoteQueuedPrompt: Codable, Equatable {
    package let id: String
    package let text: String
    package let attachments: [String]

    package init(_ prompt: SessionRunner.QueuedPrompt) {
        id = prompt.id.uuidString
        text = prompt.text
        attachments = prompt.attachments.map(\.name)
    }
}

// A "full" change replaces the message outright. A "patch" carries only the fields it names:
// text to add to the end, and the tools whose contents moved.
package struct RemoteChange: Codable, Equatable {
    package let kind: String
    package let id: String
    package var role: String?
    package var date: Date?
    package var text: String?
    package var textAppend: String?
    package var attachments: [String]?
    package var blocks: [RemoteBlock]?
    package var tools: [RemoteTool]?

    package init(kind: String, id: String, role: String? = nil, date: Date? = nil, text: String? = nil, textAppend: String? = nil, attachments: [String]? = nil, blocks: [RemoteBlock]? = nil, tools: [RemoteTool]? = nil) {
        self.kind = kind
        self.id = id
        self.role = role
        self.date = date
        self.text = text
        self.textAppend = textAppend
        self.attachments = attachments
        self.blocks = blocks
        self.tools = tools
    }

    package static func full(_ message: RemoteMessage) -> RemoteChange {
        RemoteChange(kind: "full", id: message.id, role: message.role, date: message.date,
                     text: message.text, attachments: message.attachments,
                     blocks: message.blocks)
    }

    package static func patch(id: String, textAppend: String?, tools: [RemoteTool]?) -> RemoteChange {
        RemoteChange(kind: "patch", id: id, textAppend: textAppend, tools: tools)
    }
}

package struct RemoteMessage: Codable {
    package let id: String
    package let role: String
    package var text: String
    package let date: Date
    package let attachments: [String]
    package var blocks: [RemoteBlock]

    package var tools: [RemoteTool] { blocks.flatMap { $0.tools ?? [] } }

    // Prose is already covered by the text digest. This only records the layout around
    // it, so an answer can still stream as small append patches while its last prose block
    // grows.
    package var structureDigest: Int {
        var hasher = Hasher()
        for block in blocks {
            hasher.combine(block.kind)
            if block.kind == "thinking" { hasher.combine(block.text) }
            if block.kind == "tools" { block.tools?.forEach { hasher.combine($0.id) } }
        }
        return hasher.finalize()
    }

    package init(id: String, role: String, text: String, date: Date, attachments: [String],
         blocks: [RemoteBlock]) {
        self.id = id
        self.role = role
        self.text = text
        self.date = date
        self.attachments = attachments
        self.blocks = blocks
    }

    package init(_ message: ChatMessage, projectPath: String = "") {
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
package struct RemoteBlock: Codable, Equatable {
    package let kind: String
    package var text: String?
    package var tools: [RemoteTool]?

    package init(kind: String, text: String?, tools: [RemoteTool]?) {
        self.kind = kind
        self.text = text
        self.tools = tools
    }

    package init(_ block: MessageBlock, projectPath: String) {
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

package struct RemoteTool: Codable, Equatable {
    package let id: String
    package let name: String
    // The one argument the row is about, read the way the desktop spine reads it, so a
    // call names itself the same on both screens.
    package let argument: String
    package let added: Int?
    package let input: String
    package let result: String?
    package let isError: Bool
    package let isRunning: Bool

    package var digest: Int {
        var hasher = Hasher()
        hasher.combine(name)
        hasher.combine(input)
        hasher.combine(result)
        hasher.combine(isError)
        hasher.combine(isRunning)
        return hasher.finalize()
    }

    package init(_ tool: ToolUse, projectPath: String = "") {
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

package struct RemotePermission: Codable, Equatable {
    package struct Question: Codable, Equatable {
        package struct Option: Codable, Equatable {
            package let label: String
            package let description: String

            package init(label: String, description: String) {
                self.label = label
                self.description = description
            }
        }

        package let header: String
        package let text: String
        package let multiSelect: Bool
        package let options: [Option]

        package init(header: String, text: String, multiSelect: Bool, options: [Option]) {
            self.header = header
            self.text = text
            self.multiSelect = multiSelect
            self.options = options
        }
    }

    package let id: String
    // Which of the two asks this is, since the sheet names itself after it.
    package let kind: String
    package let toolName: String
    package let title: String
    package let lead: String
    package let subject: String
    package let detail: String
    // The branch the call would run on, or the project when the session has no worktree.
    package let runsIn: String
    package let alwaysTitle: String?
    package let questions: [Question]

    package init(_ request: PermissionRequest, runsIn: String) {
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
