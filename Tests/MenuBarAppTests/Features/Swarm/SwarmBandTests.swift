import AppKit
import SwiftUI
import Testing
@testable import MenuBarApp
@testable import StationCore

// The band's own rules: what the record holds, what gives way as the pane narrows and
// the team grows, and what a seat says about its member.
@MainActor
struct SwarmBandRulesTests {
    private static func member(_ name: String, _ role: Swarm.Role = .worker) -> Swarm.Member {
        Swarm.Member(name: name, role: role, sessionID: UUID(), agent: .claudeCode, token: name + "-token")
    }

    private func board(_ names: [String]) -> Swarm {
        var swarm = Swarm(id: UUID(), task: "Fix the parser and the API",
                          coordinator: Self.member(Swarm.coordinatorName, .coordinator))
        for name in names { swarm.add(Self.member(name)) }
        return swarm
    }

    @Test func everyPostHasATickThatLeadsBackToItsLineOnTheBoard() throws {
        var swarm = board(["parser", "verifier"])
        try swarm.post(from: "coordinator", text: "@parser start", kind: .brief).get()
        try swarm.post(from: "parser", text: "@coordinator done").get()
        try swarm.post(from: "verifier", text: "@parser it fails", kind: .problem).get()
        try swarm.post(from: "verifier", text: "@coordinator passes", kind: .signOff).get()
        swarm.recordMerge(of: "parser", commits: 2, added: 10, removed: 3)

        let record = SwarmRecord(swarm)
        let posts = record.ticks.filter { $0.kind != .merge }
        #expect(posts.map(\.id) == swarm.posts.map { Swarm.FeedItem.postID($0.number) })
        #expect(posts.map(\.kind) == [.post, .post, .problem, .signOff])
        #expect(posts.map(\.member) == ["coordinator", "parser", "verifier", "verifier"])
        // Every tick names a line the board draws.
        let lines = Set(swarm.feed.map(\.id))
        #expect(record.ticks.allSatisfy { lines.contains($0.id) })
        #expect(record.ticks.filter { $0.kind == .merge }.map(\.member) == ["parser"])
        #expect(record.ticks.allSatisfy { !$0.label.isEmpty })
    }

    @Test func verificationUsesTheVerifiersLastExplicitVerdict() throws {
        var swarm = board(["parser", "verifier"])
        _ = try swarm.post(from: "verifier", text: "@coordinator looks good").get()
        #expect(swarm.verdict(from: "verifier") == nil)
        _ = try swarm.post(from: "verifier", text: "@coordinator passes", kind: .signOff).get()
        #expect(swarm.verdict(from: "verifier")?.kind == .signOff)
        _ = try swarm.post(from: "verifier", text: "@parser it fails", kind: .problem).get()
        _ = try swarm.post(from: "parser", text: "@coordinator fixed", kind: .signOff).get()
        #expect(swarm.verdict(from: "verifier")?.kind == .problem)
    }

    @Test func aTickSitsWhereItsMomentFallsBetweenTheStartAndNow() throws {
        var swarm = board(["parser"])
        let start = swarm.createdAt
        try swarm.post(from: "coordinator", text: "@parser start", at: start.addingTimeInterval(300)).get()
        let record = SwarmRecord(swarm, now: start.addingTimeInterval(600))
        #expect(record.share(of: start) == 0)
        #expect(abs(record.share(of: start.addingTimeInterval(300)) - 0.5) < 0.001)
        #expect(record.share(of: start.addingTimeInterval(900)) == 1)
        // A swarm a few seconds old keeps its first post near the start of the line.
        let young = SwarmRecord(swarm, now: start.addingTimeInterval(4))
        #expect(young.share(of: start.addingTimeInterval(4)) < 0.2)
    }

    @Test(arguments: [480.0, 620.0, 700.0, 940.0, 1400.0], [1, 4, 6, 7, 14, 32, 100])
    func namesAndStatesAlwaysFitTogether(width: CGFloat, seats: Int) {
        let layout = SwarmBandLayout(width: width, seats: seats)
        if layout.showsSeats {
            #expect(layout.height == SwarmMetrics.band)
            #expect(layout.seatWidth >= SwarmMetrics.seatMin)
            #expect(layout.seatWidth * CGFloat(seats) + Space.lg * 2 <= width + 0.001)
            let heads = (0..<seats).map(layout.headFrame)
            #expect(heads.allSatisfy { $0.minY >= SwarmMetrics.bandSummary && $0.maxY <= layout.height })
            #expect(zip(heads, heads.dropFirst()).allSatisfy { $0.maxX <= $1.minX })
        } else {
            #expect(layout.height == SwarmMetrics.bandSummary)
        }
    }

    @Test func teamSizeAndPaneWidthBothLimitTheRow() {
        #expect(SwarmBandLayout(width: 620, seats: 4).showsSeats)
        #expect(!SwarmBandLayout(width: 480, seats: 4).showsSeats)
        #expect(SwarmBandLayout(width: 1200, seats: 6).showsSeats)
        #expect(!SwarmBandLayout(width: 2400, seats: 7).showsSeats)
        #expect(!SwarmBandLayout(width: 1400, seats: 32).showsSeats)
    }

    @Test(arguments: [1, 4, 32])
    func finishedAndTuckedBandsNeverShowSeats(seats: Int) {
        let finished = SwarmBandLayout(width: 1400, seats: seats, finished: true)
        #expect(!finished.showsSeats && finished.height == SwarmMetrics.bandFinished)
        for done in [true, false] {
            let tucked = SwarmBandLayout(width: 1400, seats: seats, finished: done, tucked: true)
            #expect(!tucked.showsSeats && tucked.height == SwarmMetrics.bandTucked)
        }
    }

    private func head(_ member: Swarm.Member, _ standing: Swarm.Standing) -> SwarmHeads.Head {
        SwarmHeads.Head(member: member, face: SwarmFace(member, session: nil, avatars: []),
                        standing: standing, lane: 0, isViewer: false)
    }

    private func members(_ swarm: Swarm, viewer name: String = Swarm.coordinatorName,
                         picked: String? = nil, busy: Set<String> = [],
                         questions: [String: PermissionRequest] = [:]) throws -> SwarmBandMembers {
        let viewer = try #require(swarm.member(named: name))
        return SwarmBandMembers(swarm, viewer: viewer, picked: picked,
                                state: { $0.state(busy: busy.contains($0.name)) },
                                question: { id in swarm.member(session: id).flatMap { questions[$0.name] } },
                                face: { SwarmFace($0, session: nil, avatars: []) })
    }

    @Test func questionsFollowJoinOrderAndOnlyActiveTurnsCanBeStopped() throws {
        var swarm = board(["removed", "parser", "api"])
        swarm.remove("removed")
        let parser = PermissionRequest.question(id: "1", [["question": "Retry?"]])
        let api = PermissionRequest.question(id: "2", [["question": "Proceed?"]])
        let questions = ["api": api, "parser": parser, "removed": api]

        let band = try members(swarm, picked: "api", busy: ["parser"], questions: questions)
        #expect(band.questions.map { $0.head.member.name } == ["parser", "api"])
        #expect(band.questions.map { $0.request } == [parser, api])
        #expect(band.question(for: "api")?.request == api)
        #expect(band.question(for: "removed")?.request == parser)
        #expect(band.question(for: nil)?.request == parser)
        #expect(band.picked?.standing == .needsYou)
        #expect(band.groups[.needsYou]?.map(\.member.name) == ["parser", "api"])
        #expect(band.groups[.removed]?.map(\.member.name) == ["removed"])
        #expect(band.seats.compactMap(\.member) == ["coordinator", "parser", "api"])
        #expect(band.canStop && band.working == 0 && band.standingBy == 1)

        let idle = try members(swarm, picked: "missing", questions: questions)
        #expect(idle.picked == nil)
        #expect(!idle.canStop)
        let working = try members(swarm, busy: ["parser"])
        #expect(working.working == 1 && working.standingBy == 2)
        #expect(idle.working == 0 && idle.standingBy == 1 && idle.questions.count == 2)
    }

    @Test func onlyTheCoordinatorHasCommandsAndStopEndsWithTheTeam() throws {
        var swarm = board(["parser"])
        let running = try members(swarm, busy: [Swarm.coordinatorName])
        #expect(running.showsCommands && running.canStop)
        let worker = try members(swarm, viewer: "parser", picked: "parser", busy: [Swarm.coordinatorName])
        #expect(!worker.showsCommands && !worker.canStop)
        #expect(worker.picked?.isViewer == true)
        swarm.recordMerge(of: "parser", commits: 2, added: 10, removed: 3)
        let merged = try members(swarm)
        #expect(merged.groups[.merged]?.map(\.member.name) == ["parser"])
        #expect(merged.standingBy == 1)
        swarm.remove("parser")
        let finished = try members(swarm, picked: "parser", busy: [Swarm.coordinatorName])
        #expect(finished.finished && finished.showsCommands && !finished.canStop)
        #expect(finished.merged == ["parser"])
        #expect(finished.mergedTotal?.commits == 2)
        #expect(finished.picked?.standing == .stoodDown)
    }

    @Test func aGrowingTeamKeepsEveryMemberAndHighlightsQuestionsAfterAMerge() throws {
        let names = (1...31).map { "worker-\($0)" }
        var swarm = board(names)
        for name in names.prefix(17) {
            swarm.recordMerge(of: name, commits: 1, added: 10, removed: 1)
        }
        for name in names.prefix(16) { swarm.remove(name) }
        let request = PermissionRequest.question(id: "17", [["question": "Continue?"]])
        let band = try members(swarm, picked: "worker-1", busy: ["worker-17", "worker-31"],
                               questions: ["worker-17": request])
        #expect(band.heads.count == 32)
        #expect(band.groups.values.reduce(0) { $0 + $1.count } == 32)
        #expect(band.groups[.merged]?.count == 16)
        #expect(band.merged.count == 17)
        #expect(band.questions.first?.head.member.name == "worker-17")
        #expect(band.working == 1 && band.standingBy == 14)
        #expect(band.picked?.member.name == "worker-1")
        #expect(!SwarmBandLayout(width: 1400, seats: band.seats.count).showsSeats)

        for name in names.dropFirst(16).dropLast() { swarm.remove(name) }
        let windingDown = try members(swarm)
        #expect(!windingDown.finished && windingDown.seats.isEmpty)
        swarm.remove("worker-31")
        let done = try members(swarm)
        #expect(done.finished && done.mergedTotal?.commits == 17)
        #expect(done.groups[.finished]?.first?.member.role == .coordinator)
        #expect(done.groups[.merged]?.count == 17)
        #expect(done.groups[.removed]?.count == 14)
        #expect(done.working == 0 && done.standingBy == 0)
    }

    @Test func aSeatAlwaysSaysItsStateInWords() {
        var merged = Self.member("parser")
        merged.merged = Swarm.Merge(date: .now)
        var removed = Self.member("api")
        removed.removed = true
        let states = [SwarmSeatState(head(Self.member("a"), .working), finished: false),
                      SwarmSeatState(head(Self.member("b"), .standingBy), finished: false),
                      SwarmSeatState(head(Self.member("c"), .needsYou), finished: false),
                      SwarmSeatState(head(merged, .standingBy), finished: false),
                      SwarmSeatState(head(removed, .stoodDown), finished: false)]
        #expect(states == [.working, .standingBy, .needsYou, .merged, .removed])
        #expect(Set(states.map(\.word)).count == states.count)
        #expect(states.allSatisfy { !$0.word.isEmpty })
        // A member that waits for the person says so even when its work is merged.
        #expect(SwarmSeatState(head(merged, .needsYou), finished: false) == .needsYou)
    }

    @Test func aPostTakesLongerTheFurtherItFlies() {
        #expect(Motion.postFlightDuration(over: 0) == 0.32)
        #expect(Motion.postFlightDuration(over: 10_000) == 0.64)
        let spans = stride(from: CGFloat(0), through: 1200, by: 100).map(Motion.postFlightDuration)
        #expect(spans == spans.sorted())
        #expect(Motion.postFlightDuration(over: 600) > Motion.postFlightDuration(over: 100))
    }

    @Test func talkGoesOverTheHeadsAndWorkGoesAlongTheShelf() {
        let from = CGPoint(x: 100, y: 40), to = CGPoint(x: 500, y: 40)
        let talk = PostArc(from: from, to: to)
        #expect(talk.control.y < 40)
        // The arc stays inside the band over its heads.
        #expect(talk.path(in: .zero).boundingRect.minY >= 0)
        let work = PostArc(from: from, to: to, flat: true)
        #expect(work.path(in: .zero).boundingRect.height == 0)
        #expect(talk.distance == 400)
        // Heads close to the top of the band still leave the arc room.
        let low = PostArc(from: CGPoint(x: 100, y: 6), to: CGPoint(x: 500, y: 6))
        #expect(low.path(in: .zero).boundingRect.minY >= 0)
    }

    // A head carried between the band's two sizes starts and ends exactly where the real
    // heads stand, upright and at their size, so the swap at each end cannot be seen.
    @Test(arguments: [false, true])
    func aFlownHeadStartsAndLandsWhereTheRealOnesStand(lifts: Bool) {
        let seat = CGRect(x: 420, y: 23, width: 40, height: 45), mini = CGRect(x: 180, y: 6, width: 22, height: 25)
        let course = HeadCourse(from: lifts ? seat : mini, to: lifts ? mini : seat, lifts: lifts)
        for (share, frame) in [(CGFloat(0), course.from), (1, course.to)] {
            #expect(abs(course.centre(at: share).x - frame.midX) < 0.001)
            #expect(abs(course.centre(at: share).y - frame.midY) < 0.001)
            #expect(abs(course.width(at: share) - frame.width) < 0.001)
            #expect(abs(course.lean(at: share).degrees) < 0.001)
            #expect(course.streak(at: share, over: 0.4).isEmpty)
        }
        // It leans the way it is going, and trails a streak only while it is in the air.
        #expect(course.heading == (lifts ? -1 : 1))
        #expect(course.lean(at: 0.5).degrees == Double(course.heading) * SwarmMetrics.headLean)
        #expect(!course.streak(at: 0.5, over: 0.4).isEmpty)
        // It never leaves the room over the band on the way.
        let heights = stride(from: CGFloat(0), through: 1, by: 0.05).map { course.centre(at: $0).y }
        #expect(heights.allSatisfy { $0 > 0 })
        // Shares outside the flight are held at its ends.
        #expect(course.centre(at: 2) == course.centre(at: 1))
    }

    @Test func theTeamOpensInPlaceOfTheBoardOrCardAndClosesOnEscape() {
        let model = SwarmBandModel()
        model.openBoard()
        model.toggleTeam()
        #expect(model.hasSurface && model.teamOpen && model.board == nil)
        model.toggleMember("parser")
        #expect(model.picked == "parser" && !model.teamOpen)
        model.toggleTeam()
        #expect(model.teamOpen && model.picked == nil)
        model.openBoard(member: "parser")
        #expect(!model.teamOpen && model.board?.member == "parser")
        model.toggleTeam()
        model.closeTop()
        #expect(!model.hasSurface)
    }

    @Test func theBandClosesTheCardBeforeTheBoard() {
        let model = SwarmBandModel()
        #expect(!model.hasSurface)
        model.openBoard(row: Swarm.FeedItem.postID(3))
        let first = model.board
        #expect(first?.row == "post-3")
        model.toggleMember("parser")
        model.closeTop()
        #expect(model.picked == nil && model.board != nil)
        model.closeTop()
        #expect(!model.hasSurface)
        // Asking for the same line again is a new request.
        model.openBoard(row: Swarm.FeedItem.postID(3))
        #expect(model.board != first)
    }

    @Test func pickingAnotherMemberKeepsTheBoardUntilAskedForTheirPosts() {
        let model = SwarmBandModel()
        model.openBoard(row: Swarm.FeedItem.postID(2))
        let board = model.board
        model.toggleMember("parser")
        model.toggleMember("api")
        #expect(model.picked == "api" && model.board == board)
        model.toggleMember("api")
        #expect(model.picked == nil && model.board == board)
        model.toggleMember("parser")
        model.openBoard(member: "parser")
        #expect(model.picked == nil && model.board?.member == "parser")
        #expect(model.board?.row == nil)
    }
}

// The band drawn in a window: it takes a strip across the top and leaves the chat its
// whole width, at either size, with and without motion.
@MainActor
@Suite(.serialized)
struct SwarmBandRenderingTests {
    @Observable final class Room { var chat = CGSize.zero }

    @Test(arguments: [false, true])
    func theBandNeverNarrowsTheChat(reduceMotion: Bool) async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, coordinator) = try fixture.coordinator(agent: .codex)
        let api = try await fixture.add("api-contract", agent: .codex, to: coordinator.id)
        _ = try await fixture.add("storage", to: coordinator.id)
        _ = try await fixture.add("verifier", role: .verifier, to: coordinator.id)
        fixture.busy = [coordinator.id, api.id]
        _ = try fixture.swarms.post(from: "coordinator", in: coordinator.id,
            text: "Own the retry policy. Do not touch the storage layer.", to: ["api-contract"], kind: .brief).get()
        _ = try fixture.swarms.post(from: "api-contract", in: coordinator.id,
            text: "Retry policy is in place. Covering the edge cases next.", to: ["coordinator"]).get()
        let settings = AppSettings(agentAvatarURL: fixture.scratch.path("avatar.png"),
                                   preferences: fixture.scratch.preferences.store)
        let room = Room()
        let model = SwarmBandModel()
        func screen(_ store: SwarmStore) -> some View {
            SwarmBandHost(sessionID: coordinator.id, model: model, seat: .zero, seatSpace: "window") {
                Theme.background
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { room.chat = $0 }
            }
            .environment(fixture.store).environment(fixture.runner).environment(store)
            .environment(settings)
            .appOverlays()
            .environment(\._accessibilityReduceMotion, reduceMotion)
        }
        let host = NSHostingController(rootView: screen(fixture.swarms))
        host.sizingOptions = []
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1200, height: 700),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: reduceMotion ? .darkAqua : .aqua)
        window.contentViewController = host
        window.center()
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }

        // AppKit can shorten the window to fit the screen, so use the host's actual height.
        for width in [1200.0, 900.0, 620.0, 480.0] {
            window.setContentSize(CGSize(width: width, height: 700))
            fixture.swarms.setBandTucked(false, for: coordinator.id)
            let height = width == 480 ? SwarmMetrics.bandSummary : SwarmMetrics.band
            #expect(await layoutSettles(host.view) {
                abs(room.chat.width - width) < 1 && abs(room.chat.height - (host.view.bounds.height - height)) < 1
            })
            try capture(host.view, name: "band-\(Int(width))", reduceMotion: reduceMotion)

            fixture.swarms.setBandTucked(true, for: coordinator.id)
            #expect(await layoutSettles(host.view) {
                abs(room.chat.width - width) < 1
                    && abs(room.chat.height - (host.view.bounds.height - SwarmMetrics.bandTucked)) < 1
            })
            try capture(host.view, name: "band-tucked-\(Int(width))", reduceMotion: reduceMotion)
        }

        // The board and a member's card float over the chat and take none of its room.
        window.setContentSize(CGSize(width: 1200, height: 700))
        fixture.swarms.setBandTucked(false, for: coordinator.id)
        model.openBoard(row: Swarm.FeedItem.postID(1))
        #expect(await layoutSettles(host.view) { abs(room.chat.width - 1200) < 1 })
        #expect(abs(room.chat.height - (host.view.bounds.height - SwarmMetrics.band)) < 1)
        try capture(host.view, name: "band-board", reduceMotion: reduceMotion)
        model.toggleMember("api-contract")
        await waitForLayout(host.view)
        #expect(abs(room.chat.width - 1200) < 1)
        try capture(host.view, name: "band-card", reduceMotion: reduceMotion)

        // Load a large team without creating a worktree for every test session.
        model.closeAll()
        var swarm = try #require(fixture.swarms.swarm(coordinator.id))
        let url = fixture.scratch.path("team.json")
        func loadTeam() throws -> SwarmStore {
            try PersistentFile.saveJSON([swarm], to: url)
            return SwarmStore(store: fixture.store, hands: fixture.hands(), url: url, scratchRoot: fixture.scratchRoot)
        }
        for index in 1...28 {
            let session = try fixture.store.insertSession(in: coordinator.projectID, seed: .init(agent: .codex)).get()
            let name = "worker-\(index)"
            swarm.add(.init(name: name, role: .worker, sessionID: session.id, agent: .codex, token: name))
            if index < 11 { fixture.busy.insert(session.id) }
        }
        for worker in swarm.team.suffix(17) {
            swarm.recordMerge(of: worker.name, commits: 1, added: 125, removed: 98)
            swarm.remove(worker.name)
        }
        window.setContentSize(CGSize(width: 620, height: 700))
        host.rootView = screen(try loadTeam())
        model.toggleTeam()
        #expect(await layoutSettles(host.view) { abs(room.chat.width - 620) < 1 })
        #expect(abs(room.chat.height - (host.view.bounds.height - SwarmMetrics.bandSummary)) < 1)
        try capture(host.view, name: "band-team", reduceMotion: reduceMotion)
        model.toggleMember("worker-28")
        await waitForLayout(host.view)
        try capture(host.view, name: "band-previous-member", reduceMotion: reduceMotion)

        fixture.busy = []
        for worker in swarm.team { swarm.remove(worker.name) }
        model.openBoard(row: Loom.receiptID)
        host.rootView = screen(try loadTeam())
        window.setContentSize(CGSize(width: 480, height: 700))
        #expect(await layoutSettles(host.view) { abs(room.chat.width - 480) < 1 })
        #expect(abs(room.chat.height - (host.view.bounds.height - SwarmMetrics.bandFinished)) < 1)
        try capture(host.view, name: "band-finished", reduceMotion: reduceMotion)
    }

    // Return in the brief moves on to the team, never past a blank brief, and the swarm
    // starts only from the last step.
    @Test func theBriefStepRefusesABlankBriefAndStartWaitsForTheLastStep() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, project) = try fixture.repository(named: "delivery")
        let lead = try fixture.store.insertSession(in: project.id, seed: .init(agent: .codex)).get()
        let swarms = try #require(fixture.swarms)
        let model = SwarmBandModel()
        let settings = AppSettings(agentAvatarURL: fixture.scratch.path("avatar.png"),
                                   preferences: fixture.scratch.preferences.store)
        swarms.openSetup(for: lead.id)
        let host = NSHostingController(rootView:
            SwarmBandHost(sessionID: lead.id, model: model, seat: .zero, seatSpace: "window") { Theme.background }
                .environment(fixture.store).environment(fixture.runner).environment(swarms).environment(settings)
                .appOverlays()
        )
        host.sizingOptions = []
        let size = CGSize(width: 1060, height: 800)
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = host
        window.setContentSize(size)
        window.center()
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        #expect(await layoutSettles(host.view) { window.firstResponder is NSTextView })
        let editor = try #require(window.firstResponder as? NSTextView)
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(await layoutSettles(host.view) { swarms.openDraft(for: lead.id)?.refusal != nil })
        #expect(fixture.begun.isEmpty && swarms.openDraft(for: lead.id)?.refusal != nil)
        #expect(model.step == .brief)
        editor.insertText("Add retries.", replacementRange: editor.selectedRange())
        editor.doCommand(by: #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)))
        editor.insertText("Test timeouts.", replacementRange: editor.selectedRange())
        await waitForLayout(host.view)
        #expect(swarms.openDraft(for: lead.id)?.task == "Add retries.\nTest timeouts.")
        #expect(fixture.begun.isEmpty)
        try await capture(host.view, name: "wizard-brief", reduceMotion: false, after: .milliseconds(700))
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(await layoutSettles(host.view) { model.step == .team })
        #expect(model.step == .team && fixture.begun.isEmpty)
        try await capture(host.view, name: "wizard-team", reduceMotion: false, after: .milliseconds(700))
        let start = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
            timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "\r",
            charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
        #expect(window.performKeyEquivalent(with: start))
        await waitForLayout(host.view)
        // The swarm gets a coordinator of its own, so the session it was started from
        // leads nothing.
        #expect(await waitUntil { swarms.hosted(by: lead.id).count == 1 })
        #expect(fixture.begun.count == 1 && swarms.openDraft(for: lead.id) == nil)
        let started = try #require(swarms.hosted(by: lead.id).first)
        #expect(started.label == "Swarm 1" && started.task == "Add retries.\nTest timeouts.")
        #expect(swarms.membership(of: lead.id) == nil && swarms.openRoom(of: lead.id)?.id == started.id)
    }

    private struct Canvas: View {
        let lead: ChatSession
        let swarm: Swarm
        let viewer: Swarm.Member
        let store: SwarmStore
        let playback: SwarmPlayback
        var draft: SwarmDraft?
        @Namespace private var portraits
        @State private var model = SwarmBandModel()

        var body: some View {
            Group {
                if let draft {
                    SwarmWizard(session: lead, draft: .constant(draft), step: .constant(.team),
                                creating: false, start: {}, cancel: {})
                } else {
                    SwarmRun(swarm: swarm, viewer: viewer, swarms: store, model: model, playback: playback,
                             namespace: portraits)
                }
            }
            .background(Theme.background)
        }
    }

    @Test(arguments: [false, true])
    func timelineKeepsSelectionAcrossPaneSizes(reduceMotion: Bool) async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, lead) = try fixture.coordinator(agent: .codex)
        let store = try #require(fixture.swarms)
        var swarm = try #require(store.swarm(lead.id))
        let viewer = try #require(swarm.coordinator)
        swarm.createdAt = Date().addingTimeInterval(-120)
        let start = swarm.createdAt
        let hold = ProjectStore.TranscriptHold.swarm(UUID())
        defer { for member in swarm.team { fixture.store.release(member.sessionID, for: hold) } }
        for (i, name) in ["delivery", "tests", "verifier"].enumerated() {
            let session = try fixture.store.insertSession(in: lead.projectID, seed: .init(agent: .codex)).get()
            swarm.add(.init(name: name, role: i == 2 ? .verifier : .worker, sessionID: session.id,
                            agent: .codex, token: name, joinedAt: start.addingTimeInterval(1)))
            let offset = Double(i) * 20
            let tool = ToolUse(id: name, name: "Bash", input: #"{"command":"swift test"}"#, result: "All passed",
                               startedAt: start.addingTimeInterval(15 + offset),
                               finishedAt: start.addingTimeInterval(50 + offset))
            fixture.store.hold(session.id, for: hold)
            fixture.store.append(ChatMessage(role: .assistant, tools: [tool], date: start.addingTimeInterval(10)),
                                 to: session.id)
            _ = try swarm.post(from: "coordinator", text: "Check the retry policy.", to: [name],
                               kind: .brief, at: start.addingTimeInterval(10 + offset)).get()
        }
        let post = try swarm.post(from: "tests", text: "Please check the timeout.", to: ["delivery"],
                                  kind: .problem, at: start.addingTimeInterval(80)).get()
        let player = SwarmPlayback()
        let settings = AppSettings(agentAvatarURL: fixture.scratch.path("avatar.png"),
                                   preferences: fixture.scratch.preferences.store)
        func screen(draft: SwarmDraft? = nil) -> some View {
            Canvas(lead: lead, swarm: swarm, viewer: viewer, store: store, playback: player, draft: draft)
                .environment(fixture.store).environment(fixture.runner).environment(store).environment(settings)
                .appOverlays()
                .environment(\._accessibilityReduceMotion, reduceMotion)
        }
        let host = NSHostingController(rootView: screen())
        host.sizingOptions = []
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1240, height: 740),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: reduceMotion ? .darkAqua : .aqua)
        window.contentViewController = host
        window.setContentSize(CGSize(width: 1240, height: 740))
        window.center()
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }

        let log = SwarmActivity(swarm, messages: fixture.store.messages)
        #expect(log.work.count == 3)
        let id = Swarm.FeedItem.postID(post.number)
        player.inspect(log.events[log.index(of: id)], in: log)
        await waitForLayout(host.view)
        try capture(host.view, name: "canvas-timeline", reduceMotion: reduceMotion)
        func press(_ key: String, code: UInt16) throws {
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                window.sendEvent(try #require(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [],
                    timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: key,
                    charactersIgnoringModifiers: key, isARepeat: false, keyCode: code)))
            }
        }
        try press("\u{f702}", code: 123)
        #expect(player.cursor == log.events[log.events.count - 2].id)
        try press("\u{f703}", code: 124)
        #expect(player.live)
        player.seek(log.events.count - 1, in: log)
        player.inspect(log.events[log.index(of: id)], in: log)
        await waitForLayout(host.view)
        #expect(player.selection == id && player.chosen(in: log)?.post == post)
        window.setContentSize(CGSize(width: 480, height: 660))
        player.pick("delivery")
        player.pick("tests")
        player.pick("verifier")
        await waitForLayout(host.view)
        #expect(player.member == "verifier" && player.selection == nil && player.flight == nil)
        try capture(host.view, name: "canvas-member", reduceMotion: reduceMotion)
        var draft = SwarmDraft(lead: .codex, installed: [.codex, .claudeCode])
        draft.workers = 8
        host.rootView = screen(draft: draft)
        await waitForLayout(host.view)
        try capture(host.view, name: "canvas-narrow-team", reduceMotion: reduceMotion)
        window.setContentSize(CGSize(width: 1240, height: 740))
        draft.workers = nil
        host.rootView = screen(draft: draft)
        await waitForLayout(host.view)
        try capture(host.view, name: "canvas-team", reduceMotion: reduceMotion)
    }

    // A step that has just been turned to is pictured once it has finished arriving.
    private func capture(_ view: NSView, name: String, reduceMotion: Bool, after wait: Duration) async throws {
        guard ProcessInfo.processInfo.environment["SWARM_REVIEW_DIRECTORY"] != nil else { return }
        try await Task.sleep(for: wait)
        try capture(view, name: name, reduceMotion: reduceMotion)
    }

    private func capture(_ view: NSView, name: String, reduceMotion: Bool) throws {
        guard let directory = ProcessInfo.processInfo.environment["SWARM_REVIEW_DIRECTORY"] else { return }
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try #require(bitmap.representation(using: .png, properties: [:]))
            .write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name)-reduce-\(reduceMotion).png"))
    }
}
