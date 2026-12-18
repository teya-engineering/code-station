import Foundation
import Testing
@testable import MenuBarApp
@testable import StationCore

@MainActor
struct SwarmCanvasTests {
    @Test func presetsKeepTheBriefAndUseTheAvailableAgents() {
        let installed: [AgentKind] = [.codex, .claudeCode]
        var draft = SwarmDraft(lead: .codex, installed: installed)
        draft.task = "Cover the retry policy"
        #expect(draft.pattern == .automatic)
        draft.verifierAgent = .codex
        draft.choose(.review, installed: installed)
        #expect(draft.workers == 1 && draft.verifierAgent == .claudeCode)
        draft.verifies = false
        #expect(draft.pattern == nil && draft.hints.verifierAgent == nil)
        draft.stepWorkers(10)
        #expect(draft.shownWorkers == 8)
        draft.choose(.parallel, installed: installed)
        #expect(draft.workers == 3 && draft.verifies)
        draft.agent = .claudeCode
        draft.choose(.automatic, installed: installed)
        #expect(draft.workers == nil && draft.agent == .claudeCode)
        #expect(draft.task == "Cover the retry policy")
    }

    @Test func postsKeepTheirAddressesAndLinkToActualWork() throws {
        let start = Date(timeIntervalSince1970: 1000)
        func at(_ seconds: Int) -> Date { start.addingTimeInterval(Double(seconds)) }
        let lead = Swarm.Member(name: "coordinator", role: .coordinator, sessionID: UUID(), agent: .codex,
                                token: "lead", joinedAt: start)
        let worker = Swarm.Member(name: "delivery", role: .worker, sessionID: UUID(), agent: .codex,
                                  token: "worker", joinedAt: at(1))
        var swarm = Swarm(id: lead.sessionID, task: "Retry", coordinator: lead, createdAt: start)
        swarm.add(worker)
        swarm.add(.init(name: "tests", role: .worker, sessionID: UUID(), agent: .codex,
                        token: "tests", joinedAt: at(2)))
        let post = try swarm.post(from: "tests", text: "Handle timeouts", to: ["delivery"],
                                  kind: .problem, at: at(5)).get()
        let reply = try swarm.post(from: "delivery", text: "Fixed", to: ["tests"], at: at(15)).get()
        let run = ToolUse(id: "cmd", name: "Bash", input: #"{"command":"swift test"}"#,
                          result: "private output", startedAt: at(8), finishedAt: at(13))
        let legacy = ToolUse(id: "read", name: "Read", input: #"{"file_path":"/Retry.swift"}"#, result: "data")
        let messages = [
            ChatMessage(role: .assistant, tools: [legacy], date: at(-20)),
            ChatMessage(role: .assistant, tools: [run, legacy, ToolUse(id: "other", name: "Task", input: "{}")],
                        date: at(6))
        ]
        let log = SwarmActivity(swarm, messages: { $0 == worker.sessionID ? messages : [] }, now: at(60))
        #expect(log.work.map(\.date) == [at(6), at(8)])
        #expect(log.events.map(\.date) == log.events.map(\.date).sorted())
        #expect(log.elapsed(at(8)) == "00:08")
        #expect(log.nearest(to: 0) == 0)
        #expect(log.nearest(to: 1) == log.events.count - 1)
        let request = try #require(log.routes.first)
        #expect(request.post == post)
        let first = log.index(of: request.id)
        #expect(log.following(post, through: first).action == nil)
        let last = log.index(of: nil)
        let following = log.following(post, through: last)
        #expect(following.action?.date == at(6) && following.message?.post == reply)
        #expect(log.visible(through: last, member: "delivery", filter: .messages, query: "#1").map(\.id) == [request.id])
        #expect(log.visible(through: last, member: "tests", filter: .actions, query: "swift test").isEmpty)
        #expect(log.visible(through: last, member: nil, filter: .all, query: "missing").isEmpty)
        #expect(!Swarm.transcript(of: log.events.compactMap(\.post)).contains("private output"))

        let player = SwarmPlayback()
        player.seek(first, in: log, automatic: true)
        #expect(player.playing && !player.live)
        player.pick("tests")
        player.pick("delivery")
        #expect(!player.playing && player.chosen(in: log) == nil)
        player.filter = .messages
        player.query = "TIMEOUTS"
        player.inspect(request, in: log)
        #expect(player.member == "delivery" && player.query == "TIMEOUTS")
        #expect(player.chosen(in: log)?.id == request.id)
        let action = try #require(following.action)
        player.inspect(action, in: log)
        #expect(player.cursor == action.id && player.filter == .all && player.query.isEmpty)
        player.pick("delivery")
        #expect(player.member == nil && player.flight == nil)
        player.seek(last, in: log, automatic: true)
        #expect(player.live && !player.playing)
        #expect(player.chosen(in: log)?.post == reply)
    }

    @Test func theRecordedMergeReplacesTheEditsItIncludes() throws {
        let start = Date(timeIntervalSince1970: 10)
        let lead = Swarm.Member(name: "coordinator", role: .coordinator, sessionID: UUID(), agent: .codex, token: "a")
        var swarm = Swarm(id: lead.sessionID, task: "Edit", coordinator: lead, createdAt: start)
        let worker = Swarm.Member(name: "delivery", role: .worker, sessionID: UUID(), agent: .codex,
                                  token: "b", joinedAt: start)
        swarm.add(worker)
        let call = ToolUse(id: "edit", name: "Edit",
                           input: #"{"file_path":"/tmp/Retry.swift","old_string":"one\ntwo","new_string":"one\nthree"}"#,
                           result: "ok")
        let message = ChatMessage(role: .assistant, tools: [call], date: start.addingTimeInterval(1))
        swarm.recordMerge(of: "delivery", commits: 1, added: 6, removed: 2, at: start.addingTimeInterval(2))
        let log = SwarmActivity(swarm, messages: { $0 == worker.sessionID ? [message] : [] })
        let edit = try #require(log.work.first)
        #expect(edit.matches("Retry.swift"))
        #expect(log.totals(through: log.index(of: edit.id))?.added == 1)
        #expect(log.totals(through: log.index(of: nil))?.added == 6)
        swarm.remove("delivery", at: start.addingTimeInterval(3))
        let finished = SwarmActivity(swarm, messages: { $0 == worker.sessionID ? [message] : [] })
        #expect(finished.record.end == swarm.finishedAt && finished.work.isEmpty)
        #expect(finished.totals(through: finished.index(of: nil))?.removed == 2)
    }

    @Test func aBranchMovesThroughItsStagesAsTheRunIsReplayed() throws {
        let start = Date(timeIntervalSince1970: 1000)
        func at(_ seconds: Int) -> Date { start.addingTimeInterval(Double(seconds)) }
        let lead = Swarm.Member(name: "coordinator", role: .coordinator, sessionID: UUID(), agent: .codex,
                                token: "lead", joinedAt: start)
        let worker = Swarm.Member(name: "delivery", role: .worker, sessionID: UUID(), agent: .codex,
                                  token: "worker", joinedAt: at(5))
        var swarm = Swarm(id: lead.sessionID, task: "Retry", coordinator: lead, createdAt: start)
        swarm.add(worker)
        swarm.add(.init(name: "verifier", role: .verifier, sessionID: UUID(), agent: .codex,
                        token: "verifier", joinedAt: at(5)))
        _ = try swarm.post(from: "coordinator", text: "Add the backoff", to: ["delivery"], kind: .brief, at: at(10)).get()
        let test = ToolUse(id: "test", name: "Bash", input: #"{"command":"swift test"}"#, result: "ok",
                           startedAt: at(20), finishedAt: at(25))
        let commit = ToolUse(id: "commit", name: "Bash", input: #"{"command":"git commit -m \"Add backoff\""}"#,
                             result: "ok", startedAt: at(30), finishedAt: at(31))
        let messages = [ChatMessage(role: .assistant, tools: [test, commit], date: at(20))]
        _ = try swarm.post(from: "delivery", text: "Ready to check", to: ["verifier"], at: at(40)).get()
        _ = try swarm.post(from: "verifier", text: "Timeouts are not covered", to: ["delivery"],
                           kind: .problem, at: at(50)).get()
        swarm.recordMerge(of: "delivery", commits: 1, added: 6, removed: 2, at: at(60))
        let log = SwarmActivity(swarm, messages: { $0 == worker.sessionID ? messages : [] }, now: at(90))
        let member = try #require(swarm.member(named: "delivery"))
        func stage(_ seconds: Int) -> SwarmActivity.Stage {
            let index = log.events.lastIndex { $0.date <= at(seconds) } ?? 0
            return log.stage(of: member, through: index)
        }

        #expect(log.checkers == ["verifier"])
        #expect(log.work.map(\.isCommit) == [false, true])
        #expect(stage(0) == .notJoined)
        #expect(stage(10) == .briefed)
        #expect(stage(20) == .working)
        #expect(stage(40) == .inCheck)
        // A problem sent back does not take the branch out of the check.
        #expect(stage(50) == .inCheck)
        #expect(log.stage(of: member, through: log.events.count - 1) == .merged)
        #expect(SwarmActivity.Stage.merged.rawValue == 4)
    }

    @Test func eachLaneSaysWhatItsMemberIsDoing() throws {
        let start = Date(timeIntervalSince1970: 1000)
        func at(_ seconds: Int) -> Date { start.addingTimeInterval(Double(seconds)) }
        let lead = Swarm.Member(name: "coordinator", role: .coordinator, sessionID: UUID(), agent: .codex,
                                token: "lead", joinedAt: start)
        var swarm = Swarm(id: lead.sessionID, task: "Tokens", coordinator: lead, createdAt: start)
        for (name, role) in [("panes-1", Swarm.Role.worker), ("panes-2", .worker), ("verify", .verifier)] {
            swarm.add(.init(name: name, role: role, sessionID: UUID(), agent: .codex, token: name, joinedAt: at(5)))
        }
        let before = SwarmActivity(swarm, now: at(8))
        #expect(before.doing(of: lead, through: 0, finished: false) == "Splitting the task")
        _ = try swarm.post(from: "coordinator", text: "General pane", to: ["panes-1"], kind: .brief, at: at(10)).get()
        _ = try swarm.post(from: "coordinator", text: "Agents pane", to: ["panes-2"], kind: .brief, at: at(12)).get()
        _ = try swarm.post(from: "coordinator", text: "Build each branch", to: ["verify"], kind: .brief, at: at(14)).get()
        _ = try swarm.post(from: "panes-1", text: "Ready for check", to: ["verify"], at: at(20)).get()
        _ = try swarm.post(from: "panes-2", text: "Ready for check", to: ["verify"], at: at(25)).get()
        _ = try swarm.post(from: "verify", text: "The build fails", to: ["panes-1"], kind: .problem, at: at(30)).get()
        _ = try swarm.post(from: "verify", text: "panes-2 passes", to: ["coordinator"], kind: .signOff, at: at(40)).get()
        swarm.recordMerge(of: "panes-2", commits: 1, added: 4, removed: 1, at: at(45))
        _ = try swarm.post(from: "panes-1", text: "Fixed", to: ["verify"], at: at(50)).get()
        swarm.recordMerge(of: "panes-1", commits: 2, added: 9, removed: 3, at: at(60))
        let log = SwarmActivity(swarm, now: at(90))
        let verifier = try #require(swarm.member(named: "verify"))
        let worker = try #require(swarm.member(named: "panes-1"))
        func doing(_ member: Swarm.Member, _ seconds: Int) -> String {
            log.doing(of: member, through: log.events.lastIndex { $0.date <= at(seconds) } ?? 0, finished: false)
        }

        #expect(doing(verifier, 2) == "Not joined")
        #expect(doing(verifier, 15) == "Waiting for a report")
        #expect(doing(verifier, 20) == "Checking panes-1")
        // The oldest report is checked first, and a problem hands the branch back.
        #expect(doing(verifier, 25) == "Checking panes-1")
        #expect(doing(verifier, 30) == "Checking panes-2")
        #expect(doing(verifier, 40) == "Waiting for a report")
        #expect(doing(verifier, 50) == "Checking panes-1")
        #expect(doing(verifier, 60) == "Waiting for a report")
        // A worker's line is the step its branch has reached.
        #expect(doing(worker, 12) == "Briefed" && doing(worker, 20) == "In check" && doing(worker, 60) == "Merged")
        #expect(doing(lead, 30) == "Waiting for reports")
        #expect(doing(lead, 45) == "Waiting for reports")
        #expect(doing(lead, 60) == "All merged")
        #expect(log.doing(of: lead, through: log.events.count - 1, finished: true) == "Reported to you")
    }

    @Test func aRowOpensWhenPickedAndClosesWhenPickedAgain() throws {
        let start = Date(timeIntervalSince1970: 1000)
        let lead = Swarm.Member(name: "coordinator", role: .coordinator, sessionID: UUID(), agent: .codex,
                                token: "lead", joinedAt: start)
        var swarm = Swarm(id: lead.sessionID, task: "Retry", coordinator: lead, createdAt: start)
        swarm.add(.init(name: "delivery", role: .worker, sessionID: UUID(), agent: .codex,
                        token: "worker", joinedAt: start))
        let brief = try swarm.post(from: "coordinator", text: "Add the backoff", to: ["delivery"], kind: .brief,
                                   at: start.addingTimeInterval(5)).get()
        let report = try swarm.post(from: "delivery", text: "Done", to: ["coordinator"],
                                    at: start.addingTimeInterval(9)).get()
        let log = SwarmActivity(swarm, now: start.addingTimeInterval(30))
        let player = SwarmPlayback()
        // Nothing stands open until the person picks a row.
        #expect(player.opened(in: log) == nil)
        let first = log.events[log.index(of: Swarm.FeedItem.postID(brief.number))]
        let second = log.events[log.index(of: Swarm.FeedItem.postID(report.number))]
        player.toggle(first, in: log)
        #expect(player.opened(in: log)?.post == brief)
        player.toggle(second, in: log)
        #expect(player.opened(in: log)?.post == report)
        // A row that lies ahead of the moment on show is not open.
        player.cursor = first.id
        #expect(player.opened(in: log) == nil)
        player.cursor = nil
        player.toggle(second, in: log)
        #expect(player.opened(in: log) == nil && player.flight == nil)

        player.pick("delivery")
        player.toggle(first, in: log)
        player.replay()
        #expect(player.cursor == SwarmActivity.startID && player.playing && player.member == nil)
        #expect(log.index(of: player.cursor) == 0)

        #expect(SwarmActivity.span(0.42) == "0.4s")
        #expect(SwarmActivity.span(38) == "38s")
        #expect(SwarmActivity.span(125) == "2m 05s")
        #expect(SwarmActivity.elapsed(start.addingTimeInterval(172), since: start) == "02:52")
    }

    @Test func workersReportToTheCoordinatorWhenNobodyVerifies() throws {
        let start = Date(timeIntervalSince1970: 1000)
        let lead = Swarm.Member(name: "coordinator", role: .coordinator, sessionID: UUID(), agent: .codex,
                                token: "lead", joinedAt: start)
        var swarm = Swarm(id: lead.sessionID, task: "Retry", coordinator: lead, createdAt: start)
        swarm.add(.init(name: "delivery", role: .worker, sessionID: UUID(), agent: .codex,
                        token: "worker", joinedAt: start))
        _ = try swarm.post(from: "delivery", text: "Done", to: ["coordinator"],
                           at: start.addingTimeInterval(5)).get()
        let log = SwarmActivity(swarm, now: start.addingTimeInterval(30))
        let member = try #require(swarm.member(named: "delivery"))
        #expect(log.checkers == [Swarm.coordinatorName])
        #expect(log.stage(of: member, through: log.events.count - 1) == .inCheck)
    }

    @Test func aForkStartsAtItsBriefAndAMergeEndsOnTheTrunk() {
        let brief = CGPoint(x: 100, y: 30), trunk = CGPoint(x: 300, y: 30)
        let fork = WeaveLine(kind: .fork, from: brief, to: CGPoint(x: 100 + WeaveMetrics.bend, y: 150)).path(in: .zero)
        #expect(fork.trimmedPath(from: 0, to: 0.001).boundingRect.origin.x == brief.x)
        #expect(fork.currentPoint == CGPoint(x: 100 + WeaveMetrics.bend, y: 150))
        // It leaves the brief straight down, so it never runs along the trunk.
        #expect(fork.boundingRect.minX == brief.x && fork.boundingRect.minY == brief.y)

        let merge = WeaveLine(kind: .merge, from: CGPoint(x: 300 - WeaveMetrics.bend, y: 150), to: trunk).path(in: .zero)
        #expect(merge.currentPoint == trunk)
        #expect(merge.boundingRect.maxX == trunk.x)

        let near = WeaveLine(kind: .route(lanes: 1), from: brief, to: CGPoint(x: 100, y: 90)).path(in: .zero)
        let far = WeaveLine(kind: .route(lanes: 3), from: brief, to: CGPoint(x: 100, y: 210)).path(in: .zero)
        #expect(near.currentPoint?.x == brief.x && far.boundingRect.maxX > near.boundingRect.maxX)

        // A step never doubles back when its two ends are closer than a full bend.
        let step = WeaveLine(kind: .step(turn: 50), from: CGPoint(x: 46, y: 10), to: CGPoint(x: 54, y: 110)).path(in: .zero)
        #expect(step.boundingRect.minX == 46 && step.boundingRect.maxX == 54)
    }

    @Test(arguments: [true, false])
    func aDecisionReplacesTheRequestAndOnlyDenialHoldsMerges(allowed: Bool) async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, lead) = try fixture.coordinator(agent: .codex)
        let worker = try await fixture.add("delivery", to: lead.id)
        let store = try #require(fixture.swarms)
        let question = try #require(PermissionRequest.parse(id: "tool", request: [
            "tool_name": "Bash", "input": ["command": "swift test"]
        ], projectPath: ""))
        func log() throws -> SwarmActivity {
            SwarmActivity(try #require(store.swarm(lead.id)), question: { $0 == worker.id ? question : nil })
        }
        let player = SwarmPlayback()
        let before = try log()
        let request = try #require(player.chosen(in: before))
        #expect(request.request?.instanceID == question.instanceID)
        player.inspect(request, in: before)
        store.recordDecision(question, allowed: allowed, in: worker.id)
        store.recordDecision(question, allowed: allowed, in: worker.id)
        let after = try log()
        let decision = try #require(player.chosen(in: after))
        #expect(decision.id == request.id && decision.request == nil)
        #expect(store.swarm(lead.id)?.decisions?.count == 1)
        #expect((store.swarm(lead.id)?.mergesHeld == true) == !allowed)
        if !allowed {
            guard case .failure(let failure) = await store.merge("delivery", in: lead.id) else {
                Issue.record("A denial must block the next merge")
                return
            }
            #expect(failure.message.contains("on hold"))
            fixture.dropsDeliveries = true
            #expect(!store.resume(lead.id))
            #expect(store.swarm(lead.id)?.mergesHeld == true)
            fixture.dropsDeliveries = false
            #expect(store.resume(lead.id))
            #expect(fixture.delivered.last?.sessionID == lead.id)
            #expect(store.swarm(lead.id)?.mergesHeld != true)
            #expect(store.swarm(lead.id)?.decisions?.last?.allowed == false)
        }
        #expect(!store.resume(lead.id))
        fixture.busy = [worker.id]
        #expect(store.stopAll(lead.id) == 1)
        #expect(store.resume(lead.id))
        #expect(store.swarm(lead.id)?.coordinator?.stoppedAt == nil)
        #expect(store.swarm(lead.id)?.member(named: "delivery")?.stoppedAt != nil)
    }
}
