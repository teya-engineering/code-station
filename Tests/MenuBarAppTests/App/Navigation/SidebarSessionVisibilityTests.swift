import Foundation
import Testing
@testable import MenuBarApp
@testable import StationCore

@Suite("Sidebar session visibility")
struct SidebarSessionVisibilityTests {
    private struct Session: Identifiable {
        let id: UUID
    }

    private let projectID = UUID()

    private func sessions(_ count: Int) -> [Session] {
        (0..<count).map { _ in Session(id: UUID()) }
    }

    @Test func dynamicShowsThreeWhenNothingElseNeedsToStay() {
        let visibility = SidebarSessionVisibility()
        let all = sessions(12)

        #expect(visibility.visible(all, in: projectID).map(\.id) == all.prefix(3).map(\.id))
    }

    @Test func dynamicAddsTheSessionsThatStayInViewInListOrder() {
        let visibility = SidebarSessionVisibility()
        let all = sessions(12)
        let staying: Set = [all[1].id, all[6].id, all[10].id]

        let visible = visibility.visible(all, in: projectID) { staying.contains($0.id) }

        #expect(visible.map(\.id) == [all[0].id, all[1].id, all[2].id, all[6].id, all[10].id])
    }

    @Test func aFixedLimitIgnoresSessionsThatWouldStayInView() {
        let visibility = SidebarSessionVisibility()
        let all = sessions(12)

        #expect(visibility.visible(all, in: projectID, limit: .fixed(4)) { _ in true }.map(\.id)
                == all.prefix(4).map(\.id))
    }

    @Test func dynamicSelectionStandsInForTheOldestCardNothingKeeps() {
        let visibility = SidebarSessionVisibility()
        let all = sessions(12)

        #expect(visibility.visible(all, in: projectID, selectedSessionID: all[9].id) { $0.id == all[5].id }
            .map(\.id) == [all[0].id, all[1].id, all[5].id, all[9].id])
        #expect(visibility.visible(all, in: projectID, selectedSessionID: all[9].id) { $0.id == all[2].id }
            .map(\.id) == [all[0].id, all[1].id, all[2].id, all[9].id])
    }

    @Test func dynamicSelectionThatAlreadyStaysChangesNothing() {
        let visibility = SidebarSessionVisibility()
        let all = sessions(12)

        #expect(visibility.visible(all, in: projectID, selectedSessionID: all[7].id) { $0.id == all[7].id }
            .map(\.id) == all.prefix(3).map(\.id) + [all[7].id])
    }

    @Test func activeSessionsAlwaysStayInView() {
        let longAgo = Date.now.addingTimeInterval(-30 * 24 * 60 * 60)

        #expect(SidebarSessionLimit.staysInView(active: true, uncommitted: false, lastActivity: longAgo))
        #expect(!SidebarSessionLimit.staysInView(active: false, uncommitted: false, lastActivity: .now))
    }

    @Test func uncommittedWorkStaysInViewForTwoHoursAfterTheLastActivity() {
        let now = Date.now

        #expect(SidebarSessionLimit.staysInView(active: false, uncommitted: true,
                                                lastActivity: now.addingTimeInterval(-119 * 60), now: now))
        #expect(!SidebarSessionLimit.staysInView(active: false, uncommitted: true,
                                                 lastActivity: now.addingTimeInterval(-121 * 60), now: now))
    }

    @Test func usesTheConfiguredLimit() {
        let visibility = SidebarSessionVisibility()
        let all = sessions(12)

        #expect(visibility.visible(all, in: projectID, limit: .fixed(7)).map(\.id)
                == all.prefix(7).map(\.id))
    }

    @Test func clampsTheConfiguredLimitToTheSupportedRange() {
        let visibility = SidebarSessionVisibility()

        #expect(visibility.visible(sessions(12), in: projectID, limit: .fixed(1)).count == 2)
        #expect(visibility.visible(sessions(12), in: projectID, limit: .fixed(11)).count == 10)
    }

    @Test func staysCappedWhenSessionsAreAdded() {
        let visibility = SidebarSessionVisibility()

        #expect(visibility.visible(sessions(4), in: projectID, limit: .fixed(4)).count == 4)
        #expect(visibility.visible(sessions(5), in: projectID, limit: .fixed(4)).count == 4)
    }

    @Test func showsFewerWhenThereAreFewerThanTheDefaultLimit() {
        let visibility = SidebarSessionVisibility()

        #expect(visibility.visible(sessions(2), in: projectID, limit: .fixed(4)).count == 2)
    }

    @Test func showingAllIncludesEverySession() {
        var visibility = SidebarSessionVisibility()
        visibility.showAll(projectID)

        #expect(visibility.visible(sessions(12), in: projectID, limit: .fixed(4)).count == 12)
        #expect(visibility.visible(sessions(13), in: projectID, limit: .fixed(4)).count == 13)
    }

    @Test func pinningKeepsTheCapAndSwapsInTheOpenedSession() {
        var visibility = SidebarSessionVisibility()
        let all = sessions(12)
        visibility.pin(all[8].id, in: projectID)

        let visible = visibility.visible(all, in: projectID, limit: .fixed(4))

        #expect(visible.map(\.id) == all.prefix(3).map(\.id) + [all[8].id])
    }

    @Test func openingAShownSessionLeavesTheRowCountAlone() {
        var visibility = SidebarSessionVisibility()
        let all = sessions(12)
        visibility.pin(all[8].id, in: projectID)

        #expect(visibility.visible(all, in: projectID, limit: .fixed(4)).count == 4)
        #expect(visibility.visible(all, in: projectID, limit: .fixed(4),
                                   selectedSessionID: all[0].id).count == 4)
    }

    @Test func pinningASessionAlreadyShownAddsNothing() {
        var visibility = SidebarSessionVisibility()
        let all = sessions(12)
        visibility.pin(all[1].id, in: projectID)

        #expect(visibility.visible(all, in: projectID, limit: .fixed(4)).map(\.id) == all.prefix(4).map(\.id))
    }

    @Test func pinningOnlyAffectsItsOwnContainer() {
        var visibility = SidebarSessionVisibility()
        let all = sessions(12)
        visibility.pin(all[8].id, in: UUID())

        #expect(visibility.visible(all, in: projectID, limit: .fixed(4)).count == 4)
    }

    @Test func resetReturnsToTheDefaultLimit() {
        var visibility = SidebarSessionVisibility()
        let all = sessions(15)
        visibility.showAll(projectID)
        visibility.pin(all[9].id, in: projectID)
        visibility.reset(projectID)

        #expect(visibility.visible(all, in: projectID, limit: .fixed(4)).count == 4)
    }

    @Test func theSelectedSessionSurvivesCollapsingAndReopeningItsContainer() {
        var visibility = SidebarSessionVisibility()
        let all = sessions(15)
        visibility.showAll(projectID)
        visibility.reset(projectID)

        #expect(visibility.visible(all, in: projectID, limit: .fixed(4), selectedSessionID: all[12].id).map(\.id)
                == all.prefix(3).map(\.id) + [all[12].id])
    }

    @Test func selectionTakesPrecedenceOverAnEarlierRevealWithoutOpeningTheHistory() {
        var visibility = SidebarSessionVisibility()
        let all = sessions(15)
        visibility.pin(all[8].id, in: projectID)

        #expect(visibility.visible(all, in: projectID, limit: .fixed(2),
                                   selectedSessionID: all[12].id).map(\.id)
                == all.prefix(1).map(\.id) + [all[12].id])
    }

    @Test func selectionRemainsVisibleAfterTheSessionOrderChanges() {
        let visibility = SidebarSessionVisibility()
        let all = sessions(15)
        let reversed = Array(all.reversed())

        #expect(visibility.visible(reversed, in: projectID, limit: .fixed(4),
                                   selectedSessionID: all[0].id).map(\.id)
                == reversed.prefix(3).map(\.id) + [all[0].id])
        #expect(visibility.visible(all, in: projectID, limit: .fixed(4),
                                   selectedSessionID: all[0].id).map(\.id)
                == all.prefix(4).map(\.id))
    }

    @Test func selectionInAnotherContainerDoesNotChangeThisList() {
        let visibility = SidebarSessionVisibility()
        let all = sessions(15)

        #expect(visibility.visible(all, in: projectID, limit: .fixed(4), selectedSessionID: UUID()).map(\.id)
                == all.prefix(4).map(\.id))
    }
}
