import Foundation
import Testing
@testable import MenuBarApp
@testable import StationCore

// A session can own several swarms. Each has a hidden coordinator of its own, so the
// session's chat stays the person's talk with its agent.
@MainActor
struct SwarmHostingTests {
    private func host(in fixture: SwarmFixture) throws -> (GitRepo, ChatSession) {
        let (repo, project) = try fixture.repository(named: "app")
        return (repo, try fixture.store.insertSession(in: project.id, seed: .init(agent: .claudeCode)).get())
    }

    @discardableResult
    private func start(_ name: String, task: String = "Move payment retries onto the outbox",
                       for host: UUID, in fixture: SwarmFixture) async throws -> Swarm {
        fixture.swarms.openSetup(for: host)
        fixture.swarms.editDraft(host) {
            $0.name = name
            $0.task = task
        }
        let started = await fixture.swarms.startHosted(host)
        try #require(started, "\(fixture.swarms.drafts[host]?.refusal ?? "no reason given")")
        return try #require(fixture.swarms.hosted(by: host).last)
    }

    private func lines(of sessionID: UUID, in fixture: SwarmFixture) -> [SwarmLine] {
        fixture.store.transcript(of: sessionID).compactMap(\.swarmLine)
    }

    @Test func aSwarmGetsAHiddenCoordinatorAndOneLineInTheChat() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, host) = try host(in: fixture)
        fixture.store.selection = .session(host.id)

        let swarm = try await start("Outbox relay", for: host.id, in: fixture)

        #expect(swarm.host == host.id && swarm.id != host.id)
        #expect(swarm.label == "Outbox relay")
        let lead = try #require(fixture.store.session(swarm.id))
        #expect(lead.title == "Coordinator · Outbox relay")
        #expect(lead.worktreePath != nil)
        // The host leads nothing itself: it only owns the swarm.
        #expect(fixture.swarms.membership(of: host.id) == nil)
        #expect(fixture.swarms.owner(of: lead.id) == host.id)
        #expect(lines(of: host.id, in: fixture) == [SwarmLine(swarm: swarm.id, name: "Outbox relay", kind: .started)])
        #expect(fixture.swarms.openRoom(of: host.id)?.id == swarm.id)
        // The person stays on the session they started from.
        #expect(fixture.store.selection == .session(host.id))
        #expect(fixture.swarms.drafts[host.id] == nil)
    }

    // Opening a new coordinator or member, even for a moment, lets go of the session on
    // show. Its messages drop and reload, and the whole window flashes.
    @Test func startingASwarmAndAddingAMemberKeepTheOpenChatLoaded() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, host) = try host(in: fixture)
        fixture.store.selection = .session(host.id)

        let swarm = try await start("Outbox relay", for: host.id, in: fixture)
        #expect(fixture.store.isTranscriptLoaded(host.id))

        let member = try await fixture.add("relay", to: swarm.id)

        #expect(fixture.store.isTranscriptLoaded(host.id))
        #expect(fixture.store.selection == .session(host.id))
        #expect(fixture.store.selectedProjectID == host.projectID)
        let visited = fixture.store.history.back + [fixture.store.history.current].compactMap { $0 }
        #expect(!visited.contains(.session(member.id)) && !visited.contains(.session(swarm.id)))
    }

    @Test func aSecondSwarmAddsNoSidebarCard() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, host) = try host(in: fixture)
        let first = try await start("Outbox relay", for: host.id, in: fixture)
        let second = try await start("Flaky checkout test", for: host.id, in: fixture)
        _ = try await fixture.add("relay", to: first.id)

        #expect(fixture.swarms.hosted(by: host.id).map(\.id) == [first.id, second.id])
        let sessions = fixture.store.sessions
        #expect(sessions.count == 4)
        let cards = AppSidebar.sessionCards(sessions, selectedID: second.id, swarms: fixture.swarms, filtering: false)
        #expect(cards.cards.map(\.id) == [host.id])
        // A hidden session that is open reads as its owner being open.
        #expect(cards.selectedCardID == host.id)
    }

    @Test func aSwarmNeedsANameNoOtherSwarmOfTheSessionHas() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, host) = try host(in: fixture)
        try await start("Outbox relay", for: host.id, in: fixture)

        for (name, reason) in [("  ", "Give the swarm a short name."),
                               ("outbox RELAY", "Another swarm in this session is called Outbox relay. Pick another name."),
                               (String(repeating: "n", count: 41), "Keep the name to 40 characters or fewer.")] {
            fixture.swarms.openSetup(for: host.id)
            fixture.swarms.editDraft(host.id) {
                $0.name = name
                $0.task = "Fix the flaky test"
            }
            let started = await fixture.swarms.startHosted(host.id)
            #expect(!started)
            #expect(fixture.swarms.drafts[host.id]?.refusal == reason)
        }
        #expect(fixture.swarms.hosted(by: host.id).count == 1)
        // A refused start leaves no coordinator behind.
        #expect(fixture.store.sessions.count == 2)
    }

    @Test func aSessionOwnsFiveSwarmsAtMost() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, host) = try host(in: fixture)
        for number in 1...Swarm.sessionLimit {
            #expect(fixture.swarms.startBlocker(for: host.id) == nil)
            try await start("Swarm \(number)", for: host.id, in: fixture)
        }
        #expect(fixture.swarms.startBlocker(for: host.id)?.message
                == "A session leads up to 5 swarms. End one to start another.")
        fixture.swarms.openSetup(for: host.id)
        fixture.swarms.editDraft(host.id) {
            $0.name = "One too many"
            $0.task = "Anything"
        }
        let started = await fixture.swarms.startHosted(host.id)
        #expect(!started)
        #expect(fixture.swarms.hosted(by: host.id).count == Swarm.sessionLimit)
    }

    @Test func nothingASwarmPostsEntersTheChat() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, host) = try host(in: fixture)
        let swarm = try await start("Outbox relay", for: host.id, in: fixture)
        _ = try await fixture.add("relay", to: swarm.id)
        let before = fixture.store.transcript(of: host.id)

        try fixture.swarms.post(from: "coordinator", in: swarm.id, text: "@relay start with the schema").get()
        try fixture.swarms.post(from: "relay", in: swarm.id, text: "@coordinator done, ready to merge").get()

        #expect(fixture.store.transcript(of: host.id) == before)
        #expect(!fixture.delivered.contains { $0.sessionID == host.id })
        #expect(fixture.swarms.takeStopNote(for: host.id) == nil)
    }

    @Test func endingOneSwarmLeavesTheOthersRunning() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, host) = try host(in: fixture)
        let first = try await start("Outbox relay", for: host.id, in: fixture)
        let second = try await start("Flaky checkout test", for: host.id, in: fixture)
        let worker = try await fixture.add("relay", to: second.id)
        fixture.swarms.setOpenRoom(first.id, for: host.id)

        try await fixture.swarms.end(first.id).get()

        #expect(fixture.swarms.hosted(by: host.id).map(\.id) == [second.id])
        // The hidden coordinator goes with its swarm, and the page falls back to the chat.
        #expect(fixture.store.session(first.id) == nil)
        #expect(fixture.swarms.openRoom(of: host.id) == nil)
        #expect(fixture.store.session(host.id) != nil)
        #expect(fixture.store.session(second.id) != nil && fixture.store.session(worker.id) != nil)
        // The line where it was started stays in the chat.
        let kept = lines(of: host.id, in: fixture)
        #expect(kept.map(\.swarm) == [first.id, second.id], "\(kept) \(fixture.store.transcript(of: host.id).map(\.text))")
    }

    @Test func aSharedResultIsMergedIntoTheSessionAndToldOnce() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (repo, host) = try host(in: fixture)
        let swarm = try await start("Outbox relay", for: host.id, in: fixture)
        let lead = try #require(fixture.store.session(swarm.id))
        let checkout = URL(fileURLWithPath: try #require(lead.worktreePath))
        try "relay\n".write(to: checkout.appendingPathComponent("relay.txt"), atomically: true, encoding: .utf8)
        try GitRepo.run(["add", "-A"], in: checkout)
        try GitRepo.run(["commit", "-qm", "Add the relay"], in: checkout)
        #expect(repo.read("relay.txt") == nil)
        #expect(await fixture.swarms.unshared(swarm.id))

        // A merge would change files under a running turn.
        fixture.busy = [host.id]
        await #expect(throws: Swarm.Failure.self) { try await fixture.swarms.shareResult(swarm.id).get() }
        fixture.busy = [lead.id]
        await #expect(throws: Swarm.Failure.self) { try await fixture.swarms.shareResult(swarm.id).get() }
        #expect(repo.read("relay.txt") == nil)
        fixture.busy = []

        let summary = try await fixture.swarms.shareResult(swarm.id).get()

        #expect(repo.read("relay.txt") == "relay\n")
        #expect(summary.hasPrefix("Shared the result of Outbox relay"))
        #expect(lines(of: host.id, in: fixture).map(\.kind) == [.started, .shared])
        #expect(!(await fixture.swarms.unshared(swarm.id)))
        let note = try #require(fixture.swarms.takeStopNote(for: host.id))
        #expect(note.contains("\"Outbox relay\"") && note.contains("merged into your checkout"))
        #expect(fixture.swarms.takeStopNote(for: host.id) == nil)
    }

    @Test func theSessionStillHearsOfAResultSharedBeforeTheSwarmEnded() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, host) = try host(in: fixture)
        let swarm = try await start("Outbox relay", for: host.id, in: fixture)
        _ = try await fixture.swarms.shareResult(swarm.id).get()
        try await fixture.swarms.end(swarm.id).get()

        #expect(fixture.swarms.takeStopNote(for: host.id)?.contains("\"Outbox relay\"") == true)
        #expect(fixture.swarms.takeStopNote(for: host.id) == nil)
    }

    @Test func theSessionHearsWhenOneOfItsSwarmsSettles() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, host) = try host(in: fixture)
        let swarm = try await start("Outbox relay", for: host.id, in: fixture)
        let worker = try await fixture.add("relay", to: swarm.id)

        fixture.busy = [swarm.id]
        fixture.swarms.turnEnded(worker.id)
        await Task.yield()
        try await Task.sleep(for: .milliseconds(50))
        #expect(fixture.settled.isEmpty)

        fixture.busy = []
        fixture.swarms.turnEnded(swarm.id)
        try await Task.sleep(for: .milliseconds(50))
        #expect(fixture.settled == [host.id])
        #expect(!fixture.swarms.isTeamAtWork(host.id))
    }

    @Test func theKeysStepThroughTheChatAndEachSwarm() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, host) = try host(in: fixture)
        let first = try await start("Outbox relay", for: host.id, in: fixture)
        let second = try await start("Flaky checkout test", for: host.id, in: fixture)
        #expect(fixture.swarms.openRoom(of: host.id)?.id == second.id)

        fixture.swarms.stepRoom(of: host.id, by: 1)
        #expect(fixture.swarms.openRoom(of: host.id) == nil)
        fixture.swarms.stepRoom(of: host.id, by: 1)
        #expect(fixture.swarms.openRoom(of: host.id)?.id == first.id)
        fixture.swarms.stepRoom(of: host.id, by: -1)
        fixture.swarms.stepRoom(of: host.id, by: -1)
        #expect(fixture.swarms.openRoom(of: host.id)?.id == second.id)

        // A tucked rail shows no swarm, and opening one brings the rail back.
        fixture.swarms.setBandTucked(true, for: host.id)
        #expect(fixture.swarms.isBandTucked(host.id) && fixture.swarms.openRoom(of: host.id) == nil)
        fixture.swarms.setOpenRoom(first.id, for: host.id)
        #expect(!fixture.swarms.isBandTucked(host.id))
    }

    @Test func deletingTheSessionEndsTheSwarmsItOwns() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, host) = try host(in: fixture)
        let swarm = try await start("Outbox relay", for: host.id, in: fixture)
        _ = fixture.store.removeSession(host.id)
        // Any call into the board notices the sessions that have gone.
        fixture.swarms.post(from: "coordinator", in: swarm.id, text: "anyone there?")
        #expect(await waitUntil { fixture.swarms.swarm(swarm.id) == nil })
        #expect(fixture.swarms.hosted(by: host.id).isEmpty)
        #expect(fixture.store.session(swarm.id) == nil)
    }

    // A card shows three lines, then one row that stands for the rest.
    @Test func aCardFoldsItsSwarmsPastTheThird() {
        let lines = (1...5).map {
            SidebarSwarmLines.Line(id: UUID(), name: "Swarm \($0)", rows: [],
                                   standing: SwarmStanding(words: "Standing by", tone: .quiet))
        }
        let folded = SidebarSwarmLines.shown(lines, all: false)
        #expect(folded.lines.map(\.name) == ["Swarm 1", "Swarm 2", "Swarm 3"])
        #expect(folded.rest.map(\.name) == ["Swarm 4", "Swarm 5"])
        #expect(SidebarSwarmLines.shown(lines, all: true).rest.isEmpty)
        #expect(SidebarSwarmLines.shown(Array(lines.prefix(3)), all: false).rest.isEmpty)
    }

    // A named line gives its start to the name, so it holds fewer and smaller tiles.
    @Test func aNamedLineFitsItsTilesBesideTheName() {
        let width: CGFloat = 266
        let plain = SidebarCrew.plan(count: 8, width: width)
        let named = SidebarCrew.plan(count: 8, width: width, named: true)
        #expect(named.tiles + (named.rest > 0 ? 1 : 0) <= plain.tiles + (plain.rest > 0 ? 1 : 0))
        #expect(named.step <= SwarmMetrics.lineStep)
        #expect(named.tiles + named.rest == 8)
        #expect(SidebarCrew.plan(count: 2, width: width, named: true)
                == SidebarCrew.Plan(tiles: 2, rest: 0, step: SwarmMetrics.lineStep))
    }
}
