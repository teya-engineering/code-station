import AppKit
import SwiftUI
import Testing
@testable import MenuBarApp
@testable import StationCore

// A swarm's members stand in one strip in the foot of their coordinator's card. The strip
// keeps one height whatever the size of the team, so the sessions under it never move.
@MainActor
struct SidebarCrewTests {
    // The card in a sidebar at its usual width.
    private static let card: CGFloat = 266

    private func rows(_ count: Int, standing: Swarm.Standing = .working) -> [SidebarCrew.Row] {
        (1...count).map {
            SidebarCrew.Row(id: UUID(), name: "fix-\($0)", agent: .claudeCode, role: .worker,
                            standing: standing, selected: false)
        }
    }

    private func height(of count: Int) -> CGFloat {
        let strip = NSHostingView(rootView: SidebarCrew(rows: rows(count), open: { _ in })
            .environment(TooltipPresenter())
            .environment(MenuPresenter())
            .frame(width: Self.card))
        strip.layoutSubtreeIfNeeded()
        return strip.fittingSize.height
    }

    @Test func theStripKeepsOneHeightForAnyTeam() {
        for count in [1, 3, 6, 9, 14] {
            #expect(height(of: count) == SwarmMetrics.crewStrip + 1)
        }
    }

    @Test func tilesKeepTheirGapWhileThereIsRoom() {
        let plan = SidebarCrew.plan(count: 3, width: Self.card)
        #expect(plan == SidebarCrew.Plan(tiles: 3, rest: 0, step: SwarmMetrics.crewStep, showsCount: true))
    }

    @Test func nineMembersCloseUpAndStillFit() {
        let plan = SidebarCrew.plan(count: 9, width: Self.card)
        #expect(plan.tiles == 9)
        #expect(plan.rest == 0)
        // Closed up, but never onto each other.
        #expect(plan.step < SwarmMetrics.crewStep)
        #expect(plan.step > SwarmMetrics.postTile)
        #expect(!plan.showsCount)
    }

    @Test func aLargerTeamEndsInATileThatCountsTheOthers() {
        let plan = SidebarCrew.plan(count: 14, width: Self.card)
        #expect(plan.tiles == SwarmMetrics.crewPlaces - 1)
        #expect(plan.rest == 6)
        #expect(plan.tiles + plan.rest == 14)
    }

    @Test func theCountGivesWayBeforeTheTiles() {
        #expect(SidebarCrew.plan(count: 6, width: 400).showsCount)
        let tight = SidebarCrew.plan(count: 6, width: Self.card)
        #expect(!tight.showsCount)
        #expect(tight.step == SwarmMetrics.crewStep)
    }

    @Test func theCountSaysWhoNeedsThePersonFirst() {
        var team = rows(3)
        #expect(SidebarCrew.count(of: team) == ("3 working", false))
        team[1].standing = .needsYou
        #expect(SidebarCrew.count(of: team) == ("1 needs you", true))
        team[2].standing = .needsYou
        #expect(SidebarCrew.count(of: team) == ("2 need you", true))
        #expect(SidebarCrew.count(of: rows(2, standing: .standingBy)) == ("Standing by", false))
    }

    // The ring round a tile's dot is cut from the strip's colour, so it has to be the
    // colour the strip really shows: its see-through fill over the card under it.
    @Test func theStripsSolidColourMatchesItsLayers() throws {
        for appearance in try appearances() {
            let lifted = try swatch(SidebarCrew.liftedSurface, in: appearance)
            let layered = try swatch(Theme.sunken, in: appearance).over(try swatch(Theme.card, in: appearance))
            #expect(lifted.alpha == 1)
            #expect(abs(lifted.red - layered.red) < 0.002)
            #expect(abs(lifted.green - layered.green) < 0.002)
            #expect(abs(lifted.blue - layered.blue) < 0.002)
        }
    }
}
