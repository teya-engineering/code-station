import AppKit
import Foundation
import Testing
@testable import MenuBarApp

// The tape is the turn on one line of time. These hold it to what a person relies on:
// a short call can be picked, the lens moves nothing outside itself, a replay says the
// same call the transcript does, and nothing moves on its own under Reduce Motion.
@MainActor
struct HypeTapeTests {
    private static func event(_ id: String, _ kind: Theme.CallKind, _ start: TimeInterval,
                              _ end: TimeInterval?) -> HypeTurn.Event {
        HypeTurn.Event(id: id, kind: kind, status: end == nil ? .running : .done, start: start, end: end)
    }

    private static func scene(_ turn: HypeTurn, at seconds: TimeInterval = 20, scrub: Int? = nil,
                              hoveredEvent: String? = nil, finishes: Int = 0) -> HypeTapeScene {
        HypeTapeScene(turn: turn, now: HypeTurnTests.start.addingTimeInterval(seconds), scrub: scrub,
                      hoveredEvent: hoveredEvent, hoveredFile: nil, finishes: finishes)
    }

    private static func running() -> HypeTurn {
        let open = HypeTurnTests.tool("bash-2", "Bash", ["command": "sleep 100"], at: 12, took: nil)
        return HypeTurnTests.turn(HypeTurnTests.calls + [open], live: .init(busy: true, activeTools: ["bash-2"]))
    }

    private static func view(_ scene: HypeTapeScene, moving: Bool, at seconds: TimeInterval = 20) -> HypeTapeView {
        let view = HypeTapeView(frame: NSRect(x: 0, y: 0, width: 800 + StageMetrics.tapeBleed * 2,
                                              height: StageMetrics.tapeHeight + StageMetrics.tapeFlagRoom))
        view.clock = { HypeTurnTests.start.addingTimeInterval(seconds) }
        view.update(scene, moving: moving)
        return view
    }

    // MARK: - Layout

    @Test func theLensSpreadsTheTapeAndLeavesItsEndsWhereTheyWere() {
        let layout = HypeTapeLayout(total: 300, ended: true, width: 1000, lens: .init(centre: 500))
        let reach = StageMetrics.tapeLensReach
        #expect(layout.warp(500) == 500)
        #expect(abs(layout.warp(500 - reach) - (500 - reach)) < 0.001)
        #expect(abs(layout.warp(500 + reach) - (500 + reach)) < 0.001)
        #expect(layout.warp(100) == 100)
        #expect(layout.warp(900) == 900)
        // At its centre the tape is drawn a little over three and a half times as wide.
        #expect(abs((layout.warp(501) - layout.warp(500)) - (StageMetrics.tapeLensStrength + 1)) < 0.1)
        // It never folds the tape over itself.
        let points = stride(from: CGFloat(0), through: 1000, by: 2).map(layout.warp)
        #expect(zip(points, points.dropFirst()).allSatisfy { $0 < $1 })
    }

    @Test func aShortCallIsWideEnoughToPickUnderTheLens() {
        // One second in five minutes is a little over three points on this tape.
        let events = [Self.event("think", .thinking, 0, 150), Self.event("read", .read, 150, 151),
                      Self.event("after", .thinking, 151, 300)]
        let plain = HypeTapeLayout(total: 300, ended: true, width: 1000)
        let x = plain.frame(of: events[1]).x + 1
        let spread = HypeTapeLayout(total: 300, ended: true, width: 1000, lens: .init(centre: x))
        #expect(plain.frame(of: events[1]).width < 4)
        #expect(spread.frame(of: events[1]).width > 10)
        // The call under the pointer is the same one whether the tape is spread or not,
        // and a call wins over the thought round it.
        #expect(plain.index(at: x, in: events) == 1)
        #expect(spread.index(at: x, in: events) == 1)
        #expect(plain.index(at: 200, in: events) == 0)
        #expect(plain.index(at: 1200, in: events) == nil)
    }

    @Test func aCallTooShortToSeeKeepsAWidthThatCanBeHit() {
        let layout = HypeTapeLayout(total: 3600, ended: true, width: 600)
        #expect(layout.frame(of: Self.event("read", .read, 100, 100.2)).width == StageMetrics.tapeMinBlock)
    }

    @Test func aRunningTurnKeepsRoomAheadAndAFinishedOneFillsTheLine() {
        let going = HypeTapeLayout(total: 300, ended: false, width: 1000)
        #expect(abs(going.live - 1000 / StageMetrics.tapeLead) < 0.001)
        #expect(HypeTapeLayout(total: 300, ended: true, width: 1000).live == 1000)
        // The first calls of a turn do not each fill the line.
        #expect(HypeTapeLayout(total: 4, ended: false, width: 1000).live < 100)
        // A call still running reaches the live edge.
        let frame = going.frame(of: Self.event("bash", .command, 200, nil))
        #expect(abs(frame.x + frame.width - going.live) < 0.001)
    }

    @Test func rulerMarksNeverCrowd() {
        for total: TimeInterval in [10, 90, 456, 3_000, 40_000] {
            for width: CGFloat in [300, 900, 2_000] {
                let layout = HypeTapeLayout(total: total, ended: false, width: width)
                let gap = CGFloat(layout.rulerStep / layout.span) * width
                #expect(gap >= StageMetrics.tapeTickGap || layout.rulerStep == 3_600)
                #expect(layout.minorStep < layout.rulerStep)
            }
        }
    }

    // MARK: - Scene

    @Test func aReplaySaysTheSameCallTheTranscriptDoes() {
        let turn = HypeTurnTests.turn()
        let scene = Self.scene(turn, scrub: 2)
        #expect(scene.flag?.verb == turn.events[2].verb)
        #expect(scene.flag?.subject == "call 3 of 6")
        #expect(scene.flag?.subject == "call \(turn.snapshot(upTo: 2).calls) of \(turn.snapshot().calls)")
        #expect(scene.lit.contains("grep-1"))
        // The step in hand at that call is the one the plan shows for it.
        #expect(scene.chapters.map(\.step) == [0, 1])
        #expect(scene.chapters.map(\.title) == ["Step 1", "Step 2"])
        #expect(scene.chapters.map(\.place) == [.current, .later])
        #expect(turn.snapshot(upTo: 2).plan?.current == 0)
    }

    @Test func theFlagNamesTheCallAtWorkAndGoesWhenTheTurnEnds() {
        let live = Self.scene(Self.running())
        #expect(live.phase == .live)
        #expect(live.flag?.subject == "sleep 100")
        #expect(live.flag?.time == .since(12))
        #expect(live.headTone == .kind(.command))
        #expect(live.chapters.last?.place == .current)

        let done = Self.scene(HypeTurnTests.turn())
        #expect(done.phase == .ended(well: true))
        #expect(done.flag == nil)
        #expect(done.headTone == .done)
        #expect(Self.scene(HypeTurnTests.turn(live: .init(failed: true))).phase == .ended(well: false))
    }

    @Test func blocksThatTouchTheSameFileLightTogether() {
        let scene = Self.scene(HypeTurnTests.turn(), hoveredEvent: "read-1")
        #expect(scene.lit == ["read-1", "edit-1"])
        #expect(Self.scene(HypeTurnTests.turn(), hoveredEvent: "bash-1").lit == ["bash-1"])
    }

    @Test func aFailedCallIsToldApartWithoutItsColour() {
        let turn = HypeTurnTests.turn()
        #expect(HypeTapeScene.tone(of: turn.events[5]) == .failed)
        #expect(turn.events[5].status == .failed)
    }

    // MARK: - What the person does

    @Test func aDragFollowsThePointerWithoutTogglingBack() {
        let turn = HypeTurnTests.turn()
        let state = HypeStageState()
        state.scrub(to: 2, in: turn)
        state.scrub(to: 2, in: turn)
        #expect(state.scrub == 2)
        state.scrub(to: 3, in: turn)
        #expect(state.replay(in: turn) == 3)
        // The newest call is the live edge.
        state.scrub(to: turn.lastIndex, in: turn)
        #expect(state.scrub == nil)
    }

    @Test func theTapeTakesNoInputWhileTheAgentAsks() {
        let request = PermissionRequest(id: "req-1", toolName: "Bash", title: "Run a command",
                                        subject: "git push", detail: "", input: Data(), suggestions: nil,
                                        alwaysTitle: nil, questions: [])
        let turn = HypeTurnTests.turn(live: .init(busy: true, question: request))
        let state = HypeStageState()
        state.scrub(to: 1, in: turn)
        state.pick(1, in: turn)
        #expect(state.scrub == nil)
        let scene = Self.scene(turn)
        #expect(scene.phase == .asking)
        #expect(scene.flag?.subject == "waiting for you")
        #expect(scene.headTone == .kind(.waiting))
    }

    // MARK: - Drawing

    @Test func blocksAreDrawnWhereThePointerLooksForThem() throws {
        let turn = Self.running()
        let view = Self.view(Self.scene(turn), moving: false)
        let layout = HypeTapeLayout(total: 20, ended: false, width: 800)
        for event in turn.events {
            let drawn = try #require(view.frame(ofEvent: event.id))
            let frame = layout.frame(of: event)
            #expect(abs(drawn.minX - frame.x) < 0.001)
            #expect(abs(drawn.width - frame.width) < 0.001)
        }
        #expect(abs(view.headX - layout.live) < 0.001)
        #expect(view.flagIsShown)
        #expect(view.flagText == [turn.events.last?.verb ?? "", "sleep 100", "0:08"])
        #expect(view.chapterTitles == ["Step 1", "Step 2"])
    }

    @Test func nothingOnTheTapeMovesUnderReduceMotion() {
        for turn in [Self.running(), HypeTurnTests.turn()] {
            let view = Self.view(Self.scene(turn), moving: false)
            view.point(at: 300)
            view.update(Self.scene(turn, scrub: 1, finishes: 1), moving: false)
            #expect(view.loops.isEmpty, "left \(view.loops)")
            #expect(view.sparkRate == 0)
            #expect(view.lens.strength == 0)
        }
    }

    @Test func theLiveEdgeMovesWhileTheAgentWorksAndRestsWhenTheTurnEnds() {
        let view = Self.view(Self.scene(Self.running()), moving: true)
        #expect(view.loops.contains("sheen"))
        #expect(view.loops.contains("glow"))
        #expect(view.sparkRate > 0)
        // A replay stands still at its call and marks where live is.
        view.update(Self.scene(Self.running(), scrub: 1), moving: true)
        #expect(view.loops.contains("pulse"))
        #expect(!view.loops.contains("glow"))
        #expect(view.flagText.contains("call 2 of 7"))

        view.update(Self.scene(HypeTurnTests.turn(), finishes: 1), moving: true)
        #expect(view.loops.isEmpty)
        #expect(view.sparkRate == 0)
        #expect(!view.flagIsShown)
        #expect(!view.isStepping)
    }

    @Test func theLensOpensUnderThePointerAndShutsWhenItLeaves() throws {
        let turn = Self.running()
        let view = Self.view(Self.scene(turn), moving: true)
        let before = try #require(view.frame(ofEvent: "read-1"))
        view.point(at: before.midX)
        #expect(view.lens.strength == 1)
        let spread = try #require(view.frame(ofEvent: "read-1"))
        #expect(spread.width > before.width * 2)
        #expect(spread.height > before.height)
        view.point(at: nil)
        let after = try #require(view.frame(ofEvent: "read-1"))
        #expect(abs(after.width - before.width) < 0.001)
    }

    @Test func aWaitingBlockGrowsWithTheTime() throws {
        let request = PermissionRequest(id: "req-1", toolName: "Bash", title: "Run a command",
                                        subject: "git push", detail: "", input: Data(), suggestions: nil,
                                        alwaysTitle: nil, questions: [])
        var asked = request
        asked.askedAt = HypeTurnTests.start.addingTimeInterval(12)
        let turn = HypeTurnTests.turn(live: .init(busy: true, question: asked))
        let id = try #require(turn.events.last?.id)
        let early = try #require(Self.view(Self.scene(turn, at: 60), moving: false, at: 60).frame(ofEvent: id))
        let late = try #require(Self.view(Self.scene(turn, at: 120), moving: false, at: 120).frame(ofEvent: id))
        #expect(late.width > early.width)
    }
}
