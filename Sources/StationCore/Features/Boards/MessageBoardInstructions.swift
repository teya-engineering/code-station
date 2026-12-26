import Foundation

// What a session's agent is told about its boards, and what each board tool answers. The
// system prompt goes with every launch, so a session many turns in still knows.
package enum MessageBoardInstructions {
    package static func systemPrompt(for boards: [MessageBoard], inSwarm: Bool = false) -> String {
        let list = boards.map { "- \($0.name): \($0.prompt)" }.joined(separator: "\n")
        let longest = MessageBoard.minutesRange.upperBound
        let swarmRule = inSwarm ? "\n" + """
        - For a job one of these boards covers, post on that board instead of claiming the machine with a \
        notice on your swarm's board. The board is shared with sessions outside your swarm.
        """ : ""
        return """
        Other Code Station sessions run on this machine beside you. A message board is where sessions tell \
        each other what they are doing, so two of them do not run something heavy at the same time. Its tools \
        come from the MCP server "\(MessageBoardTools.serverName)". You know about \(counted(boards.count, "board")):

        \(list)

        - board_read shows the messages on a board. Read it before you start work a board covers.
        - If a message says another session is using what you need, do not start. The message says when it \
        expires. Do other work or wait, for example with sleep, then read the board again. The other session \
        may finish and remove its message sooner.
        - Before a job a board covers, call board_post with what you are about to run and how many minutes \
        the message should stay up: your best guess of how long the job takes, plus a minute or two. The \
        longest is \(longest) minutes. The answer lists the other messages on the board. If another session \
        posted about the same thing just before you, remove your message and wait.
        - Call board_remove as soon as the job ends, whether it passed or failed. If you forget, or your \
        process dies, the message comes down by itself when its time is up.
        - If the job takes longer than you said, call board_post again with the number of your message to \
        give it more time.
        - You can also post a fact the others need, such as a port you took. A board is not a chat.
        - A board stops nothing. It only works when every session reads it first and posts before it starts.\(swarmRule)
        """
    }

    // What a session that started before its boards were turned on is told with its next turn.
    package static func toldLate(_ boards: [MessageBoard]) -> String {
        "The person has turned on message boards for this session since it started.\n\n" + systemPrompt(for: boards)
    }

    package static func posted(_ message: MessageBoard.Message, asked minutes: Int?, on board: MessageBoard,
                               for sessionID: UUID, now: Date) -> String {
        var lines = "Posted message #\(message.number) on \(board.name). \(comesDown(message, asked: minutes, now: now)) "
            + "Remove it with board_remove as soon as it stops being true."
        let others = board.messages.filter { $0.number != message.number }
        if others.isEmpty {
            lines += "\n\nNothing else is on \(board.name)."
        } else {
            lines += "\n\nAlso on \(board.name):\n"
                + others.map { line($0, for: sessionID, now: now) }.joined(separator: "\n")
                + "\n\nIf one of these is about the same thing as yours, it was there first: remove your message and wait."
        }
        return lines
    }

    package static func updated(_ message: MessageBoard.Message, asked minutes: Int?, now: Date) -> String {
        "Message #\(message.number) is updated. \(comesDown(message, asked: minutes, now: now))"
    }

    package static func removed(_ gone: MessageBoard.Gone, from board: String) -> String {
        "Removed message #\(gone.message.number) from \(board)."
    }

    // Everything on one board, as board_read reads it out.
    package static func report(of board: MessageBoard, for sessionID: UUID, now: Date) -> String {
        guard !board.messages.isEmpty else { return "\(board.name)\nNo messages." }
        return ([board.name] + board.messages.map { line($0, for: sessionID, now: now) }).joined(separator: "\n")
    }

    private static func comesDown(_ message: MessageBoard.Message, asked minutes: Int?, now: Date) -> String {
        guard let left = message.timeLeft(now: now) else { return "It stays up until it is removed." }
        let capped = minutes.map { $0 > MessageBoard.minutesRange.upperBound } == true
        return "It comes down by itself in \(MessageBoardWords.spanWords(left))"
            + (capped ? ", which is the longest a message can stay." : ".")
    }

    private static func line(_ message: MessageBoard.Message, for sessionID: UUID, now: Date) -> String {
        let who = message.by.isPerson ? "The person" : message.sessionID == sessionID ? "You" : "\"\(message.by.name)\""
        let posted = MessageBoardWords.ago(now.timeIntervalSince(message.postedAt))
        let expiry = message.timeLeft(now: now).map { "expires in \(MessageBoardWords.spanWords($0))" } ?? "no expiry"
        return "#\(message.number) \(who), posted \(posted), \(expiry): \(message.text)"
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
        let board: [String: Any] = ["type": "string",
                                    "description": "The board's name. Leave it out when you know only one board."]
        let longest = MessageBoard.minutesRange.upperBound
        return [
            tool(.read, "Read the messages on a message board: who posted each, what it says and when it expires. With no board named it shows every board you know.",
                 ["board": board]),
            tool(.post, "Post a message on a message board, such as what you are about to run. It comes down by itself after the minutes you give. The answer lists the other messages on the board. Give the number of one of your own messages to change it or give it more time instead.",
                 ["board": board,
                  "text": ["type": "string", "description": "What the other sessions should know, such as the command you are running."],
                  "minutes": ["type": "integer",
                              "description": "How long the message stays up, from now. Use how long the job should take plus a minute or two. At most \(longest)."],
                  "number": ["type": "integer", "description": "The number of your own message to change, instead of posting a new one."]],
                 required: ["minutes"]),
            tool(.remove, "Remove one of your own messages from a message board, as soon as it stops being true.",
                 ["board": board,
                  "number": ["type": "integer", "description": "The message's number. Leave it out when you have only one message on the board."]]),
        ]
    }
}

// A call an agent made to a message board, read back from the transcript so the call row
// can say what it did. Claude Code names an MCP tool "mcp__<server>__<tool>" and sends
// its input. Codex, Copilot and Kiro name it "MCP" with "<server>.<tool>" as the input.
// OpenCode names it "<server>_<tool>" and sends its input.
package struct MessageBoardToolCall: Equatable, Sendable {
    package enum Action: String, CaseIterable, Sendable {
        case read = "board_read"
        case post = "board_post"
        case remove = "board_remove"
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
        let number = (input["number"] as? Int).map { "#\($0)" } ?? (input["number"] as? String).map { "#" + $0 }
        switch action {
        case .read:
            subject = nil
        case .post:
            let text = (input["text"] as? String)?.trimmed.split(separator: "\n").first.map(String.init)
            let minutes = (input["minutes"] as? Int).map { "\($0) min" }
            let parts = [number, text, minutes].compactMap { $0 }
            subject = parts.isEmpty ? nil : parts.joined(separator: ", ")
        case .remove:
            subject = number
        }
    }

    // What the call did, as the row beside the verb reads: "Read This Mac", "Post,
    // ./mvnw verify, 7 min".
    package var argument: String {
        let lead = switch action {
        case .read: "Read " + (board ?? "the boards")
        case .post: "Post"
        case .remove: "Remove a message"
        }
        return [lead, subject].compactMap { $0 }.joined(separator: ", ")
    }

    // The few words a finished board call's row ends on, read from what the board
    // answered. Nil when the answer covers more than one board, or says nothing a row
    // could shorten.
    package func outcome(of result: String?) -> String? {
        guard let result, !result.isEmpty else { return nil }
        let numbered = { (text: Substring) in text.split(separator: "\n").count { $0.hasPrefix("#") } }
        switch action {
        case .read:
            // Boards are read out with a blank line between them.
            guard !result.contains("\n\n") else { return nil }
            return MessageBoardWords.messages(numbered(result[...])).lowercased()
        case .post:
            guard let also = result.range(of: "\n\nAlso on ") else { return nil }
            return counted(numbered(result[also.upperBound...]), "other message")
        case .remove:
            return nil
        }
    }
}
