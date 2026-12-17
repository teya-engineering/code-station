import Foundation
import Testing
@testable import MenuBarApp
@testable import StationCore

@MainActor
struct EmptyWorkspaceSweepTests {
    private let testPreferences = TestPreferences()
    private let store: ProjectStore
    private let scratch: ScratchDirectory
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private let day: TimeInterval = 86_400

    init() {
        (store, scratch) = TestStore.make()
    }

    private func makeWorkspace(removeAfter days: Int?) throws
        -> (ProjectWorkspace, [Project]) {
        let first = try TestStore.project(in: store, named: "api")
        let second = try TestStore.project(in: store, named: "web")
        let workspace = try #require(store.addWorkspace(
            name: "Fix flaky tests", projectIDs: [first.id, second.id],
            leadProjectID: first.id, removeWhenEmptyAfterDays: days, now: start))
        return (workspace, [first, second])
    }

    private func startSession(in workspace: ProjectWorkspace) throws -> ChatSession {
        try #require(store.newSession(
            in: workspace.id,
            projects: workspace.projectIDs.map { SessionProject(projectID: $0) }))
    }

    // Runs the sweep at a moment, then once more an hour later, the way the loop would.
    private func sweepThroughTheWarningHour(at now: Date) -> [ProjectWorkspace] {
        var buffer = EmptyWorkspaceSweep.Buffer()
        EmptyWorkspaceSweep.run(store: store, buffer: &buffer, now: now)
        return EmptyWorkspaceSweep.run(store: store, buffer: &buffer,
                                       now: now.addingTimeInterval(OldSessionSweep.gracePeriod))
    }

    @Test func aWorkspaceMadeWithoutTheSwitchIsNeverRemoved() throws {
        let (workspace, _) = try makeWorkspace(removeAfter: nil)

        let removed = sweepThroughTheWarningHour(at: start.addingTimeInterval(365 * day))

        #expect(removed.isEmpty)
        #expect(store.workspace(workspace.id) != nil)
    }

    @Test func anEmptyWorkspaceGoesAfterItsDaysAndAWarningHourKeepingItsProjects() throws {
        let (workspace, projects) = try makeWorkspace(removeAfter: 3)
        let standalone = store.newSession(in: projects[0].id)
        var buffer = EmptyWorkspaceSweep.Buffer()

        #expect(EmptyWorkspaceSweep.run(store: store, buffer: &buffer,
                                        now: start.addingTimeInterval(2 * day)).isEmpty)
        #expect(buffer.removal == nil)

        let due = start.addingTimeInterval(3 * day)
        #expect(EmptyWorkspaceSweep.run(store: store, buffer: &buffer, now: due).isEmpty)
        let removal = try #require(buffer.removal)
        #expect(removal.workspaces == [workspace.id])
        #expect(removal.at == due.addingTimeInterval(OldSessionSweep.gracePeriod))

        let removed = EmptyWorkspaceSweep.run(store: store, buffer: &buffer, now: removal.at)

        #expect(removed.map(\.id) == [workspace.id])
        #expect(store.workspace(workspace.id) == nil)
        #expect(store.projects.map(\.id) == projects.map(\.id))
        #expect(store.session(standalone.id) != nil)
        #expect(buffer.removal == nil)
    }

    @Test func aWorkspaceWithASessionIsNeverRemovedHoweverOld() throws {
        let (workspace, _) = try makeWorkspace(removeAfter: 1)
        _ = try startSession(in: workspace)

        let removed = sweepThroughTheWarningHour(at: start.addingTimeInterval(60 * day))

        #expect(removed.isEmpty)
        #expect(store.workspace(workspace.id) != nil)
    }

    @Test func startingASessionDuringTheWarningHourKeepsTheWorkspace() throws {
        let (workspace, _) = try makeWorkspace(removeAfter: 1)
        var buffer = EmptyWorkspaceSweep.Buffer()
        let due = start.addingTimeInterval(day)
        EmptyWorkspaceSweep.run(store: store, buffer: &buffer, now: due)
        #expect(buffer.removal != nil)

        _ = try startSession(in: workspace)
        let removed = EmptyWorkspaceSweep.run(
            store: store, buffer: &buffer, now: due.addingTimeInterval(OldSessionSweep.gracePeriod))

        #expect(removed.isEmpty)
        #expect(buffer.removal == nil)
        #expect(store.workspace(workspace.id) != nil)
    }

    @Test func keepForGoodCancelsTheWarning() throws {
        let (workspace, _) = try makeWorkspace(removeAfter: 2)
        var buffer = EmptyWorkspaceSweep.Buffer()
        let due = start.addingTimeInterval(2 * day)
        EmptyWorkspaceSweep.run(store: store, buffer: &buffer, now: due)
        #expect(buffer.removal?.goes(workspace.id) == true)

        store.keepForGood(workspace: workspace.id)
        let removed = EmptyWorkspaceSweep.run(
            store: store, buffer: &buffer, now: due.addingTimeInterval(OldSessionSweep.gracePeriod))

        #expect(removed.isEmpty)
        #expect(buffer.removal == nil)
        #expect(store.workspace(workspace.id)?.removeWhenEmptyAfterDays == nil)
    }

    // The days count from the moment the last session went, not from when the workspace
    // was made, so a long-lived workspace is not removed the instant it empties.
    @Test func theClockRestartsWhenTheLastSessionGoes() throws {
        let (workspace, _) = try makeWorkspace(removeAfter: 3)
        let session = try startSession(in: workspace)
        #expect(store.save())

        let before = Date()
        #expect((try? store.removeSession(session.id).get()) != nil)

        let emptySince = try #require(store.workspace(workspace.id)?.emptySince)
        #expect(emptySince >= before)
        #expect(sweepThroughTheWarningHour(at: before.addingTimeInterval(2 * day)).isEmpty)
        #expect(store.workspace(workspace.id) != nil)
    }

    @Test func theRuleSurvivesAReload() throws {
        let (workspace, _) = try makeWorkspace(removeAfter: 5)
        #expect(store.save())

        let reopened = ProjectStore(preferences: testPreferences.store, storeURL: store.storeURL)

        let loaded = try #require(reopened.workspace(workspace.id))
        #expect(loaded.removeWhenEmptyAfterDays == 5)
        #expect(loaded.emptySince == start)
    }

    @Test func theDayCountIsHeldToTheOldSessionRange() throws {
        let (workspace, _) = try makeWorkspace(removeAfter: 90)

        #expect(workspace.removeWhenEmptyAfterDays == OldSessions.dayRange.upperBound)
    }

    // A workspace that sat empty for months before the rule was turned on gets the
    // full wait, never the warning hour.
    @Test func turningTheRuleOnStartsTheWaitFromThatMoment() throws {
        let (workspace, _) = try makeWorkspace(removeAfter: nil)
        let later = start.addingTimeInterval(200 * day)

        store.removeWhenEmpty(workspace: workspace.id, afterDays: 7, now: later)

        let changed = try #require(store.workspace(workspace.id))
        #expect(changed.removeWhenEmptyAfterDays == 7)
        #expect(changed.emptySince == later)
        let line = try #require(EmptyWorkspaceSweep.lifeLine(
            for: changed, holdsSessions: false, removalAt: nil, now: later))
        #expect(line.when == "Goes in 7 days")
        #expect(!line.isFinalHour)
        #expect(sweepThroughTheWarningHour(at: later.addingTimeInterval(6 * day)).isEmpty)
        #expect(store.workspace(workspace.id) != nil)
    }

    @Test func changingTheDaysKeepsTheTimeAlreadySpentEmpty() throws {
        let (workspace, _) = try makeWorkspace(removeAfter: 7)

        store.removeWhenEmpty(workspace: workspace.id, afterDays: 90,
                              now: start.addingTimeInterval(2 * day))
        #expect(store.workspace(workspace.id)?.removeWhenEmptyAfterDays == OldSessions.dayRange.upperBound)
        #expect(store.workspace(workspace.id)?.emptySince == start)

        // Fewer days than it has already sat empty: the warning hour starts at once.
        store.removeWhenEmpty(workspace: workspace.id, afterDays: 1,
                              now: start.addingTimeInterval(2 * day))
        var buffer = EmptyWorkspaceSweep.Buffer()
        EmptyWorkspaceSweep.run(store: store, buffer: &buffer, now: start.addingTimeInterval(2 * day))
        #expect(buffer.removal?.goes(workspace.id) == true)
    }

    @Test func takingBackAKeepForGoodRestoresTheSameWait() throws {
        let (workspace, _) = try makeWorkspace(removeAfter: 5)
        let before = try #require(store.workspace(workspace.id))

        store.keepForGood(workspace: workspace.id)
        store.removeWhenEmpty(workspace: workspace.id, afterDays: 5, keepingClock: true,
                              now: start.addingTimeInterval(3 * day))

        let after = try #require(store.workspace(workspace.id))
        #expect(after.removeWhenEmptyAfterDays == 5)
        #expect(after.emptySince == start)
        #expect(EmptyWorkspaceSweep.turnsOldAt(after, holdsSessions: false)
                == EmptyWorkspaceSweep.turnsOldAt(before, holdsSessions: false))
    }

    @Test func aChangedRuleSurvivesAReload() throws {
        let (workspace, _) = try makeWorkspace(removeAfter: nil)
        store.removeWhenEmpty(workspace: workspace.id, afterDays: 4, now: start.addingTimeInterval(day))

        let reopened = ProjectStore(preferences: testPreferences.store, storeURL: store.storeURL)

        #expect(reopened.workspace(workspace.id)?.removeWhenEmptyAfterDays == 4)
        #expect(reopened.workspace(workspace.id)?.emptySince == start.addingTimeInterval(day))
    }

    @Test func theLineSplitsIntoWhatHappensAndWhy() throws {
        let workspace = ProjectWorkspace(name: "Fix", projectIDs: [UUID()], leadProjectID: nil,
                                         removeWhenEmptyAfterDays: 7, emptySince: start)
        func line(holdsSessions: Bool = false, removalAt: Date? = nil,
                  at now: Date) throws -> EmptyWorkspaceSweep.LifeLine {
            try #require(EmptyWorkspaceSweep.lifeLine(for: workspace, holdsSessions: holdsSessions,
                                                      removalAt: removalAt, now: now))
        }

        let justEmptied = try line(at: start)
        #expect(justEmptied.when == "Goes in 7 days")
        #expect(justEmptied.why == "If no session starts.")

        let quiet = try line(at: start.addingTimeInterval(2 * day))
        #expect(quiet.when == "Goes in 5 days")
        #expect(quiet.why == "No session for 2 days.")

        let kept = try line(holdsSessions: true, at: start)
        #expect(kept.when == "Kept while it has sessions")
        #expect(kept.why == "The 7 days start when its last session goes.")

        let now = start.addingTimeInterval(7 * day)
        let finalHour = try line(removalAt: now.addingTimeInterval(42 * 60), at: now)
        #expect(finalHour.when == "Goes in 42 min")
        #expect(finalHour.why == nil)
    }

    @Test func theSidebarLineSaysWhenItGoes() throws {
        var workspace = ProjectWorkspace(name: "Fix", projectIDs: [UUID(), UUID()], leadProjectID: UUID(),
                                         removeWhenEmptyAfterDays: 3, emptySince: start)
        func line(holdsSessions: Bool = false, removalAt: Date? = nil,
                  at now: Date) -> EmptyWorkspaceSweep.LifeLine? {
            EmptyWorkspaceSweep.lifeLine(for: workspace, holdsSessions: holdsSessions,
                                         removalAt: removalAt, now: now)
        }

        let justEmptied = try #require(line(at: start))
        #expect(justEmptied.text == "Goes in 3 days if no session starts")
        #expect(justEmptied.timeLeft == "3 days")
        #expect(justEmptied.hint == "Goes in 3 days if no session starts. Its 2 projects stay.")
        #expect(justEmptied.share == 1)
        #expect(!justEmptied.isFinalHour)

        let lastDay = try #require(line(at: start.addingTimeInterval(2 * day)))
        #expect(lastDay.text == "Goes in 1 day · no session for 2 days")
        #expect(lastDay.timeLeft == "1 day")
        #expect(abs(lastDay.share - 1.0 / 3) < 0.001)

        let lastHours = try #require(line(at: start.addingTimeInterval(3 * day - 5 * 3_600)))
        #expect(lastHours.text == "Goes in 5 hours · no session for 2 days")
        #expect(lastHours.timeLeft == "5 hours")

        let overdue = try #require(line(at: start.addingTimeInterval(3 * day + 60)))
        #expect(overdue.timeLeft == "within the hour")
        #expect(overdue.share > 0)

        let kept = try #require(line(holdsSessions: true, at: start))
        #expect(kept.text == "Kept while it has sessions")
        #expect(kept.timeLeft == nil)
        #expect(kept.hint == "Removes itself after 3 days with no session. Kept while it has sessions.")

        // The final hour is counted on its own, so the ring starts a fresh lap.
        let now = start.addingTimeInterval(3 * day)
        let finalHour = try #require(line(removalAt: now.addingTimeInterval(45 * 60), at: now))
        #expect(finalHour.text == "Goes in 45 min")
        #expect(finalHour.timeLeft == "45 min")
        #expect(finalHour.hint == "Goes in 45 min. Its 2 projects stay.")
        #expect(abs(finalHour.share - 0.75) < 0.001)
        #expect(finalHour.isFinalHour)

        workspace.removeWhenEmptyAfterDays = nil
        #expect(line(at: start) == nil)
    }

    @Test func theRemovalNoteSaysTheProjectsStay() {
        let workspace = ProjectWorkspace(name: "Fix", projectIDs: [UUID(), UUID(), UUID()],
                                         leadProjectID: UUID())

        #expect(EmptyWorkspaceSweep.removedNote([workspace]) == "Removed Fix. Its 3 projects stay.")
        #expect(EmptyWorkspaceSweep.projectsStay(1) == "Its 1 project stays.")
        #expect(EmptyWorkspaceSweep.projectsStay(0) == "It holds no projects.")
        #expect(EmptyWorkspacesStrip.title(count: 1) == "1 empty workspace will be removed")
    }
}
