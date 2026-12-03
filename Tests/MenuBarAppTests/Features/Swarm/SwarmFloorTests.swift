import AppKit
import SwiftUI
import Testing
@testable import MenuBarApp

// The floor the team stands on: who wears which bot, where each figure stands, and what
// a figure does in each state with and without motion.
@MainActor
struct SwarmFloorTests {
    // MARK: Bots

    @Test func membersAreDealtThePersonsOtherBotsInOrder() {
        let bots = ["a.png", "b.png", "c.png"]
        let dealt = (0..<5).map { SwarmBots.deal(to: $0, coordinator: "b.png", bots: bots) }
        #expect(dealt == ["a.png", "c.png", "a.png", "c.png", "a.png"])
    }

    @Test func aCoordinatorOnTheBuiltInBotLeavesEveryBotToTheTeam() {
        let dealt = (0..<3).map { SwarmBots.deal(to: $0, coordinator: nil, bots: ["a.png", "b.png"]) }
        #expect(dealt == ["a.png", "b.png", "a.png"])
    }

    @Test func withNoOtherBotTheTeamWearsTheCoordinators() {
        #expect(SwarmBots.deal(to: 0, coordinator: "a.png", bots: ["a.png"]) == "a.png")
        #expect(SwarmBots.deal(to: 2, coordinator: nil, bots: []) == nil)
    }

    @Test func aMemberKeepsTheBotItWasDealtOnItsSessionAndOnTheBoard() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, coordinator) = try fixture.coordinator()
        fixture.store.setAgentAvatarName("lead.png", for: coordinator.id)
        fixture.swarms.hands.bots = { ["lead.png", "one.png", "two.png"] }

        let first = try await fixture.add("parser", to: coordinator.id)
        let second = try await fixture.add("api", to: coordinator.id)
        let third = try await fixture.add("verify", role: .verifier, to: coordinator.id)

        #expect([first, second, third].map(\.agentAvatarName) == ["one.png", "two.png", "one.png"])
        let swarm = try #require(fixture.swarms.swarm(coordinator.id))
        #expect(swarm.team.map(\.bot) == ["one.png", "two.png", "one.png"])
        #expect(swarm.coordinator?.bot == nil)
    }

    @Test func aBoardSavedBeforeBotsWereDealtIsDealtThemLater() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, coordinator) = try fixture.coordinator()
        fixture.swarms.hands.bots = { [] }
        let first = try await fixture.add("parser", to: coordinator.id)
        let second = try await fixture.add("verify", role: .verifier, to: coordinator.id)
        #expect(try #require(fixture.swarms.swarm(coordinator.id)).team.map(\.bot) == [nil, nil])

        fixture.store.setAgentAvatarName("lead.png", for: coordinator.id)
        fixture.swarms.hands.bots = { ["lead.png", "one.png", "two.png"] }
        fixture.swarms.dealMissingBots()

        let swarm = try #require(fixture.swarms.swarm(coordinator.id))
        #expect(swarm.team.map(\.bot) == ["one.png", "two.png"])
        #expect(swarm.coordinator?.bot == nil)
        #expect([first, second].map { fixture.store.session($0.id)?.agentAvatarName } == ["one.png", "two.png"])
    }

    // MARK: Places

    @Test(arguments: [SwarmMetrics.paneMinWidth, SwarmMetrics.paneWidth, 520], [false, true])
    func everyFigureStandsInsideTheFloor(width: CGFloat, folded: Bool) {
        let height = folded ? SwarmMetrics.floorFolded : SwarmMetrics.floorHeight
        for count in 0...8 {
            let places = TeamFloor.places(members: count, width: width, folded: folded)
            #expect(places.members.count == count)
            for place in [places.lead] + places.members {
                #expect(place.frame.minX >= 0 && place.frame.maxX <= width, "\(count) members at \(width)")
                #expect(place.frame.minY >= 0 && place.frame.maxY <= height)
            }
            // The row reads left to right in the order the members joined.
            #expect(places.members.map(\.centre) == places.members.map(\.centre).sorted())
        }
    }

    @Test func theRowKeepsItsFullStepWhileThereIsRoom() {
        let three = TeamFloor.places(members: 3, width: SwarmMetrics.paneWidth, folded: false).members
        #expect(three[1].centre - three[0].centre == SwarmMetrics.figureStep)
        #expect(three.allSatisfy { $0.width == SwarmMetrics.figure })
        #expect(three[1].centre == SwarmMetrics.paneWidth / 2)

        let eight = TeamFloor.places(members: 8, width: SwarmMetrics.paneWidth, folded: false).members
        #expect(eight[1].centre - eight[0].centre < SwarmMetrics.figure)
        // A tighter row narrows its figures, and they still stand on one line.
        #expect(eight.allSatisfy { $0.width < SwarmMetrics.figure })
        #expect(Set(eight.map { $0.frame.maxY.rounded() }).count == 1)
    }

    // MARK: Figures

    private func figure(_ role: MemberTile.Role, _ standing: MemberTile.Standing, moving: Bool) -> BobbleheadView {
        let look = BobbleheadView.Look(role: role, standing: standing, moving: moving)
        let view = BobbleheadView(look: .init(), acts: .init(), entrance: false)
        view.frame = NSRect(x: 0, y: 0, width: 64, height: BobbleheadArt.height(for: 64))
        view.update(image: NSImage(size: NSSize(width: 8, height: 8)), look: look, acts: .init()) { _ in
            NSColor.black.cgColor
        }
        return view
    }

    @Test func aWorkingWorkerTypesAndItsHeadBobs() {
        let worker = figure(.worker, .working, moving: true)
        #expect(worker.loops > 0)
        #expect(worker.showsKeyboard && !worker.showsLens)
        #expect(worker.armAngles.left < -50 && worker.armAngles.right > 50)
    }

    @Test func aWorkingVerifierHoldsAMagnifier() {
        let verifier = figure(.checker, .working, moving: true)
        #expect(verifier.showsLens && !verifier.showsKeyboard)
        #expect(verifier.armAngles.left == 0)
    }

    @Test func aMemberThatNeedsThePersonRaisesItsArm() {
        #expect(figure(.worker, .needsYou, moving: true).armAngles.right < -90)
        #expect(figure(.worker, .waiting, moving: true).armAngles.right == 0)
    }

    @Test(arguments: [MemberTile.Standing.working, .waiting, .needsYou, .merged])
    func underReduceMotionNothingLoopsAndThePoseStillSaysTheState(standing: MemberTile.Standing) {
        let still = figure(.worker, standing, moving: false)
        #expect(still.loops == 0)
        #expect(still.played.isEmpty)
        let moving = figure(.worker, standing, moving: true)
        #expect(still.armAngles.left == moving.armAngles.left)
        #expect(still.armAngles.right == moving.armAngles.right)
        #expect(still.showsKeyboard == moving.showsKeyboard)
    }

    @Test func aMemberThatIsGoneStandsStill() {
        #expect(figure(.worker, .gone(merged: true), moving: true).loops == 0)
    }

    @Test func theHatLightIsTheStateLight() {
        #expect(BobbleheadPalette.light(for: .working) == Theme.dotOn)
        #expect(BobbleheadPalette.light(for: .merged) == Theme.dotOn)
        #expect(BobbleheadPalette.light(for: .needsYou) == Theme.attention)
        #expect(BobbleheadPalette.light(for: .waiting) == Theme.dotOff)
        #expect(BobbleheadPalette.light(for: .gone(merged: true)) == Theme.dotGone)
    }

    // MARK: The floor in a window

    @Observable
    final class Stage {
        var members: [FloorMember] = []
        var pulse: FloorPulse?
        var finished = false
        var folded = false
        var selection: String?
    }

    private struct StageView: View {
        @Bindable var stage: Stage
        let lead: FloorMember

        var body: some View {
            TeamFloor(lead: lead, leadDetail: "Claude Code", members: stage.members, selection: stage.selection,
                      pulse: stage.pulse, finished: stage.finished, waitingNote: "Reading the code",
                      folded: $stage.folded) { stage.selection = $0 }
                .frame(width: SwarmMetrics.paneWidth)
                .environment(TooltipPresenter())
                // CI runners may have Reduce Motion on, and this floor has to move.
                .environment(\._accessibilityReduceMotion, false)
        }
    }

    private func member(_ id: String, _ role: MemberTile.Role, _ standing: MemberTile.Standing) -> FloorMember {
        FloorMember(id: id, image: AgentAvatarArt.image(for: .sarcastic), colour: Theme.agentCodex, role: role,
                    standing: standing, detail: "worker on Codex", bot: "Sarcastic",
                    lines: AgentPersonality.sarcastic.workingWords)
    }

    private func settle(_ host: NSView, for seconds: TimeInterval = 0.25) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
        host.layoutSubtreeIfNeeded()
    }

    private func figures(in view: NSView) -> [BobbleheadView] {
        view.subviews.flatMap { ($0 as? BobbleheadView).map { [$0] } ?? figures(in: $0) }
    }

    // Members join, posts fly, one is picked, the floor folds and the team finishes, all
    // with motion on. Every figure has to keep a frame AppKit can lay out throughout.
    @Test func aBusyFloorKeepsEveryFigureLaidOut() {
        let stage = Stage()
        let host = NSHostingView(rootView: StageView(stage: stage, lead: member("coordinator", .lead, .working)))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: SwarmMetrics.paneWidth, height: 400),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        settle(host)
        #expect(host.fittingSize.height == SwarmMetrics.floorHeight)
        #expect(figures(in: host).count == 1)

        stage.members = [member("parser", .worker, .working), member("verify", .checker, .waiting)]
        settle(host, for: 0.1)
        // The two that joined drop in. The lead was there from the start and does not.
        #expect(figures(in: host).count { $0.played.contains("drop") } == 2)
        settle(host)
        stage.pulse = FloorPulse(id: 1, from: "coordinator", to: ["parser", "verify"])
        settle(host, for: Motion.flightDuration + 0.4)
        stage.pulse = FloorPulse(id: 2, from: "verify", to: ["parser"], kind: .problem)
        stage.selection = "parser"
        settle(host, for: Motion.flightDuration + 0.4)
        let acts = figures(in: host).map(\.played)
        // Each sender hopped, and so did both members the first post reached. The
        // problem made the one it reached shake.
        #expect(acts.count { $0.contains("hop") } == 3)
        #expect(acts.count { $0.contains("shake") } == 1)
        stage.members[0].standing = .gone(merged: true)
        stage.members[1].standing = .needsYou
        stage.finished = true
        settle(host)
        #expect(figures(in: host).count == 3)

        stage.folded = true
        settle(host, for: 0.5)
        #expect(host.fittingSize.height == SwarmMetrics.floorFolded)
        for figure in figures(in: host) {
            #expect(figure.frame.width == SwarmMetrics.foldedFigure)
            #expect(figure.frame.height.isFinite && figure.frame.height > 0)
        }
    }
}
