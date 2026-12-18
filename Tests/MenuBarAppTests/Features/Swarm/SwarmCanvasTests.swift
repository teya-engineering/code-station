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

    @Test func anotherRunStartsInItsOwnCheckout() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, lead) = try fixture.coordinator(agent: .codex)
        let second = try await SwarmActions.createCoordinator(from: lead, store: fixture.store,
                                                              worktrees: fixture.worktrees()).get()
        #expect(second.id != lead.id && second.projectID == lead.projectID && second.agent == lead.agent)
        #expect(fixture.store.workingDirectory(for: lead) != fixture.store.workingDirectory(for: second))
        #expect(fixture.swarms.swarm(lead.id) != nil)
        #expect(fixture.swarms.membership(of: second.id) == nil)
    }
}
