import AppKit
import SwiftUI
import Testing
@testable import MenuBarApp
@testable import StationCore

// A swarm is set up in the session's own band: the draft holds the brief and the team,
// and the store keeps it while the band is closed.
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

    @Test func theNotesSayWhatTheTeamIs() {
        var draft = draft()
        #expect(draft.workersNote == "the coordinator decides how many")
        draft.workers = 1
        #expect(draft.workersNote == "one worktree")
        draft.workers = 4
        #expect(draft.workersNote == "4 worktrees, one each")

        #expect(draft.verifierAgent == .codex)
        #expect(draft.verifierNote == "checks before each merge")
        draft.verifierAgent = draft.agent
        #expect(draft.verifierRepeatsWorkers)
        #expect(draft.verifierNote == "same agent as the workers")
        draft.verifies = false
        #expect(draft.verifierNote == "off")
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

    @Test func closingTheBandKeepsTheDraft() throws {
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

    // The seat marks a brief only while it waits behind a closed band.
    @Test func aBriefIsKeptOnlyWhileItsBandIsPutAway() throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, project) = try fixture.repository(named: "app")
        let session = try fixture.store.insertSession(in: project.id, seed: .init(agent: .codex)).get()
        #expect(!fixture.swarms.keepsBrief(for: session.id))

        // A band put away with nothing written keeps nothing.
        fixture.swarms.openSetup(for: session.id)
        fixture.swarms.editDraft(session.id) { $0.task = "  \n" }
        fixture.swarms.closeSetup(for: session.id)
        #expect(!fixture.swarms.keepsBrief(for: session.id))
        #expect(fixture.swarms.keptDraft(for: session.id) != nil)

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
        // The band holds the draft a moment to say the team is being briefed.
        let draft = try #require(fixture.swarms.openDraft(for: session.id))
        #expect(draft.isBriefing())
        #expect(!draft.isBriefing(now: Date().addingTimeInterval(SwarmDraft.briefingHold + 1)))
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

    @Test func closingTheBandCallsOffAWaitingStart() async throws {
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

    private func band(_ change: (inout SwarmDraft) -> Void = { _ in }, width: CGFloat = 1100,
                      fixture: SwarmFixture) throws -> CGFloat {
        let (_, project) = try fixture.repository(named: "app-\(UUID().uuidString.prefix(4))")
        let session = try fixture.store.insertSession(in: project.id, seed: .init()).get()
        fixture.swarms.openSetup(for: session.id)
        fixture.swarms.editDraft(session.id, change)
        let draft = try #require(fixture.swarms.openDraft(for: session.id))
        let settings = AppSettings(agentAvatarURL: fixture.scratch.path("avatar.png"),
                                   preferences: fixture.scratch.preferences.store)
        let host = NSHostingView(rootView: SwarmSetupBand(sessionID: session.id, draft: draft,
                                                          room: CGSize(width: width, height: 700), seatX: 400)
            .frame(width: width)
            .environment(fixture.store).environment(fixture.runner).environment(fixture.swarms)
            .environment(settings)
            .appOverlays()
            .environment(\._accessibilityReduceMotion, true))
        host.layoutSubtreeIfNeeded()
        return host.fittingSize.height
    }

    // Shaping the team never moves the chat. Only the brief makes the band taller.
    @Test func theBandKeepsItsHeightWhateverTheTeam() throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let resting = try band(fixture: fixture)
        #expect(abs(resting - SwarmMetrics.bandSetup) < 1)
        #expect(try band({ $0.workers = 8 }, fixture: fixture) == resting)
        #expect(try band({ $0.verifies = false }, fixture: fixture) == resting)
        #expect(try band({ $0.workers = 8 }, width: 620, fixture: fixture) == resting)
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
