import Foundation

// Copilot's headless server. The session's access is set once, right after it opens,
// and the first prompt waits for that. A turn that has gone idle can still have
// background tasks running, so the conversation is only finished once a listing of them
// comes back empty.
package final class CopilotSessionDriver: AgentSessionDriver {
    private enum Request {
        case session, permissions, send, cancel, ignore
        case tasks(Int)
    }

    private let launch: AgentServerLaunch
    private let wire: AgentWire
    private let stream = CopilotStream()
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
    // Questions waiting on the person, by the id the card carries.
    private var questions: [String: Any] = [:]
    package init(launch: AgentServerLaunch, wire: AgentWire) {
        self.launch = launch
        self.wire = wire
    }

    package func start(_ prompt: String) {
        self.prompt = prompt
        var params = (try? JSONSerialization.jsonObject(with: launch.sessionParameters)) as? [String: Any] ?? [:]
        if let initial = params.removeValue(forKey: "initialPrompt") as? String { self.prompt = initial }
        request(launch.resume ? "session.resume" : "session.create", params, as: .session)
    }

    package func send(_ prompt: String) -> Bool {
        guard sessionID != nil else { return false }
        sendPrompt(prompt)
        return true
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
        for task in tasks {
            request("session.tasks.cancel", ["sessionId": sessionID, "id": task.id], as: .cancel)
        }
        request("session.abort", ["sessionId": sessionID], as: .cancel)
        return true
    }

    private func request(_ method: String, _ params: [String: Any], as kind: Request) {
        wire.request(requests.insert(kind, at: Date()), method, params)
    }

    private func sendPrompt(_ prompt: String) {
        guard let sessionID else { return }
        generation += 1
        hasStartedTurn = false
        idle = false
        waitingReported = false
        request("session.send", ["sessionId": sessionID, "prompt": prompt], as: .send)
    }

    private func requestTasks(cursor: String? = nil) {
        guard let sessionID, cursor != nil || !taskRequestPending else { return }
        taskRequestPending = true
        var params: [String: Any] = ["sessionId": sessionID]
        if let cursor { params["cursor"] = cursor }
        else { taskPages = [] }
        request("session.tasks.list", params, as: .tasks(generation))
    }

    // MARK: - Answers to the app's requests

    package func response(id: Int, _ message: AgentRPCMessage) -> [StreamEvent] {
        guard let kind = requests.remove(id) else { return [] }
        if case .tasks(let requestedGeneration) = kind, ending || requestedGeneration != generation {
            taskRequestPending = false
            if idle, !ending { requestTasks() }
            return []
        }
        if let error = message.error {
            return [.finished(isError: true, message: "\(launch.agent.title) session request failed: "
                              + error.message)]
        }
        let result = message.result
        switch kind {
        case .session:
            sessionID = result["sessionId"] as? String
            guard let sessionID else {
                return [.finished(isError: true, message: "The agent did not return a session ID.")]
            }
            request("session.permissions.configure", [
                "sessionId": sessionID, "approveAllToolPermissionRequests": true,
                "approveAllReadPermissionRequests": launch.fullAccess,
                "paths": ["unrestricted": launch.fullAccess, "additionalDirectories": launch.directories],
                "urls": ["unrestricted": launch.fullAccess]
            ], as: .permissions)
            return [.initialized(sessionID: sessionID)]
        case .permissions:
            guard result["success"] as? Bool == true else {
                return [.finished(isError: true, message: "Copilot could not apply the session access settings.")]
            }
            sendPrompt(prompt)
        case .tasks:
            guard let raw = result["tasks"] as? [[String: Any]] else {
                return [.finished(isError: true, message: "The agent returned an unreadable background task list.")]
            }
            taskPages += raw
            if let cursor = result["nextCursor"] as? String, !cursor.isEmpty {
                requestTasks(cursor: cursor)
                return []
            }
            taskRequestPending = false
            tasks = taskPages.compactMap { raw in
                guard let id = raw["id"] as? String,
                      ["running", "idle"].contains(raw["status"] as? String ?? "") else { return nil }
                return BackgroundTask(id: id, kind: raw["type"] as? String == "agent" ? "local_agent" : "local_bash",
                                      description: raw["description"] as? String,
                                      agentName: raw["displayName"] as? String,
                                      toolUseID: raw["toolCallId"] as? String, command: raw["command"] as? String)
            }
            var events: [StreamEvent] = [.backgroundTasks(tasks)]
            if idle, !waitingReported || tasks.isEmpty {
                waitingReported = true
                events.append(.finished(isError: false, message: nil))
            }
            return events
        case .cancel:
            if !requests.values.contains(where: { if case .cancel = $0 { return true }; return false }) {
                tasks = []
                return [.backgroundTasks([]), .finished(isError: false, message: nil)]
            }
        case .send, .ignore:
            break
        }
        return []
    }

    // MARK: - What the agent says

    package func notification(_ method: String, _ params: [String: Any]) -> [StreamEvent] {
        guard method == "session.event", params["sessionId"] as? String == sessionID,
              let event = params["event"] as? [String: Any] else { return [] }
        let data = event["data"] as? [String: Any] ?? [:]
        let root = data["parentToolCallId"] == nil && event["agentId"] == nil
        switch event["type"] as? String {
        case "assistant.turn_start" where root:
            hasStartedTurn = true
            generation += 1
            idle = false
            waitingReported = false
            return [.turnStarted]
        case "assistant.idle" where root, "session.idle" where root:
            guard hasStartedTurn else { return [] }
            idle = true
            requestTasks()
        case "session.background_tasks_changed":
            requestTasks()
        case "session.error":
            return [.finished(isError: true, message: data["message"] as? String ?? "Copilot session failed.")]
        case "permission.requested":
            // The configured policy handles allowed operations. Anything still asking
            // falls outside that policy; never silently broaden the session's access.
            if let requestID = data["requestId"] as? String, data["resolvedByHook"] as? Bool != true,
               let sessionID {
                request("session.permissions.handlePendingPermissionRequest", [
                    "sessionId": sessionID, "requestId": requestID,
                    "result": ["kind": "user-not-available"]
                ], as: .ignore)
            }
        default: break
        }
        return stream.events(event)
    }

    // MARK: - What the agent asks

    package func serverRequest(id: Any, method: String, params: [String: Any]) -> [StreamEvent] {
        guard method == "userInput.request" else {
            wire.refuse(id, method: method)
            return []
        }
        let key = UUID().uuidString
        questions[key] = id
        return [.permissionRequest(.question(id: key, [[
            "id": "answer", "question": params["question"] as? String ?? "",
            "options": (params["choices"] as? [String] ?? []).map { ["label": $0] },
        ]]))]
    }

    package func answer(_ request: PermissionRequest, with answer: PermissionAnswer) -> Bool {
        guard let id = questions.removeValue(forKey: request.id) else { return false }
        let given: [String: String]
        if case .answers(let answers) = answer { given = answers } else { given = [:] }
        wire.reply(to: id, ["answer": given.values.first ?? "", "wasFreeform": true])
        return true
    }
}
