import Foundation
import Synchronization
import Testing
@testable import MenuBarApp
@testable import StationCore

// The app's reads never save the file times git learns, so a tree whose index went out
// of date would make every status and diff read all its files, for good. A slow status
// asks for one refresh that saves them.
struct GitIndexRefreshTests {

    @Test func leavesAFastStatusAlone() {
        let refresh = GitIndexRefresh()
        #expect(!refresh.claim("/repo", took: .milliseconds(20)))
    }

    // A very large repository is slow even with a fresh index, so it is not refreshed
    // after every status.
    @Test func refreshesASlowTreeOnlyOnceInAWhile() {
        let refresh = GitIndexRefresh()
        let start = ContinuousClock.now

        #expect(refresh.claim("/repo", took: .milliseconds(300), now: start))
        #expect(!refresh.claim("/repo", took: .milliseconds(300), now: start + .seconds(60)))
        #expect(refresh.claim("/repo", took: .milliseconds(300), now: start + GitIndexRefresh.cooldown))
    }

    @Test func keepsEachTreesWaitApart() {
        let refresh = GitIndexRefresh()
        let now = ContinuousClock.now

        #expect(refresh.claim("/one", took: .milliseconds(300), now: now))
        #expect(refresh.claim("/two", took: .milliseconds(300), now: now))
    }

    // diff-files compares only the saved times, so it names a file whose time moved even
    // though its content did not. That is the file every status would read again.
    @Test func savesTheTimesOfFilesThatDidNotChange() throws {
        let repo = try GitRepo()
        try touch(repo.url.appendingPathComponent("README.md"))
        #expect(try repo.git("diff-files", "--name-only") == "README.md")

        let tool = try #require(Git.tool())
        #expect(GitIndexRefresh.refresh(at: repo.url, tool: tool))

        #expect(try repo.git("diff-files", "--name-only") == "")
        #expect(try repo.git("status", "--porcelain") == "")
    }

    // The user's own git holds the lock while it works, and the refresh must never get in
    // its way or break its lock.
    @Test func givesWayToALockHeldByAnotherGit() throws {
        let repo = try GitRepo()
        try touch(repo.url.appendingPathComponent("README.md"))
        let lock = repo.url.appendingPathComponent(".git/index.lock")
        try Data().write(to: lock)

        let tool = try #require(Git.tool())
        #expect(!GitIndexRefresh.refresh(at: repo.url, tool: tool))

        #expect(FileManager.default.fileExists(atPath: lock.path))
        #expect(try repo.git("diff-files", "--name-only") == "README.md")
    }

    // A read replaced by a newer one should not hold the queue up for the newer read.
    @Test func skipsQueuedWorkWhoseTaskWasCancelled() async throws {
        let gate = DispatchSemaphore(value: 0)
        let started = Started()
        let blocker = Task {
            await Git.offMain(lane: .slow) {
                started.mark()
                gate.wait()
                return 0
            }
        }
        #expect(await waitUntil { started.value })
        let ran = Started()
        let reader = Task {
            await Git.offMain(lane: .slow, skipped: -1) {
                ran.mark()
                return 1
            }
        }
        reader.cancel()
        gate.signal()

        #expect(await reader.value == -1)
        #expect(!ran.value)
        _ = await blocker.value
    }

    // Work that no one opted out of still runs, cancelled or not, since its caller may
    // rely on the real answer.
    @Test func runsCancelledWorkWithoutASkippedAnswer() async {
        let reader = Task { await Git.offMain(lane: .slow) { 1 } }
        reader.cancel()
        #expect(await reader.value == 1)
    }

    private func touch(_ file: URL) throws {
        let later = Date().addingTimeInterval(5)
        try FileManager.default.setAttributes([.modificationDate: later], ofItemAtPath: file.path)
    }

    private final class Started: Sendable {
        private let flag = Atomic<Bool>(false)
        var value: Bool { flag.load(ordering: .relaxed) }
        func mark() { flag.store(true, ordering: .relaxed) }
    }
}
