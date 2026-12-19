import Foundation

package enum MessageRole: String, Codable, Sendable {
    case user, assistant, system, instructions
}

// One call and everything that ran inside it. A turn's calls are stored flat, in the
// order the stream gave them, and this is that list read as what it really is.
package struct ToolNode: Identifiable, Equatable {
    package let tool: ToolUse
    package var children: [ToolNode] = []
    // Where the call sat in the turn's flat list, which is the order it happened in.
    // Kept so the newest call of a whole subtree can be found again once the list has
    // been folded into a tree and the order between branches is gone.
    package var order = 0

    package init(tool: ToolUse, children: [ToolNode] = [], order: Int = 0) {
        self.tool = tool
        self.children = children
        self.order = order
    }

    package var id: String { tool.id }

    // Every call inside this one, however deep.
    package var callCount: Int { children.reduce(children.count) { $0 + $1.callCount } }

    // Every call inside this one that stood up an agent, counted as deep as calls are.
    package var agentCount: Int {
        children.reduce(0) { $0 + ($1.tool.startsAgents ? 1 : 0) + $1.agentCount }
    }

    // Read by the folded block, which has to flag a failure it is otherwise hiding.
    package var hasError: Bool { tool.isError || children.contains(where: \.hasError) }

    // Also read by the folded block, which stays open while there is work to watch. An
    // agent sent to the background hands back its own result at once and keeps going, so
    // its call reporting in is not the end of it: only the CLI's own list of the agents
    // still running says when that is.
    package func isWorking(agents: Set<String>) -> Bool {
        if tool.isRunning { return true }
        if let id = tool.backgroundAgentID, agents.contains(id) { return true }
        return children.contains { $0.isWorking(agents: agents) }
    }

    // The newest call anywhere inside this one: what the agents are doing right now.
    package var newestDescendant: ToolNode? {
        children.flatMap { [$0] + ($0.newestDescendant.map { [$0] } ?? []) }
            .max { $0.order < $1.order }
    }
}

// One stretch of the model's reasoning, kept apart from what it said out loud. The
// offsets record where in the turn it happened, the same way a tool call carries its
// text offset, so the turn can be read back in the order it ran.
package struct ThinkingSegment: Identifiable, Codable, Equatable, Sendable {
    package var id: UUID = UUID()
    package var text: String
    // How much of the turn's text had been written when this arrived.
    package var textOffset = 0
    // How many calls the turn had made when this arrived. Text alone cannot place a
    // thought between two rounds of calls that spoke no words between them.
    package var toolOffset = 0
    // When the thought arrived. Transcripts saved before thoughts were dated have none.
    package var date: Date? = nil

    package init(id: UUID = UUID(), text: String, textOffset: Int = 0, toolOffset: Int = 0, date: Date? = nil) {
        self.id = id
        self.text = text
        self.textOffset = textOffset
        self.toolOffset = toolOffset
        self.date = date
    }
}

// Where a block of the reply's text begins and when it arrived. The text is stored as one
// string, so this is what lets each stretch of it carry its own time.
package struct TextMark: Codable, Equatable, Sendable {
    package var offset: Int
    package var date: Date

    package init(offset: Int, date: Date) {
        self.offset = offset
        self.date = date
    }
}

// A run of the turn laid out in the order it happened: some text Claude wrote, a stretch
// of thinking, or the calls it made at that point. Adjacent calls that started at the
// same point ran as one round, so they stay together and are drawn as a single spine.
package enum MessageBlock: Identifiable {
    case prose(id: Int, text: String, date: Date? = nil)
    case thinking(id: Int, text: String, date: Date? = nil)
    case tools(id: Int, [ToolNode])

    package var id: Int {
        switch self {
        case .prose(let id, _, _), .thinking(let id, _, _), .tools(let id, _): return id
        }
    }
}

// The resume ids as they stood before a prompt ran, written on that prompt's message.
// Claude Code forks a new id on every resumed turn, so an id recorded here keeps
// pointing at the conversation as it was then - which is what makes rewinding to the
// message, or forking a new session from it, possible. Codex and Copilot reuse one
// conversation id for the whole session, so their turns cannot be wound back; the agent
// that ran the turn is recorded to tell them apart.
package struct ConversationCheckpoint: Codable, Equatable, Sendable {
    package var agent: AgentKind
    package var claudeSessionID: String?
    package var codexSessionID: String?
    package var copilotSessionID: String? = nil
    package var kiroSessionID: String? = nil
    package var opencodeSessionID: String? = nil

    package init(agent: AgentKind, claudeSessionID: String? = nil, codexSessionID: String? = nil, copilotSessionID: String? = nil, kiroSessionID: String? = nil, opencodeSessionID: String? = nil) {
        self.agent = agent
        self.claudeSessionID = claudeSessionID
        self.codexSessionID = codexSessionID
        self.copilotSessionID = copilotSessionID
        self.kiroSessionID = kiroSessionID
        self.opencodeSessionID = opencodeSessionID
    }
}

// The one line a swarm leaves in the chat of the session that owns it: where it was
// started, or the result the person handed back. What the swarm says on its board never
// enters that chat.
package struct SwarmLine: Codable, Equatable, Sendable {
    // A handback keeps the name it was first saved under, so older chats still load.
    package enum Kind: String, Codable, Sendable { case started, handedBack = "shared" }

    package var swarm: UUID
    package var name: String
    package var kind: Kind
    // What a handback told the session's agent, so the person reads the same words. Nil
    // for a start, and for a chat saved before handbacks carried a report.
    package var report: String?

    package init(swarm: UUID, name: String, kind: Kind, report: String? = nil) {
        self.swarm = swarm
        self.name = name
        self.kind = kind
        self.report = report
    }
}

package struct ChatMessage: Identifiable, Codable, Equatable, Sendable {
    package var id: UUID = UUID()
    package var role: MessageRole
    package var text: String = ""
    package var tools: [ToolUse] = []
    package var date: Date = Date()
    // Paths of the files sent with a user turn. Optional so conversations written before
    // the app could take attachments still decode.
    package var attachments: [String]?
    // The model's reasoning, in the order it happened. Optional so conversations written
    // before the app kept thinking still decode.
    package var thinking: [ThinkingSegment]?
    // When each block of the text arrived. Replies saved before text was dated have none.
    package var textMarks: [TextMark]?
    // Where the conversation stood when this prompt ran. Only prompts that start a turn
    // carry one; a prompt sent into a turn already running does not mark a point the
    // conversation could go back to.
    package var checkpoint: ConversationCheckpoint?
    // A prompt that was spoken into the composer. Optional so older conversations still
    // decode.
    package var dictated: Bool?
    // A prompt sent into a turn that was already running, rather than starting one.
    // Optional so older conversations still decode.
    package var steered: Bool?
    // Set on a system line that marks a change to the agent, model or effort, so the
    // transcript can draw it as a marker rather than a plain note. The text still says
    // the same thing in words, for copying and find.
    package var marker: SettingsMarker?
    // The prompt that started a swarm with this session as its coordinator. Optional so
    // older conversations still decode.
    package var swarmTask: Bool?
    // The team that was asked for with that prompt, in one line.
    package var swarmTeam: String?
    // The prompt that asked the agent to write a swarm brief from the chat. The chat
    // folds it and the reply into one line. Optional so older conversations still decode.
    package var swarmBrief: Bool?
    // Set on a system line that stands for a swarm in the chat of the session that owns
    // it. The text still says the same thing in words, for copying and find.
    package var swarmLine: SwarmLine?

    package init(id: UUID = UUID(), role: MessageRole, text: String = "", tools: [ToolUse] = [], date: Date = Date(), attachments: [String]? = nil, thinking: [ThinkingSegment]? = nil, textMarks: [TextMark]? = nil, checkpoint: ConversationCheckpoint? = nil, dictated: Bool? = nil, steered: Bool? = nil, marker: SettingsMarker? = nil, swarmTask: Bool? = nil, swarmTeam: String? = nil, swarmLine: SwarmLine? = nil) {
        self.id = id
        self.role = role
        self.text = text
        self.tools = tools
        self.date = date
        self.attachments = attachments
        self.thinking = thinking
        self.textMarks = textMarks
        self.checkpoint = checkpoint
        self.dictated = dictated
        self.steered = steered
        self.marker = marker
        self.swarmTask = swarmTask
        self.swarmTeam = swarmTeam
        self.swarmLine = swarmLine
    }

    package mutating func recordAgentTask(_ record: AgentTaskRecord) {
        var record = record
        let syntheticID = "background:\(record.task.id)"
        let real = tools.firstIndex {
            $0.startsAgents && $0.id != syntheticID
                && ($0.id == record.task.toolUseID || $0.backgroundAgentID == record.task.id)
        }
        if let index = real ?? tools.firstIndex(where: { $0.id == syntheticID }) {
            if real != nil {
                let fields = (try? JSONSerialization.jsonObject(with: Data(tools[index].input.utf8))) as? [String: Any]
                if let name = fields?["name"] as? String, !name.isBlank {
                    record.task.agentName = name
                }
                record.task.toolUseID = tools[index].id
            }
            tools[index].agentTask = record
            if real != nil { tools.removeAll { $0.id == syntheticID } }
        } else {
            let fields = ["name": record.task.agentName ?? "",
                          "description": record.task.description ?? "Background agent"]
            let input = (try? JSONEncoder().encode(fields)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
            tools.append(ToolUse(id: syntheticID, name: "Agent", input: input,
                                 textOffset: text.count, startedAt: record.task.startedAt,
                                 agentTask: record))
        }
    }

    // The message with its text ending at `offset`, for when the rest is shown elsewhere.
    // Calls made after that point stay, drawn after what is left.
    package func cut(at offset: Int) -> ChatMessage {
        var copy = self
        var kept = text.prefix(max(0, offset))
        while kept.last?.isWhitespace == true { kept.removeLast() }
        copy.text = String(kept)
        return copy
    }

    package var isEmpty: Bool {
        text.isBlank
            && tools.isEmpty
            && (attachments?.isEmpty ?? true)
            && (thinking?.isEmpty ?? true)
    }

    // The turn's calls read as a tree: a call an agent made hangs under the call that
    // started that agent. A child whose parent is not in the turn is left at the top
    // level rather than dropped, so a stream that lost an event still shows the work.
    package var toolTree: [ToolNode] {
        let positions = Dictionary(tools.enumerated().map { ($0.element.id, $0.offset) },
                                   uniquingKeysWith: { first, _ in first })
        var childrenOf: [String: [ToolUse]] = [:]
        var roots: [ToolUse] = []
        for tool in tools {
            if let parent = tool.parentID, parent != tool.id, positions[parent] != nil {
                childrenOf[parent, default: []].append(tool)
            } else {
                roots.append(tool)
            }
        }
        // Only a root can be reached from a root, and a call has one parent, so a chain
        // that pointed back at itself would sit outside this walk entirely - it cannot
        // recur forever.
        func node(_ tool: ToolUse) -> ToolNode {
            ToolNode(tool: tool,
                     children: (childrenOf[tool.id] ?? []).map(node),
                     order: positions[tool.id] ?? 0)
        }
        return roots.map(node)
    }

    // The turn put back together in the order it came in. The stream gives text, thinking
    // and calls as separate events and the app stores them apart, so this is what stops a
    // call the model made after speaking from being drawn above what it said.
    package var blocks: [MessageBlock] {
        var blocks: [MessageBlock] = []
        // Where in the text the last block ended. Calls and thoughts arrive in order, so
        // this only ever moves forwards - which is what lets the walk stay linear: the
        // index advances from where it is instead of being measured from the start.
        var cursor = 0
        var cursorIndex = text.startIndex
        let length = text.count
        // When the last call so far finished. Text saved without marks was written after
        // the calls above it, so that is the nearest time it can be given.
        var lastFinished: Date?

        func proseDate(from start: Int, to end: Int) -> Date? {
            if let mark = textMarks?.first(where: { $0.offset >= start && $0.offset < end }) {
                return mark.date
            }
            if let mark = textMarks?.last(where: { $0.offset < start }) { return mark.date }
            return lastFinished ?? date
        }

        func emitProse(upTo offset: Int) {
            let end = min(max(offset, cursor), length)
            guard end > cursor else { return }
            let endIndex = text.index(cursorIndex, offsetBy: end - cursor)
            blocks.append(.prose(id: blocks.count, text: String(text[cursorIndex..<endIndex]),
                                 date: proseDate(from: cursor, to: end)))
            cursor = end
            cursorIndex = endIndex
        }

        // Both lists are already in the order they happened, so this is a plain merge.
        // A thought that arrived before a call goes ahead of it. It also ends the prior
        // round, even when no prose was written between the calls.
        var thoughts = ArraySlice(thinking ?? [])
        func emitThoughts(beforeText textOffset: Int, tool toolOrder: Int) {
            while let thought = thoughts.first,
                  thought.textOffset < textOffset
                    || (thought.textOffset == textOffset && thought.toolOffset <= toolOrder) {
                emitProse(upTo: thought.textOffset)
                blocks.append(.thinking(id: blocks.count, text: thought.text, date: thought.date))
                thoughts.removeFirst()
            }
        }

        // Only the calls the main loop made set the shape of the turn. What ran inside
        // an agent is drawn under the call that started it, wherever that call sits.
        for node in toolTree {
            let textOffset = node.tool.textOffset ?? 0
            emitThoughts(beforeText: textOffset, tool: node.order)
            emitProse(upTo: textOffset)

            // Adjacent calls at the same text offset were one round. A thought or prose
            // block between them keeps separate steps separate.
            if case .tools(let id, var round)? = blocks.last,
               (round.first?.tool.textOffset ?? 0) == textOffset {
                round.append(node)
                blocks[blocks.count - 1] = .tools(id: id, round)
            } else {
                blocks.append(.tools(id: blocks.count, [node]))
            }
            if let finished = node.tool.finishedAt {
                lastFinished = max(lastFinished ?? finished, finished)
            }
        }
        for thought in thoughts {
            emitProse(upTo: thought.textOffset)
            blocks.append(.thinking(id: blocks.count, text: thought.text, date: thought.date))
        }

        if cursor < length {
            blocks.append(.prose(id: blocks.count, text: String(text[cursorIndex...]),
                                 date: proseDate(from: cursor, to: length)))
        }
        return blocks
    }
}
