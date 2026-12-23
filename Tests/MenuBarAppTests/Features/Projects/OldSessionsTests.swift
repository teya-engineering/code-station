import Foundation
import Testing
@testable import MenuBarApp
@testable import StationCore

// What counts as an old session, and what clearing one would cost. Nothing here deletes
// anything: the point of these is that the offer the sheet makes is the true one.
struct OldSessionsTests {

    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func session(daysAgo: Double, worktree: String? = nil) -> ChatSession {
        var session = ChatSession(projectID: UUID())
        session.createdAt = now.addingTimeInterval(-daysAgo * 86_400)
        session.worktreePath = worktree
        return session
    }

    @Test func picksOnlyWhatHasGoneQuietForLongEnough() {
        let sessions = [session(daysAgo: 0.5), session(daysAgo: 8), session(daysAgo: 30)]
        let old = OldSessions.olderThan(7, in: sessions, now: now)
        #expect(old.count == 2)
        // Oldest first: it is the one most likely to be cleared, so it is read first.
        #expect(old.first?.id == sessions[2].id)
    }

    // The threshold is counted from the last turn rather than from when the session was
    // made, so a long conversation started weeks ago is not old while it is still in use.
    @Test func countsFromTheLastTurnRatherThanTheStart() {
        var session = session(daysAgo: 30)
        session.summary.lastMessageAt = now.addingTimeInterval(-3_600)
        #expect(OldSessions.olderThan(7, in: [session], now: now).isEmpty)
    }

    @Test func aSessionOnTheThresholdIsNotOldYet() {
        #expect(OldSessions.olderThan(7, in: [session(daysAgo: 6.99)], now: now).isEmpty)
        #expect(OldSessions.olderThan(7, in: [session(daysAgo: 7.01)], now: now).count == 1)
    }

    @Test func oneDayMeansTwentyFourHours() {
        #expect(OldSessions.olderThan(1, in: [session(daysAgo: 23.99 / 24)], now: now).isEmpty)
        #expect(OldSessions.olderThan(1, in: [session(daysAgo: 24.01 / 24)], now: now).count == 1)
    }

    // A snoozed session still goes old. It is shown once old rather than hidden, and the
    // ask list decides whether it waits for a yes.
    @Test func aSnoozedSessionStillGoesOld() {
        var untilWoken = session(daysAgo: 30)
        untilWoken.snooze = .untilWoken
        var timed = session(daysAgo: 30)
        timed.snooze = .until(now.addingTimeInterval(3_600))

        #expect(OldSessions.olderThan(7, in: [untilWoken, timed], now: now).count == 2)
    }

    // "Ask again in a week" keeps a session like a pin until the date, and the list looks
    // again on that day.
    @Test func aDeferredSessionIsKeptUntilItsDate() {
        let until = now.addingTimeInterval(OldSessions.deferral)
        var deferred = session(daysAgo: 30)
        deferred.cleanupDeferredUntil = until

        #expect(OldSessions.olderThan(7, in: [deferred], now: now).isEmpty)
        #expect(OldSessions.olderThan(7, in: [deferred], now: until).count == 1)
        #expect(OldSessions.nextOldAt(7, in: [deferred], now: now) == until)
    }

    // An import brings a conversation that may be weeks old. It is counted from the day it
    // arrived, so it is not offered for deletion the moment it lands.
    @Test func anImportIsCountedFromWhenItArrived() {
        var imported = session(daysAgo: 30)
        imported.summary.lastMessageAt = now.addingTimeInterval(-21 * 86_400)
        imported.importedAt = now.addingTimeInterval(-3_600)

        #expect(OldSessions.olderThan(7, in: [imported], now: now).isEmpty)
        #expect(OldSessions.nextOldAt(7, in: [imported], now: now)
            == now.addingTimeInterval(-3_600 + 7 * 86_400))
        #expect(OldSessions.olderThan(7, in: [imported], now: now.addingTimeInterval(7 * 86_400)).count == 1)
        #expect(!CleanupRule(deletesOnItsOwn: true, asked: [], includesOrphans: false, days: 7)
            .isOld(imported, reasons: [], now: now))
        #expect(SessionAge.cleanupPhrase(of: imported, now: now) == "imported today")
    }

    // A turn taken after the import is what counts from then on.
    @Test func aTurnAfterTheImportTakesOver() {
        var imported = session(daysAgo: 30)
        imported.importedAt = now.addingTimeInterval(-10 * 86_400)
        imported.summary.lastMessageAt = now.addingTimeInterval(-2 * 86_400)

        #expect(imported.cleanupActivity == imported.lastActivity)
        #expect(OldSessions.olderThan(7, in: [imported], now: now).isEmpty)
        #expect(SessionAge.cleanupPhrase(of: imported, now: now) == "last turn 2 days ago")
    }

    @Test func aPinnedSessionIsNeverOld() {
        var pinned = session(daysAgo: 30)
        pinned.isPinned = true
        #expect(OldSessions.olderThan(7, in: [pinned], now: now).isEmpty)

        var turningOld = session(daysAgo: 6.5)
        turningOld.isPinned = true
        #expect(OldSessions.nextOldAt(7, in: [turningOld], now: now) == nil)
    }

    // Unread is a reason to ask, not a reason to hide, so an unread session goes old.
    @Test func anUnreadSessionStillGoesOld() {
        let unread = session(daysAgo: 30)
        #expect(OldSessions.olderThan(7, in: [unread], now: now).count == 1)
        #expect(!OldSessions.isKept(unread, now: now))
    }

    @Test func aRemovalCostNamesItsReasons() {
        let cost = SessionRemovalCost(worktree: .wouldLoseWork(added: 1, removed: 0),
                                      design: .unimplemented, unpushedCommits: 2)
        #expect(cost.reasons == [.uncommittedChanges, .unpushedCommits, .unbuiltDesign])
        #expect(SessionRemovalCost(worktree: .worktreeRemoved, design: .implemented)
            .reasons.isEmpty)
    }

    @Test func checksAWorktreeWithARemoteBeforeItsFirstCommit() async throws {
        let repo = try GitRepo(initialCommit: false)
        let remote = try GitRepo.bare()
        try repo.addRemote(remote)
        let scratch = ScratchDirectory()
        let checkout = scratch.path("checkout")
        try repo.git("worktree", "add", "-q", checkout.path, "-b", "code-station/empty")

        let clean = await SessionCost.settledCost(worktrees: [checkout.path], design: .absent)
        #expect(clean.worktree == .worktreeRemoved)
        #expect(clean.unpushedCommits == 0)

        try "draft".write(to: checkout.appendingPathComponent("notes.txt"),
                          atomically: true, encoding: .utf8)
        let dirty = await SessionCost.settledCost(worktrees: [checkout.path], design: .absent)
        #expect(dirty.reasons == [.uncommittedChanges])

        try GitRepo.run(["add", "notes.txt"], in: checkout)
        try GitRepo.run(["commit", "-qm", "Write notes"], in: checkout)
        let committed = await SessionCost.settledCost(worktrees: [checkout.path], design: .absent)
        #expect(committed.reasons == [.unpushedCommits])
    }

    @Test func aBrokenBranchRefStillBlocksCleanup() async throws {
        let repo = try GitRepo()
        let remote = try GitRepo.bare()
        try repo.addRemote(remote)
        try repo.write(".git/refs/heads/main", "broken\n")

        let outcome = await SessionCost.settledOutcome(worktrees: [repo.path])
        #expect(outcome == .checkFailed)
    }

    @Test func holdsOnlyTheReasonsOnTheAskList() {
        let all: [CleanupReason] = [.uncommittedChanges, .unpushedCommits, .unbuiltDesign,
                                    .unread, .snoozed]
        let none = CleanupRule(deletesOnItsOwn: true, asked: [], includesOrphans: false)
        let some = CleanupRule(deletesOnItsOwn: true, asked: [.unbuiltDesign, .snoozed],
                               includesOrphans: false)
        #expect(none.held(all).isEmpty)
        #expect(some.held(all) == [.unbuiltDesign, .snoozed])
    }

    @Test func findsWhenTheNextSessionBecomesOld() {
        let alreadyOld = session(daysAgo: 10)
        let next = session(daysAgo: 6.5)
        let later = session(daysAgo: 6)

        #expect(OldSessions.nextOldAt(7, in: [later, alreadyOld, next], now: now)
            == now.addingTimeInterval(12 * 3_600))
    }

    // Only what costs nothing but history arrives ticked. A worktree is left alone until
    // git has answered, so a slow repository cannot leave a box ticked unread.
    @Test func ticksOnlyTheOutcomesThatLoseNothing() {
        #expect(SessionOutcome.historyOnly.losesNothing)
        #expect(SessionOutcome.worktreeRemoved.losesNothing)
        #expect(!SessionOutcome.checking.losesNothing)
        #expect(!SessionOutcome.checkFailed.losesNothing)
        #expect(!SessionOutcome.wouldLoseWork(added: 64, removed: 0).losesNothing)
    }

    @Test func onlySelectsSessionsWhoseWorktreeCheckFinished() {
        #expect(SessionOutcome.historyOnly.canSelect)
        #expect(SessionOutcome.worktreeRemoved.canSelect)
        #expect(SessionOutcome.wouldLoseWork(added: 1, removed: 0).canSelect)
        #expect(!SessionOutcome.checking.canSelect)
        #expect(!SessionOutcome.checkFailed.canSelect)
    }

    @Test func aDesignThatWasNeverBuiltIsWorkThatDeletionWouldLose() {
        let design = SessionRemovalCost(worktree: .historyOnly, design: .unimplemented)

        #expect(!design.losesNothing)
        #expect(design.losesWork)
        #expect(design.canSelect)
        #expect(design.label == "would delete unbuilt design")
        #expect(SessionRemovalCost(worktree: .wouldLoseWork(added: 3, removed: 1),
                                   design: .unimplemented).label
            == "would delete unbuilt design and changes")
    }

    // Once a design has become code, its files are a copy of what the checkout already
    // holds, so the row says they go without warning that anything is lost.
    @Test func anImplementedDesignCostsNothingToClear() {
        let implemented = SessionRemovalCost(worktree: .worktreeRemoved, design: .implemented)

        #expect(implemented.losesNothing)
        #expect(!implemented.losesWork)
        #expect(implemented.removesFiles)
        #expect(implemented.label == "will remove design files")
        #expect(SessionRemovalCost(worktree: .wouldLoseWork(added: 3, removed: 1),
                                   design: .implemented).label == "would lose work")
    }

    // The design is known from disk before git has answered, and saying so while the
    // worktree is still being read would hide the wait.
    @Test func saysItIsStillCheckingBeforeNamingTheDesign() {
        #expect(SessionRemovalCost(worktree: .checking, design: .unimplemented).label
            == "checking…")
        #expect(SessionRemovalCost(worktree: .checkFailed, design: .implemented).label
            == "check failed")
    }

    @Test func formatsTheAutomaticDeletionCountdown() {
        #expect(CleanupCountdown.text(
            until: now.addingTimeInterval(3_600), now: now) == "1:00:00")
        #expect(CleanupCountdown.text(
            until: now.addingTimeInterval(3_599), now: now) == "59:59")
        #expect(CleanupCountdown.text(
            until: now.addingTimeInterval(65.1), now: now) == "01:06")
        #expect(CleanupCountdown.text(
            until: now.addingTimeInterval(-1), now: now) == "00:00")
    }

    @Test func makesTheFinalFiveMinutesUrgent() {
        #expect(!CleanupCountdown.isUrgent(
            until: now.addingTimeInterval(301), now: now))
        #expect(CleanupCountdown.isUrgent(
            until: now.addingTimeInterval(300), now: now))
        #expect(CleanupCountdown.isUrgent(
            until: now.addingTimeInterval(-1), now: now))
    }

    @Test func saysHowLongAgoTheLastTurnWas() {
        #expect(SessionAge.phrase(since: now.addingTimeInterval(-3_600), now: now) == "today")
        #expect(SessionAge.phrase(since: now.addingTimeInterval(-86_400), now: now) == "yesterday")
        #expect(SessionAge.phrase(since: now.addingTimeInterval(-12 * 86_400), now: now) == "12 days ago")
        // A clock that has gone backwards should read as "today", not as a negative count.
        #expect(SessionAge.phrase(since: now.addingTimeInterval(600), now: now) == "today")
    }
}
