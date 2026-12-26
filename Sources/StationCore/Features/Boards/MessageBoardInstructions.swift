import Foundation

// What a session's agent is told about its boards, and what each board tool answers. The
// system prompt goes with every launch, so a session woken many turns later still knows.
package enum MessageBoardInstructions {
    package static func systemPrompt(for boards: [MessageBoard], inSwarm: Bool = false) -> String {
        let list = boards.map { "- \($0.name): \($0.prompt)" }.joined(separator: "\n")
        let swarmRule = inSwarm ? "\n" + """
        - For a job one of these boards covers, wait in its queue instead of claiming the machine with a \
        notice on your swarm's board. The queue is shared with sessions outside your swarm.
        """ : ""
        return """
        Other Code Station sessions run on this machine beside you. A message board is how sessions take turns \
        on something there is only one of, and how they leave notes for each other. Its tools come from the \
        MCP server "\(MessageBoardTools.serverName)". You know about \(counted(boards.count, "board")):

        \(list)

        - board_check shows who is using a board, who is waiting and the pinned notes. Read the notes before \
        you start work a board covers.
        - Before a job a board covers, call board_join with the command you are about to run. If it says it is \
        your turn, run the job, then call board_leave with a few words on how it went as soon as it ends, \
        whether it passed or failed.
        - If board_join says you are waiting, do not run the job and do not poll. Finish anything else you can \
        do, then end your turn. You use nothing while you wait, and Code Station starts your next turn when \
        it is your turn.
        - board_note pins a note that every session on the board sees the next time it checks. Use it for a \
        fact the others need, such as a port you took. It is not a chat. Unpin your own note with \
        board_unpin once it stops being true.
        - A board stops nothing. It only works when every session asks first and says when it is done.\(swarmRule)
        """
    }

    // What a session that started before its boards were turned on is told with its next turn.
    package static func toldLate(_ boards: [MessageBoard]) -> String {
        "The person has turned on message boards for this session since it started.\n\n" + systemPrompt(for: boards)
    }

    package static func takenOut(of board: String) -> String {
        "The person took you out of the queue for \(board). You are no longer waiting for it. "
            + "Call board_join again before you run that job."
    }

    package static func boardDeleted(_ board: String) -> String {
        "The person deleted the message board \(board), so you are no longer waiting for it. "
            + "Nothing takes turns on it any more."
    }

    // The line the transcript keeps where a session was woken for its turn.
    package static func turnLine(_ board: String) -> String {
        "Message board\n\nIt's this session's turn on \(board)."
    }

    package static func wake(_ job: MessageBoard.Job, on board: MessageBoard) -> String {
        """
        It is your turn on \(board.name). You joined the queue to run:

        \(job.command)

        Run it now. Call board_leave with a few words on how it went as soon as it ends.\(notes(of: board))
        """
    }

    package static func joined(_ joined: MessageBoard.Joined, on board: MessageBoard, now: Date) -> String {
        switch joined {
        case .started:
            return "\(board.name) is free, so it is your turn. Run the job now, and call board_leave with a few "
                + "words on how it went as soon as it ends." + notes(of: board)
        case .alreadyRunning(let job):
            return "It is already your turn on \(board.name), for: \(job.command). Call board_leave as soon as it ends."
        case .waiting(let place):
            let ahead = board.paused && board.running.isEmpty
                ? "The person has paused the queue of \(board.name)."
                : board.running.map { running($0, on: board, now: now) }.joined(separator: " ")
            return """
            \(ahead)
            You are \(MessageBoardWords.ordinal(place)) of \(board.waiting.count) in the queue. Do not run the job \
            yet and do not poll. End your turn once you have nothing else to do. Code Station starts your next \
            turn when it is your turn.\(notes(of: board))
            """
        }
    }

    package static func left(_ left: MessageBoard.Left, board: String) -> String {
        switch left {
        case .finished: "Thanks. \(board) is free for the next session."
        case .stoppedWaiting: "You are no longer waiting for \(board)."
        case .notOnBoard: "You were not using \(board) or waiting for it, so nothing changed."
        }
    }

    // The whole state of one board, as board_check reads it out.
    package static func report(of board: MessageBoard, for sessionID: UUID, now: Date) -> String {
        var lines = ["\(board.name) (\(MessageBoardWords.rule(board.jobsAtOnce).lowercased()))"]
        if board.running.isEmpty {
            lines.append(board.paused ? "Nothing is running. The person has paused the queue." : "Free. Nothing is running.")
        } else {
            lines += board.running.map { job in
                job.sessionID == sessionID
                    ? "You are using it, for: \(job.command)"
                    : running(job, on: board, now: now)
            }
            if board.paused { lines.append("The person has paused the queue, so nothing else starts.") }
        }
        if !board.waiting.isEmpty {
            lines.append("Waiting:")
            lines += board.waiting.enumerated().map { index, waiter in
                let who = waiter.sessionID == sessionID ? "You" : "\"\(waiter.by.name)\""
                return "\(index + 1). \(who), for: \(waiter.command)"
            }
        }
        return lines.joined(separator: "\n") + notes(of: board)
    }

    private static func running(_ job: MessageBoard.Job, on board: MessageBoard, now: Date) -> String {
        let elapsed = MessageBoardWords.span(now.timeIntervalSince(job.startedAt))
        let usual = board.usualDuration(of: job.command).map { " and usually takes about \(MessageBoardWords.spanWords($0))" } ?? ""
        return "\(board.name) is in use by \"\(job.by.name)\", running: \(job.command). It has been running for \(elapsed)\(usual)."
    }

    private static func notes(of board: MessageBoard) -> String {
        guard !board.notes.isEmpty else { return "" }
        return "\n\nPinned notes on \(board.name):\n" + board.notes.map { "#\($0.number) \($0.by.name): \($0.text)" }
            .joined(separator: "\n")
    }
}

// The tools every session that knows a board is offered.
package enum MessageBoardTools {
    package static let serverName = "codestation-boards"
    package static let pathPrefix = "/boards/"

    package static var definitions: [[String: Any]] {
        func tool(_ action: MessageBoardToolCall.Action, _ description: String,
                  _ properties: [String: Any] = [:], required: [String] = []) -> [String: Any] {
            ["name": action.rawValue, "description": description,
             "inputSchema": ["type": "object", "properties": properties, "required": required]]
        }
        let string: [String: Any] = ["type": "string"]
        let board: [String: Any] = ["type": "string",
                                    "description": "The board's name. Leave it out when you know only one board."]
        return [
            tool(.check, "See who is using a message board, who is waiting and its pinned notes. With no board named it shows every board you know.",
                 ["board": board]),
            tool(.join, "Ask for your turn on a message board before a job it covers. It answers at once: either it is your turn, or you are waiting and Code Station starts your next turn when your place comes up.",
                 ["board": board,
                  "command": ["type": "string", "description": "The command you are about to run, as you would type it."]],
                 required: ["command"]),
            tool(.leave, "Say your job on a message board is over, so the next session can start. Also takes you out of the queue if you were still waiting.",
                 ["board": board,
                  "result": ["type": "string", "description": "A few words on how it went, such as \"96 tests passed\"."],
                  "failed": ["type": "boolean", "description": "Set when the job failed."]]),
            tool(.note, "Pin a note on a message board. Every session on the board sees it the next time it checks. It interrupts nobody.",
                 ["board": board, "text": string], required: ["text"]),
            tool(.unpin, "Unpin one of your own notes by its number, once it stops being true.",
                 ["board": board, "number": ["type": "integer"]], required: ["number"]),
        ]
    }
}

// A call an agent made to a message board, read back from the transcript so the call row
// can say what it did. Claude Code names an MCP tool "mcp__<server>__<tool>" and sends
// its input. Codex, Copilot and Kiro name it "MCP" with "<server>.<tool>" as the input.
// OpenCode names it "<server>_<tool>" and sends its input.
package struct MessageBoardToolCall: Equatable, Sendable {
    package enum Action: String, CaseIterable, Sendable {
        case check = "board_check"
        case join = "board_join"
        case leave = "board_leave"
        case note = "board_note"
        case unpin = "board_unpin"
    }

    package static let verb = "Board"

    package let action: Action
    package var board: String?
    package var subject: String?

    package init?(tool: ToolUse) {
        let server = MessageBoardTools.serverName
        let name: String
        var input: [String: Any] = [:]
        if tool.name.hasPrefix("mcp__\(server)__") {
            name = String(tool.name.dropFirst("mcp__\(server)__".count))
            input = (try? JSONSerialization.jsonObject(with: Data(tool.input.utf8))) as? [String: Any] ?? [:]
        } else if tool.name.hasPrefix("\(server)_") {
            name = String(tool.name.dropFirst(server.count + 1))
            input = (try? JSONSerialization.jsonObject(with: Data(tool.input.utf8))) as? [String: Any] ?? [:]
        } else if tool.name == "MCP", tool.input.hasPrefix("\(server).") {
            name = String(tool.input.dropFirst(server.count + 1))
        } else {
            return nil
        }
        guard let action = Action(rawValue: name) else { return nil }
        self.action = action
        board = (input["board"] as? String).flatMap { $0.isBlank ? nil : $0.trimmed }
        func firstLine(_ key: String) -> String? {
            (input[key] as? String)?.trimmed.split(separator: "\n").first.map(String.init)
        }
        switch action {
        case .check: subject = nil
        case .join: subject = firstLine("command")
        case .leave: subject = firstLine("result")
        case .note: subject = firstLine("text")
        case .unpin: subject = (input["number"] as? Int).map { "#\($0)" } ?? (input["number"] as? String).map { "#" + $0 }
        }
    }

    // What the call did, as the row beside the verb reads: "Check This Mac", "Join the
    // queue, ./mvnw verify".
    package var argument: String {
        let lead = switch action {
        case .check: "Check " + (board ?? "the boards")
        case .join: "Join the queue"
        case .leave: "Done"
        case .note: "Pin a note"
        case .unpin: "Unpin a note"
        }
        return [lead, subject].compactMap { $0 }.joined(separator: ", ")
    }
}
