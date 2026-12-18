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

    @Test func theStripKeepsOneHeightOnceTheTeamHasFinished() {
        let strip = NSHostingView(rootView: SidebarCrew(rows: [], finished: .init(merged: 2), open: { _ in })
            .environment(TooltipPresenter())
            .environment(MenuPresenter())
            .frame(width: Self.card))
        strip.layoutSubtreeIfNeeded()
        #expect(strip.fittingSize.height == SwarmMetrics.crewStrip + 1)
    }

    @Test func tilesKeepTheirGapWhileThereIsRoom() {
        let plan = SidebarCrew.plan(count: 3, width: Self.card)
        #expect(plan == SidebarCrew.Plan(tiles: 3, rest: 0, step: SwarmMetrics.crewStep))
    }

    // The state at the end of the strip is what tells two swarms apart, so tiles give way
    // to it rather than the other way round.
    @Test func aCrowdedStripKeepsRoomForTheRunsState() {
        for count in [5, 9, 14] {
            let plan = SidebarCrew.plan(count: count, width: Self.card)
            let places = plan.tiles + (plan.rest > 0 ? 1 : 0)
            #expect(plan.tiles + plan.rest == count)
            // Closed up, but never onto each other.
            #expect(plan.step > SwarmMetrics.postTile)
            let edge = Space.md + Space.xxs
            let first = edge * 2 + SwarmMetrics.crewMark
            let lastEdge = first + CGFloat(places - 1) * plan.step + SwarmMetrics.postTile
            #expect(lastEdge <= Self.card - edge - SwarmMetrics.crewCountRoom)
        }
    }

    @Test func aTeamTooLargeForTheStripEndsInATileThatCountsTheOthers() {
        let plan = SidebarCrew.plan(count: 9, width: Self.card)
        #expect(plan.rest > 1)
        #expect(plan.tiles + plan.rest == 9)
        let wide = SidebarCrew.plan(count: 14, width: 600)
        #expect(wide.tiles == SwarmMetrics.crewPlaces - 1)
        #expect(wide.rest == 6)
    }

    @Test func theStatusSaysWhoNeedsThePersonFirst() {
        var team = rows(3)
        #expect(SidebarCrew.status(of: team) == .init(text: "3 working", tone: .working))
        team[1].standing = .needsYou
        #expect(SidebarCrew.status(of: team) == .init(text: "1 needs you", tone: .needsYou))
        team[2].standing = .needsYou
        #expect(SidebarCrew.status(of: team) == .init(text: "2 need you", tone: .needsYou))
        #expect(SidebarCrew.status(of: rows(2, standing: .standingBy)) == .init(text: "Standing by", tone: .quiet))
    }

    @Test func aFinishedRunSaysSoAndWhatItMerged() {
        #expect(SidebarCrew.status(of: [], finished: .init(merged: 3))
                == .init(text: "Finished, 3 merged", tone: .finished))
        #expect(SidebarCrew.status(of: [], finished: .init(merged: 0)) == .init(text: "Finished", tone: .finished))
    }

    @Test func theHeadingTallySaysHowManySwarmsRunAndWhoWaits() {
        #expect(SidebarSwarmTally(live: 1).text == "1 swarm running")
        #expect(SidebarSwarmTally(live: 3, asking: 1).text == "3 swarms running, 1 waiting for you")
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
