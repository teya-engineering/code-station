import Foundation
import Testing
@testable import MenuBarApp
@testable import StationCore

// What the new-session sheets say about their projects: which need a look, in what
// order, and in which words. The strip, the cards and the footer all read these.
struct SessionProjectChecksTests {
    private let failed = GitFreshness.Report(currentBranch: "main", defaultBranch: "main",
                                             remoteRef: "origin/main", fetchAttempted: true,
                                             fetched: false, fetchWait: 8, fetchTimedOut: true)
    private let behind = GitFreshness.Report(currentBranch: "main", defaultBranch: "main",
                                             remoteRef: "origin/main", behind: 2,
                                             fetchAttempted: true, fetched: true)
    private let dirty = GitFreshness.Report(currentBranch: "main", defaultBranch: "main",
                                            remoteRef: "origin/main", fetchAttempted: true,
                                            fetched: true, dirty: true)
    private let fresh = GitFreshness.Report(currentBranch: "main", defaultBranch: "main",
                                            remoteRef: "origin/main", fetchAttempted: true,
                                            fetched: true)

    private func entry(_ name: String, _ report: GitFreshness.Report?, reached: Bool = false,
                       checking: Bool = false) -> SessionProjectChecks.Entry {
        .init(id: UUID(), name: name, concern: SessionProjectConcern(report),
              reachedOrigin: reached, checking: checking)
    }

    @Test func aFailedCheckWentWrongAndTheRestWaitForALook() {
        #expect(SessionProjectConcern(failed)?.reason == "Origin did not answer")
        #expect(SessionProjectConcern(failed)?.tone == .failed)
        #expect(SessionProjectConcern(behind)?.reason == "2 commits behind")
        #expect(SessionProjectConcern(behind)?.tone == .choice)
        #expect(SessionProjectConcern(dirty)?.reason == "Uncommitted changes")
        #expect(SessionProjectConcern(dirty)?.tone == .choice)
        #expect(SessionProjectConcern(fresh) == nil)
        #expect(SessionProjectConcern(nil) == nil)
    }

    @Test func theReasonNamesHowTheCheckFailed() {
        var refused = failed
        refused.fetchTimedOut = false
        refused.fetchFailure = "fatal: Could not read from remote repository."
        #expect(SessionProjectConcern(refused)?.reason == "Origin refused the fetch")
        refused.fetchFailure = nil
        #expect(SessionProjectConcern(refused)?.reason == "Origin could not be reached")
    }

    @Test func aFailedCheckOutranksEverythingElseTheReportSays() {
        var both = failed
        both.behind = 4
        both.dirty = true
        #expect(SessionProjectConcern(both)?.tone == .failed)

        var offBranch = fresh
        offBranch.currentBranch = "feature"
        #expect(SessionProjectConcern(offBranch)?.reason == "Not on main")

        var diverged = behind
        diverged.defaultBranchAhead = 1
        diverged.defaultBranchBehind = 2
        #expect(SessionProjectConcern(diverged)?.reason == "Diverged from origin")
    }

    @Test func flaggedProjectsComeFirstWithFailedChecksOnTop() {
        let checks = SessionProjectChecks(entries: [
            entry("tool", behind), entry("offers", fresh), entry("cube", failed),
            entry("ledger", dirty), entry("runbooks", nil), entry("vault", failed)
        ])
        #expect(checks.flagged.map(\.name) == ["cube", "vault", "tool", "ledger"])
        #expect(checks.ready.map(\.name) == ["offers", "runbooks"])
        #expect(checks.chips.map(\.name) == ["cube", "vault", "tool", "ledger"])
        #expect(checks.chips.map(\.tone) == [.failed, .failed, .choice, .choice])
        #expect(checks.status(checkable: 5) == .flagged(count: 4, of: 6))
    }

    @Test func aRetryThatGotThroughKeepsItsCardButLeavesTheCount() {
        let checks = SessionProjectChecks(entries: [
            entry("cube", fresh, reached: true), entry("tool", behind), entry("offers", fresh)
        ])
        #expect(checks.flagged.map(\.name) == ["cube", "tool"])
        #expect(checks.chips.map(\.name) == ["tool"])
        #expect(checks.status(checkable: 3) == .flagged(count: 1, of: 3))
        #expect(checks.footerWarning == nil)
    }

    @Test func theStripSaysHowFarTheChecksHaveGot() {
        let checks = SessionProjectChecks(entries: [
            entry("tool", fresh), entry("cube", nil, checking: true),
            entry("ledger", nil, checking: true), entry("runbooks", nil)
        ])
        #expect(checks.status(checkable: 3) == .working("Checked 1 of 3 projects against origin"))

        let one = SessionProjectChecks(entries: [entry("tool", nil, checking: true)])
        #expect(one.status(checkable: 1) == .working("Checking this project against origin"))
    }

    @Test func nothingFlaggedReadsAsReady() {
        let checks = SessionProjectChecks(entries: [entry("tool", fresh), entry("runbooks", nil)])
        #expect(checks.flagged.isEmpty)
        #expect(checks.status(checkable: 1) == .clear("All 2 projects are ready to start."))
        #expect(SessionProjectChecks(entries: [entry("tool", fresh)]).status(checkable: 1)
                == .clear("This project is ready to start."))
    }

    @Test func theFooterRepeatsAFailedCheck() {
        let one = SessionProjectChecks(entries: [entry("cube", failed), entry("tool", behind)])
        #expect(one.footerWarning == "cube could not reach origin, so it starts from its last fetch.")
        let two = SessionProjectChecks(entries: [entry("cube", failed), entry("vault", failed)])
        #expect(two.footerWarning == "2 projects could not reach origin, so they start from their last fetch.")
        #expect(SessionProjectChecks(entries: [entry("tool", behind)]).footerWarning == nil)
    }

    @Test func aSecondJumpToTheSameCardRingsItAgain() {
        let id = UUID()
        let first = SessionProjectJump.to(id, after: nil)
        let second = SessionProjectJump.to(id, after: first)
        #expect(first != second)
        #expect(second.id == id)
    }
}
