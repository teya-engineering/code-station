import AppKit
import Foundation
import SwiftUI
import Testing
@testable import MenuBarApp

// Hype mode draws the same turn the transcript lists. These hold it to that: every call
// is there, in order, with the outcome its receipt shows, and a replay is the same turn
// stopped sooner.
@MainActor
struct HypeTurnTests {
    static let root = "/repo"
    static let start = Date(timeIntervalSince1970: 1_000)

    static func tool(_ id: String, _ name: String, _ input: [String: Any], at offset: TimeInterval,
                     took: TimeInterval? = 1, result: String? = "ok", isError: Bool = false) -> ToolUse {
        let data = (try? JSONSerialization.data(withJSONObject: input, options: [.sortedKeys])) ?? Data()
        var tool = ToolUse(id: id, name: name, input: String(decoding: data, as: UTF8.self))
        tool.startedAt = start.addingTimeInterval(offset)
        tool.finishedAt = took.map { start.addingTimeInterval(offset + $0) }
        tool.result = took == nil ? nil : result
        tool.isError = isError
        return tool
    }

    static func todos(_ states: [String]) -> [String: Any] {
        ["todos": states.enumerated().map { ["content": "Step \($0.offset + 1)", "status": $0.element] }]
    }

    static func messages(tools: [ToolUse], answer: String = "") -> [ChatMessage] {
        var reply = ChatMessage(role: .assistant, text: answer)
        reply.tools = tools
        reply.date = start.addingTimeInterval(1)
        return [ChatMessage(role: .user, text: "Fix the retry", date: start), reply]
    }

    static let calls: [ToolUse] = [
        tool("plan-1", "TodoWrite", todos(["in_progress", "pending"]), at: 1),
        tool("read-1", "Read", ["file_path": "\(root)/src/api/retry.ts"], at: 2),
        tool("grep-1", "Grep", ["pattern": "retry"], at: 4,
             result: "src/api/client.ts:12: retry()\nsrc/jobs/worker.ts\nnot a path"),
        tool("edit-1", "Edit", ["file_path": "\(root)/src/api/retry.ts", "old_string": "a\nb", "new_string": "c"], at: 6),
        tool("plan-2", "TodoWrite", todos(["completed", "in_progress"]), at: 8),
        tool("bash-1", "Bash", ["command": "npm test"], at: 9, result: "1 failed\n", isError: true)
    ]

    static func turn(_ tools: [ToolUse] = calls, answer: String = "", live: HypeTurn.Live = .init()) -> HypeTurn {
        HypeTurn(messages: messages(tools: tools, answer: answer), projectPath: root, live: live) {
            HypeTurn.hits(in: $0, projectPath: root)
        }
    }

    @Test func everyCallIsThereInOrderWithItsOutcome() {
        let turn = Self.turn()
        let calls = turn.events.filter { $0.isCall }
        #expect(calls.map(\.id) == Self.calls.map(\.id))
        #expect(calls.map(\.kind) == [.other, .read, .search, .change, .other, .command])
        #expect(calls.last?.status == .failed)
        #expect(calls.dropLast().allSatisfy { $0.status == .done })

        // The same words the transcript's receipt ends on.
        for (event, tool) in zip(calls, Self.calls) {
            let node = ToolNode(tool: tool, children: [], order: 0)
            let presentation = ToolPresentationCache.presentation(for: tool, projectPath: Self.root)
            #expect(event.note == ActivitySpine.outcomeNote(node: node, presentation: presentation))
        }
    }

    @Test func aTurnWithNoPromptIsEmpty() {
        let turn = HypeTurn(messages: [], projectPath: Self.root, live: .init())
        #expect(turn.phase == .empty)
        #expect(turn.events.isEmpty)
        #expect(turn.elapsed(at: .now) == 0)
    }

    @Test func thePhaseFollowsTheRunner() {
        #expect(Self.turn(live: .init(busy: true)).phase == .running)
        #expect(Self.turn().phase == .done)
        let stopped = TurnEnding(started: Self.start, ended: Self.start.addingTimeInterval(20), outcome: .stopped)
        #expect(Self.turn(live: .init(ending: stopped)).phase == .stopped)
        #expect(Self.turn(live: .init(failed: true)).phase == .failed)
    }

    @Test func aCallStillRunningIsToldFromOneCutShort() {
        let open = Self.tool("bash-2", "Bash", ["command": "sleep 100"], at: 12, took: nil)
        let running = Self.turn(Self.calls + [open], live: .init(busy: true, activeTools: ["bash-2"]))
        #expect(running.events.last?.status == .running)
        let ended = Self.turn(Self.calls + [open])
        #expect(ended.events.last?.status == .interrupted)
    }

    @Test func theLastWordsOfAFinishedTurnAreItsAnswer() {
        let done = Self.turn(answer: "All fixed.")
        #expect(done.answer == "All fixed.")
        #expect(done.events.allSatisfy { $0.isCall })
        // While the turn runs the same words are still a thought on the tape.
        let running = Self.turn(answer: "All fixed.", live: .init(busy: true))
        #expect(running.answer.isEmpty)
        #expect(running.events.contains { $0.say == "All fixed." })
    }

    @Test func aPendingQuestionWaitsAtTheEndOfTheTape() {
        let request = PermissionRequest(id: "req-1", toolName: "Bash", title: "Run a command",
                                        subject: "git push", detail: "", input: Data(), suggestions: nil,
                                        alwaysTitle: nil, questions: [])
        let turn = Self.turn(live: .init(busy: true, question: request))
        #expect(turn.phase == .asking)
        #expect(turn.events.last?.kind == .waiting)
        #expect(turn.events.last?.subject == "git push")
        #expect(turn.events.last?.isCall == false)
    }

    @Test func captionsKeepFullProseAndSystemNoticesWithoutTurningThoughtsIntoUpdates() {
        let prose = String(repeating: "A complete paragraph with details.\n\n", count: 12)
            + "```swift\nlet answer = 42\n```"
        var messages = Self.messages(tools: Self.calls, answer: prose)
        messages[0].attachments = ["/repo/request.md"]
        messages[1].thinking = [.init(text: "A thought", textOffset: 0, toolOffset: 0)]
        messages.append(ChatMessage(role: .system, text: "Connection restored.", date: Self.start.addingTimeInterval(30)))
        var steering = ChatMessage(role: .user, text: "Keep the backoff.", date: Self.start.addingTimeInterval(31))
        steering.steered = true
        messages.append(steering)
        let turn = HypeTurn(messages: messages, projectPath: Self.root, live: .init(busy: true))

        #expect(turn.prompt == "Fix the retry")
        #expect(turn.messages.first?.attachments == ["/repo/request.md"])
        #expect(turn.updates.map(\.text) == [prose, "Connection restored.", "Keep the backoff."])
        #expect(turn.updates.map(\.role) == [.assistant, .system, .user])
        #expect(turn.events.contains { $0.say == "A thought" })
        #expect(turn.updates[0].text.count > 240)
    }

    @Test func theFinalAnswerStaysInHistoryAfterItsThinkingEventIsRemoved() throws {
        let turn = Self.turn(answer: "## Result\n\nAll fixed.\n\n```text\n24 tests passed\n``` hidden tail")
        let answer = try #require(turn.updates.last)
        #expect(answer.isAnswer)
        #expect(answer.text == turn.answer)
        #expect(answer.eventIndex > turn.lastIndex)
        #expect(turn.updates.count == 1)
    }

    @Test func captionsReplayTheWordsAtThePickedCallWithoutShowingTheFinalAnswer() throws {
        let first = "I will read the retry path."
        let second = "The key changes on each attempt."
        var message = ChatMessage(role: .assistant, text: first + second, date: Self.start.addingTimeInterval(1))
        var read = Self.tool("read", "Read", ["file_path": "/repo/retry.swift"], at: 2)
        read.textOffset = first.count
        message.tools = [read]
        let messages = [ChatMessage(role: .user, text: "Fix it", date: Self.start), message]
        let turn = HypeTurn(messages: messages, projectPath: Self.root, live: .init())
        let state = HypeStageState()
        #expect(state.caption(in: turn)?.text == second)
        state.moveMessage(-1, in: turn)
        #expect(state.caption(in: turn)?.text == first)
        #expect(state.replay(in: turn) == 0)
        #expect(turn.snapshot(upTo: state.replay(in: turn)).calls == 0)
        state.returnToLive()
        #expect(state.caption(in: turn)?.isAnswer == true)
    }

    @Test func readingAnEarlierCaptionSurvivesNewUpdatesUntilReturningToLive() {
        var turn = Self.turn(answer: "First update", live: .init(busy: true))
        let state = HypeStageState()
        state.follow(turn)
        turn.messages.append(.init(id: "second", role: .assistant, text: "Second update", date: .now, eventIndex: turn.lastIndex))
        state.moveMessage(-1, in: turn)
        let selected = state.caption(in: turn)
        turn.messages.append(.init(id: "third", role: .system, text: "Saved", date: .now, eventIndex: turn.lastIndex))
        #expect(state.caption(in: turn) == selected)
        #expect(state.replay(in: turn) != nil)
        state.returnToLive()
        #expect(state.caption(in: turn)?.id == "third")
        #expect(state.replay(in: turn) == nil)
    }

    @Test func pendingQuestionsCannotBeScrubbedAway() {
        var turn = Self.turn(answer: "Ready", live: .init(busy: true))
        turn.phase = .asking
        let state = HypeStageState()
        state.pick(0, in: turn)
        state.moveMessage(-1, in: turn)
        #expect(state.replay(in: turn) == nil)
        #expect(state.messageID == nil)
    }

    @Test func thePlanFollowsTheTodoList() {
        let turn = Self.turn()
        #expect(turn.plans.count == 2)
        #expect(turn.snapshot(upTo: 1).plan?.current == 0)
        let end = turn.snapshot()
        #expect(end.plan?.doneCount == 1)
        #expect(end.plan?.current == 1)
        // Calls are counted under the step that was in hand when they were made.
        #expect(end.stepCalls[0] == 4)
        #expect(end.stepCalls[1] == 2)
        #expect(turn.stepStarts.map(\.step) == [0, 1])
        #expect(turn.stepStarts.map(\.event) == [0, 4])
    }

    @Test func aReplayIsTheTurnStoppedSooner() {
        let turn = Self.turn()
        let early = turn.snapshot(upTo: 1)
        #expect(early.calls == 2)
        #expect(early.files.map(\.path) == ["src/api/retry.ts"])
        #expect(early.file("src/api/retry.ts")?.reads == 1)
        #expect(early.changedFiles == 0)

        let end = turn.snapshot()
        #expect(end.calls == 6)
        #expect(end.fails == 1)
        #expect(end.changedFiles == 1)
        let file = end.file("src/api/retry.ts")
        #expect(file?.reads == 1)
        #expect(file?.edits == 1)
        #expect(end.added == file?.added)
        #expect(end.removed == file?.removed)
        // Files a search turned up stand on the map without having been opened.
        #expect(end.file("src/api/client.ts")?.isTouched == false)
        #expect(end.file("src/jobs/worker.ts") != nil)
        #expect(end.files.count == 3)
    }

    @Test func aSearchNamesOnlyFiles() {
        var grep = ToolUse(id: "g", name: "Grep", input: "{}")
        grep.result = "/repo/a/b.swift:3: let x\nsome words here\nc/d.md\nfolder/\nc/d.md:9: again"
        #expect(HypeTurn.hits(in: grep, projectPath: "/repo") == ["a/b.swift", "c/d.md"])
        grep.isError = true
        #expect(HypeTurn.hits(in: grep, projectPath: "/repo").isEmpty)
    }

    // MARK: - Calls that overlap, delegate or say little

    @Test func aLongCallDoesNotPushBackTheCallsMadeWhileItRan() throws {
        let long = Self.tool("bash-long", "Bash", ["command": "npm run build"], at: 1, took: 10)
        let quick = Self.tool("read-quick", "Read", ["file_path": "/repo/a.ts"], at: 2, took: 1)
        let turn = Self.turn([long, quick])
        let read = try #require(turn.events.first { $0.id == "read-quick" })
        #expect(read.start == 2)
        #expect(read.end == 3)
        let build = try #require(turn.events.first { $0.id == "bash-long" })
        #expect(build.start == 1 && build.end == 11)
        // The turn still ends when its longest call does.
        #expect(turn.elapsed(at: .now) >= 11)
    }

    @Test func aCallStillRunningIsInHandEvenAfterALaterOneFinishes() {
        let long = Self.tool("bash-long", "Bash", ["command": "npm run build"], at: 1, took: nil)
        let quick = Self.tool("read-quick", "Read", ["file_path": "/repo/a.ts"], at: 2, took: 1)
        let turn = Self.turn([long, quick], live: .init(busy: true, activeTools: ["bash-long"]))
        let live = turn.snapshot()
        #expect(live.active?.id == "bash-long")
        #expect(HypeMapScene.Work(phase: turn.phase, active: live.active, replaying: false) == .command)
        // A replay shows the moment that was asked for.
        #expect(turn.snapshot(upTo: 1).active?.id == "read-quick")
    }

    @Test func whatASubAgentChangedCountsInTheTurnsTotals() throws {
        let agent = Self.tool("task-1", "Task", ["description": "Fix it", "prompt": "Fix it"], at: 1, took: 9)
        var edit = Self.tool("edit-sub", "Edit", ["file_path": "/repo/src/a.ts", "old_string": "a\nb", "new_string": "c"], at: 2)
        edit.parentID = "task-1"
        let turn = Self.turn([agent, edit])
        // The agent's own calls are not rows of their own.
        #expect(turn.events.filter { $0.isCall }.map(\.id) == ["task-1"])
        let end = turn.snapshot()
        let file = try #require(end.file("src/a.ts"))
        #expect(file.edits == 1)
        #expect(end.changedFiles == 1)
        #expect(end.added == file.added && end.removed == file.removed)
        #expect(end.added + end.removed > 0)
    }

    @Test func aChangeTooLargeToListStillCounts() {
        var command = Self.tool("bash-big", "Bash", ["command": "npm run codegen"], at: 1)
        command.written = WrittenChange(files: 40, added: 900, removed: 120, patch: nil)
        let end = Self.turn([command]).snapshot()
        #expect(end.files.isEmpty)
        #expect(end.changedFiles == 40)
        #expect(end.added == 900 && end.removed == 120)
    }

    @Test func aReplayLeftFromAnotherTurnIsDropped() {
        let state = HypeStageState()
        let turn = Self.turn()
        state.follow(turn)
        state.pick(2, in: turn)
        state.pinned = "src/api/retry.ts"
        #expect(state.replay(in: turn) == 2)

        // The next prompt has no calls yet, so the old index points at nothing.
        var messages = Self.messages(tools: Self.calls)
        messages.append(ChatMessage(role: .user, text: "And the tests", date: Self.start.addingTimeInterval(60)))
        let next = HypeTurn(messages: messages, projectPath: Self.root, live: .init(busy: true))
        #expect(next.events.isEmpty)
        #expect(state.replay(in: next) == nil)
        state.follow(next)
        #expect(state.scrub == nil && state.pinned == nil && !state.historyOpen)
    }

    @Test func aQuestionTakesTheStage() {
        let state = HypeStageState()
        state.scrub = 1
        state.pinned = "a.swift"
        state.historyOpen = true
        state.makeWayForQuestion()
        #expect(!state.claimsEscape)
    }

    @Test func theRunnersTroubleIsSaidInWords() {
        #expect(HypeTrouble(.stalled) == .stalled)
        #expect(HypeTrouble(.reconnecting("lost")) == .reconnecting)
        #expect(HypeTrouble(.waiting) == .waitingOnTask)
        #expect(HypeTrouble(.streaming) == nil)
        #expect(HypeTrouble(.failed("no")) == nil)
        let words = [HypeTrouble.stalled, .reconnecting, .waitingOnTask].map(\.word)
        #expect(Set(words).count == 3)
    }

    // MARK: - The map

    @Test func foldersBecomeSectorsBelowWhatEveryFileShares() {
        let layout = HypeMapLayout(files: ["src/api/a.ts", "src/api/b.ts", "src/jobs/c.ts", "/etc/hosts"])
        #expect(layout.sectors.map(\.name) == ["API", "JOBS", "OUTSIDE"])
        #expect(layout.nodes["src/api/a.ts"]?.sector == layout.nodes["src/api/b.ts"]?.sector)
        #expect(layout.nodes["src/api/a.ts"]?.angle != layout.nodes["src/api/b.ts"]?.angle)
        // A folder with more files gets the wider slice.
        let spans = layout.sectors.map { $0.end - $0.start }
        #expect(spans[0] > spans[1])
        #expect(abs(spans.reduce(0, +) + HypeMapLayout.gap * 3 - 360) < 0.001)
    }

    @Test func tooManyFoldersShareOneSector() {
        let layout = HypeMapLayout(files: (0..<12).map { "dir\($0)/file.swift" })
        #expect(layout.sectors.count == HypeMapLayout.maxSectors)
        #expect(layout.sectors.last?.name == "OTHER")
        #expect(layout.nodes.count == 12)
    }

    @Test func theCoreSaysWhatTheAgentIsDoing() {
        typealias Work = HypeMapScene.Work
        var read = HypeTurn.Event(id: "r", kind: .read)
        read.status = .running
        #expect(Work(phase: .running, active: read, replaying: false) == .reading)
        read.status = .done
        #expect(Work(phase: .running, active: read, replaying: false) == .thinking)
        #expect(Work(phase: .asking, active: read, replaying: false) == .waiting)
        #expect(Work(phase: .done, active: read, replaying: false) == .done)
        // A replay shows the moment, not how the turn ended.
        #expect(Work(phase: .done, active: read, replaying: true) == .reading)
        read.status = .failed
        #expect(Work(phase: .done, active: read, replaying: true) == .failed)
        #expect(Work(phase: .empty, active: nil, replaying: false) == .dormant)
        // Every state has its own word, so none is told by colour alone.
        let all: [Work] = [.dormant, .thinking, .reading, .searching, .changing, .command, .other,
                           .waiting, .done, .stopped, .failed]
        #expect(Set(all.map(\.word)).count == all.count)
    }

    @Test func theSceneShowsOnlyWhatHadHappened() {
        let turn = Self.turn()
        let layout = HypeMapLayout(files: turn.snapshot().files.map(\.path))
        let early = HypeMapScene(turn: turn, snapshot: turn.snapshot(upTo: 1), layout: layout,
                                 geometry: HypeMapGeometry(), replaying: true, hoveredFile: nil, hoveredEvent: nil)
        #expect(early.files.map(\.path) == ["src/api/retry.ts"])
        #expect(early.beam == "src/api/retry.ts")
        #expect(early.beamIsWork)
        #expect(!early.isLive)

        let live = HypeMapScene(turn: turn, snapshot: turn.snapshot(), layout: layout,
                                geometry: HypeMapGeometry(), replaying: false,
                                hoveredFile: "src/jobs/worker.ts", hoveredEvent: nil)
        #expect(live.files.count == 3)
        #expect(live.work == .done)
        // Pointing at a file draws a line to it without claiming the agent is on it.
        #expect(live.beam == "src/jobs/worker.ts")
        #expect(!live.beamIsWork)
        #expect(live.files.first { $0.path == "src/jobs/worker.ts" }?.isLit == true)
    }

    @Test func theMapFitsAboveTheCaptionAtNarrowWidths() {
        for width: CGFloat in [320, 500, 720, 1200] {
            let room = CGSize(width: width, height: HypeStage<EmptyView>.mapHeight(in: CGSize(width: width, height: 650)))
            let geometry = HypeStage<EmptyView>.geometry(in: room, showsPlan: width >= StageMetrics.planMinWidth)
            #expect(geometry.centre.x == width / 2)
            #expect(geometry.core.y - geometry.coreRadius >= 0)
            #expect(geometry.foot <= room.height)
            #expect(geometry.centre.x - StageMetrics.discRadius * geometry.scale >= 0)
            #expect(geometry.centre.x + StageMetrics.discRadius * geometry.scale <= width)
        }
    }

    // MARK: - What the person does

    @Test func escapePutsAwayTheNearestThingFirst() {
        let state = HypeStageState()
        #expect(!state.claimsEscape)
        state.historyOpen = true
        state.scrub = 2
        state.pinned = "a.swift"
        state.escape()
        #expect(!state.historyOpen && state.pinned != nil && state.scrub == 2)
        state.escape()
        #expect(state.pinned == nil && state.scrub == 2)
        state.escape()
        #expect(!state.claimsEscape)
    }

    @Test func pickingACallReplaysItAndPickingItAgainReturns() {
        let turn = Self.turn()
        let state = HypeStageState()
        state.pick(2, in: turn)
        #expect(state.scrub == 2)
        state.pick(2, in: turn)
        #expect(state.scrub == nil)
        // The newest call is the present, not a replay.
        state.pick(turn.lastIndex, in: turn)
        #expect(state.scrub == nil)
    }

    @Test func theModeIsKeptPerSession() {
        let mode = HypeMode()
        let one = UUID(), two = UUID()
        mode.set(true, for: one)
        #expect(mode.isOn(one) && !mode.isOn(two))
        mode.set(false, for: one)
        #expect(!mode.isOn(one))
    }

    // MARK: - Flights

    @Test func receiptsInSightFlyToTheirFilesAndThePromptToItsPlate() throws {
        let turn = Self.turn()
        let stage = CGRect(x: 200, y: 100, width: 1_100, height: 700)
        let prompt = try #require(turn.promptID)
        let frames: [HypeFlightFrames.Source: CGRect] = [
            .call("read-1"): CGRect(x: 260, y: 300, width: 500, height: 24),
            // Scrolled out of sight above the pane.
            .call("edit-1"): CGRect(x: 260, y: -400, width: 500, height: 24),
            // A command has no file to fly to.
            .call("bash-1"): CGRect(x: 260, y: 360, width: 500, height: 24),
            .prompt(prompt): CGRect(x: 900, y: 200, width: 300, height: 60)
        ]
        let mapFrame = CGRect(x: 20, y: 100, width: 1060, height: 320)
        let requestFrame = CGRect(x: 20, y: 20, width: 760, height: 72)
        let flights = HypeFlight.flights(turn: turn, frames: frames, stage: stage,
                                         mapFrame: mapFrame, requestFrame: requestFrame)
        #expect(flights.map(\.mark) == [.call(.read), .prompt])

        // A receipt lands on its file's place on the map, in the stage's own space.
        var geometry = HypeStage<EmptyView>.geometry(in: mapFrame.size, showsPlan: true)
        geometry.centre.x += mapFrame.minX
        geometry.centre.y += mapFrame.minY
        let layout = HypeMapLayout(files: turn.snapshot().files.map(\.path))
        let node = try #require(layout.nodes["src/api/retry.ts"])
        let landing = flights[0].flight.to
        #expect(abs(landing.midX - geometry.point(node).x) < 0.001)
        #expect(abs(landing.midY - geometry.point(node).y) < 0.001)
        #expect(flights[0].flight.from.minX == 60)

        #expect(flights[1].flight.to == requestFrame)
    }

    @Test func thePromptStillFliesToItsRibbonInANarrowPane() throws {
        let turn = Self.turn()
        let prompt = try #require(turn.promptID)
        let stage = CGRect(x: 0, y: 0, width: StageMetrics.planMinWidth - 1, height: 600)
        let flights = HypeFlight.flights(turn: turn, frames: [.prompt(prompt): CGRect(x: 300, y: 100, width: 300, height: 60)],
                                         stage: stage, mapFrame: .zero,
                                         requestFrame: CGRect(x: 20, y: 20, width: 400, height: 72))
        #expect(flights.map(\.mark) == [.prompt])
        #expect(HypeFlight.flights(turn: turn, frames: [:], stage: .zero,
                                  mapFrame: .zero, requestFrame: .zero).isEmpty)
    }

    @Test func rowsReportOnlyWhileArmed() {
        let frames = HypeFlightFrames()
        #expect(!frames.isArmed)
        frames.report(.call("old"), CGRect(x: 0, y: 0, width: 1, height: 1))
        frames.arm()
        // Arming starts from nothing, so a row that has since gone cannot fly.
        #expect(frames.isArmed && frames.frames.isEmpty)
        frames.report(.call("a"), CGRect(x: 1, y: 2, width: 3, height: 4))
        frames.disarm()
        #expect(!frames.isArmed && frames.frames.count == 1)
    }

    // MARK: - Motion

    private func scene(_ work: HypeMapScene.Work) -> HypeMapScene {
        let layout = HypeMapLayout(files: ["src/a.swift", "lib/b.swift"])
        var scene = HypeMapScene()
        scene.geometry = HypeMapGeometry(centre: CGPoint(x: 400, y: 300), scale: 1)
        scene.work = work
        scene.sectors = layout.sectors
        scene.files = layout.nodes.map { HypeMapScene.File(path: $0.key, node: $0.value, reads: 1, isActive: $0.key == "src/a.swift") }
        scene.beam = "src/a.swift"
        scene.beamIsWork = true
        return scene
    }

    @Test func nothingOnTheMapMovesUnderReduceMotion() {
        let all: [HypeMapScene.Work] = [.dormant, .thinking, .reading, .searching, .changing, .command,
                                        .other, .waiting, .done, .stopped, .failed]
        for work in all {
            let map = HypeMapView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
            var scene = scene(work)
            map.update(scene, hue: .white, moving: false)
            scene.failures = 1
            scene.finishes = 1
            scene.ignitions = 1
            map.update(scene, hue: .white, moving: false)
            #expect(map.loops.isEmpty, "\(work) left \(map.loops)")
            #expect(map.drawnFiles == ["src/a.swift", "lib/b.swift"])
        }
    }

    @Test func fileLabelsDoNotOverlapOnASmallMap() {
        let paths = (0..<20).map { "src/LongPaymentRetryPolicy\($0).swift" }
        let layout = HypeMapLayout(files: paths)
        let map = HypeMapView(frame: CGRect(x: 0, y: 0, width: 460, height: 180))
        var scene = HypeMapScene()
        scene.geometry = HypeStage<EmptyView>.geometry(in: map.bounds.size, showsPlan: false)
        scene.files = paths.map { .init(path: $0, node: layout.nodes[$0]!, reads: 1, edits: 1) }
        map.update(scene, hue: .white, moving: false)
        let labels = map.visibleFileLabelFrames
        #expect(!labels.isEmpty)
        #expect(labels.count < paths.count)
        #expect(map.drawnFiles.count == paths.count)
        for (index, frame) in labels.enumerated() {
            #expect(map.bounds.contains(frame))
            #expect(labels.dropFirst(index + 1).allSatisfy { !$0.intersects(frame) })
        }
    }

    @Test func theMapMovesWhileTheAgentWorksAndDriftsWhenItEnds() {
        let map = HypeMapView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        map.update(scene(.searching), hue: .white, moving: true)
        #expect(map.loops.contains("sweep"))
        #expect(map.loops.contains("spin"))
        map.update(scene(.command), hue: .white, moving: true)
        #expect(map.loops.contains("rings"))
        #expect(!map.loops.contains("sweep"))
        map.update(scene(.done), hue: .white, moving: true)
        #expect(map.loops.contains("spin") && !map.loops.contains("rings"))
        map.update(scene(.failed), hue: .white, moving: true)
        #expect(map.loops.isEmpty)
        // A replay holds the moment still enough to read.
        var replay = scene(.command)
        replay.isLive = false
        map.update(replay, hue: .white, moving: true)
        #expect(!map.loops.contains("flow"))
    }
}
