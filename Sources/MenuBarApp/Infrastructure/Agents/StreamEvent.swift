import Foundation
import Synchronization

// One meaningful thing an agent CLI said on its stream. Each agent's own parser turns
// its dialect into these. A CLI emits far more than this (rate limits, token counters,
// session state) and adds new kinds over time, so anything unrecognised is dropped
// instead of failing the turn.
enum StreamEvent: Sendable {
    case initialized(sessionID: String)
    case turnStarted
    case text(String)
    // What the model worked out to itself before answering. It is part of the turn but
    // not of the answer, so it is kept apart from the text.
    case thinking(String)
    // A piece of text or thinking as it is written, for an agent that streams its reply.
    // `continuing` says it carries on the block the last piece began; otherwise it opens
    // a new one, the way a whole `.text` or `.thinking` block would.
    case textChunk(String, continuing: Bool)
    case thinkingChunk(String, continuing: Bool)
    // Something an agent said while working, named by the call that started it. It is
    // not part of the conversation - the agent reports back through its result - so it
    // is only worth the one line that says the agent is still going.
    case agentText(parentID: String, text: String)
    case toolUse(ToolUse)
    case toolResult(id: String, output: String, isError: Bool, exitCode: Int?)
    // The agent asking something back. The turn is parked until it is answered.
    case permissionRequest(PermissionRequest)
    case permissionWithdrawn(id: String)
    // Something the CLI asked for that this app cannot do. It still has to be answered:
    // the turn does not move again until every request it is waiting on has a reply.
    case unanswerable(requestID: String, subtype: String)
    // Where the account's usage windows stand, sent whenever they move.
    case rateLimit(RateLimit)
    // What the finished turn cost, reported alongside its result.
    case usage(TurnUsage)
    // How big the prompt was on the last request the main loop made, which is how much of
    // the window is in use right now.
    case context(tokens: Int)
    // The conversation behind this point has been replaced by a summary, with the size of
    // it before and after. The sizes are what makes a compaction worth reporting: they are
    // the difference it made, and the one after is how full the window is now.
    case compacted(preTokens: Int?, postTokens: Int?)
    // Which background tasks the CLI still has running, sent whole whenever the set
    // changes. A turn that ends while this is not empty is not really over: the CLI runs
    // a follow-up turn when a task finishes, but only if its process is still alive.
    case backgroundTasks([BackgroundTask])
    // When the agent asked to be woken next, or nil once it has called that off. The CLI
    // keeps the timer inside its own process, so a wakeup only fires while the turn is
    // held open.
    case wakeup(Date?)
    // Jobs the agent put on a schedule with CronCreate, which live in the CLI's process the
    // same way a wakeup does. CronList reports the whole set, so it replaces what is known.
    case cronScheduled(CronJob)
    case cronCancelled(id: String)
    case cronJobs([CronJob])
    // Starts carry the agent's identity; later live lists may only carry its task id.
    case agentTaskStarted(BackgroundTask)
    case agentTaskFinished(id: String, state: AgentTaskRecord.State, report: String?)
    // The transport dropped but the CLI is still running and may reconnect on its own.
    // This is status, not the result of the turn.
    case streamError(String)
    case finished(isError: Bool, message: String?)
    // What the CLI thinks the next prompt will be. It comes after the result rather than
    // before it, since the turn has to be over before there is anything to predict.
    case promptSuggestion(String)
    // The agent's answer to a prompt steered into its running turn: whether the turn took
    // it. Only the agents that answer a steering request with a reply send these.
    case steerAccepted(requestID: Int)
    case steerRejected(requestID: Int, message: String)
}

// A command or agent the CLI started and left running behind the turn. The description is
// the CLI's own words for it, and it is the only thing that tells a build that will end
// apart from a server that never will, so it is carried rather than counted.
struct BackgroundTask: Identifiable, Codable, Equatable, Sendable {
    let id: String
    // What the CLI calls the kind of task: "local_bash" for a shell command, "local_agent"
    // for an agent it spawned. New kinds appear over time, so it is kept as it arrived.
    let kind: String?
    let description: String?
    // Which agent is doing the work: a subagent type, a named agent, a workflow. Two
    // agents sent after the same thing read the same without it, and it is the name the
    // CLIs use for a running agent themselves.
    var agentName: String?
    // When the task was first reported. The CLI only ever sends the list of what is
    // running, so this is the only thing a row counting the task up can count from.
    var startedAt = Date()
    var toolUseID: String?
    var command: String?

    // A wakeup the agent scheduled for itself. The CLI does not report it as a task, but
    // it holds the turn open in the same way, so it is waited on and shown like one.
    static func wakeup(at due: Date) -> BackgroundTask {
        BackgroundTask(id: "wakeup", kind: "wakeup",
                       description: "a check-in at \(due.formatted(date: .omitted, time: .shortened))")
    }

    static func cron(_ job: CronJob) -> BackgroundTask {
        let when: String
        if !job.recurring, let due = job.nextFireAt {
            when = "at \(due.formatted(date: .omitted, time: .shortened))"
        } else {
            when = job.schedule.prefix(1).lowercased() + job.schedule.dropFirst()
        }
        return BackgroundTask(id: "cron-\(job.id)", kind: "cron", description: "a check-in \(when)")
    }

    var isAgent: Bool {
        agentName?.isBlank == false || kind == "local_agent" || kind == "local_workflow"
    }

    var label: String {
        let named = [agentName, description].compactMap { $0 }.filter { !$0.isEmpty }
        if !named.isEmpty { return named.joined(separator: " · ") }
        return switch kind {
        case "local_bash": "a command"
        case "local_agent": "an agent"
        default: "a background task"
        }
    }
}

// A prompt the agent scheduled to run itself again later, as CronCreate and CronList
// describe it. The schedule is the CLI's own wording, such as "Every 5 minutes".
struct CronJob: Equatable, Sendable {
    let id: String
    let schedule: String
    let recurring: Bool
    // Only true when the job was scheduled. A recurring job moves on after each run and
    // the CLI does not say so until it is listed again.
    let nextFireAt: Date?
    // When it was first seen, which is what the CLI's own expiry counts from.
    var scheduledAt = Date()

    // The CLI drops a recurring job a week after it was made.
    static let recurringLifetime: TimeInterval = 7 * 24 * 3600

    // How long the job is known to stay quiet, so a wait on it is not called stuck early.
    var quietUntil: Date? {
        recurring ? scheduledAt.addingTimeInterval(Self.recurringLifetime) : nextFireAt
    }
}

extension StreamEvent {
    // A tool can return a whole file, and every result is persisted with the session, so
    // very long output is cut down before it reaches the store.
    static let maxToolOutput = 20_000

    // Kiro streams its reply a few words at a time, and each piece written to the store
    // lays out the transcript again. A piece that runs on from the one before it in the
    // same read is joined to it first, so one read costs one write.
    static func mergingChunks(_ events: [StreamEvent]) -> [StreamEvent] {
        var merged: [StreamEvent] = []
        merged.reserveCapacity(events.count)
        for event in events {
            switch (merged.last, event) {
            case (.textChunk(let before, let continuing)?, .textChunk(let text, true)):
                merged[merged.count - 1] = .textChunk(before + text, continuing: continuing)
            case (.thinkingChunk(let before, let continuing)?, .thinkingChunk(let text, true)):
                merged[merged.count - 1] = .thinkingChunk(before + text, continuing: continuing)
            default:
                merged.append(event)
            }
        }
        return merged
    }

    // Whether this is the turn answering rather than the CLI reporting on itself. A
    // result that arrives before any of these has answered nothing, which is what tells
    // a turn the app did not ask for apart from the one it is reading.
    var isAnswering: Bool {
        switch self {
        case .text, .thinking, .textChunk, .thinkingChunk, .agentText, .toolUse, .toolResult,
             .permissionRequest, .compacted:
            true
        default:
            false
        }
    }

    // Logs describe the protocol without copying prompts, source code, tool input, or
    // command output into a second long-lived file.
    var logSummary: String {
        switch self {
        case .initialized:
            "initialized"
        case .turnStarted:
            "turn started"
        case .text(let text):
            "text bytes=\(text.utf8.count)"
        case .thinking(let text):
            "thinking bytes=\(text.utf8.count)"
        case .textChunk(let text, let continuing):
            "text chunk bytes=\(text.utf8.count) continuing=\(continuing)"
        case .thinkingChunk(let text, let continuing):
            "thinking chunk bytes=\(text.utf8.count) continuing=\(continuing)"
        case .agentText(let parentID, let text):
            "agent text parent=\(parentID) bytes=\(text.utf8.count)"
        case .toolUse(let tool):
            "tool use name=\(tool.name) id=\(tool.id)"
        case .toolResult(let id, let output, let isError, let exitCode):
            "tool result id=\(id) bytes=\(output.utf8.count) error=\(isError) "
                + "exit=\(exitCode.map(String.init) ?? "unknown")"
        case .permissionRequest(let request):
            "permission request tool=\(request.toolName) id=\(request.id)"
        case .permissionWithdrawn(let id):
            "permission withdrawn id=\(id)"
        case .unanswerable(let requestID, let subtype):
            "unsupported request subtype=\(subtype) id=\(requestID)"
        case .rateLimit:
            "rate limit updated"
        case .usage:
            "usage updated"
        case .context(let tokens):
            "context tokens=\(tokens)"
        case .compacted(let preTokens, let postTokens):
            "compacted pre=\(preTokens.map(String.init) ?? "unknown") post=\(postTokens.map(String.init) ?? "unknown")"
        case .backgroundTasks(let tasks):
            // The descriptions are the CLI's own words about what it is running and can
            // name files or commands, so only how many there are goes in the log.
            "background tasks count=\(tasks.count)"
        case .wakeup(let due):
            due.map { "wakeup scheduled in=\(Int($0.timeIntervalSinceNow))s" } ?? "wakeup cancelled"
        case .cronScheduled(let job):
            "cron scheduled id=\(job.id) recurring=\(job.recurring)"
        case .cronCancelled(let id):
            "cron cancelled id=\(id)"
        case .cronJobs(let jobs):
            "cron jobs count=\(jobs.count)"
        case .agentTaskStarted(let task):
            "agent task started id=\(task.id)"
        case .agentTaskFinished(let id, let state, _):
            "agent task finished id=\(id) state=\(state.rawValue)"
        case .streamError(let message):
            "stream error category=\(Self.streamErrorCategory(message)) "
                + "messageBytes=\(message.utf8.count)"
        case .finished(let isError, let message):
            "finished error=\(isError) messageBytes=\(message?.utf8.count ?? 0)"
        case .promptSuggestion(let suggestion):
            "prompt suggestion bytes=\(suggestion.utf8.count)"
        case .steerAccepted(let requestID):
            "steer accepted id=\(requestID)"
        case .steerRejected(let requestID, let message):
            "steer rejected id=\(requestID) messageBytes=\(message.utf8.count)"
        }
    }

    // Error text can include endpoint details or account data. A small category gives
    // diagnostics enough shape without copying the payload into the app log.
    static func streamErrorCategory(_ message: String) -> String {
        let message = message.lowercased()
        if message.contains("rate limit") || message.contains("too many requests")
            || message.contains("429") {
            return "rate-limit"
        }
        if message.contains("timed out") || message.contains("timeout") {
            return "timeout"
        }
        if message.contains("reconnect") {
            return "reconnecting"
        }
        if message.contains("connection") || message.contains("disconnect")
            || message.contains("socket") || message.contains("closed")
            || message.contains("eof") {
            return "connection"
        }
        if message.contains("unauthorized") || message.contains("authentication")
            || message.contains("sign in") || message.contains("401") {
            return "authentication"
        }
        return "other"
    }

    // One JSON line can carry several content blocks, so a line maps to zero or more
    // events. This is decoded by hand rather than with Codable: the payload is deeply
    // nested, most fields are optional, shapes differ between CLI versions, and a single
    // unexpected field must never take down the stream.
    //
    // `mainModel` is the model the main loop has been answering on, for a caller that has
    // read the lines before this one. One line cannot say it: the result that reports
    // what a turn spent names every model the turn touched and not which one led.
    static func parse(_ line: String, projectPath: String = "",
                      mainModel: String? = nil) -> [StreamEvent] {
        guard let object = decoded(line) else { return [] }
        return events(in: object, projectPath: projectPath, mainModel: mainModel)
    }

    static func decoded(_ line: String) -> [String: Any]? {
        guard let data = line.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    // Which model the main loop is on, where a line says. Every message the main loop
    // writes names the model that wrote it, and the line that opens a turn names the one
    // it was started with. A subagent's messages name its own model and are left out, and
    // so is a message the CLI wrote itself, which it signs "<synthetic>".
    static func mainModel(in object: [String: Any]) -> (name: String, answered: Bool)? {
        switch object["type"] as? String {
        case "assistant":
            guard parentToolUseID(of: object) == nil,
                  let message = object["message"] as? [String: Any],
                  let name = message["model"] as? String,
                  !name.isBlank, name != "<synthetic>" else { return nil }
            return (name, true)
        case "system":
            guard object["subtype"] as? String == "init",
                  let name = object["model"] as? String, !name.isBlank else { return nil }
            return (name, false)
        default:
            return nil
        }
    }

    static func events(in object: [String: Any], projectPath: String = "",
                       mainModel: String? = nil) -> [StreamEvent] {
        switch object["type"] as? String {
        case "control_request":
            // Permission is the only one of these the app knows how to answer. The rest -
            // a dialog, a hook callback, an MCP relay - belong to a host this app is not
            // pretending to be, but every one of them still gets a reply: the CLI blocks
            // on the request id until something comes back, so dropping one is what leaves
            // a turn thinking forever with nothing on screen to say why.
            guard let id = object["request_id"] as? String,
                  let request = object["request"] as? [String: Any] else { return [] }
            let subtype = request["subtype"] as? String ?? "unknown"
            guard subtype == "can_use_tool",
                  let parsed = PermissionRequest.parse(id: id, request: request,
                                                       projectPath: projectPath)
            else { return [.unanswerable(requestID: id, subtype: subtype)] }
            return [.permissionRequest(parsed)]

        // The agent gave up on a question of its own accord, usually because the turn was
        // interrupted. The card has to go, or it would answer a request nobody is holding.
        case "control_cancel_request":
            guard let id = object["request_id"] as? String else { return [] }
            return [.permissionWithdrawn(id: id)]

        case "system":
            switch object["subtype"] as? String {
            case "init":
                guard let id = object["session_id"] as? String, !id.isEmpty else { return [] }
                return [.initialized(sessionID: id)]
            case "background_tasks_changed":
                let tasks = (object["tasks"] as? [Any])?.compactMap { $0 as? [String: Any] } ?? []
                return [.backgroundTasks(tasks.compactMap { task in
                    (task["task_id"] as? String).map {
                        BackgroundTask(id: $0,
                                       kind: task["task_type"] as? String,
                                       description: task["description"] as? String,
                                       agentName: task["agent_name"] as? String,
                                       toolUseID: task["tool_use_id"] as? String)
                    }
                })]
            case "task_started":
                guard let id = object["task_id"] as? String, !id.isEmpty else { return [] }
                let name = object["agent_name"] as? String ?? object["subagent_type"] as? String
                    ?? object["workflow_name"] as? String
                let task = BackgroundTask(id: id, kind: object["task_type"] as? String,
                                          description: object["description"] as? String,
                                          agentName: name,
                                          toolUseID: object["tool_use_id"] as? String)
                guard task.isAgent else { return [] }
                return [.agentTaskStarted(task)]
            case "task_notification":
                guard let id = object["task_id"] as? String, !id.isEmpty,
                      let status = object["status"] as? String else { return [] }
                let state: AgentTaskRecord.State
                switch status {
                case "completed": state = .completed
                case "failed": state = .failed
                case "stopped": state = .interrupted
                default: return []
                }
                return [.agentTaskFinished(id: id, state: state,
                                           report: (object["summary"] as? String)
                                            .map { String($0.prefix(Self.maxToolOutput)) })]
            case "compact_boundary":
                // The stream spells these with underscores and the CLI's own history file
                // spells the same fields in camel case, so both are accepted rather than
                // betting the reading on which one arrives.
                let metadata = object["compact_metadata"] as? [String: Any]
                    ?? object["compactMetadata"] as? [String: Any] ?? [:]
                return [.compacted(preTokens: count(metadata, "pre_tokens", "preTokens"),
                                   postTokens: count(metadata, "post_tokens", "postTokens"))]
            default:
                return []
            }

        case "assistant":
            let parent = parentToolUseID(of: object)
            var events = contentBlocks(of: object).compactMap {
                assistantEvent($0, parentID: parent) ?? advisorResultEvent($0)
            }
            if let tokens = promptSize(of: object) { events.append(.context(tokens: tokens)) }
            return events

        case "user":
            var events = contentBlocks(of: object).compactMap {
                toolResultEvent($0) ?? advisorResultEvent($0)
            }
            if let wakeup = wakeupEvent(object) { events.append(wakeup) }
            if let cron = cronEvent(object) { events.append(cron) }
            return events

        case "rate_limit_event":
            guard let info = object["rate_limit_info"] as? [String: Any],
                  let kind = info["rateLimitType"] as? String,
                  let status = info["status"] as? String else { return [] }
            let resetsAt = (info["resetsAt"] as? Double).map(Date.init(timeIntervalSince1970:))
            var windows: [String: RateLimit.Window] = [:]
            for case let (name, raw as [String: Any]) in info["unifiedWindows"] as? [String: Any] ?? [:] {
                guard let utilization = raw["utilization"] as? Double else { continue }
                windows[name] = RateLimit.Window(
                    utilization: utilization,
                    resetsAt: (raw["resetsAt"] as? Double).map(Date.init(timeIntervalSince1970:)))
            }
            return [.rateLimit(RateLimit(kind: kind, status: status, resetsAt: resetsAt,
                                         utilization: info["utilization"] as? Double,
                                         windows: windows))]

        case "result":
            // A failing turn still reports subtype "success" (a bad model, for example),
            // so is_error is the only trustworthy signal. The text of the problem is in
            // `result` for an API error and in `errors` when the CLI itself gave up.
            let isError = object["is_error"] as? Bool ?? false
            let errors = (object["errors"] as? [Any])?.compactMap { $0 as? String } ?? []
            let message = object["result"] as? String
                ?? (errors.isEmpty ? nil : errors.joined(separator: "\n"))
            var events: [StreamEvent] = []
            if var usage = turnUsage(of: object, mainModel: mainModel) {
                // A turn that failed before the model answered still reports what the
                // CLI's own background calls spent, and those run on a small model with
                // a window of its own. Taking the model or the window from a failed turn
                // puts a model the session never ran on the row, measured against a
                // window it does not have, and both stay there until a turn finishes
                // cleanly. What was spent was still spent, so the totals stay.
                if isError {
                    usage.model = nil
                    usage.contextWindow = 0
                }
                events.append(.usage(usage))
            }
            events.append(.finished(isError: isError, message: message))
            return events

        case "prompt_suggestion":
            guard let suggestion = PromptSuggestion.cleaned(object["suggestion"] as? String)
            else { return [] }
            return [.promptSuggestion(suggestion)]

        default:
            return []
        }
    }

    // MARK: - Private

    // The first of these names the payload actually uses, for fields the CLI spells one
    // way on the stream and another in the history file.
    private static func count(_ container: [String: Any], _ names: String...) -> Int? {
        names.lazy.compactMap { container[$0] as? Int }.first
    }

    // How many tokens the model was sent on this request: everything it read, cached or
    // not. A turn makes one request per round of tool calls and each one re-reads the
    // whole conversation, so only the newest of these says how full the window is - the
    // totals on the result event add them all up and run far past the window.
    //
    // A subagent has a window of its own, and its messages are tagged with the tool call
    // that started it. Those are left out: the meter is about the main conversation.
    private static func promptSize(of object: [String: Any]) -> Int? {
        guard parentToolUseID(of: object) == nil,
              let message = object["message"] as? [String: Any],
              let counts = message["usage"] as? [String: Any] else { return nil }
        let tokens = (counts["input_tokens"] as? Int ?? 0)
            + (counts["cache_read_input_tokens"] as? Int ?? 0)
            + (counts["cache_creation_input_tokens"] as? Int ?? 0)
        return tokens > 0 ? tokens : nil
    }

    // The cost and token counts on a result event. `modelUsage` is keyed by the exact
    // model that ran and is the only place the context window is named, so it is read
    // for that even though the totals are easier to get from `usage`.
    private static func turnUsage(of object: [String: Any], mainModel: String?) -> TurnUsage? {
        let counts = object["usage"] as? [String: Any]
        let perModel = object["modelUsage"] as? [String: Any]
        guard counts != nil || perModel != nil else { return nil }

        var usage = TurnUsage()
        usage.costUSD = object["total_cost_usd"] as? Double ?? 0
        usage.inputTokens = counts?["input_tokens"] as? Int ?? 0
        usage.outputTokens = counts?["output_tokens"] as? Int ?? 0
        usage.cacheReadTokens = counts?["cache_read_input_tokens"] as? Int ?? 0
        usage.cacheWriteTokens = counts?["cache_creation_input_tokens"] as? Int ?? 0

        // A turn can touch more than one model: subagents run on their own, and an advisor
        // is a second model the main one consults. The turn belongs to the model its main
        // loop answered on. Output does not say which that was, since an advisor can
        // write more than the model that asked it, and on a resumed conversation the
        // counts carry every earlier turn's models along with this one's. Only when
        // nothing named the main loop's model is the one with the most output taken.
        let models = (perModel ?? [:]).compactMap { name, value -> (String, [String: Any])? in
            guard let detail = value as? [String: Any] else { return nil }
            return (name, detail)
        }.sorted { $0.0 < $1.0 }
        let main = mainModel.flatMap { entry(for: $0, in: models) }
            ?? models.max(by: { ($0.1["outputTokens"] as? Int ?? 0) < ($1.1["outputTokens"] as? Int ?? 0) })
        if let main {
            usage.model = main.1["canonicalModel"] as? String ?? main.0
            usage.contextWindow = main.1["contextWindow"] as? Int ?? 0
        }
        return usage
    }

    // The `modelUsage` entry for a model as a message named it. The key is usually that
    // same name, but a window variant is keyed "claude-opus-5[1m]" under a canonical name
    // without the suffix, so the plainer readings are tried once the exact one misses.
    private static func entry(for model: String,
                              in models: [(String, [String: Any])]) -> (String, [String: Any])? {
        func bare(_ name: String) -> String {
            guard name.hasSuffix("]"), let bracket = name.lastIndex(of: "[") else { return name }
            return String(name[..<bracket])
        }
        return models.first { $0.0 == model }
            ?? models.first { $0.1["canonicalModel"] as? String == model }
            ?? models.first { entry in
                bare(entry.0) == bare(model)
                    || (entry.1["canonicalModel"] as? String).map(bare) == bare(model)
            }
    }

    // Which agent a stream message came from, named by the call that started it. Absent
    // on everything the main loop itself said.
    private static func parentToolUseID(of object: [String: Any]) -> String? {
        guard let id = object["parent_tool_use_id"] as? String, !id.isEmpty else { return nil }
        return id
    }

    private static func contentBlocks(of object: [String: Any]) -> [[String: Any]] {
        guard let message = object["message"] as? [String: Any] else { return [] }
        return (message["content"] as? [Any])?.compactMap { $0 as? [String: Any] } ?? []
    }

    private static func assistantEvent(_ block: [String: Any], parentID: String?) -> StreamEvent? {
        switch block["type"] as? String {
        case "text":
            guard let text = block["text"] as? String, !text.isEmpty else { return nil }
            guard let parentID else { return .text(text) }
            return .agentText(parentID: parentID, text: text)
        case "thinking":
            // An agent's thinking stays with the agent: only its report comes back to
            // the conversation. Redacted thinking arrives encrypted and is not shown.
            guard parentID == nil, let text = block["thinking"] as? String,
                  !text.isEmpty else { return nil }
            return .thinking(text)
        case "tool_use":
            guard let id = block["id"] as? String, let name = block["name"] as? String else { return nil }
            return .toolUse(ToolUse(id: id, name: name, input: pretty(block["input"]),
                                    parentID: parentID))
        case "server_tool_use":
            // A tool the API runs itself. The advisor is the only one worth a row: the
            // CLI's own tools all arrive as plain `tool_use`. The block does not say
            // which model was asked.
            guard let id = block["id"] as? String,
                  (block["name"] as? String)?.lowercased() == "advisor" else { return nil }
            return .toolUse(ToolUse(id: id, name: ToolUse.advisorName,
                                    input: pretty(block["input"]), parentID: parentID))
        default:
            return nil
        }
    }

    // What an advisor answered. Only the redacted shape has been seen on the stream; the
    // API documents a readable one and an error beside it, and nothing promises the CLI
    // passes any of them through unchanged. So this reads loosely: any block that says it
    // is the advisor's and answers a call, with its content as an object, a list of
    // objects or bare text. Content in a shape nobody has described is no event at all,
    // which leaves the call for whatever the turn says next to close.
    private static func advisorResultEvent(_ block: [String: Any]) -> StreamEvent? {
        guard let type = (block["type"] as? String)?.lowercased(), type.contains("advisor"),
              let id = block["tool_use_id"] as? String, !id.isEmpty else { return nil }

        var parts: [[String: Any]] = [block]
        var text: [String] = []
        switch block["content"] {
        case let fields as [String: Any]:
            parts.append(fields)
        case let list as [Any]:
            for item in list {
                if let fields = item as? [String: Any] {
                    parts.append(fields)
                } else if let words = item as? String {
                    text.append(words)
                } else {
                    return nil
                }
            }
        case let words as String:
            text.append(words)
        case nil, is NSNull:
            break
        default:
            return nil
        }

        func result(_ output: String) -> StreamEvent {
            // Neither ending below is the call failing in the way a command fails: the
            // turn carries on without the advice. So none of them is marked an error.
            .toolResult(id: id, output: output, isError: false, exitCode: nil)
        }
        // The block and its content are read alike, since nothing says which of the two a
        // later CLI will hang an error or a refusal on.
        let kinds = parts.map { ($0["type"] as? String)?.lowercased() ?? "" }
        let codes = parts.compactMap { part -> String? in
            switch part["error_code"] {
            case let code as String: code
            case let code as NSNumber: code.stringValue
            default: nil
            }
        }
        if !codes.isEmpty || kinds.contains(where: { $0.contains("error") }) {
            return result(advisorUnavailable(code: codes.first { !$0.isBlank }))
        }
        if kinds.contains(where: { $0.contains("declin") || $0.contains("refus") }) {
            return result(advisorDeclined)
        }
        // Encrypted guidance has no `text`, so it comes out the same as none at all.
        text += parts.compactMap { $0["text"] as? String }
        return result(truncated(text.filter { !$0.isBlank }.joined(separator: "\n")))
    }

    // ScheduleWakeup only says when it will fire in the structured result that travels
    // beside the tool's text. Calling it off comes back with no time and "stopped" set.
    private static func wakeupEvent(_ object: [String: Any]) -> StreamEvent? {
        guard let result = object["tool_use_result"] as? [String: Any],
              let scheduledFor = result["scheduledFor"] as? Double,
              result["clampedDelaySeconds"] != nil else { return nil }
        if result["stopped"] as? Bool == true || scheduledFor <= 0 { return .wakeup(nil) }
        return .wakeup(Date(timeIntervalSince1970: scheduledFor / 1000))
    }

    // The cron tools are told apart by the shape of their structured result, since the
    // result does not name the tool. CronDelete answers with the id alone, which is safe
    // to read loosely: an id that matches no scheduled job changes nothing.
    private static func cronEvent(_ object: [String: Any]) -> StreamEvent? {
        guard let result = object["tool_use_result"] as? [String: Any] else { return nil }
        if let jobs = result["jobs"] as? [[String: Any]] {
            let parsed = jobs.compactMap(cronJob)
            return parsed.count == jobs.count ? .cronJobs(parsed) : nil
        }
        if let job = cronJob(result), result["recurring"] != nil { return .cronScheduled(job) }
        if result.count == 1, let id = result["id"] as? String, !id.isEmpty {
            return .cronCancelled(id: id)
        }
        return nil
    }

    private static func cronJob(_ fields: [String: Any]) -> CronJob? {
        guard let id = fields["id"] as? String, !id.isEmpty,
              let schedule = fields["humanSchedule"] as? String else { return nil }
        return CronJob(id: id, schedule: schedule,
                       recurring: fields["recurring"] as? Bool ?? false,
                       nextFireAt: (fields["nextFireAt"] as? Double)
                           .map { Date(timeIntervalSince1970: $0 / 1000) })
    }

    private static func toolResultEvent(_ block: [String: Any]) -> StreamEvent? {
        guard block["type"] as? String == "tool_result",
              let id = block["tool_use_id"] as? String else { return nil }
        return .toolResult(id: id,
                           output: truncated(flatten(block["content"])),
                           isError: block["is_error"] as? Bool ?? false,
                           exitCode: nil)
    }

    // A tool result is usually one string, but the API also allows an array of blocks,
    // which is what image and document results look like.
    private static func flatten(_ content: Any?) -> String {
        switch content {
        case let text as String:
            return text
        case let blocks as [Any]:
            return blocks.compactMap { item -> String? in
                guard let block = item as? [String: Any] else { return item as? String }
                if let text = block["text"] as? String { return text }
                guard let type = block["type"] as? String else { return nil }
                return "[\(type)]"
            }.joined(separator: "\n")
        case let value?:
            return String(describing: value)
        default:
            return ""
        }
    }

    // What a cut-down result ends with. Readers of a result's structure look for it to
    // know the end of the text is missing.
    static let truncationMarker = "\n… truncated"

    // What a consultation's result holds when the advisor gave no guidance. A call keeps
    // nothing but its result, so these sentences are also how the row tells the two
    // endings apart when the conversation is read back.
    static let advisorDeclined = "Advisor declined to advise on this request"
    static let advisorUnavailable = "Advisor unavailable"
    // Written by the app, not the CLI: the main loop moved on before any answer the app
    // could read arrived.
    static let advisorUnread = "Advisor answer not read"

    // The API's own word for what went wrong goes in brackets after the sentence:
    // "overloaded", "max_uses_exceeded".
    static func advisorUnavailable(code: String?) -> String {
        code.map { "\(advisorUnavailable) (\($0))" } ?? advisorUnavailable
    }

    static func saysAdvisorUnavailable(_ result: String) -> Bool {
        result == advisorUnavailable
            || (result.hasPrefix("\(advisorUnavailable) (") && result.hasSuffix(")")
                && !result.contains("\n"))
    }

    // Shared with the Codex parser, which cuts its command output the same way.
    static func truncated(_ text: String) -> String {
        guard text.count > maxToolOutput else { return text }
        return String(text.prefix(maxToolOutput)) + truncationMarker
    }

    private static func pretty(_ value: Any?) -> String {
        guard let value, JSONSerialization.isValidJSONObject(value),
              let data = try? JSONSerialization.data(
                withJSONObject: value,
                options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
              let text = String(data: data, encoding: .utf8)
        else { return value.map { String(describing: $0) } ?? "" }
        return text
    }
}

// Newline framing for the CLI's stdout. Reads off a pipe do not line up with JSON lines,
// so a partial tail is held back until the rest of it arrives. The pipe's read handler
// runs on a background queue, hence the lock.
final class LineBuffer: Sendable {
    private let pending = Mutex(Data())

    // Split on bytes rather than on a decoded string: a chunk boundary can land in the
    // middle of a multi-byte character, which would decode as garbage.
    func lines(from data: Data) -> [String] {
        pending.withLock { pending in
            pending.append(data)
            var lines: [String] = []
            while let newline = pending.firstIndex(of: 0x0A) {
                lines.append(String(decoding: pending[pending.startIndex..<newline], as: UTF8.self))
                pending = pending[pending.index(after: newline)...]
            }
            // Re-base the slice so its dropped prefix is not carried around forever.
            pending = Data(pending)
            return lines
        }
    }

    // Whatever is left when the pipe closes: the last line may have no newline.
    func flush() -> [String] {
        pending.withLock { pending in
            let rest = String(decoding: pending, as: UTF8.self)
            pending = Data()
            return rest.isEmpty ? [] : [rest]
        }
    }
}
