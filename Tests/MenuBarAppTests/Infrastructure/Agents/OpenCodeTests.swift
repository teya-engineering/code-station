import Foundation
import Testing
@testable import MenuBarApp
@testable import StationCore

// The messages here are trimmed from what opencode 2.2.5 sent over ACP, recorded with
// its free models and no provider connected.
struct OpenCodeConnectionTests {
    @Test func opensASessionWithoutKirosExtrasAndSendsThePrompt() throws {
        let wire = try OpenCodeWire(addDirectories: ["/tmp/shared"])
        #expect(wire.connection.start("Fix the login retry"))
        let initialize = try wire.lastRequest()
        let capabilities = try #require((initialize["params"] as? [String: Any])?["clientCapabilities"]
                                        as? [String: Any])
        #expect(capabilities["_meta"] == nil)

        _ = try wire.respond(initialize, ["protocolVersion": 1])
        let open = try wire.lastRequest()
        #expect(open["method"] as? String == "session/new")
        let params = try #require(open["params"] as? [String: Any])
        #expect(params["additionalDirectories"] as? [String] == ["/tmp/shared"])
        _ = try wire.respond(open, ["sessionId": "ses_1"])
        #expect(try wire.lastRequest()["method"] as? String == "session/prompt")
    }

    @Test func launchesTheACPServerWithAskingRules() throws {
        let launch = try AgentServerLaunch(
            configuration: AgentLaunchConfiguration(agent: .opencode, settings: SessionSettings(),
                                                    defaults: SessionSettings()),
            directory: "/tmp/project")
        #expect(launch.arguments == ["acp"])
        let content = try #require(launch.environment[OpenCodeConfig.environmentVariable])
        let object = try #require(JSONSerialization.jsonObject(with: Data(content.utf8)) as? [String: Any])
        let rules = try #require(object["permissions"] as? [[String: String]])
        #expect(rules.first == ["action": "*", "resource": "*", "effect": "ask"])
        #expect(rules.contains(["action": "read", "resource": "*", "effect": "allow"]))
    }

    @Test func resumesWithoutAReplay() throws {
        let wire = try OpenCodeWire(resume: "ses_old")
        #expect(wire.connection.start("What did you create?"))
        _ = try wire.respond(wire.lastRequest(), ["protocolVersion": 1])
        let resume = try wire.lastRequest()
        #expect(resume["method"] as? String == "session/resume")
        #expect((resume["params"] as? [String: Any])?["sessionId"] as? String == "ses_old")
        let opened = try wire.respond(resume, [:])
        #expect(opened.contains { if case .initialized("ses_old") = $0 { true } else { false } })
    }

    @Test func leavesPlanModeThroughBuild() throws {
        let wire = try OpenCodeWire()
        try wire.open(options: [["id": "mode", "currentValue": "plan",
                                 "options": [["value": "build"], ["value": "plan"]]]])
        let set = try wire.lastRequest()
        #expect((set["params"] as? [String: Any])?["value"] as? String == "build")
    }

    @Test func theFirstUpdateStartsTheTurnAndTheNextChunkContinuesIt() throws {
        let wire = try OpenCodeWire()
        try wire.open()
        let first = try wire.update(KiroConnectionTests.chunk("agent_message_chunk", "Done"))
        let second = try wire.update(KiroConnectionTests.chunk("agent_message_chunk", "."))
        guard first.count == 2, case .turnStarted = first[0], case .textChunk("Done", false) = first[1],
              second.count == 1, case .textChunk(".", true) = second[0] else {
            Issue.record("Unexpected events: \(first + second)")
            return
        }
    }

    @Test func letsEditsInsideTheWorkspaceThroughWhenEditsAreAllowed() throws {
        let workspace = ScratchDirectory()
        let wire = try OpenCodeWire(directory: workspace.url.path)
        try wire.open()
        let events = try wire.askPermission(id: 1, kind: "edit", name: "edit",
                                            input: ["path": workspace.url.path + "/a.txt",
                                                    "oldString": "hi", "newString": "bye"])
        #expect(events.isEmpty)
        let reply = try wire.decode(#require(wire.output.messages.last))
        #expect(KiroConnectionTests.optionID(in: reply) == "once")
    }

    @Test func asksAboutEditsOutsideTheWorkspaceAndInEveryStepMode() throws {
        let workspace = ScratchDirectory()
        let outside = try OpenCodeWire(directory: workspace.url.path)
        try outside.open()
        let asked = try outside.askPermission(id: 1, kind: "edit", name: "edit",
                                              input: ["path": "/etc/hosts", "oldString": "a", "newString": "b"])
        guard case .permissionRequest(let request)? = asked.first else {
            Issue.record("Expected a permission request")
            return
        }
        #expect(request.toolName == "Edit")

        let manual = try OpenCodeWire(settings: SessionSettings(permissionMode: .manual),
                                      directory: workspace.url.path)
        try manual.open()
        let events = try manual.askPermission(id: 1, kind: "edit", name: "edit",
                                              input: ["path": workspace.url.path + "/a.txt"])
        #expect(events.contains { if case .permissionRequest = $0 { true } else { false } })
    }

    @Test func asksAboutCommandsWithTheCommandItself() throws {
        let wire = try OpenCodeWire()
        try wire.open()
        let events = try wire.askPermission(id: 0, kind: "execute", name: "shell", title: "echo hi > a.txt",
                                            input: ["command": "echo hi > a.txt", "workdir": "/tmp/project"])
        guard case .permissionRequest(let request)? = events.first else {
            Issue.record("Expected a permission request")
            return
        }
        #expect(request.toolName == "Bash")
        #expect(request.subject == "echo hi > a.txt")
        #expect(wire.connection.answer(request, with: .allowAlways))
        let reply = try wire.decode(#require(wire.output.messages.last))
        #expect(KiroConnectionTests.optionID(in: reply) == "always")
    }

    @Test func aFreeLimitReadsAsSignedOut() {
        #expect(SessionRunner.signedOut(.opencode, message: "Free usage limit reached. Connect a provider."))
        #expect(SessionRunner.lostConversation(.opencode).map {
            "OpenCode session request failed: Invalid params: session not found: ses_x".contains($0)
        } == true)
    }
}

struct OpenCodeStreamTests {
    @Test func thinkingToolsAndNewTurnsStartSeparateBlocks() {
        let stream = ACPStream(agent: .opencode)
        let chunk = KiroConnectionTests.chunk
        stream.beginTurn()
        var events = stream.events(chunk("agent_thought_chunk", "Check "))
        events += stream.events(chunk("agent_thought_chunk", "the file"))
        events += stream.events(chunk("agent_message_chunk", "Reading."))
        events += stream.events(["sessionUpdate": "tool_call", "toolCallId": "c1", "kind": "read",
                                 "rawInput": ["path": "a.txt"]])
        events += stream.events(chunk("agent_message_chunk", "Done."))
        stream.beginTurn()
        events += stream.events(chunk("agent_message_chunk", "Next."))

        guard events.count == 8,
              case .turnStarted = events[0],
              case .thinkingChunk("Check ", false) = events[1],
              case .thinkingChunk("the file", true) = events[2],
              case .textChunk("Reading.", false) = events[3],
              case .toolUse = events[4],
              case .textChunk("Done.", false) = events[5],
              case .turnStarted = events[6],
              case .textChunk("Next.", false) = events[7] else {
            Issue.record("Unexpected events: \(events)")
            return
        }
    }

    @Test func waitsForACallsInputBeforeShowingIt() {
        let stream = ACPStream(agent: .opencode)
        #expect(stream.events(["sessionUpdate": "tool_call", "toolCallId": "c1", "name": "shell",
                               "title": "shell", "kind": "execute", "status": "pending", "rawInput": [:]]).isEmpty)
        let shown = stream.events(["sessionUpdate": "tool_call_update", "toolCallId": "c1",
                                   "status": "in_progress", "kind": "execute", "title": "echo hi > a.txt",
                                   "rawInput": ["command": "echo hi > a.txt", "workdir": "/tmp"]])
        guard case .toolUse(let tool)? = shown.first else {
            Issue.record("Expected the call once its input arrived")
            return
        }
        #expect(tool.name == "Bash")
        #expect(tool.input.contains("echo hi > a.txt"))

        let done = stream.events(["sessionUpdate": "tool_call_update", "toolCallId": "c1", "status": "completed",
                                  "content": [["type": "content", "content": ["type": "text", "text": "(no output)"]]],
                                  "rawOutput": ["metadata": ["status": "completed", "exit": 0]]])
        guard case .toolResult(_, let output, let isError, let exitCode)? = done.first else {
            Issue.record("Expected the result")
            return
        }
        #expect(output == "(no output)")
        #expect(!isError)
        #expect(exitCode == 0)
    }

    @Test func namesOpenCodesToolsTheWayTheAppDrawsThem() {
        let edit = ACPStream.call(kind: "edit", title: "edit",
                                  input: ["path": "/tmp/a.txt", "oldString": "hi\n", "newString": "bye\n"])
        #expect(edit.name == "Edit")
        #expect(edit.input.contains("\"new_string\" : \"bye\\n\""))
    }

    @Test func countsCostFromWhereTheConversationStood() {
        let stream = ACPStream(agent: .opencode, costBaseline: 0.25)
        let events = stream.events(["sessionUpdate": "usage_update", "used": 5881, "size": 200_000,
                                    "cost": ["amount": 0.75, "currency": "USD"]])
        guard case .usage(let usage)? = events.first else {
            Issue.record("Expected usage")
            return
        }
        #expect(usage.costUSD == 0.5)
        #expect(usage.reportedCostTotal == 0.75)
        #expect(usage.contextWindow == 200_000)
        #expect(events.contains { if case .context(5881) = $0 { true } else { false } })

        let finished = stream.finish(result: ["stopReason": "end_turn",
                                              "usage": ["inputTokens": 2677, "outputTokens": 104,
                                                        "cachedReadTokens": 19968]])
        guard case .usage(let total)? = finished.first else {
            Issue.record("Expected the turn's tokens")
            return
        }
        #expect(total.inputTokens == 2677)
        #expect(total.outputTokens == 104)
        #expect(total.cacheReadTokens == 19968)
        #expect(total.costUSD == 0.5)
    }

    @Test func kiroIgnoresOpenCodesUsageReports() {
        let stream = ACPStream(agent: .kiro)
        #expect(stream.events(["sessionUpdate": "usage_update", "used": 10, "size": 100,
                               "cost": ["amount": 1.0, "currency": "USD"]]).isEmpty)
        #expect(stream.finish(result: ["usage": ["inputTokens": 5]]).isEmpty)
    }
}

struct OpenCodeConfigTests {
    @Test(arguments: ["\n", "\r\n"])
    func readsCommentsAndTrailingCommas(lineEnding: String) throws {
        let text = """
        {
          // the person's own rules
          "permissions": [
            {"action": "shell", "resource": "rm *", "effect": "deny"}, /* never */
            {"action": "webfetch", "resource": "https://example.com/*", "effect": "allow"},
          ],
          "note": "a // that is text, not a comment",
        }
        """
        let scratch = ScratchDirectory()
        let file = scratch.url.appendingPathComponent("opencode.jsonc")
        try text.replacingOccurrences(of: "\n", with: lineEnding)
            .write(to: file, atomically: true, encoding: .utf8)
        #expect(OpenCodeConfig.rules(in: file) == [
            ["action": "shell", "resource": "rm *", "effect": "deny"],
            ["action": "webfetch", "resource": "https://example.com/*", "effect": "allow"],
        ])
        #expect(OpenCodeConfig.plainJSON(#"{"a": "x // y"}"#) == #"{"a": "x // y"}"#)
    }

    @Test func thePersonsOwnRulesComeAfterTheApps() throws {
        let home = ScratchDirectory()
        let project = ScratchDirectory()
        let global = home.url.appendingPathComponent(".config/opencode")
        try FileManager.default.createDirectory(at: global, withIntermediateDirectories: true)
        try #"{"permissions":[{"action":"shell","resource":"rm *","effect":"deny"}]}"#
            .write(to: global.appendingPathComponent("opencode.json"), atomically: true, encoding: .utf8)
        try #"{"permissions":[{"action":"shell","resource":"npm test","effect":"allow"}]}"#
            .write(to: project.url.appendingPathComponent("opencode.json"), atomically: true, encoding: .utf8)

        let content = OpenCodeConfig.session(directory: project.url.path, environment: [:], home: home.url)
        let object = try #require(JSONSerialization.jsonObject(with: Data(content.utf8)) as? [String: Any])
        let rules = try #require(object["permissions"] as? [[String: String]])
        #expect(rules.first?["effect"] == "ask")
        #expect(Array(rules.suffix(2)) == [
            ["action": "shell", "resource": "rm *", "effect": "deny"],
            ["action": "shell", "resource": "npm test", "effect": "allow"],
        ])
    }

    @Test func aOneShotRunDeniesEverythingButReading() throws {
        func rules(_ readsFiles: Bool) throws -> [[String: String]] {
            let object = try #require(JSONSerialization.jsonObject(
                with: Data(OpenCodeConfig.oneShot(readsFiles: readsFiles).utf8)) as? [String: Any])
            return try #require(object["permissions"] as? [[String: String]])
        }
        #expect(try rules(false) == [["action": "*", "resource": "*", "effect": "deny"]])
        let review = try rules(true)
        #expect(review.first == ["action": "*", "resource": "*", "effect": "deny"])
        #expect(review.contains(["action": "read", "resource": "*", "effect": "allow"]))
        #expect(!review.contains { $0["effect"] == "ask" })
    }

    @Test func followsTheConfigFolderTheWayOpenCodeDoes() {
        let home = URL(fileURLWithPath: "/Users/someone")
        #expect(AgentKind.opencode.configDirectory(environment: [:], home: home).path
                == "/Users/someone/.config/opencode")
        #expect(AgentKind.opencode.configDirectory(environment: ["XDG_CONFIG_HOME": "/tmp/xdg"], home: home).path
                == "/tmp/xdg/opencode")
        #expect(AgentKind.opencode.configDirectory(environment: ["XDG_CONFIG_HOME": "relative"], home: home).path
                == "/Users/someone/.config/opencode")
    }
}

struct OpenCodeServiceTests {
    @Test func readsTheModelList() throws {
        let options = try #require(OpenCodeCLI.options(in: """
        opencode/big-pickle
        anthropic/claude-sonnet-4-5
        not a model
        opencode/big-pickle
        """))
        #expect(options.map(\.id) == ["opencode/big-pickle", "anthropic/claude-sonnet-4-5"])
        #expect(options[1].detail == "Through anthropic.")
    }

    @Test func readsConnectedProvidersWithoutAnyRequired() throws {
        #expect(OpenCodeCLI.account(in: Data("[]".utf8))?.providers == [])
        #expect(OpenCodeCLI.account(in: Data(#"[{"provider":"anthropic","type":"oauth"}]"#.utf8))?.providers
                == ["anthropic"])
        #expect(OpenCodeCLI.account(in: Data("nope".utf8)) == nil)
    }

    @Test func readsTheVersionAndChecksIt() {
        #expect(OpenCodeCLI.version(in: "opencode v2.2.5\n") == "2.2.5")
        #expect(AgentSwitch.versionNumber(from: "opencode v2.2.5", agent: .opencode) == "2.2.5")
        #expect(AgentKind.opencode.isOutdated("1.18.34") == true)
        #expect(AgentKind.opencode.isOutdated("2.2.5") == false)
    }

    @Test func readsAOneShotRun() {
        let parser = AgentStreamParser(agent: .opencode)
        #expect(parser.parse(#"{"type":"step_start","part":{"type":"step-start"}}"#).isEmpty)
        let text = parser.parse(#"{"type":"text","part":{"type":"text","text":"Looks fine."}}"#)
        #expect(text.contains { if case .text("Looks fine.") = $0 { true } else { false } })
        let failed = parser.parse(#"{"type":"error","error":{"type":"provider.free-limit","message":"Free usage limit reached."}}"#)
        #expect(failed.contains { if case .finished(true, "Free usage limit reached.") = $0 { true } else { false } })
    }

    @Test func handsOnlyHTTPServersToOpenCode() {
        let sse = Server(name: "events", args: [], url: "https://example.com/sse", type: "sse",
                         env: [], headers: [], disabled: false)
        let http = Server(name: "docs", args: [], url: "https://example.com/mcp", type: "http",
                          env: [], headers: [], disabled: false)
        #expect(ACPMCPServer.handedTo(SessionSettings(), from: [sse, http], agent: .opencode).map(\.name) == ["docs"])
        #expect(ACPMCPServer.handedTo(SessionSettings(), from: [sse, http], agent: .kiro).count == 2)
    }

    @Test func switchingCarriesTheAccessModeOver() {
        #expect(AgentAccess.claudeCode(.auto).nearest(on: .opencode) == .opencode(.acceptEdits))
        #expect(AgentAccess.kiro(.manual).nearest(on: .opencode) == .opencode(.manual))
        #expect(AgentAccess.opencode(.plan).nearest(on: .claudeCode) == .claudeCode(.plan))
        #expect(AgentAccess.codex(.fullAccess).nearest(on: .opencode) == .opencode(.acceptEdits))
    }
}

private final class OpenCodeWire {
    final class Output: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: [Data] = []
        var messages: [Data] { lock.withLock { stored } }
        func append(_ data: Data) { lock.withLock { stored.append(data) } }
    }

    let output = Output()
    let connection: AgentSessionConnection

    init(settings: SessionSettings = SessionSettings(), resume: String? = nil,
         directory: String = "/tmp/project", addDirectories: [String] = []) throws {
        let output = self.output
        connection = AgentSessionConnection(launch: try AgentServerLaunch(
            configuration: AgentLaunchConfiguration(agent: .opencode, settings: settings,
                                                    defaults: SessionSettings(), addDirectories: addDirectories,
                                                    resume: resume),
            directory: directory)) {
                output.append($0)
                return true
            }
    }

    func open(options: [[String: Any]]? = nil) throws {
        #expect(connection.start("Create a.txt"))
        _ = try respond(lastRequest(), ["protocolVersion": 1])
        var result: [String: Any] = ["sessionId": "ses_1"]
        if let options { result["configOptions"] = options }
        _ = try respond(lastRequest(), result)
    }

    func decode(_ bytes: Data) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
    }

    func lastRequest() throws -> [String: Any] { try decode(#require(output.messages.last)) }

    func respond(_ request: [String: Any], _ result: [String: Any]) throws -> [StreamEvent] {
        connection.receive(try frame(["jsonrpc": "2.0", "id": try #require(request["id"]), "result": result]))
    }

    func update(_ update: [String: Any]) throws -> [StreamEvent] {
        connection.receive(try frame(["jsonrpc": "2.0", "method": "session/update",
                                      "params": ["sessionId": "ses_1", "update": update]]))
    }

    // OpenCode's request carries the call's input itself, and names no consent.
    func askPermission(id: Int, kind: String, name: String, title: String? = nil,
                       input: [String: Any]) throws -> [StreamEvent] {
        connection.receive(try frame([
            "jsonrpc": "2.0", "id": id, "method": "session/request_permission",
            "params": [
                "sessionId": "ses_1",
                "toolCall": ["toolCallId": "call_\(id)", "name": name, "title": title ?? name, "kind": kind,
                             "status": "pending", "rawInput": input,
                             "locations": [["path": input["path"] ?? "/tmp/project"]]],
                "options": [
                    ["optionId": "once", "kind": "allow_once", "name": "Allow once"],
                    ["optionId": "always", "kind": "allow_always", "name": "Always allow"],
                    ["optionId": "reject", "kind": "reject_once", "name": "Reject"],
                ],
            ],
        ]))
    }

    private func frame(_ object: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: object) + Data([0x0A])
    }
}
