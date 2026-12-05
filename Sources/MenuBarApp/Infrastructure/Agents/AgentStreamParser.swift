import Foundation

// Reads one line of an agent's output as the events every agent shares. Copilot reports
// usage and errors across several lines, and Claude Code says which model led a turn on
// other lines than the one that reports what the turn spent, so one parser has to see a
// whole run.
struct AgentStreamParser: Sendable {
    private let agent: AgentKind
    private let projectPath: String
    private let copilot = CopilotStream()
    private let claude = ClaudeStream()

    init(agent: AgentKind, projectPath: String = "") {
        self.agent = agent
        self.projectPath = projectPath
    }

    func parse(_ line: String) -> [StreamEvent] {
        switch agent {
        case .claudeCode: claude.parse(line, projectPath: projectPath)
        case .codex: StreamEvent.parseCodex(line)
        case .copilot: copilot.parse(line)
        // `kiro-cli chat --no-interactive` prints the answer as plain text.
        case .kiro: line.isBlank ? [] : [StreamEvent.text(line)]
        case .opencode: Self.parseOpenCode(line)
        }
    }

    // `opencode run --format json` prints one JSON object a line: a finished piece of
    // text as a "text" part, and a failure as an "error". The rest is bookkeeping.
    static func parseOpenCode(_ line: String) -> [StreamEvent] {
        guard let object = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any]
        else { return [] }
        switch object["type"] as? String {
        case "text":
            let text = (object["part"] as? [String: Any])?["text"] as? String ?? ""
            return text.isBlank ? [] : [.text(text)]
        case "error":
            let message = (object["error"] as? [String: Any])?["message"] as? String
            return [.finished(isError: true, message: message ?? "OpenCode could not finish the run.")]
        default:
            return []
        }
    }
}

// What one run of Claude Code has said about the model its main loop is on. The result
// that closes a turn lists every model the turn touched, subagents and the advisor
// included, and not which of them led. The lines before it do say, so this remembers
// them for the result to be read against.
final class ClaudeStream: @unchecked Sendable {
    private let lock = NSLock()
    // The model on the main loop's newest message. A turn can change model part way
    // through, and the one it ended on is the one the conversation now sits in.
    private var answered: String?
    // The model the turn was opened with, which is all there is to go by when the turn
    // ended before its main loop wrote anything.
    private var opened: String?

    func parse(_ line: String, projectPath: String) -> [StreamEvent] {
        guard let object = StreamEvent.decoded(line) else { return [] }

        lock.lock()
        defer { lock.unlock() }

        if let model = StreamEvent.mainModel(in: object) {
            if model.answered { answered = model.name } else { opened = model.name }
        }
        let events = StreamEvent.events(in: object, projectPath: projectPath,
                                        mainModel: answered ?? opened)
        // One process can run turn after turn, and each is reported under its own model.
        if object["type"] as? String == "result" {
            answered = nil
            opened = nil
        }
        return events
    }
}
