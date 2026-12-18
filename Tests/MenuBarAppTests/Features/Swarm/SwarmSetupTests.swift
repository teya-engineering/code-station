import AppKit
import SwiftUI
import Testing
@testable import MenuBarApp
@testable import StationCore

// A swarm is set up in the New swarm dialog: the draft holds the brief and the team,
// and the store keeps it while the dialog is closed.
@MainActor
struct SwarmSetupTests {
    private func draft(lead: AgentKind = .claudeCode, installed: [AgentKind] = [.claudeCode, .codex]) -> SwarmDraft {
        SwarmDraft(lead: lead, installed: installed)
    }

    @Test func theStepperWalksOneToEight() {
        var draft = draft()
        draft.workers = 2
        draft.stepWorkers(-1)
        #expect(draft.workers == 1)
        draft.stepWorkers(-1)
        #expect(draft.workers == 1)
        for _ in 0..<12 { draft.stepWorkers(1) }
        #expect(draft.workers == 8)
        #expect(draft.hints.workers == 8)
    }

    @Test func aStepTakesTheCountBackFromAuto() {
        var up = draft()
        #expect(up.workers == nil)
        #expect(up.shownWorkers == 3)
        // Plus keeps the three that Auto showed.
        up.stepWorkers(1)
        #expect(up.workers == 3)

        var down = draft()
        down.stepWorkers(-1)
        #expect(down.workers == 2)
    }

    @Test func autoHandsTheCountBackAndGivesItUp() {
        var draft = draft()
        draft.toggleAuto()
        #expect(draft.workers == 3)
        draft.stepWorkers(1)
        draft.toggleAuto()
        #expect(draft.workers == nil)
        #expect(draft.hints.workers == nil)
    }

    @Test func aVerifierOnTheWorkersAgentIsNoIndependentCheck() {
        var draft = draft()
        #expect(draft.verifierAgent == .codex)
        #expect(!draft.verifierRepeatsWorkers)
        draft.verifierAgent = draft.agent
        #expect(draft.verifierRepeatsWorkers)
        draft.verifies = false
        #expect(!draft.verifierRepeatsWorkers)
        #expect(draft.hints.verifierAgent == nil)
    }

    @Test func theTeamIsSaidInOneLineForTheChat() {
        var draft = draft()
        #expect(draft.hints.summary == "Workers on \(AgentKind.claudeCode.title), as many as the coordinator picks, verifier on \(AgentKind.codex.title)")
        draft.workers = 1
        draft.verifies = false
        #expect(draft.hints.summary == "1 worker on \(AgentKind.claudeCode.title)")
        draft.workers = 4
        draft.agent = .codex
        #expect(draft.hints.summary == "4 workers on \(AgentKind.codex.title)")
    }

    @Test func theBriefMustSaySomethingBeforeTheTeamStep() {
        var draft = draft()
        #expect(SwarmWizardStep.brief.next(for: draft) == nil)
        draft.task = "  \n"
        #expect(SwarmWizardStep.brief.next(for: draft) == nil)
        draft.task = "Split the parser work"
        #expect(SwarmWizardStep.brief.next(for: draft) == .team)
        #expect(SwarmWizardStep.team.next(for: draft) == .review)
        // The last step starts the swarm rather than moving on.
        #expect(SwarmWizardStep.review.next(for: draft) == nil)
    }

    @Test func backWalksTheStepsInOrder() {
        #expect(SwarmWizardStep.review.previous == .team)
        #expect(SwarmWizardStep.team.previous == .brief)
        #expect(SwarmWizardStep.brief.previous == nil)
        #expect(SwarmWizardStep.allCases.map(\.title) == ["Brief", "Team", "Review"])
    }

    // A further swarm planned from a running one keeps its draft when the dialog is
    // closed, and lets it go once it has started.
    @Test func aPlannedSwarmKeepsItsDraftUntilItStarts() {
        let model = SwarmBandModel()
        var first = draft()
        first.task = "Split the parser work"
        model.planNext(first)
        #expect(model.planning && model.next?.task == "Split the parser work")
        model.stopPlanning()
        #expect(!model.planning && model.next?.task == "Split the parser work")
        model.planNext(draft())
        #expect(model.planning && model.next?.task == "Split the parser work")
        model.finishPlanning()
        #expect(!model.planning && model.next == nil)
    }

    @Test func theDialogStandsOverASessionOnlyWhileItSetsUpASwarm() throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, project) = try fixture.repository(named: "app")
        let session = try fixture.store.insertSession(in: project.id, seed: .init()).get()
        let model = SwarmBandModel()
        #expect(!SwarmWizardHost.shows(session.id, swarms: fixture.swarms, model: model))
        fixture.swarms.openSetup(for: session.id)
        #expect(SwarmWizardHost.shows(session.id, swarms: fixture.swarms, model: model))
        fixture.swarms.closeSetup(for: session.id)
        #expect(!SwarmWizardHost.shows(session.id, swarms: fixture.swarms, model: model))
        // A draft that has just started its swarm gives way to the board.
        fixture.swarms.openSetup(for: session.id)
        fixture.swarms.editDraft(session.id) { $0.task = "Split the parser work" }
        #expect(fixture.swarms.startDraft(session.id))
        #expect(!SwarmWizardHost.shows(session.id, swarms: fixture.swarms, model: model))
        model.planNext(draft())
        #expect(SwarmWizardHost.shows(session.id, swarms: fixture.swarms, model: model))
    }

    @Test func closingTheDialogKeepsTheDraft() throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, project) = try fixture.repository(named: "app")
        let session = try fixture.store.insertSession(in: project.id, seed: .init(agent: .codex)).get()
        fixture.swarms.openSetup(for: session.id)
        #expect(fixture.swarms.openDraft(for: session.id)?.agent == .codex)
        fixture.swarms.editDraft(session.id) { $0.task = "Split the parser work"; $0.workers = 5 }
        fixture.swarms.closeSetup(for: session.id)
        #expect(fixture.swarms.openDraft(for: session.id) == nil)
        fixture.swarms.openSetup(for: session.id)
        let draft = try #require(fixture.swarms.openDraft(for: session.id))
        #expect(draft.task == "Split the parser work")
        #expect(draft.workers == 5)
    }

    // The seat marks a brief only while it waits behind a closed dialog.
    @Test func aBriefIsKeptOnlyWhileItsDialogIsClosed() throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, project) = try fixture.repository(named: "app")
        let session = try fixture.store.insertSession(in: project.id, seed: .init(agent: .codex)).get()
        #expect(!fixture.swarms.keepsBrief(for: session.id))

        // A dialog closed with nothing written keeps nothing.
        fixture.swarms.openSetup(for: session.id)
        fixture.swarms.editDraft(session.id) { $0.task = "  \n" }
        fixture.swarms.closeSetup(for: session.id)
        #expect(!fixture.swarms.keepsBrief(for: session.id))

        fixture.swarms.openSetup(for: session.id)
        fixture.swarms.editDraft(session.id) { $0.task = "Split the parser work" }
        #expect(!fixture.swarms.keepsBrief(for: session.id))
        fixture.swarms.closeSetup(for: session.id)
        #expect(fixture.swarms.keepsBrief(for: session.id))
        fixture.swarms.openSetup(for: session.id)
        #expect(!fixture.swarms.keepsBrief(for: session.id))
    }

    @Test func anEmptyBriefIsRefusedWithAReason() throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, project) = try fixture.repository(named: "app")
        let session = try fixture.store.insertSession(in: project.id, seed: .init()).get()
        fixture.swarms.openSetup(for: session.id)
        fixture.swarms.editDraft(session.id) { $0.task = "  \n" }
        #expect(!fixture.swarms.startDraft(session.id))
        #expect(fixture.swarms.openDraft(for: session.id)?.refusal == "Say what the team should do.")
        #expect(fixture.begun.isEmpty)
        #expect(fixture.swarms.membership(of: session.id) == nil)
    }

    @Test func startingBriefsTheTeamAndThenLetsTheDraftGo() throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, project) = try fixture.repository(named: "app")
        let session = try fixture.store.insertSession(in: project.id, seed: .init()).get()
        fixture.swarms.openSetup(for: session.id)
        fixture.swarms.editDraft(session.id) { $0.task = "Split the parser work"; $0.workers = 2 }
        #expect(fixture.swarms.startDraft(session.id))
        #expect(fixture.begun.map(\.task) == ["Split the parser work"])
        #expect(fixture.begun.first?.hints.workers == 2)
        #expect(fixture.swarms.membership(of: session.id) != nil)
        #expect(fixture.swarms.openDraft(for: session.id)?.briefedAt != nil)
        // A second press does not start a second swarm.
        #expect(!fixture.swarms.startDraft(session.id))
        #expect(fixture.begun.count == 1)
        fixture.swarms.finishSetup(for: session.id)
        #expect(fixture.swarms.openDraft(for: session.id) == nil)
    }

    @Test func aStartDuringATurnWaitsForItToEnd() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, project) = try fixture.repository(named: "app")
        let session = try fixture.store.insertSession(in: project.id, seed: .init()).get()
        fixture.busy = [session.id]
        fixture.swarms.openSetup(for: session.id)
        fixture.swarms.editDraft(session.id) { $0.task = "Split the parser work" }
        #expect(fixture.swarms.startsLater(session.id))
        #expect(!fixture.swarms.startDraft(session.id))
        #expect(fixture.swarms.openDraft(for: session.id)?.queued == true)
        #expect(fixture.begun.isEmpty)

        fixture.busy = []
        fixture.swarms.turnEnded(session.id)
        try await waitUntil { !fixture.begun.isEmpty }
        #expect(fixture.swarms.membership(of: session.id) != nil)
    }

    @Test func closingTheDialogCallsOffAWaitingStart() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, project) = try fixture.repository(named: "app")
        let session = try fixture.store.insertSession(in: project.id, seed: .init()).get()
        fixture.busy = [session.id]
        fixture.swarms.openSetup(for: session.id)
        fixture.swarms.editDraft(session.id) { $0.task = "Split the parser work" }
        fixture.swarms.startDraft(session.id)
        fixture.swarms.closeSetup(for: session.id)

        fixture.busy = []
        fixture.swarms.turnEnded(session.id)
        try await Task.sleep(for: .milliseconds(50))
        #expect(fixture.begun.isEmpty)
        #expect(fixture.swarms.membership(of: session.id) == nil)
    }

    private func waitUntil(_ done: () -> Bool) async throws {
        for _ in 0..<100 where !done() {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(done())
    }

    @Test func aWireRunsFromOneTileToTheNext() {
        let wire = Wire(from: CGPoint(x: 108, y: 37), to: CGPoint(x: 15, y: 74))
        #expect(wire.point(at: 0) == wire.from)
        #expect(wire.point(at: 1) == wire.to)
        // It leaves straight down, so early on it has dropped but not yet moved across.
        let early = wire.point(at: 0.1)
        #expect(early.y > wire.from.y)
        #expect(abs(early.x - wire.from.x) < 3)
        #expect(wire.path(in: .zero).boundingRect.height == 37)
    }

    @Test func breathingContentCanTrailTheSharedBeat() throws {
        let first = BreathingCopyView(frame: NSRect(x: 0, y: 0, width: 28, height: 28))
        let second = BreathingCopyView(frame: NSRect(x: 0, y: 0, width: 28, height: 28))
        first.show(AnyView(Color.red), period: Breath.period, depth: 0.45)
        second.show(AnyView(Color.red), period: Breath.period, depth: 0.45, delay: 0.4)
        let lead = try #require(first.breathOffset)
        let trail = try #require(second.breathOffset)
        let behind = (lead - trail + Breath.period).truncatingRemainder(dividingBy: Breath.period)
        #expect(abs(behind - 0.4) < 0.05)
    }
}
