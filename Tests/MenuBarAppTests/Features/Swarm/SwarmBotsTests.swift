import AppKit
import SwiftUI
import Testing
@testable import MenuBarApp
@testable import StationCore

// Who on a team wears which bot, and what the light on a head's hat says.
@MainActor
struct SwarmBotsTests {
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

    // MARK: Heads

    @Test func theHatLightIsTheStateLight() {
        #expect(BobbleheadPalette.light(for: .working) == Theme.dotOn)
        #expect(BobbleheadPalette.light(for: .merged) == Theme.dotOn)
        #expect(BobbleheadPalette.light(for: .needsYou) == Theme.attention)
        #expect(BobbleheadPalette.light(for: .waiting) == Theme.dotOff)
        #expect(BobbleheadPalette.light(for: .gone(merged: true)) == Theme.dotGone)
    }
}
