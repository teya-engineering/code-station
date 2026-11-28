import Foundation

// Reads one line of an agent's output as the events every agent shares. Copilot reports
// usage and errors across several lines, so one parser has to see a whole run.
struct AgentStreamParser: Sendable {
    private let agent: AgentKind
    private let projectPath: String
    private let copilot = CopilotStream()

    init(agent: AgentKind, projectPath: String = "") {
        self.agent = agent
        self.projectPath = projectPath
    }

    func parse(_ line: String) -> [StreamEvent] {
        switch agent {
        case .claudeCode: StreamEvent.parse(line, projectPath: projectPath)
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
