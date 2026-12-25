import Foundation
import Synchronization

// Git's index keeps each file's size and modified time, so a status or a diff can tell a
// file is unchanged without reading it. When those go out of date, as they are right
// after a checkout, every status and diff reads the files again. The app's own reads
// never write the index (GIT_OPTIONAL_LOCKS=0), so nothing ever saves the fresh times,
// and a tree nobody runs git in by hand would stay slow for good.
//
// So a slow status asks for one refresh, which saves the fresh times. It runs on the
// background lane with the other git work that changes a checkout. Git only rewrites
// the index when a time actually changed, and the change it makes is the one a plain
// `git status` in a terminal makes.
package final class GitIndexRefresh: Sendable {
    package static let shared = GitIndexRefresh()

    // A status on a tree with a fresh index takes a few tens of milliseconds, even with
    // the time it takes to start git.
    package static let slowStatus: Duration = .milliseconds(100)
    // A very large repository is slow even with a fresh index, so a tree is only
    // refreshed again after a while. Each refresh there costs about one more status.
    package static let cooldown: Duration = .seconds(600)

    private let lastRefreshed = Mutex<[String: ContinuousClock.Instant]>([:])

    package init() {}

    // Whether a status that took this long should be followed by a refresh, and
    // counts the refresh as made if so.
    package func claim(_ path: String, took: Duration, now: ContinuousClock.Instant = .now) -> Bool {
        guard took >= Self.slowStatus else { return false }
        return lastRefreshed.withLock { last in
            if let previous = last[path], now - previous < Self.cooldown { return false }
            last[path] = now
            return true
        }
    }

    package func noteStatus(took: Duration, at url: URL, tool: Git.Tool) {
        guard claim(url.path, took: took) else { return }
        Task {
            await Git.offMain(lane: .background) { Self.refresh(at: url, tool: tool) }
        }
    }

    // Fails, without a word, when the user's own git holds the index lock. The next slow
    // status after the cooldown tries again.
    @discardableResult
    package static func refresh(at url: URL, tool: Git.Tool) -> Bool {
        Git.run(tool, ["update-index", "-q", "--refresh"], in: url).ok
    }
}
