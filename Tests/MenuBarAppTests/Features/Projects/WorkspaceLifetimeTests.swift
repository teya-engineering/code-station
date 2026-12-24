import Foundation
import Testing
@testable import MenuBarApp
@testable import StationCore

// The header pill, the rail card and the sidebar submenu all read the rule from here, so
// these pin what each state says and which pick each menu row makes.
@MainActor
struct WorkspaceLifetimeTests {
    private let now = Date()
    private let day: TimeInterval = 86_400

    private func line(days: Int, sessions: Bool, emptyFor: TimeInterval = 0,
                      removalIn: TimeInterval? = nil) -> EmptyWorkspaceSweep.LifeLine? {
        let workspace = ProjectWorkspace(name: "Merchant platform", projectIDs: [UUID()],
                                         leadProjectID: nil, removeWhenEmptyAfterDays: days,
                                         emptySince: now.addingTimeInterval(-emptyFor))
        return EmptyWorkspaceSweep.lifeLine(for: workspace, holdsSessions: sessions,
                                            removalAt: removalIn.map(now.addingTimeInterval),
                                            now: now)
    }

    @Test func thePillSaysTheRuleUntilTheClockStarts() {
        #expect(WorkspaceLifetime.headline(days: nil, line: nil) == "Kept for good")
        #expect(WorkspaceLifetime.headline(days: 7, line: line(days: 7, sessions: true))
                == "Goes 7 days after it empties")
        #expect(WorkspaceLifetime.headline(days: 7, line: line(days: 7, sessions: false, emptyFor: 4 * day))
                == "Goes in 3 days")
        #expect(WorkspaceLifetime.headline(days: 7, line: line(days: 7, sessions: false, removalIn: 39 * 60))
                == "Goes in 39 min")
    }

    @Test func theShortPillKeepsOnlyTheTime() {
        #expect(WorkspaceLifetime.shortHeadline(days: nil, line: nil) == "Kept")
        #expect(WorkspaceLifetime.shortHeadline(days: 7, line: line(days: 7, sessions: true)) == "7 days")
        #expect(WorkspaceLifetime.shortHeadline(days: 7, line: line(days: 7, sessions: false, removalIn: 39 * 60))
                == "39 min")
    }

    @Test func theMarkerWaitsAtTheStartOfTheWaitWhileSessionsRemain() throws {
        #expect(WorkspaceLifetime.timelinePosition(line: nil) == 0)
        #expect(WorkspaceLifetime.timelinePosition(line: line(days: 7, sessions: true)) == 0)
        let halfway = WorkspaceLifetime.timelinePosition(line: line(days: 4, sessions: false, emptyFor: 2 * day))
        #expect(abs(halfway - 0.5) < 0.01)
        #expect(WorkspaceLifetime.timelinePosition(line: line(days: 7, sessions: false, removalIn: 600)) == 1)
    }

    @Test func theMenuTicksTheRuleInForceAndOnlyActsOnAChange() throws {
        var kept = 0
        var picked: [Int] = []
        let entries = WorkspaceLifetime.menu(current: 7, keepForGood: { kept += 1 },
                                             setDays: { picked.append($0) })
        let items = entries.compactMap { entry -> MenuItem? in
            if case .item(let item) = entry { item } else { nil }
        }
        #expect(items.map(\.label) == ["Keep for good", "After 1 day empty", "After 3 days empty",
                                       "After 7 days empty", "After 14 days empty", "After 30 days empty"])
        #expect(items.filter(\.checked).map(\.label) == ["After 7 days empty"])

        let handler1 = try #require(items.first { $0.label == "After 7 days empty" }?.handler)
        handler1()
        let handler2 = try #require(items.first { $0.label == "After 14 days empty" }?.handler)
        handler2()
        let handler3 = try #require(items.first { $0.label == "Keep for good" }?.handler)
        handler3()
        #expect(picked == [14])
        #expect(kept == 1)

        let keptEntries = WorkspaceLifetime.menu(current: nil, keepForGood: { kept += 1 }, setDays: { _ in })
        let keepRow = keptEntries.compactMap { entry -> MenuItem? in
            if case .item(let item) = entry, item.label == "Keep for good" { item } else { nil }
        }.first
        #expect(keepRow?.checked == true)
        keepRow?.handler?()
        #expect(kept == 1)
    }

    @Test func aConvertedWorkspaceIsNamedAfterItsPicks() {
        #expect(ConvertedWorkspaceName.suggested(lead: "payments-api", others: []) == "payments-api")
        #expect(ConvertedWorkspaceName.suggested(lead: "payments-api", others: ["merchant-web"])
                == "payments-api + merchant-web")
        #expect(ConvertedWorkspaceName.suggested(lead: "payments-api",
                                                 others: ["merchant-web", "checkout-sdk"])
                == "payments-api + 2 more")
    }
}
