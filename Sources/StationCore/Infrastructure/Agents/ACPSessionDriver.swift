import Foundation

// The Agent Client Protocol, which Kiro and OpenCode both speak. A prompt is answered
// only when the whole turn ends, so there is no background work to ask after. The agent
// asks before a call its own settings do not already allow, and the session's access
// mode answers what it covers before anything goes to the person.
package final class ACPSessionDriver: AgentSessionDriver {
    private enum Request {
        case initialize, session, send
        // A session option set before the first prompt, such as the model. One that is
        // optional is skipped when the agent refuses it, rather than failing the turn.
        case configure(optional: Bool)
    }

    package struct Option: Equatable {
        package let id: String
        package let value: String
        package var optional = false
    }

    private let launch: AgentServerLaunch
    private let wire: AgentWire
    private let stream: ACPStream
    private var requests = AgentRequestTracker<Request>()
    private var sessionID: String?
    private var prompt = ""
    package private(set) var ending = false
    // Permission requests waiting on the person, by the id the card carries.
    private var permissions: [String: (id: Any, options: [[String: Any]])] = [:]
    // Session options still to be set before the first prompt goes out.
    private var pendingOptions: [Option] = []

    package init(launch: AgentServerLaunch, wire: AgentWire) {
        self.launch = launch
        self.wire = wire
        stream = ACPStream(agent: launch.agent, costBaseline: launch.costBaseline)
    }

    package func start(_ prompt: String) {
        self.prompt = prompt
        // The app reads and writes no files on the agent's behalf and runs no
        // terminals for it. It does run sign-in in a terminal of its own, which
        // is what the terminal-auth flag tells Kiro.
        var capabilities: [String: Any] = ["fs": ["readTextFile": false, "writeTextFile": false],
                                           "terminal": false]
        if launch.agent == .kiro { capabilities["_meta"] = ["terminal-auth": true] }
        request("initialize", [
            "protocolVersion": 1,
            "clientCapabilities": capabilities,
            "clientInfo": ["name": "code-station", "version": "1.0"],
        ], as: .initialize)
    }

    package func send(_ prompt: String) -> Bool {
        guard sessionID != nil else { return false }
        sendPrompt(prompt)
        return true
    }

    package func refresh(at date: Date) -> Bool {
        // A prompt is answered only when the whole turn ends, including time spent
        // waiting for permission. It is not a short-lived request.
        !requests.hasExpired(at: date, timeout: 180) { request in
            if case .send = request { return false }
            return true
        }
    }

    package func cancel() -> Bool {
        guard let sessionID else { return false }
        ending = true
        // The cancel is a notification. The prompt it stops answers with a cancelled
        // stop reason, which is what ends the turn.
        wire.notify("session/cancel", ["sessionId": sessionID])
        return true
    }

    private func request(_ method: String, _ params: [String: Any], as kind: Request) {
        wire.request(requests.insert(kind, at: Date()), method, params)
    }

    private func openSession() {
        var params = (try? JSONSerialization.jsonObject(with: launch.sessionParameters)) as? [String: Any] ?? [:]
        if let initial = params.removeValue(forKey: "initialPrompt") as? String { prompt = initial }
        // Loading answers without the id it loaded, so the id asked for is the one kept.
        // OpenCode can resume without replaying the conversation, which the app
        // already holds; Kiro can only load it.
        sessionID = launch.resume ? params["sessionId"] as? String : nil
        let reopen = launch.agent == .opencode ? "session/resume" : "session/load"
        request(launch.resume ? reopen : "session/new", params, as: .session)
    }

    private func sendPrompt(_ prompt: String) {
        guard let sessionID else { return }
        stream.beginTurn()
        request("session/prompt", ["sessionId": sessionID,
                                   "prompt": [["type": "text", "text": prompt]]], as: .send)
    }

    private func configureOrSend() {
        guard let sessionID else { return }
        guard !pendingOptions.isEmpty else {
            sendPrompt(prompt)
            return
        }
        let option = pendingOptions.removeFirst()
        request("session/set_config_option",
                ["sessionId": sessionID, "configId": option.id, "value": option.value],
                as: .configure(optional: option.optional))
    }

    // MARK: - Answers to the app's requests

    package func response(id: Int, _ message: AgentRPCMessage) -> [StreamEvent] {
        guard let kind = requests.remove(id) else { return [] }
        if case .configure(optional: true) = kind, let error = message.error {
            SessionLog.note("\(launch.agent.rawValue) skipped a session option: \(error.message)")
            configureOrSend()
            return []
        }
        let title = launch.agent.title
        if let error = message.error {
            return [.finished(isError: true, message: "\(title) session request failed: " + error.message)]
        }
        let result = message.result
        switch kind {
        case .initialize:
            openSession()
        case .session:
            sessionID = sessionID ?? result["sessionId"] as? String
            guard let sessionID else {
                return [.finished(isError: true, message: "\(title) did not return a session ID.")]
            }
            pendingOptions = Self.sessionOptions(current: result["configOptions"] as? [[String: Any]],
                                          model: launch.model,
                                          planning: launch.permissionMode == .plan)
            configureOrSend()
            return [.initialized(sessionID: sessionID)]
        case .configure:
            configureOrSend()
        case .send:
            // The prompt's answer is the end of the turn: there is nothing else to wait
            // on, and no request the turn made can still be answered.
            permissions = [:]
            var events = stream.finish(result: result)
            switch result["stopReason"] as? String {
            case "refusal":
                events.append(.finished(isError: true, message: "\(title) declined to answer this request."))
            case "max_tokens":
                events.append(.finished(isError: true, message: "\(title) stopped: the reply reached its length limit."))
            case "max_turn_requests":
                events.append(.finished(isError: true, message: "\(title) stopped: the turn made too many model requests."))
            default:
                events.append(.finished(isError: false, message: nil))
            }
            return events
        }
        return []
    }

    // The options a session is opened with before its first prompt: the model the
    // session chose, and the agent's own planning mode for a plan-first session. An option
    // the session already has is not set again.
    package static func sessionOptions(current: [[String: Any]]?, model: String?,
                               planning: Bool) -> [Option] {
        let mode = current?.first { $0["id"] as? String == "mode" }
        func now(_ id: String) -> String? {
            current?.first { $0["id"] as? String == id }?["currentValue"] as? String
        }
        var wanted: [Option] = []
        if let model, now("model") != model { wanted.append(Option(id: "model", value: model)) }
        // Planning is asked for outright. Leaving it is only sent to a session the agent
        // says is still planning, which a resumed one can be. The way out is one of the
        // modes the agent lists (Kiro's "vibe", OpenCode's "build"), and if it refuses, the
        // turn still goes ahead in plan mode, which only asks more of the person, never less.
        if planning {
            if now("mode") != "plan" { wanted.append(Option(id: "mode", value: "plan")) }
        } else if now("mode") == "plan" {
            let listed = selectValues(mode?["options"]).filter { $0 != "plan" }
            let leave = listed.first { $0 == "vibe" || $0 == "build" } ?? listed.first ?? "vibe"
            wanted.append(Option(id: "mode", value: leave, optional: true))
        }
        return wanted
    }

    // The values of a select option, whose choices can be listed flat or in groups.
    private static func selectValues(_ options: Any?) -> [String] {
        (options as? [[String: Any]] ?? []).flatMap { entry -> [String] in
            if let value = entry["value"] as? String { return [value] }
            return selectValues(entry["options"])
        }
    }

    // MARK: - What the agent says

    package func notification(_ method: String, _ params: [String: Any]) -> [StreamEvent] {
        guard method == "session/update", params["sessionId"] as? String == sessionID,
              let update = params["update"] as? [String: Any] else { return [] }
        return stream.events(update)
    }

    // MARK: - What the agent asks

    package func serverRequest(id: Any, method: String, params: [String: Any]) -> [StreamEvent] {
        guard method == "session/request_permission" else {
            wire.refuse(id, method: method)
            return []
        }
        let options = params["options"] as? [[String: Any]] ?? []
        let toolCall = params["toolCall"] as? [String: Any] ?? [:]
        let callID = toolCall["toolCallId"] as? String ?? ""
        let input = toolCall["rawInput"] as? [String: Any] ?? [:]
        let consent = ((params["_meta"] as? [String: Any])?["kiro"] as? [String: Any])?["consent"]
            as? [String: Any]
        // Kiro names what a call needs in its own consent note. OpenCode marks a change to
        // files by the call's kind and names the files in its input or its locations.
        let writes: [String]? = if launch.agent == .opencode {
            toolCall["kind"] as? String == "edit"
                ? Self.editedPaths(input: input, locations: toolCall["locations"]) : nil
        } else {
            consent?["capability"] as? String == "fs_write"
                ? (consent?["resource"] as? String).map { [$0] } : nil
        }
        if let writes, !writes.isEmpty, writes.allSatisfy(allowsWriteWithoutAsking),
           let allow = options.first(where: { $0["kind"] as? String == "allow_once" })?["optionId"] {
            wire.reply(to: id, ["outcome": ["outcome": "selected", "optionId": allow]])
            return []
        }
        let call = stream.call(callID)
            ?? (consent?["capability"] as? String == "mcp"
                ? (consent?["resource"] as? String).flatMap(ACPStream.mcpCall(resource:)) : nil)
            ?? (launch.agent == .opencode && !input.isEmpty
                ? ACPStream.call(kind: toolCall["kind"] as? String,
                                 title: toolCall["name"] as? String ?? toolCall["title"] as? String,
                                 input: input) : nil)
        // A swarm member's board is how it does its job at all, so its tools never ask.
        // A message board only works when asking first costs nothing, so neither do its.
        if (launch.hasSwarmBoard && Self.isSwarmBoardCall(call, toolCall: toolCall))
            || (launch.hasMessageBoard && Self.isMessageBoardCall(call, toolCall: toolCall)),
           let allow = options.first(where: { $0["kind"] as? String == "allow_once" })?["optionId"] {
            wire.reply(to: id, ["outcome": ["outcome": "selected", "optionId": allow]])
            return []
        }
        let key = UUID().uuidString
        permissions[key] = (id, options)
        return [.permissionRequest(.acp(id: key, call: call,
                                        title: toolCall["title"] as? String ?? "Tool",
                                        projectPath: launch.directory))]
    }

    // The files an OpenCode edit names: the one in its input, or every location it lists.
    private static func editedPaths(input: [String: Any], locations: Any?) -> [String] {
        if let path = (input["path"] ?? input["filePath"] ?? input["file_path"]) as? String {
            return [path]
        }
        return (locations as? [[String: Any]] ?? []).compactMap { $0["path"] as? String }
    }

    private func allowsWriteWithoutAsking(_ resource: String) -> Bool {
        guard [.acceptEdits, .auto].contains(launch.permissionMode), !resource.isEmpty else { return false }
        let absolute = resource.hasPrefix("/") ? resource : launch.directory + "/" + resource
        guard let path = Self.resolvedWritePath(absolute) else { return false }
        return ([launch.directory] + launch.directories).contains { root in
            guard let root = Self.resolvedWritePath(root) else { return false }
            return path == root || path.hasPrefix(root.hasSuffix("/") ? root : root + "/")
        }
    }

    private static func resolvedWritePath(_ path: String) -> String? {
        guard path.hasPrefix("/"), !path.contains("\0") else { return nil }
        var resolved = ""
        // Resolve links before consuming '..', even when the file or its parents are
        // still to be created. URL normalization alone can miss both cases.
        for component in path.split(separator: "/") {
            if component == "." { continue }
            if component == ".." {
                resolved = String(resolved.prefix(upTo: resolved.lastIndex(of: "/") ?? resolved.startIndex))
                continue
            }
            let candidate = resolved + "/" + component
            if let canonical = realpath(candidate, nil) {
                resolved = String(cString: canonical)
                free(canonical)
            } else {
                guard errno == ENOENT else { return nil }
                var attributes = stat()
                // A dangling link also fails realpath with ENOENT. It must ask, since
                // creating its target could otherwise turn this into an outside write.
                guard lstat(candidate, &attributes) != 0, errno == ENOENT else { return nil }
                resolved = candidate
            }
        }
        return resolved.isEmpty ? "/" : resolved
    }

    // Kiro names an MCP call "server.tool" once read; OpenCode may only name the tool in
    // its title, prefixed with the server. The agent writes the title, so only an exact
    // board tool name counts: a shell call titled after the server must still ask.
    package static func isSwarmBoardCall(_ call: ACPStream.Call?, toolCall: [String: Any]) -> Bool {
        isCall(call, toolCall: toolCall, to: SwarmBoardServer.serverName,
               tools: SwarmToolCall.Action.allCases.map(\.rawValue))
    }

    package static func isMessageBoardCall(_ call: ACPStream.Call?, toolCall: [String: Any]) -> Bool {
        isCall(call, toolCall: toolCall, to: MessageBoardTools.serverName,
               tools: MessageBoardToolCall.Action.allCases.map(\.rawValue))
    }

    private static func isCall(_ call: ACPStream.Call?, toolCall: [String: Any], to server: String,
                               tools: [String]) -> Bool {
        if let call, call.name == "MCP" {
            return tools.contains { call.input == "\(server).\($0)" }
        }
        let names = tools.flatMap { ["\(server)_\($0)", "@\(server)/\($0)"] }
        return [toolCall["title"], toolCall["name"]].compactMap { $0 as? String }.contains(where: names.contains)
    }

    package func answer(_ request: PermissionRequest, with answer: PermissionAnswer) -> Bool {
        guard let pending = permissions.removeValue(forKey: request.id) else { return false }
        // The agent names its own options; the answer picks the one of the matching kind.
        let kind = switch answer {
        case .allowAlways: "allow_always"
        case .deny, .revise: "reject_once"
        case .allowOnce, .allowAddingDirectory, .answers: "allow_once"
        }
        let option = pending.options.first { $0["kind"] as? String == kind }?["optionId"]
            ?? pending.options.first { $0["kind"] as? String == (answer.allows ? "allow_once" : "reject_once") }?["optionId"]
        let outcome: [String: Any] = option.map { ["outcome": "selected", "optionId": $0] }
            ?? ["outcome": "cancelled"]
        wire.reply(to: pending.id, ["outcome": outcome])
        return true
    }
}
