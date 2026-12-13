import AppKit
import Testing
@testable import MenuBarApp

struct SwarmOverviewTests {
    private func board() -> Swarm {
        var swarm = Swarm(id: UUID(), task: "Deliver reliable webhooks",
            coordinator: .init(name: "coordinator", role: .coordinator, sessionID: UUID(), agent: .codex, token: "lead"))
        swarm.add(.init(name: "api", role: .worker, sessionID: UUID(), agent: .codex, token: "worker"))
        swarm.add(.init(name: "verifier", role: .verifier, sessionID: UUID(), agent: .claudeCode, token: "checker"))
        return swarm
    }

    @Test func checkpointsOnlyDescribeRecordedEvidence() throws {
        var swarm = board()
        #expect(SwarmOverview(swarm: swarm).assignments == "0 of 1 briefed")
        #expect(SwarmOverview(swarm: swarm).verification == "Awaiting sign-off")
        _ = try swarm.post(from: "api", text: "My implementation is done", to: ["coordinator"], kind: .signOff).get()
        #expect(SwarmOverview(swarm: swarm).verification == "Awaiting sign-off")
        _ = try swarm.post(from: "coordinator", text: "Implement retries", to: ["api"], kind: .brief).get()
        #expect(SwarmOverview(swarm: swarm).assignments == "1 of 1 briefed")
        _ = try swarm.post(from: "verifier", text: "The checks pass", to: ["coordinator"], kind: .signOff).get()
        #expect(SwarmOverview(swarm: swarm).verification == "Sign-off posted")
        #expect(SwarmOverview(swarm: swarm).merges == "Coordinator merges")
        _ = try swarm.post(from: "verifier", text: "The follow-up breaks a check", to: ["api"], kind: .problem).get()
        #expect(SwarmOverview(swarm: swarm).verification == "Problems reported")
        swarm.recordMerge(of: "api", commits: 1, added: 4, removed: 2)
        #expect(SwarmOverview(swarm: swarm).merges == "1 of 1 merged")
        swarm.remove("api")
        #expect(SwarmOverview(swarm: swarm).brief(for: swarm.team[0]) == "Implement retries")
    }

    @Test func teamsWithoutAVerifierNeverClaimVerification() {
        var swarm = board()
        swarm.members.removeAll { $0.role == .verifier }
        #expect(SwarmOverview(swarm: swarm).verification == "No verifier assigned")
    }

    @Test func mapKeepsEveryCardInsideItsBoundsWithoutOverlap() {
        for width: CGFloat in [320, 390, 680, 840, 1200] {
            for count in [0, 1, 2, 4, 7, 8, 9, 16] {
                let layout = SwarmMapLayout(width: width, count: count)
                let cards = (0..<count).map { index in
                    let centre = layout.member(index)
                    return CGRect(x: centre.x - layout.cardWidth / 2,
                                  y: centre.y - SwarmMetrics.mapCardHeight / 2,
                                  width: layout.cardWidth, height: SwarmMetrics.mapCardHeight)
                }
                let bounds = CGRect(x: 0, y: 0, width: width, height: layout.height)
                for (index, card) in cards.enumerated() {
                    #expect(bounds.contains(card))
                    #expect(!cards.dropFirst(index + 1).contains { $0.intersects(card) })
                }
                #expect(count <= SwarmMetrics.mapSpatialLimit || !layout.spatial)
            }
        }
    }
}

@MainActor
struct SwarmChangesTests {
    @Test func comparesOnlyWorkerWorkAndIncludesEveryLocalState() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (repo, coordinator) = try fixture.coordinator()
        let worker = try await fixture.add("api", to: coordinator.id)
        let pair = try #require(fixture.swarms.pairs(worker: worker, coordinator: coordinator).first)
        let root = URL(fileURLWithPath: pair.worktree)
        try "worker commit\n".write(to: root.appendingPathComponent("committed.txt"), atomically: true, encoding: .utf8)
        try GitRepo.run(["add", "committed.txt"], in: root)
        try GitRepo.run(["commit", "-qm", "Worker change"], in: root)
        try "staged\n".write(to: root.appendingPathComponent("staged.txt"), atomically: true, encoding: .utf8)
        try GitRepo.run(["add", "staged.txt"], in: root)
        try "local edit\n".write(to: root.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        try "untracked\n".write(to: root.appendingPathComponent("untracked.txt"), atomically: true, encoding: .utf8)
        try repo.write("coordinator-only.txt", "Other worker's merge\n")
        try repo.commit("Coordinator change")
        let before = try GitRepo.run(["status", "--porcelain"], in: root)
        let snapshot = await SwarmGit.changes(pair)
        #expect(snapshot.state == .ready)
        #expect(Set(snapshot.files.map(\.path)) == ["committed.txt", "staged.txt", "README.md", "untracked.txt"])
        let committed = try #require(snapshot.files.first { $0.path == "committed.txt" })
        #expect(!committed.hasLocalChanges)
        let diff = await GitInspector.diff(for: committed, root: pair.worktree, base: snapshot.diffBase(for: committed))
        #expect(diff.lines.contains { $0.text.contains("worker commit") })
        #expect(try GitRepo.run(["status", "--porcelain"], in: root) == before)
    }

    @Test func unavailableWorktreeIsAFailureRatherThanAnEmptyChange() async throws {
        let repo = try GitRepo()
        let snapshot = await SwarmGit.changes(.init(projectName: "missing", worktree: repo.path + "/gone",
                                                     branch: "missing", into: repo.path))
        let group = SwarmWorktreeChanges(member: "api", pair: .init(projectName: "missing", worktree: "gone",
            branch: "missing", into: repo.path), snapshot: snapshot)
        #expect(group.failure != nil)
    }

    @Test func coreStopsEveryLoopWhenMotionIsDisabled() {
        let core = SwarmCoreLayerView(frame: CGRect(x: 0, y: 0, width: 184, height: 184))
        core.layoutLayers()
        core.update(colour: NSColor.systemGreen.cgColor, moving: true, pulse: 1, entrance: 0)
        #expect(core.animationCount > 0)
        core.update(colour: NSColor.systemGreen.cgColor, moving: false, pulse: 1, entrance: 0)
        #expect(core.animationCount == 0)
        core.update(colour: NSColor.systemGreen.cgColor, moving: false, pulse: 2, entrance: 1)
        #expect(core.animationCount == 0)
    }

    @Test func aHandoffIsClearedWhenPausedOrResized() {
        let view = SwarmRouteLayerView(frame: CGRect(x: 0, y: 0, width: 820, height: 440))
        let routes = [SwarmRouteLayerView.Route(name: "api", point: CGPoint(x: 130, y: 134),
                                               colour: NSColor.systemGreen.cgColor, waiting: false)]
        let centre = CGPoint(x: 410, y: 220)
        view.update(centre: centre, routes: routes, selected: nil, pulse: nil, moving: true, entrance: 0)
        let pulse = SwarmMapPulse(from: "api", to: ["coordinator"], serial: 1)
        view.update(centre: centre, routes: routes, selected: nil, pulse: pulse, moving: true, entrance: 0)
        #expect(view.layer?.sublayers?.contains { $0.animation(forKey: "handoff") != nil } == true)
        view.update(centre: centre, routes: routes, selected: nil, pulse: nil, moving: false, entrance: 0)
        #expect(view.layer?.sublayers?.allSatisfy { $0.animationKeys()?.isEmpty != false } == true)
        view.update(centre: centre, routes: routes, selected: nil, pulse: nil, moving: true, entrance: 0)
        #expect(view.layer?.sublayers?.allSatisfy { $0.animationKeys()?.isEmpty != false } == true)
        view.frame.size.width += 100
        view.update(centre: centre, routes: routes, selected: nil, pulse: pulse, moving: true, entrance: 0)
        #expect(view.layer?.sublayers?.allSatisfy { $0.animationKeys()?.isEmpty != false } == true)
    }
}
