import AppKit
import SwiftUI
import Testing
@testable import MenuBarApp
@testable import StationCore

// The board as a branch graph: where each lane starts, bends back and ends, which lanes
// a post's thread stops at and passes under, and what is lit when the person points.
@MainActor
struct SwarmLoomTests {
    private static func member(_ name: String, _ role: Swarm.Role = .worker, at second: TimeInterval) -> Swarm.Member {
        var member = Swarm.Member(name: name, role: role, sessionID: UUID(), agent: .claudeCode,
                                  token: name + "-token")
        member.joinedAt = Date(timeIntervalSince1970: second)
        return member
    }

    private static func at(_ second: TimeInterval) -> Date { Date(timeIntervalSince1970: second) }

    // A coordinator, two workers and a verifier. The first worker is briefed, checked,
    // merged and stood down. The second is still at work.
    private func board() throws -> Swarm {
        var swarm = Swarm(id: UUID(), task: "Fix the parser and the API",
                          coordinator: Self.member(Swarm.coordinatorName, .coordinator, at: 0))
        swarm.add(Self.member("parser", at: 1))
        _ = try swarm.post(from: "coordinator", text: "Fix it", to: ["parser"], kind: .brief, at: Self.at(2)).get()
        swarm.add(Self.member("api", at: 3))
        swarm.add(Self.member("verifier", .verifier, at: 4))
        _ = try swarm.post(from: "parser", text: "Done", to: ["verifier"], at: Self.at(5)).get()
        _ = try swarm.post(from: "verifier", text: "Good", to: ["coordinator"], kind: .signOff, at: Self.at(6)).get()
        swarm.recordMerge(of: "parser", commits: 2, added: 10, removed: 4, at: Self.at(7))
        _ = try swarm.post(from: "coordinator", text: "Carry on", to: ["api"], at: Self.at(8)).get()
        swarm.remove("parser", at: Self.at(9))
        return swarm
    }

    private func lane(_ index: Int, in row: Loom.Row) -> Loom.Lane? {
        row.lanes.first { $0.index == index }
    }

    @Test func lanesStandInTheOrderTheTeamJoinedBehindTheTrunk() throws {
        let loom = Loom(try board())
        #expect(loom.names == ["coordinator", "parser", "api", "verifier"])
        #expect(loom.rows.map(\.id) == ["joined-parser", "post-1", "joined-api", "joined-verifier", "post-2",
                                        "post-3", "merged-parser", "post-4", "removed-parser", Loom.nowID])
    }

    @Test func theTrunkRunsThroughEveryRowAndStopsWhereTheBoardCloses() throws {
        let loom = Loom(try board())
        for row in loom.rows.dropLast() {
            #expect(lane(0, in: row) == Loom.Lane(index: 0, above: .solid, below: .solid))
        }
        let trunk = try #require(lane(0, in: loom.rows[9]))
        #expect(trunk.above == .solid)
        #expect(trunk.below == nil)
        #expect(trunk.ends)
    }

    @Test func aWorkersLaneForksRunsBendsBackTrailsAndEnds() throws {
        let loom = Loom(try board())
        let stretches = loom.rows.map { lane(1, in: $0) }
        #expect(stretches[0] == Loom.Lane(index: 1, below: .solid, forks: true))
        #expect(stretches[1] == Loom.Lane(index: 1, above: .solid, below: .solid))
        // Merged, it bends into the trunk and runs on dotted until it stands down.
        #expect(stretches[6] == Loom.Lane(index: 1, above: .solid, below: .dotted, merges: true))
        #expect(stretches[7] == Loom.Lane(index: 1, above: .dotted, below: .dotted))
        #expect(stretches[8] == Loom.Lane(index: 1, above: .dotted, ends: true))
        #expect(stretches[9] == nil)
    }

    @Test func aLaneIsNotDrawnBeforeItsMemberJoined() throws {
        let loom = Loom(try board())
        #expect(lane(2, in: loom.rows[1]) == nil)
        #expect(lane(2, in: loom.rows[2])?.forks == true)
        #expect(lane(3, in: loom.rows[2]) == nil)
    }

    @Test func openLanesEndAtThePresentWithHowFarTheyHaveRun() throws {
        let now = try #require(Loom(try board()).rows.last)
        #expect(now.content == .now)
        #expect(now.lanes.map(\.index) == [0, 2, 3])
        #expect(now.lanes.allSatisfy { $0.ends && $0.below == nil })
        // The api lane forked at the third row, six rows before the board closes.
        #expect(lane(2, in: now)?.since == 6)
    }

    @Test func aThreadStopsAtWhoItReachedAndPassesUnderTheLanesBetween() throws {
        let loom = Loom(try board())
        // parser to verifier passes under api.
        let report = loom.rows[4]
        #expect(report.from == 1)
        #expect(report.to == [3])
        #expect(report.crossed == [2])
        // verifier to coordinator passes under both workers.
        #expect(loom.rows[5].crossed == [1, 2])
        // A brief written before the others joined has nothing to pass under.
        #expect(loom.rows[1].crossed.isEmpty)
    }

    @Test func aFinishedBoardClosesOnTheReceiptWithEveryLaneTiedOff() throws {
        var swarm = try board()
        swarm.remove("api", at: Self.at(10))
        swarm.remove("verifier", at: Self.at(10))
        #expect(swarm.isFinished)
        let last = try #require(Loom(swarm).rows.last)
        #expect(last.content == .receipt)
        #expect(last.lanes.map(\.index) == [0])
    }

    @Test func aMemberRemovedWithNoTimeKeptEndsWhereItWasLastHeardOf() throws {
        var swarm = try board()
        let index = try #require(swarm.members.firstIndex { $0.name == "api" })
        swarm.members[index].removed = true
        let loom = Loom(swarm)
        #expect(lane(2, in: loom.rows[2]) == Loom.Lane(index: 2, forks: true, ends: true))
        #expect(lane(2, in: loom.rows[3]) == nil)
        #expect(loom.rows.last?.lanes.map(\.index) == [0, 3])
    }

    // MARK: Pointing

    @Test func pointingAtAPostLightsItsThreadAndTheLanesItTouched() throws {
        let loom = Loom(try board())
        #expect(loom.focus(hovered: "post-2", picked: nil) == Loom.Focus(rows: ["post-2"], lanes: [1, 3]))
        #expect(loom.focus(hovered: "merged-parser", picked: nil) == Loom.Focus(rows: ["merged-parser"], lanes: [0, 1]))
    }

    @Test func aPickedMemberKeepsItsLaneAndRowsLitUntilARowIsPointedAt() throws {
        let loom = Loom(try board())
        let picked = try #require(loom.focus(hovered: nil, picked: "api"))
        #expect(picked.lanes == [2])
        #expect(picked.rows == ["joined-api", "post-4"])
        #expect(loom.focus(hovered: "post-1", picked: "api")?.rows == ["post-1"])
    }

    @Test func nothingIsDimmedAtRestOrOverTheRowThatClosesTheBoard() throws {
        let loom = Loom(try board())
        #expect(loom.focus(hovered: nil, picked: nil) == nil)
        #expect(loom.focus(hovered: Loom.nowID, picked: nil) == nil)
        #expect(loom.focus(hovered: nil, picked: "nobody") == nil)
    }

    // MARK: Seats

    @Test func aPlaceIsHeldForEveryMemberThePersonAskedFor() throws {
        var swarm = Swarm(id: UUID(), task: "Fix",
                          coordinator: Self.member(Swarm.coordinatorName, .coordinator, at: 0))
        swarm.wish = Swarm.TeamHints(workers: 3, workerAgent: .claudeCode, verifierAgent: .codex).wish
        #expect(swarm.seats.map(\.role) == [.coordinator, .worker, .worker, .worker, .verifier])
        #expect(swarm.seats.map(\.member) == ["coordinator", nil, nil, nil, nil])

        // A verifier that joins before the last worker takes its own place, so nothing
        // already seated moves.
        swarm.add(Self.member("parser", at: 1))
        swarm.add(Self.member("verify", .verifier, at: 2))
        #expect(swarm.seats.map(\.member) == ["coordinator", "parser", nil, nil, "verify"])
        let held = swarm.seats.map(\.id)
        swarm.add(Self.member("api", at: 3))
        #expect(swarm.seats.map(\.member) == ["coordinator", "parser", "api", nil, "verify"])
        #expect(swarm.seats.count == held.count)
    }

    @Test func aTeamLeftToTheCoordinatorOrLargerThanTheWishJustGrows() {
        var swarm = Swarm(id: UUID(), task: "Fix",
                          coordinator: Self.member(Swarm.coordinatorName, .coordinator, at: 0))
        #expect(swarm.seats.map(\.member) == ["coordinator"])
        swarm.wish = Swarm.Wish(workers: 1, verifier: false)
        swarm.add(Self.member("parser", at: 1))
        swarm.add(Self.member("api", at: 2))
        #expect(swarm.seats.map(\.member) == ["coordinator", "parser", "api"])
    }

    @Test func aBoardSavedBeforeTheWishWasKeptStillLoads() throws {
        let swarm = try board()
        var saved = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(swarm)) as? [String: Any])
        saved["wish"] = nil
        let loaded = try JSONDecoder().decode(Swarm.self, from: JSONSerialization.data(withJSONObject: saved))
        #expect(loaded.wish == nil)
        #expect(loaded.seats.count == 4)
    }

    // MARK: Layout

    @Test func theGutterHoldsStillUpToFiveLanesAndTightensPastThem() {
        #expect(LoomLayout(lanes: 1).gutter == LoomLayout(lanes: 5).gutter)
        #expect(LoomLayout(lanes: 5).step == SwarmMetrics.laneStep)
        let eight = LoomLayout(lanes: 8)
        #expect(eight.step == SwarmMetrics.laneStepTight)
        #expect(eight.x(7) + SwarmMetrics.laneRoom == eight.gutter)
        // Even a large team leaves the rows most of the board.
        #expect(eight.gutter < SwarmMetrics.boardWidth / 2)
    }

    @Test(arguments: [9, 17, 32, 100])
    func aLargeTeamLeavesRoomForPosts(lanes: Int) {
        let layout = LoomLayout(lanes: lanes)
        #expect(layout.gutter < SwarmMetrics.boardWidth / 2)
        #expect(layout.x(lanes - 1) + SwarmMetrics.laneRoom <= layout.gutter)
        #expect(layout.x(lanes - 1) > layout.x(lanes - 2))
    }
}
