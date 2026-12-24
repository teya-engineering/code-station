import Foundation

// How the last turn ended. Kept by the runner, since a turn's start is not written down
// anywhere else.
package struct TurnEnding: Equatable, Sendable {
    package enum Outcome: Equatable, Sendable {
        case finished
        // The user asked it to stop.
        case stopped
        case failed
    }

    package let started: Date
    package let ended: Date
    package let outcome: Outcome
    // The commit each working directory had checked out when the turn began, so the
    // turn's own commits can be told apart from the ones before it.
    package var startHeads: [String: String] = [:]

    package var duration: TimeInterval { max(0, ended.timeIntervalSince(started)) }

    // A seal meeting an ending this recent is seeing it happen, so it stamps itself in.
    // Anything older is being read back and is simply there.
    package func isFresh(now: Date = Date()) -> Bool {
        Self.isFresh(ended, now: now)
    }

    // The same test for any moment a run came to rest at, such as a question being asked.
    package static func isFresh(_ moment: Date, now: Date = Date()) -> Bool {
        (0..<2).contains(now.timeIntervalSince(moment))
    }
}
