import Foundation

// Something the agent asked back before it can carry on. Claude Code writes these to its
// stdout as control requests and parks the turn until an answer comes back on its stdin.
// Two things arrive this way: a tool waiting for permission, and AskUserQuestion, which
// is the agent asking a real question with options to choose from.
package struct PermissionRequest: Identifiable, Equatable, Sendable {
    package let id: String
    // A later request can reuse the CLI's id while a review is still on screen.
    package let instanceID = UUID()
    package let toolName: String
    package let title: String
    // What the call will actually do, taken from its input: the command a Bash call is
    // about to run, the file an edit is about to touch. This is what the answer is really
    // about, so it is never the CLI's paraphrase of it.
    package let subject: String
    // Whether the subject is a page of markdown rather than one telling line. A plan is
    // the whole of what is being asked about, so it is read as prose; anything that only
    // has room for a line takes the first one.
    package var subjectIsMarkdown = false
    // The CLI's own sentence about the call, kept only when it says more than the subject.
    package let detail: String
    // The tool's own input, handed back untouched when allowed. An answered question goes
    // back the same way with the answers folded in, which is where the tool reads them.
    package let input: Data
    // What the CLI offers as a "do not ask me again", echoed back exactly as it came.
    package let suggestions: Data?
    package let alwaysTitle: String?
    package let questions: [AgentQuestion]
    // When the turn stopped to ask, so Home can say how long it has been waiting.
    package var askedAt = Date()

    package var isQuestion: Bool { !questions.isEmpty }
    package var isPlanApproval: Bool { !isQuestion && subjectIsMarkdown }
}

package struct AgentQuestion: Identifiable, Equatable, Sendable {
    package struct Option: Identifiable, Equatable, Sendable {
        package let id: Int
        package let label: String
        package let description: String
    }

    package let id: Int
    package let header: String
    package let text: String
    package let multiSelect: Bool
    package let options: [Option]

    package init(id: Int, header: String, text: String, multiSelect: Bool, options: [Option]) {
        self.id = id
        self.header = header
        self.text = text
        self.multiSelect = multiSelect
        self.options = options
    }
}

package enum PermissionAnswer: Equatable, Sendable {
    case allowOnce
    case allowAlways
    // Allow, and give the session a view of a folder it could not see. The folder goes
    // back with the answer, which is what makes it hold for the rest of this turn.
    case allowAddingDirectory(String)
    case deny
    // Turn a plan down with what to change, so the agent keeps planning with that in mind.
    case revise(String)
    // Question text to what the person picked or typed.
    case answers([String: String])

    package var allows: Bool {
        switch self {
        case .deny, .revise: false
        case .allowOnce, .allowAlways, .allowAddingDirectory, .answers: true
        }
    }

    // For the log, which records that a question was answered but not what was said.
    package var logLabel: String {
        switch self {
        case .allowOnce: "allow"
        case .allowAlways: "allow always"
        case .allowAddingDirectory(let directory): "allow and add \(directory)"
        case .deny: "deny"
        case .revise: "revise"
        case .answers(let given): counted(given.count, "answer")
        }
    }
}

extension PermissionRequest {
    // Built from the `request` object of a `can_use_tool` control request. Decoded by hand
    // for the same reason as the rest of the stream: fields come and go between CLI
    // versions, and a shape we do not recognise must not park a turn forever.
    package static func parse(id: String, request: [String: Any], projectPath: String) -> PermissionRequest? {
        guard let toolName = request["tool_name"] as? String else { return nil }
        let rawInput = request["input"] as? [String: Any] ?? [:]
        guard let input = try? JSONSerialization.data(withJSONObject: rawInput) else { return nil }

        let suggestions = (request["permission_suggestions"] as? [Any])
            .flatMap { try? JSONSerialization.data(withJSONObject: $0) }

        // A plan is a document, and the answer is about the whole of it. Folding it into
        // an argument the way every other call is folded would leave nothing to read.
        let plan = toolName == "ExitPlanMode"
            ? (rawInput["plan"] as? String ?? "").trimmed
            : ""
        let subject = plan.isEmpty
            ? subject(toolName: toolName, input: rawInput, projectPath: projectPath)
            : plan
        let described = request["description"] as? String ?? ""

        return PermissionRequest(
            id: id,
            toolName: toolName,
            title: request["display_name"] as? String ?? toolName,
            subject: subject,
            subjectIsMarkdown: !plan.isEmpty,
            detail: described == subject ? "" : described,
            input: input,
            suggestions: suggestions,
            alwaysTitle: alwaysTitle(toolName: toolName, suggestions: request["permission_suggestions"]),
            questions: questions(in: rawInput))
    }

    private static func subject(toolName: String, input: [String: Any], projectPath: String) -> String {
        // A command goes out exactly as written, newlines and all. It is read to decide
        // whether to run it, and folding it onto one line is how a second command hides
        // behind the first.
        if let command = input["command"] as? String { return command }
        // Everything else reads the way the activity spine reads it, so a call looks the
        // same whether it is waiting or already done.
        let json = (try? JSONSerialization.data(withJSONObject: input))
            .flatMap { String(data: $0, encoding: .utf8) } ?? ""
        return ToolPresentation(tool: ToolUse(id: "", name: toolName, input: json),
                                projectPath: projectPath).argument
    }

    // What the "do not ask again" button says. The CLI decides what is on offer: a whole
    // mode for edits, a rule for anything else.
    private static func alwaysTitle(toolName: String, suggestions: Any?) -> String? {
        guard let first = (suggestions as? [Any])?.first as? [String: Any] else { return nil }
        switch first["type"] as? String {
        case "setMode":
            let mode = first["mode"] as? String ?? ""
            return mode == "acceptEdits" ? "Accept edits from now on" : "Switch to \(mode)"
        case "addRules":
            return "Always allow \(toolName)"
        default:
            return "Don't ask again"
        }
    }

    private static func questions(in input: [String: Any]) -> [AgentQuestion] {
        guard let raw = input["questions"] as? [Any] else { return [] }
        return raw.enumerated().compactMap { index, item in
            guard let question = item as? [String: Any],
                  let text = question["question"] as? String else { return nil }
            let options = (question["options"] as? [Any] ?? []).enumerated()
                .compactMap { position, item -> AgentQuestion.Option? in
                    guard let option = item as? [String: Any],
                          let label = option["label"] as? String else { return nil }
                    return AgentQuestion.Option(id: position,
                                                label: label,
                                                description: option["description"] as? String ?? "")
                }
            guard !options.isEmpty else { return nil }
            return AgentQuestion(id: index,
                                 header: question["header"] as? String ?? "",
                                 text: text,
                                 multiSelect: question["multiSelect"] as? Bool ?? false,
                                 options: options)
        }
    }

    // The answer as the CLI wants it: one JSON line on the process's stdin, quoting the
    // request it belongs to. `leavingPlanFor` is the mode an approved plan hands the rest
    // of the turn to. The CLI stays in plan mode after the approval unless it is told.
    package func responseLine(_ answer: PermissionAnswer, leavingPlanFor: PermissionMode? = nil) -> Data? {
        var decision: [String: Any]
        switch answer {
        case .deny:
            decision = ["behavior": "deny",
                        "message": "The user did not allow this. Do not try it again without asking."]
        case .revise(let feedback):
            decision = ["behavior": "deny", "message": feedback]
        case .allowOnce, .allowAlways, .allowAddingDirectory, .answers:
            var updated = (try? JSONSerialization.jsonObject(with: input)) as? [String: Any] ?? [:]
            if case .answers(let given) = answer { updated["answers"] = given }
            decision = ["behavior": "allow", "updatedInput": updated]
            if case .allowAlways = answer, let suggestions,
               let list = try? JSONSerialization.jsonObject(with: suggestions) {
                decision["updatedPermissions"] = list
            }
            // The CLI takes a folder the same way it takes a rule, and applies it to the
            // session it is already running. Without this the turn would go on asking
            // about every further call into the folder that was just opened up, and only
            // the next turn - which starts a new process - would be any quieter.
            if case .allowAddingDirectory(let directory) = answer {
                decision["updatedPermissions"] = [["type": "addDirectories",
                                                   "directories": [directory],
                                                   "destination": "session"]]
            }
            if let mode = leavingPlanFor {
                let earlier = decision["updatedPermissions"] as? [Any] ?? []
                decision["updatedPermissions"] = earlier + [["type": "setMode",
                                                             "mode": mode.rawValue,
                                                             "destination": "session"]]
            }
        }

        let envelope: [String: Any] = [
            "type": "control_response",
            "response": ["subtype": "success", "request_id": id, "response": decision],
        ]
        guard var line = try? JSONSerialization.data(withJSONObject: envelope) else { return nil }
        line.append(0x0A)
        return line
    }

    // How an answered question reads in the transcript afterwards. The answers themselves
    // go back inside the tool's input, where nothing else would show them.
    //
    // The bubble draws this as plain text, so the marker is what keeps a long question
    // and the short answer under it from reading as one run-on paragraph, and the blank
    // line is what keeps one pair from running into the next.
    package static func transcript(of answers: [String: String]) -> String {
        answers.sorted { $0.key < $1.key }
            .map { "\($0.key)\n→ \($0.value)" }
            .joined(separator: "\n\n")
    }
}

extension PermissionRequest {
    // Built from an ACP agent's `session/request_permission`. Kiro's request names only
    // the call and a title; what the call will do came earlier on the stream, which is
    // where the subject is read from, so the card shows the command or the file and not
    // Kiro's paraphrase of it. OpenCode's request carries the call's input itself. Both
    // offer "always allow" for every kind of call.
    package static func acp(id: String, call: ACPStream.Call?, title: String,
                     projectPath: String) -> PermissionRequest {
        let toolName = call?.name ?? title
        let inputText = call?.input ?? "{}"
        let rawInput = (try? JSONSerialization.jsonObject(with: Data(inputText.utf8))) as? [String: Any] ?? [:]
        let subject = subject(toolName: toolName, input: rawInput, projectPath: projectPath)
        return PermissionRequest(
            id: id, toolName: toolName, title: title, subject: subject,
            detail: title == subject || title == toolName ? "" : title,
            input: Data(inputText.utf8), suggestions: nil,
            alwaysTitle: "Always allow \(toolName)", questions: [])
    }
}
