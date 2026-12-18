import Foundation
import Synchronization

// Reads one line of an agent's output as the events every agent shares. Copilot reports
// usage and errors across several lines, and Claude Code says which model led a turn on
// other lines than the one that reports what the turn spent, so one parser has to see a
// whole run.
package struct AgentStreamParser: Sendable {

    private let agent: AgentKind
    private let projectPath: String
    private let copilot = CopilotStream()
    private let claude = ClaudeStream()

    package init(agent: AgentKind, projectPath: String = "") {
        self.agent = agent
        self.projectPath = projectPath
    }

    package func parse(_ line: String) -> [StreamEvent] {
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
    package static func parseOpenCode(_ line: String) -> [StreamEvent] {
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
package final class ClaudeStream: Sendable {
    package init() {}
    private struct Models {
        // The model on the main loop's newest message. A turn can change model part way
        // through, and the one it ended on is the one the conversation now sits in.
        package var answered: String?
        // The model the turn was opened with, which is all there is to go by when the
        // turn ended before its main loop wrote anything.
        package var opened: String?
    }

    private let models = Mutex(Models())

    package func parse(_ line: String, projectPath: String) -> [StreamEvent] {
        guard let object = StreamEvent.decoded(line) else { return [] }
        let type = object["type"] as? String
        let model = StreamEvent.mainModel(in: object)

        // Held across the read of the events too, so two lines cannot be reported under
        // each other's model.
        return models.withLock { models in
            if let model {
                if model.answered { models.answered = model.name } else { models.opened = model.name }
            }
            let events = StreamEvent.events(in: object, projectPath: projectPath,
                                            mainModel: models.answered ?? models.opened)
            // One process can run turn after turn, and each is reported under its own model.
            if type == "result" { models = Models() }
            return events
        }
    }
}
