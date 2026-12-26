import CoreGraphics
import Testing
@testable import MenuBarApp

@MainActor
@Suite struct ToolSceneTakeoffTests {
    private let card = CGRect(x: 40, y: 40, width: 240, height: 80)
    private let banner = CGRect(x: 400, y: 100, width: 420, height: 140)

    @Test func aPaintingFliesOnlyOnceItKnowsWhereToLand() throws {
        let takeoff = ToolSceneTakeoff()
        takeoff.leave(.boards, from: card)
        #expect(takeoff.isFlying(.boards))
        #expect(takeoff.trip?.to == nil)

        // Another tool's banner is not where this painting is going.
        takeoff.head(.docker, to: banner)
        #expect(takeoff.trip?.to == nil)

        takeoff.head(.boards, to: banner)
        let trip = try #require(takeoff.trip)
        #expect(trip.to == banner)

        takeoff.landed(trip.id)
        #expect(!takeoff.isFlying(.boards))
    }

    @Test func aCardThatWasNeverMeasuredStartsNoTrip() {
        let takeoff = ToolSceneTakeoff()
        takeoff.leave(.boards, from: .zero)
        #expect(takeoff.trip == nil)
    }

    @Test func aTripWithNowhereToLandIsCalledOff() async throws {
        let takeoff = ToolSceneTakeoff()
        takeoff.leave(.boards, from: card)
        // A busy machine runs the timer late, so wait for the result and not for a fixed time.
        for _ in 0..<100 where takeoff.trip != nil {
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(takeoff.trip == nil)
    }
}
