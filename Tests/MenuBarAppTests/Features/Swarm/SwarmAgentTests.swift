import Foundation
import Synchronization
import Testing
@testable import MenuBarApp
@testable import StationCore

// The board reaches each of the five agents through that agent's own way of taking an
// extra MCP server for one launch, and each agent reports a board call in a dialect of
// its own. These replay what each one sends.
struct SwarmAgentStreamTests {
    private static let board = SwarmBoardServer.serverName

    @Test func claudeCodesBoardCallIsRead() throws {
        let line = """
        {"type":"assistant","message":{"role":"assistant","content":[{"type":"tool_use","id":"t1",\
        "name":"mcp__\(Self.board)__board_post","input":{"text":"Parser done\\nDetails follow","to":["verifier"]}}]}}
        """
        guard case .toolUse(let tool)? = StreamEvent.parse(line).first else {
            Issue.record("expected a tool call, got \(StreamEvent.parse(line))")
            return
        }
        let call = try #require(SwarmToolCall(tool: tool))
        #expect(call.action == .post)
        #expect(call.argument == "Post · @verifier · Parser done")
        let presentation = ToolPresentation(tool: tool, projectPath: "/tmp")
        #expect(presentation.label == "Board · Post · @verifier · Parser done")
    }

    @Test func aPinAndAnUnpinSayWhatTheyName() throws {
        let pin = ToolUse(id: "1", name: "mcp__\(Self.board)__board_pin",
                          input: #"{"text":"Running the full suite\nabout 5 min","until_turn_ends":true}"#)
        #expect(try #require(SwarmToolCall(tool: pin)).argument == "Pin · Running the full suite")
        let unpin = ToolUse(id: "2", name: "mcp__\(Self.board)__board_unpin", input: #"{"number":3}"#)
        #expect(try #require(SwarmToolCall(tool: unpin)).argument == "Unpin · #3")
    }

    @Test func codexsBoardCallIsRead() throws {
        let events = StreamEvent.parseCodex("""
        {"type":"item.started","item":{"id":"item_7","item_type":"mcp_tool_call",\
        "server":"\(Self.board)","tool":"swarm_add_member","status":"in_progress"}}
        """)
        guard case .toolUse(let tool)? = events.first else {
            Issue.record("expected a tool call, got \(events)")
            return
        }
        #expect(try #require(SwarmToolCall(tool: tool)).action == .add)
    }

    @Test func copilotsBoardCallIsRead() throws {
        let events = CopilotStream().parse("""
        {"type":"tool.execution_start","data":{"toolCallId":"t5","toolName":"\(Self.board)-board_read",\
        "mcpServerName":"\(Self.board)","mcpToolName":"board_read","arguments":{}}}
        """)
        guard case .toolUse(let tool)? = events.first else {
            Issue.record("expected a tool call, got \(events)")
            return
        }
        #expect(try #require(SwarmToolCall(tool: tool)).action == .read)
    }

    @Test func kirosBoardCallIsRead() throws {
        let events = ACPStream(agent: .kiro).events([
            "sessionUpdate": "tool_call", "toolCallId": "mcp_1", "title": "@\(Self.board)/swarm_merge",
            "kind": "other", "status": "pending", "rawInput": ["name": "parser"],
        ])
        guard case .toolUse(let tool)? = events.first else {
            Issue.record("expected a tool call, got \(events)")
            return
        }
        #expect(try #require(SwarmToolCall(tool: tool)).action == .merge)
    }

    @Test func openCodesBoardCallIsRead() throws {
        let events = ACPStream(agent: .opencode).events([
            "sessionUpdate": "tool_call", "toolCallId": "c1", "name": "\(Self.board)_board_post",
            "title": "\(Self.board)_board_post", "kind": "other", "status": "in_progress",
            "rawInput": ["text": "@coordinator ready", "to": ["coordinator"]],
        ])
        guard case .toolUse(let tool)? = events.first else {
            Issue.record("expected a tool call, got \(events)")
            return
        }
        let call = try #require(SwarmToolCall(tool: tool))
        #expect(call.action == .post)
        #expect(call.subject == "@coordinator · @coordinator ready")
    }

    @Test func anotherServersCallIsNotTheBoards() {
        #expect(SwarmToolCall(tool: ToolUse(id: "1", name: "MCP", input: "github.board_post")) == nil)
        #expect(SwarmToolCall(tool: ToolUse(id: "2", name: "mcp__github__list_issues", input: "{}")) == nil)
        #expect(SwarmToolCall(tool: ToolUse(id: "3", name: "MCP", input: "\(Self.board).unknown")) == nil)
    }
}

// What each agent's launch is handed when its session is a swarm member, and that a
// session outside a swarm launches as it did before.
struct SwarmLaunchTests {
    private static let url = "http://127.0.0.1:50123/swarm/abc"

    private func configuration(_ agent: AgentKind, board: String? = url,
                               settings: SessionSettings = SessionSettings(),
                               mcpConfigPath: String? = nil) -> AgentLaunchConfiguration {
        let servers = agent.speaksACP && board != nil
            ? [ACPMCPServer(name: SwarmBoardServer.serverName, url: board, transport: "http")] : []
        return AgentLaunchConfiguration(agent: agent, settings: settings, defaults: SessionSettings(),
                                        prompt: "go", mcpConfigPath: mcpConfigPath,
                                        acpMCPServers: servers, swarmBoardURL: board)
    }

    private func value(after flag: String, in arguments: [String]) -> String? {
        arguments.firstIndex(of: flag).flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil }
    }

    @Test func claudeCodeIsHandedTheBoardAndMayUseIt() throws {
        let arguments = configuration(.claudeCode).arguments
        let config = try #require(value(after: "--mcp-config", in: arguments))
        #expect(config.contains(Self.url) && config.contains("\"type\":\"http\""))
        #expect(!arguments.contains("--strict-mcp-config"), "the session's own servers stay")
        #expect(value(after: "--allowedTools", in: arguments) == "mcp__\(SwarmBoardServer.serverName)")

        // With the person's servers switched off, the board is still the one it has.
        let off = configuration(.claudeCode, settings: SessionSettings(mcpServersEnabled: false)).arguments
        #expect(off.contains("--strict-mcp-config"))
        #expect(value(after: "--mcp-config", in: off)?.contains(Self.url) == true)

        let filtered = configuration(.claudeCode, mcpConfigPath: "/tmp/filtered.json").arguments
        let at = try #require(filtered.firstIndex(of: "--mcp-config"))
        #expect(filtered[at + 1] == "/tmp/filtered.json" && filtered[at + 2].contains(Self.url))
    }

    @Test func codexIsHandedTheBoardInBothOfItsLaunches() throws {
        let setting = "mcp_servers.\(SwarmBoardServer.serverName).url=\"\(Self.url)\""
        #expect(configuration(.codex).arguments.contains(setting))
        let server = try AgentServerLaunch(configuration: configuration(.codex), directory: "/tmp/project")
        #expect(server.arguments.contains(setting))
    }

    @Test func copilotIsHandedTheBoardInBothOfItsLaunches() throws {
        let config = try #require(value(after: "--additional-mcp-config", in: configuration(.copilot).arguments))
        let object = try #require(JSONSerialization.jsonObject(with: Data(config.utf8)) as? [String: Any])
        let entry = (object["mcpServers"] as? [String: Any])?[SwarmBoardServer.serverName] as? [String: Any]
        #expect(entry?["url"] as? String == Self.url)
        #expect(entry?["tools"] as? [String] == ["*"])
        let server = try AgentServerLaunch(configuration: configuration(.copilot), directory: "/tmp/project")
        #expect(server.arguments.contains("--additional-mcp-config"))
    }

    @Test func kiroAndOpenCodeOpenTheirSessionWithTheBoard() throws {
        for agent in [AgentKind.kiro, .opencode] {
            let launch = try AgentServerLaunch(configuration: configuration(agent), directory: "/tmp/project")
            let parameters = try #require(JSONSerialization.jsonObject(with: launch.sessionParameters) as? [String: Any])
            let servers = parameters["mcpServers"] as? [[String: Any]] ?? []
            #expect(servers.contains { $0["url"] as? String == Self.url && $0["type"] as? String == "http" },
                    "\(agent)")
            #expect(launch.hasSwarmBoard)
        }
    }

    @Test func aSessionOutsideASwarmLaunchesAsBefore() throws {
        for agent in AgentKind.allCases {
            let arguments = configuration(agent, board: nil).arguments
            #expect(!arguments.joined(separator: " ").contains(SwarmBoardServer.serverName), "\(agent)")
            #expect(!arguments.contains("--allowedTools") && !arguments.contains("--additional-mcp-config"))
        }
        #expect(configuration(.claudeCode, board: nil).arguments.contains("--mcp-config") == false)
    }
}

// Kiro and OpenCode ask before an MCP call. A member's board calls are answered by the
// app, and every other call still goes to the person.
struct SwarmACPPermissionTests {
    final class Output: Sendable {
        private let stored = Mutex<[Data]>([])
        func append(_ data: Data) { stored.withLock { $0.append(data) } }
        var messages: [[String: Any]] {
            stored.withLock { $0 }.compactMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] }
        }
    }

    private func opened(_ agent: AgentKind, board: Bool) throws -> (AgentSessionConnection, Output) {
        let output = Output()
        let configuration = AgentLaunchConfiguration(
            agent: agent, settings: SessionSettings(), defaults: SessionSettings(),
            swarmBoardURL: board ? "http://127.0.0.1:1/swarm/t" : nil)
        let connection = AgentSessionConnection(
            launch: try AgentServerLaunch(configuration: configuration, directory: "/tmp/project")) {
                output.append($0)
                return true
            }
        #expect(connection.start("go"))
        for result in [["protocolVersion": 1], ["sessionId": "s1"]] as [[String: Any]] {
            let request = try #require(output.messages.last)
            _ = connection.receive(try frame(["jsonrpc": "2.0", "id": try #require(request["id"]), "result": result]))
        }
        return (connection, output)
    }

    private func frame(_ object: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: object) + Data([0x0A])
    }

    private func ask(_ connection: AgentSessionConnection, agent: AgentKind, id: Int, tool: String) throws -> [StreamEvent] {
        let server = SwarmBoardServer.serverName
        let toolCall: [String: Any] = agent == .kiro
            ? ["toolCallId": "call_\(id)", "status": "pending", "title": "@\(server)/\(tool)"]
            : ["toolCallId": "call_\(id)", "name": "\(server)_\(tool)", "title": "\(server)_\(tool)",
               "kind": "other", "status": "pending", "rawInput": ["text": "@coordinator hi"]]
        var params: [String: Any] = [
            "sessionId": "s1", "toolCall": toolCall,
            "options": [["optionId": "once", "kind": "allow_once", "name": "Allow"],
                        ["optionId": "no", "kind": "reject_once", "name": "Reject"]],
        ]
        if agent == .kiro {
            params["_meta"] = ["kiro": ["consent": ["capability": "mcp", "resource": "\(server)/\(tool)"]]]
        }
        return connection.receive(try frame(["jsonrpc": "2.0", "id": id, "method": "session/request_permission",
                                             "params": params]))
    }

    private func answer(to id: Int, in output: Output) -> String? {
        let reply = output.messages.last { ($0["id"] as? Int) == id && $0["result"] != nil }
        return ((reply?["result"] as? [String: Any])?["outcome"] as? [String: Any])?["optionId"] as? String
    }

    @Test func aMembersBoardCallIsAllowedWithoutAsking() throws {
        for agent in [AgentKind.kiro, .opencode] {
            let (connection, output) = try opened(agent, board: true)
            let events = try ask(connection, agent: agent, id: 40, tool: "board_post")
            #expect(events.isEmpty, "\(agent) should not ask the person")
            #expect(answer(to: 40, in: output) == "once", "\(agent)")
        }
    }

    @Test func onlyAnExactBoardToolSkipsAsking() {
        let server = SwarmBoardServer.serverName
        func isBoard(_ call: ACPStream.Call?, _ toolCall: [String: Any] = [:]) -> Bool {
            ACPSessionDriver.isSwarmBoardCall(call, toolCall: toolCall)
        }
        #expect(isBoard(nil, ["title": "\(server)_board_post"]))
        #expect(isBoard(nil, ["title": "@\(server)/swarm_merge"]))
        #expect(isBoard(ACPStream.mcpCall(server: server, tool: "board_read")))
        // The agent writes the title, so a call that only borrows the server's name asks.
        #expect(!isBoard(nil, ["title": "\(server)-cleanup.sh --delete", "kind": "execute"]))
        #expect(!isBoard(nil, ["title": "\(server)_board_post && rm -rf build"]))
        #expect(!isBoard(nil, ["title": "\(server)_not_a_tool"]))
        #expect(!isBoard(ACPStream.mcpCall(server: server + "-other", tool: "board_post")))
        #expect(!isBoard(ACPStream.mcpCall(server: server, tool: "board_post_everything")))
    }

    @Test func outsideASwarmTheSameCallStillAsks() throws {
        for agent in [AgentKind.kiro, .opencode] {
            let (connection, output) = try opened(agent, board: false)
            let events = try ask(connection, agent: agent, id: 41, tool: "board_post")
            guard case .permissionRequest? = events.first else {
                Issue.record("\(agent): expected the person to be asked, got \(events)")
                continue
            }
            #expect(answer(to: 41, in: output) == nil)
        }
    }
}

// /swarm typed in the composer, through the real runner and a fake Claude Code.
@MainActor
struct SwarmCommandTests {
    private static let script = """
    printf '%s\\n' "$@" > "$folder/arguments"
    printf '%s' "$TMPDIR" > "$folder/tmpdir"
    IFS= read -r line
    printf '%s' "$line" > "$folder/prompt"
    printf '%s\\n' '{"type":"system","subtype":"init","session_id":"abc"}'
    printf '%s\\n' '{"type":"result","subtype":"success","is_error":false,"result":"briefed"}'
    cat > /dev/null
    """

    private static let hints = Swarm.TeamHints(workers: 3, workerAgent: .claudeCode, verifierAgent: .codex)

    @Test func swarmStartsACoordinatorTurnWithItsBoard() async throws {
        let harness = try RunnerHarness(agent: .claudeCode, script: Self.script)
        defer { harness.tearDown() }
        let id = harness.session.id
        var started: [(String, Swarm.TeamHints, UUID)] = []
        harness.runner.beginSwarm = { task, hints, sessionID in
            started.append((task, hints, sessionID))
            return .success("Run this task as a swarm, as its coordinator.\n\nTask: \(task)")
        }
        harness.runner.swarmLaunch = { sessionID in
            sessionID == id ? SwarmLaunch(url: "http://127.0.0.1:9/swarm/tok", systemPrompt: "You are @coordinator") : nil
        }

        #expect(harness.runner.startSwarm(task: " split the parser work ", hints: Self.hints, sessionID: id) == nil)
        #expect(await waitUntil { harness.runner.state(id) == .idle
                && FileManager.default.fileExists(atPath: harness.scratch.path("prompt").path) })

        #expect(started.map(\.0) == [" split the parser work "])
        #expect(started.first?.1 == Self.hints)
        // The transcript keeps the person's words and marks them as the swarm's task.
        let sent = try #require(harness.store.transcript(of: id).first { $0.role == .user })
        #expect(sent.text == "split the parser work")
        #expect(sent.swarmTask == true)
        let prompt = try String(contentsOf: harness.scratch.path("prompt"), encoding: .utf8)
        #expect(prompt.contains("Run this task as a swarm") && prompt.contains("Task:  split the parser work"))
        let arguments = try String(contentsOf: harness.scratch.path("arguments"), encoding: .utf8)
        #expect(arguments.contains("http://127.0.0.1:9/swarm/tok"))
        #expect(arguments.contains("You are @coordinator"))
    }

    // A screenshot given with the task reaches the coordinator by path, the way it would
    // from the composer, and the transcript shows it with the task.
    @Test func swarmTaskCarriesItsAttachments() async throws {
        let harness = try RunnerHarness(agent: .claudeCode, script: Self.script)
        defer { harness.tearDown() }
        let id = harness.session.id
        harness.runner.beginSwarm = { task, _, _ in .success("Run this task as a swarm.\n\nTask: \(task)") }
        let shot = Attachment(url: harness.scratch.path("screen.png"))

        #expect(harness.runner.startSwarm(task: "fix this layout", attachments: [shot],
                                          hints: Self.hints, sessionID: id) == nil)
        #expect(await waitUntil { harness.runner.state(id) == .idle
                && FileManager.default.fileExists(atPath: harness.scratch.path("prompt").path) })

        let sent = try #require(harness.store.transcript(of: id).first { $0.role == .user })
        #expect(sent.attachments == [shot.url.path])
        let prompt = try String(contentsOf: harness.scratch.path("prompt"), encoding: .utf8)
        #expect(prompt.contains("Run this task as a swarm") && prompt.contains("Attached files") && prompt.contains("screen.png"))
    }

    // A worker runs in a worktree of its own, so the folder pasted files are kept in is
    // named to it up front, or it could not open a screenshot the coordinator passes on.
    // Its scratch folder is named too, and is where its temporary files go.
    @Test func aMemberMayReadTheFoldersItsSwarmNames() async throws {
        let harness = try RunnerHarness(agent: .claudeCode, script: Self.script)
        defer { harness.tearDown() }
        let id = harness.session.id
        let pasted = harness.scratch.path("pasted").path
        let own = harness.scratch.path("member-scratch").path
        harness.runner.swarmLaunch = { sessionID in
            sessionID == id ? SwarmLaunch(url: "http://127.0.0.1:9/swarm/tok", systemPrompt: "You are @fix-1",
                                          readableDirectories: [pasted], scratchDirectory: own) : nil
        }

        harness.runner.send("look at the screenshot", sessionID: id)
        #expect(await waitUntil { FileManager.default.fileExists(atPath: harness.scratch.path("prompt").path) })

        let arguments = try String(contentsOf: harness.scratch.path("arguments"), encoding: .utf8)
            .split(separator: "\n").map(String.init)
        let flag = try #require(arguments.firstIndex(of: "--add-dir"))
        #expect(arguments[(flag + 1)...].contains(pasted))
        #expect(arguments[(flag + 1)...].contains(own))
        #expect(try String(contentsOf: harness.scratch.path("tmpdir"), encoding: .utf8) == own)
    }

    @Test func aRefusedSwarmSaysWhyAndRunsNothing() async throws {
        let harness = try RunnerHarness(agent: .claudeCode, script: Self.script)
        defer { harness.tearDown() }
        let id = harness.session.id
        harness.runner.beginSwarm = { _, _, _ in .failure(Swarm.Failure("Say what the team should do.")) }
        #expect(harness.runner.startSwarm(task: "", hints: Self.hints, sessionID: id)
                == Swarm.Failure("Say what the team should do."))
        // The panel says why, so nothing is written into the conversation.
        #expect(harness.store.transcript(of: id).isEmpty)
        try await Task.sleep(for: .milliseconds(200))
        #expect(!FileManager.default.fileExists(atPath: harness.scratch.path("arguments").path))
    }

    // Swarm is started from its seat, so a typed /swarm is a prompt like any other.
    @Test func slashSwarmIsNoLongerACommand() async throws {
        let harness = try RunnerHarness(agent: .claudeCode, script: Self.script)
        defer { harness.tearDown() }
        let id = harness.session.id
        var began = false
        harness.runner.beginSwarm = { _, _, _ in
            began = true
            return .failure(Swarm.Failure("unused"))
        }
        harness.runner.send("/swarm split the parser work", sessionID: id)
        #expect(await waitUntil { FileManager.default.fileExists(atPath: harness.scratch.path("prompt").path) })
        #expect(!began)
        #expect(!AgentCommands.appCommands(for: .claudeCode).contains { $0.name == "swarm" })
    }
}
