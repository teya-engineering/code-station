import AppKit
import Testing
@testable import MenuBarApp
@testable import StationCore

// The four stops a swarm's dialog and its room share, the pages the room's track opens,
// and the plan the dialog draws before the swarm starts.
@MainActor
struct SwarmTrackTests {
    private func swarm(workers: [String] = ["api"]) -> Swarm {
        let lead = Swarm.Member(name: "coordinator", role: .coordinator, sessionID: UUID(), agent: .codex, token: "t")
        var swarm = Swarm(id: lead.sessionID, task: "Move the retries", coordinator: lead)
        for name in workers {
            swarm.add(.init(name: name, role: .worker, sessionID: UUID(), agent: .codex, token: name))
        }
        return swarm
    }

    private func finished() -> Swarm {
        var swarm = swarm()
        swarm.remove("api")
        return swarm
    }

    @Test func theDialogFillsInTheFirstTwoStops() {
        let brief = SwarmTrack.wizard(step: .brief, creating: false)
        #expect(brief.map(\.title) == ["Brief", "Team", "Run", "Handover"])
        #expect(brief.map(\.state) == [.live, .ahead, .ahead, .ahead])
        #expect(brief[0].blocked == nil && brief[1].blocked == nil)
        #expect(brief[2].blocked == SwarmTrack.runAhead && brief[3].blocked == SwarmTrack.handoverAhead)

        let team = SwarmTrack.wizard(step: .team, creating: false)
        #expect(team.map(\.state) == [.done, .live, .ahead, .ahead])

        // Starting settles both steps, and the run is at work while the worktree is made.
        let creating = SwarmTrack.wizard(step: .team, creating: true)
        #expect(creating.map(\.state) == [.done, .done, .live, .ahead])
        #expect(creating[2].busy && creating[2].blocked == nil)
        #expect(creating[3].blocked == SwarmTrack.handoverAhead)
    }

    @Test func theRoomsTrackFollowsTheSwarm() {
        let working = SwarmTrack.room(.init(working: true, clock: "2:10"))
        #expect(working.map(\.state) == [.done, .done, .live, .ahead])
        #expect(working[2].value == "2:10" && working[2].busy)
        #expect(working[3].blocked == SwarmTrack.handoverAhead)
        #expect(working.prefix(3).allSatisfy { $0.blocked == nil && $0.hint != nil })

        let asking = SwarmTrack.room(.init(asking: true, working: true))
        #expect(asking[2].state == .needsYou)

        let ready = SwarmTrack.room(.init(ready: true, clock: "6:36"))
        #expect(ready.map(\.state) == [.done, .done, .done, .live])
        #expect(!ready[2].busy && ready[3].blocked == nil && !ready[3].busy)

        let sending = SwarmTrack.room(.init(ready: true, sending: true))
        #expect(sending[3].state == .live && sending[3].busy)

        let delivered = SwarmTrack.room(.init(ready: true, delivered: true))
        #expect(delivered.map(\.state) == [.done, .done, .done, .done])
    }

    @Test func aStopSaysHowItStandsInAWord() {
        #expect(StepTrack.Stop(title: "Run", state: .ahead).word == "not reached")
        #expect(StepTrack.Stop(title: "Run", state: .live).word == "current")
        #expect(StepTrack.Stop(title: "Run", state: .live, busy: true).word == "working")
        #expect(StepTrack.Stop(title: "Run", state: .needsYou).word == "needs you")
        #expect(StepTrack.Stop(title: "Run", state: .done).word == "done")
    }

    // With nothing picked the page follows the swarm: the run while the team works, and
    // the handover once there is a result.
    @Test func thePageFollowsTheSwarmUntilOneIsPicked() {
        let playback = SwarmPlayback()
        let working = swarm()
        let done = finished()
        #expect(playback.page(for: working) == .run)
        #expect(playback.page(for: done) == .handover)

        playback.open(.brief, in: working)
        #expect(playback.page(for: working) == .brief && !playback.pageForward)
        playback.open(.team, in: working)
        #expect(playback.page(for: working) == .team && playback.pageForward)

        // The handover has nothing to show before the team is done.
        playback.open(.handover, in: working)
        #expect(playback.page(for: working) == .run)
        #expect(playback.page(for: done) == .handover)

        playback.followSwarm()
        #expect(playback.picked == nil && playback.page(for: done) == .handover)
    }

    @Test func somethingThatPointsAtARowTurnsToTheRun() {
        let playback = SwarmPlayback()
        let done = finished()
        playback.showRun()
        #expect(playback.page(for: done) == .run && !playback.pageForward)
        playback.followSwarm()
        #expect(playback.page(for: done) == .handover && playback.pageForward)

        playback.open(.brief, in: done)
        playback.showRun()
        #expect(playback.page(for: done) == .run && playback.pageForward)
    }

    @Test func aPlanGivesEveryWorkerALaneAndKeepsItsMarksInOrder() {
        let plan = SwarmPlanLayout(width: 900, workers: 3, verifies: true)
        #expect(plan.lanes == 5 && plan.verifierLane == 4)
        #expect((0..<3).map(plan.lane) == [1, 2, 3])
        let forks = (0..<3).map(plan.fork)
        let checks = (0..<3).map(plan.check)
        let merges = (0..<3).map(plan.merge)
        #expect(forks == forks.sorted() && merges == merges.sorted())
        #expect(plan.hub < forks[0])
        #expect(forks[2] < checks[0])
        #expect(zip(checks, merges).allSatisfy { $0 < $1 })
        #expect(merges[2] < plan.node && plan.node < plan.chat && plan.chat < plan.width)
        #expect(plan.verifierEnd < plan.node)
        #expect((0..<3).allSatisfy { plan.spread($0) == 0 })
        #expect(plan.stages.map(\.word) == ["Brief", "Split", "Work", "Check", "Merge"])
        #expect(plan.stages.map(\.x) == plan.stages.map(\.x).sorted())

        let unchecked = SwarmPlanLayout(width: 900, workers: 3, verifies: false)
        #expect(unchecked.lanes == 4)
        #expect(unchecked.stages.map(\.word) == ["Brief", "Split", "Work", "Merge"])
    }

    // Eight workers on a narrow card still merge in order, after every fork.
    @Test func aLargeTeamClosesItsMergesUp() {
        let plan = SwarmPlanLayout(width: 620, workers: 8, verifies: true)
        let merges = (0..<8).map(plan.merge)
        #expect(merges == merges.sorted())
        #expect(merges[7] < plan.node)
        #expect(merges[1] - merges[0] < SwarmCanvasMetrics.planMergeStep)
        #expect(plan.fork(7) < plan.check(0))
    }

    // A team the coordinator sizes is drawn as a bundle on one lane, never as a count.
    @Test func anOpenTeamIsOneBundleOfLines() {
        let plan = SwarmPlanLayout(width: 900, workers: nil, verifies: true)
        #expect(plan.open && plan.workers == SwarmPlanLayout.bundle)
        #expect(plan.lanes == 3 && plan.verifierLane == 2)
        #expect((0..<3).map(plan.lane) == [1, 1, 1])
        let spreads = (0..<3).map(plan.spread)
        #expect(spreads == [SwarmCanvasMetrics.planBundle, 0, -SwarmCanvasMetrics.planBundle])
        #expect(SwarmPlanLayout(width: 900, workers: nil, verifies: false).lanes == 2)
    }

    @Test func theBriefPageSaysTheTeamInOneLine() {
        func seat(_ name: String, _ role: Swarm.Role, _ index: Int) -> SwarmCanvasSeat {
            SwarmCanvasSeat(id: name, name: name, role: role, agent: .codex, image: NSImage(), index: index,
                            standing: nil, status: "")
        }
        let lead = seat("coordinator", .coordinator, 0)
        #expect(SwarmBriefPage.teamLine([lead]) == "1 session: a coordinator.")
        #expect(SwarmBriefPage.teamLine([lead, seat("api", .worker, 0)]) == "2 sessions: a coordinator and a worker.")
        #expect(SwarmBriefPage.teamLine([lead, seat("api", .worker, 0), seat("ui", .worker, 1),
                                         seat("docs", .worker, 2), seat("verifier", .verifier, 0)])
                == "5 sessions: a coordinator, 3 workers and a verifier.")
    }

    // The dialog's card has one size, and gives way only to a pane too small to hold it.
    @Test func theDialogKeepsItsSizeWhileThePaneHasRoom() {
        #expect(SwarmWizardHost.card(in: CGSize(width: 1440, height: 900))
                == CGSize(width: SwarmCanvasMetrics.wizardWidth, height: SwarmCanvasMetrics.wizardHeight))
        let small = SwarmWizardHost.card(in: CGSize(width: 800, height: 600))
        #expect(small == CGSize(width: 800 - Space.xxxl * 2, height: 600 - Space.xxxl * 2))
        #expect(SwarmWizardHost.card(in: .zero) == .zero)
    }
}
