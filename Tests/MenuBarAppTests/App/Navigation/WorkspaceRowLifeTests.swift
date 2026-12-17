import AppKit
import SwiftUI
import Testing
@testable import MenuBarApp
@testable import StationCore

// A workspace that removes itself says so on its tile, not on a second line. The row
// only grows in the final hour, when it has a decision to offer.
@MainActor
struct WorkspaceRowLifeTests {
    private let testPreferences = TestPreferences()
    private let store: ProjectStore
    private let scratch: ScratchDirectory
    private let start = Date()
    private let day: TimeInterval = 86_400

    init() {
        _ = NSApplication.shared
        (store, scratch) = TestStore.make()
    }

    private func height(removeAfter days: Int?, sessions: Int = 0, emptyFor: TimeInterval = 0,
                        removalIn: TimeInterval? = nil) -> CGFloat {
        let workspace = ProjectWorkspace(name: "Fix flaky login tests in checkout-web",
                                         projectIDs: [UUID(), UUID()], leadProjectID: UUID(),
                                         removeWhenEmptyAfterDays: days,
                                         emptySince: start.addingTimeInterval(-emptyFor))
        let removalAt = removalIn.map(start.addingTimeInterval)
        let row = WorkspaceHeaderRow(
            workspace: workspace, projects: [], selected: false, activeSessionTitle: nil,
            isExpanded: false, sessionCount: sessions, runningCount: 0, needsYouCount: 0,
            isRenaming: false, checked: nil,
            lifeLine: { now in
                EmptyWorkspaceSweep.lifeLine(for: workspace, holdsSessions: sessions > 0,
                                             removalAt: removalAt, now: now)
            },
            onOpen: {}, onToggle: {}, onNewSession: {}, onRename: { _ in }, onCancelRename: {})
        let hosting = NSHostingView(rootView: row
            .frame(width: 276)
            .environment(store)
            .environment(SessionRunner(store: store, preferences: testPreferences.store, paths: [:]))
            .environment(AppSettings(preferences: testPreferences.store))
            .appOverlays())
        hosting.layoutSubtreeIfNeeded()
        return hosting.fittingSize.height
    }

    @Test func aTemporaryWorkspaceIsAsTallAsAnyOther() {
        #expect(height(removeAfter: 7, sessions: 2) == height(removeAfter: nil, sessions: 2))
        #expect(height(removeAfter: 7) == height(removeAfter: nil))
        #expect(height(removeAfter: 7, emptyFor: 6 * day + 20 * 3_600) == height(removeAfter: nil))
    }

    @Test func onlyTheFinalHourOpensASecondLine() {
        let finalHour = height(removeAfter: 7, emptyFor: 7 * day + 60, removalIn: 47 * 60)

        #expect(finalHour > height(removeAfter: nil))
    }
}
