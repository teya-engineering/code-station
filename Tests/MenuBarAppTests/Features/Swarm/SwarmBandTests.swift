import AppKit
import SwiftUI
import Testing
@testable import MenuBarApp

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

    @Test func aSwarmOfNineFitsANarrowPane() {
        let layout = SwarmBandLayout(width: 620, seats: 9)
        #expect(layout.seatWidth >= SwarmMetrics.stageSeatMin)
        #expect(layout.seatX(0) >= layout.lead)
        #expect(layout.seatX(8) + layout.seatWidth <= 620 - layout.trailing)
        #expect(layout.lead + layout.stage + layout.trailing <= 620)
        let heads = (0..<9).map(layout.headFrame)
        #expect(zip(heads, heads.dropFirst()).allSatisfy { $0.maxX <= $1.minX })
    }

    @Test(arguments: [480.0, 620.0, 700.0, 940.0, 1400.0], [1, 4, 7, 10, 14])
    func theTeamAlwaysFitsOnTheStage(width: CGFloat, seats: Int) {
        let layout = SwarmBandLayout(width: width, seats: seats)
        #expect(layout.lead + layout.stage + layout.trailing <= width + 0.001)
        #expect(layout.seatX(0) >= layout.lead - 0.001)
        #expect(layout.seatX(seats - 1) + layout.seatWidth <= layout.lead + layout.stage + 0.001)
        #expect(layout.seatTop >= 0)
        #expect(layout.seatTop + layout.seatHeight <= SwarmBandLayout.body)
    }

    @Test func partsGiveWayAsThePaneNarrows() {
        let wide = SwarmBandLayout(width: 1200, seats: 4)
        #expect(wide.showsLatest && !wide.isNarrow && wide.showsLines && wide.showsNames)
        let medium = SwarmBandLayout(width: 900, seats: 4)
        #expect(!medium.showsLatest && !medium.isNarrow && medium.showsLines)
        let narrow = SwarmBandLayout(width: 660, seats: 4)
        #expect(!narrow.showsLatest && narrow.isNarrow && !narrow.showsLines && narrow.showsNames)
    }

    @Test func partsGiveWayAsTheTeamGrows() {
        #expect(SwarmBandLayout(width: 1200, seats: 6).showsLines)
        let dense = SwarmBandLayout(width: 1200, seats: 7)
        #expect(!dense.showsLines && dense.showsNames && dense.head == SwarmMetrics.stageHead)
        let crowd = SwarmBandLayout(width: 1200, seats: 10)
        #expect(!crowd.showsLines && !crowd.showsNames && crowd.head == SwarmMetrics.stageHeadCrowd)
    }

    private func head(_ member: Swarm.Member, _ standing: Swarm.Standing) -> SwarmHeads.Head {
        SwarmHeads.Head(member: member, face: SwarmFace(member, session: nil, avatars: []),
                        standing: standing, lane: 0, isViewer: false)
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

    @Test func theBandClosesTheCardBeforeTheBoard() {
        let model = SwarmBandModel()
        #expect(!model.hasSurface)
        model.openBoard(row: Swarm.FeedItem.postID(3))
        let first = model.board
        #expect(first?.row == "post-3")
        model.picked = "parser"
        model.closeTop()
        #expect(model.picked == nil && model.board != nil)
        model.closeTop()
        #expect(!model.hasSurface)
        // Asking for the same line again is a new request.
        model.openBoard(row: Swarm.FeedItem.postID(3))
        #expect(model.board != first)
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
        let host = NSHostingController(rootView: SwarmBandHost(sessionID: coordinator.id, model: model, seat: .zero, seatSpace: "window") {
            Theme.background
                .onGeometryChange(for: CGSize.self) { $0.size } action: { room.chat = $0 }
        }
            .environment(fixture.store).environment(fixture.runner).environment(fixture.swarms)
            .environment(settings)
            .appOverlays()
            .environment(\._accessibilityReduceMotion, reduceMotion))
        host.sizingOptions = []
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1200, height: 700),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = host
        window.center()
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }

        for width in [1200.0, 900.0, 620.0] {
            window.setContentSize(CGSize(width: width, height: 700))
            fixture.swarms.setBandTucked(false, for: coordinator.id)
            await settle(host.view)
            #expect(abs(room.chat.width - width) < 1)
            #expect(abs(room.chat.height - (700 - SwarmMetrics.band)) < 1)
            try capture(host.view, name: "band-\(Int(width))", reduceMotion: reduceMotion)

            fixture.swarms.setBandTucked(true, for: coordinator.id)
            await settle(host.view)
            #expect(abs(room.chat.width - width) < 1)
            #expect(abs(room.chat.height - (700 - SwarmMetrics.bandTucked)) < 1)
            try capture(host.view, name: "band-tucked-\(Int(width))", reduceMotion: reduceMotion)
        }

        // The board and a member's card float over the chat and take none of its room.
        window.setContentSize(CGSize(width: 1200, height: 700))
        fixture.swarms.setBandTucked(false, for: coordinator.id)
        model.openBoard(row: Swarm.FeedItem.postID(1))
        await settle(host.view)
        #expect(abs(room.chat.width - 1200) < 1)
        #expect(abs(room.chat.height - (700 - SwarmMetrics.band)) < 1)
        try capture(host.view, name: "band-board", reduceMotion: reduceMotion)
        model.picked = "api-contract"
        await settle(host.view)
        #expect(abs(room.chat.width - 1200) < 1)
        try capture(host.view, name: "band-card", reduceMotion: reduceMotion)
    }

    private func settle(_ view: NSView) async {
        for _ in 0..<40 {
            try? await Task.sleep(for: .milliseconds(20))
            view.layoutSubtreeIfNeeded()
        }
    }

    private func capture(_ view: NSView, name: String, reduceMotion: Bool) throws {
        guard let directory = ProcessInfo.processInfo.environment["SWARM_REVIEW_DIRECTORY"] else { return }
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try #require(bitmap.representation(using: .png, properties: [:]))
            .write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name)-reduce-\(reduceMotion).png"))
    }
}
