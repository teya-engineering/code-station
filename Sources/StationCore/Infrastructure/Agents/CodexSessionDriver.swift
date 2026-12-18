import Foundation

// Codex's app server: a thread holds the conversation and a turn is one prompt's work.
// A turn that has ended can still have background terminals and agents running, so the
// conversation is only finished once a listing of them comes back empty.
package final class CodexSessionDriver: AgentSessionDriver {
    private enum Request {
        case initialize, session, send, cancel, steer
        case tasks(Int)
        case agentStatus(String, Int)
    }

    private let launch: AgentServerLaunch
    private let wire: AgentWire
    private var requests = AgentRequestTracker<Request>()
    private var sessionID: String?
    private var prompt = ""
    // Counted up with every turn, so a task listing asked for in an earlier turn can be
    // told apart and dropped.
    private var generation = 0
    private var idle = false
    private var hasStartedTurn = false
    private var waitingReported = false
    private var taskRequestPending = false
    private var taskPages: [[String: Any]] = []
    package private(set) var ending = false
    private var tasks: [BackgroundTask] = []
    private var agents: [String: BackgroundTask] = [:]
    private var agentReads: Set<String> = []
    private var terminals: [BackgroundTask] = []
    private var usageBaseline: [String: Int]?
    private var activeTurnID: String?
    private var questions: [String: (id: Any, params: [String: Any])] = [:]
    package init(launch: AgentServerLaunch, wire: AgentWire) {
        self.launch = launch
        self.wire = wire
    }

    package var hasActiveTurn: Bool { !ending && activeTurnID != nil }

    package func start(_ prompt: String) {
        self.prompt = prompt
        request("initialize", ["clientInfo": ["name": "code_station", "version": "1.0"],
                               "capabilities": ["experimentalApi": true]], as: .initialize)
    }

    package func send(_ prompt: String) -> Bool {
        guard sessionID != nil else { return false }
        sendPrompt(prompt)
        return true
    }

    package func steer(_ prompt: String) -> Int? {
        guard !ending, let sessionID, let activeTurnID else { return nil }
        let id = requests.insert(.steer, at: Date())
        wire.request(id, "turn/steer", ["threadId": sessionID, "expectedTurnId": activeTurnID,
                                        "input": [["type": "text", "text": prompt]]])
        return id
    }

    package func refresh(at date: Date) -> Bool {
        guard !requests.hasExpired(at: date, timeout: 180) else { return false }
        if idle { requestTasks() }
        return true
    }

    package func cancel() -> Bool {
        guard let sessionID else { return false }
        ending = true
        idle = false
        request("thread/backgroundTerminals/clean", ["threadId": sessionID], as: .cancel)
        return true
    }

    private func request(_ method: String, _ params: [String: Any], as kind: Request) {
        wire.request(requests.insert(kind, at: Date()), method, params)
    }

    private func openSession() {
        var params = (try? JSONSerialization.jsonObject(with: launch.sessionParameters)) as? [String: Any] ?? [:]
        if let initial = params.removeValue(forKey: "initialPrompt") as? String { prompt = initial }
        request(launch.resume ? "thread/resume" : "thread/start", params, as: .session)
    }

    private func sendPrompt(_ prompt: String) {
        guard let sessionID else { return }
        generation += 1
        hasStartedTurn = false
        activeTurnID = nil
        idle = false
        waitingReported = false
        request("turn/start", ["threadId": sessionID,
                               "input": [["type": "text", "text": prompt]]], as: .send)
    }

    private func requestTasks(cursor: String? = nil) {
        guard let sessionID, cursor != nil || !taskRequestPending else { return }
        taskRequestPending = true
        var params: [String: Any] = ["threadId": sessionID]
        if let cursor { params["cursor"] = cursor }
        else { taskPages = [] }
        request("thread/backgroundTerminals/list", params, as: .tasks(generation))
    }

    // MARK: - Answers to the app's requests

    package func response(id: Int, _ message: AgentRPCMessage) -> [StreamEvent] {
        guard let kind = requests.remove(id) else { return [] }
        switch kind {
        case .tasks(let requestedGeneration) where ending || requestedGeneration != generation:
            taskRequestPending = false
            if idle, !ending { requestTasks() }
            return []
        case .agentStatus(let id, let requestedGeneration) where ending || requestedGeneration != generation:
            agentReads.remove(id)
            if agentReads.isEmpty {
                taskRequestPending = false
                if idle, !ending { requestTasks() }
            }
            return []
        default: break
        }
        // A steer that missed its turn is not the turn failing: the prompt is simply still
        // to be sent, which the runner handles.
        if case .steer = kind {
            if let error = message.error {
                return [.steerRejected(requestID: id, message: error.message)]
            }
            return [.steerAccepted(requestID: id)]
        }
        if let error = message.error {
            return [.finished(isError: true, message: "\(launch.agent.title) session request failed: "
                              + error.message)]
        }
        let result = message.result
        switch kind {
        case .initialize:
            wire.notify("initialized", [:])
            openSession()
        case .session:
            sessionID = (result["thread"] as? [String: Any])?["id"] as? String
            guard let sessionID else {
                return [.finished(isError: true, message: "The agent did not return a session ID.")]
            }
            sendPrompt(prompt)
            return [.initialized(sessionID: sessionID)]
        case .tasks:
            guard let raw = result["data"] as? [[String: Any]] else {
                return [.finished(isError: true, message: "The agent returned an unreadable background task list.")]
            }
            taskPages += raw
            if let cursor = result["nextCursor"] as? String, !cursor.isEmpty {
                requestTasks(cursor: cursor)
                return []
            }
            terminals = taskPages.compactMap { raw in
                guard let id = raw["processId"] as? String else { return nil }
                return BackgroundTask(id: id, kind: "local_bash", description: "Command \(id)",
                                      toolUseID: raw["itemId"] as? String,
                                      command: raw["command"] as? String)
            }
            // The listing covers terminals only. Each agent the turn started is asked
            // after in turn, and the answer waits until the last of them has replied.
            if !agents.isEmpty {
                agentReads = Set(agents.keys)
                for id in agentReads.sorted() {
                    request("thread/read", ["threadId": id, "includeTurns": false], as: .agentStatus(id, generation))
                }
                return []
            }
            return taskEvents()
        case .agentStatus(let id, _):
            agentReads.remove(id)
            if let thread = result["thread"] as? [String: Any] {
                if (thread["status"] as? [String: Any])?["type"] as? String != "active" {
                    agents.removeValue(forKey: id)
                } else if let name = thread["agentNickname"] as? String {
                    agents[id]?.agentName = name
                }
            }
            guard agentReads.isEmpty else { return [] }
            return taskEvents()
        case .cancel:
            if !requests.values.contains(where: { if case .cancel = $0 { return true }; return false }) {
                tasks = []
                return [.backgroundTasks([]), .finished(isError: false, message: nil)]
            }
        case .send, .steer:
            break
        }
        return []
    }

    private func taskEvents() -> [StreamEvent] {
        taskRequestPending = false
        tasks = terminals + agents.values.sorted { $0.id < $1.id }
        var events: [StreamEvent] = [.backgroundTasks(tasks)]
        if idle, !waitingReported || tasks.isEmpty {
            waitingReported = true
            events.append(.finished(isError: false, message: nil))
        }
        return events
    }

    // MARK: - What the agent says

    package func notification(_ method: String, _ params: [String: Any]) -> [StreamEvent] {
        if let thread = params["threadId"] as? String, thread != sessionID { return [] }
        switch method {
        case "turn/started":
            hasStartedTurn = true
            generation += 1
            idle = false
            waitingReported = false
            activeTurnID = (params["turn"] as? [String: Any])?["id"] as? String
            return [.turnStarted]
        case "turn/completed":
            guard hasStartedTurn else { return [] }
            activeTurnID = nil
            let turn = params["turn"] as? [String: Any] ?? [:]
            if turn["status"] as? String == "failed" || turn["status"] as? String == "interrupted" {
                return [.finished(isError: true, message: (turn["error"] as? [String: Any])?["message"] as? String
                                  ?? "The Codex turn was interrupted.")]
            }
            idle = true
            requestTasks()
        case "item/started", "item/completed":
            guard var item = params["item"] as? [String: Any] else { return [] }
            let complete = method == "item/completed"
            switch item["type"] as? String {
            case "agentMessage": item["type"] = "agent_message"
            case "commandExecution":
                item["type"] = "command_execution"
                item["aggregated_output"] = item["aggregatedOutput"]
                item["exit_code"] = item["exitCode"]
            case "fileChange":
                item["type"] = "file_change"
                item["changes"] = (item["changes"] as? [[String: Any]] ?? []).map { change in
                    var change = change
                    if let kind = change["kind"] as? [String: Any] { change["kind"] = kind["type"] }
                    return change
                }
            case "mcpToolCall": item["type"] = "mcp_tool_call"
            case "collabAgentToolCall":
                if complete {
                    for (id, raw) in item["agentsStates"] as? [String: [String: Any]] ?? [:] {
                        if ["running", "pendingInit"].contains(raw["status"] as? String ?? "") {
                            agents[id] = agents[id] ?? BackgroundTask(
                                id: id, kind: "local_agent", description: item["prompt"] as? String ?? "Background agent",
                                toolUseID: item["id"] as? String)
                        } else {
                            agents.removeValue(forKey: id)
                        }
                    }
                }
                item["type"] = "collab_tool_call"
                let tools = ["spawnAgent": "spawn_agent", "sendInput": "send_input",
                             "resumeAgent": "resume_agent", "closeAgent": "close_agent"]
                if let tool = item["tool"] as? String { item["tool"] = tools[tool] ?? tool }
                item["receiver_agents"] = item["receiverThreadIds"]
                item["agents_states"] = item["agentsStates"]
            case "webSearch": item["type"] = "web_search"
            case "reasoning":
                item["text"] = (item["summary"] as? [String] ?? []).joined(separator: "\n\n")
            case "contextCompaction":
                return complete ? [.compacted(preTokens: nil, postTokens: nil)] : []
            default: break
            }
            let envelope: [String: Any] = ["type": complete ? "item.completed" : "item.started", "item": item]
            let events = StreamEvent.codexEvents(envelope)
            if idle, complete { requestTasks() }
            return events
        case "thread/tokenUsage/updated":
            guard let usage = params["tokenUsage"] as? [String: Any],
                  let total = usage["total"] as? [String: Int],
                  let last = usage["last"] as? [String: Int] else { return [] }
            if let turnID = params["turnId"] as? String, turnID != activeTurnID {
                if usageBaseline == nil { usageBaseline = total }
                return []
            }
            if usageBaseline == nil {
                usageBaseline = total
                for (key, value) in last { usageBaseline?[key] = max(0, (total[key] ?? 0) - value) }
            }
            func grown(_ key: String) -> Int { max(0, (total[key] ?? 0) - (usageBaseline?[key] ?? 0)) }
            var reading = TurnUsage()
            reading.cacheReadTokens = grown("cachedInputTokens")
            reading.inputTokens = max(0, grown("inputTokens") - reading.cacheReadTokens)
            reading.outputTokens = grown("outputTokens")
            if let window = usage["modelContextWindow"] as? Int { reading.contextWindow = window }
            return [.usage(reading), .context(tokens: last["totalTokens"] ?? 0)]
        case "error":
            let error = params["error"] as? [String: Any] ?? [:]
            let message = error["message"] as? String ?? "Codex lost its connection."
            return params["willRetry"] as? Bool == true ? [.streamError(message)]
                : [.finished(isError: true, message: message)]
        default: break
        }
        return []
    }

    // MARK: - What the agent asks

    package func serverRequest(id: Any, method: String, params: [String: Any]) -> [StreamEvent] {
        switch method {
        case "item/tool/requestUserInput":
            let key = UUID().uuidString
            questions[key] = (id, params)
            return [.permissionRequest(.question(id: key, params["questions"] as? [[String: Any]] ?? []))]
        case "item/commandExecution/requestApproval", "item/fileChange/requestApproval":
            // Anything Codex still asks to approve falls outside the access the session
            // was started with, and the connection never widens that.
            wire.reply(to: id, ["decision": "decline"])
        default:
            wire.refuse(id, method: method)
        }
        return []
    }

    package func answer(_ request: PermissionRequest, with answer: PermissionAnswer) -> Bool {
        guard let pending = questions.removeValue(forKey: request.id) else { return false }
        let given: [String: String]
        if case .answers(let answers) = answer { given = answers } else { given = [:] }
        var answers: [String: Any] = [:]
        for question in pending.params["questions"] as? [[String: Any]] ?? [] {
            guard let id = question["id"] as? String,
                  let text = question["question"] as? String else { continue }
            answers[id] = ["answers": given[text].map { [$0] } ?? []]
        }
        wire.reply(to: pending.id, ["answers": answers])
        return true
    }
}
