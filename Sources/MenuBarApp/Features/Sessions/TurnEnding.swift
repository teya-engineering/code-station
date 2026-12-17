import Foundation

// How the last turn ended. Kept by the runner, since a turn's start is not written down
// anywhere else.
struct TurnEnding: Equatable, Sendable {
    enum Outcome: Equatable, Sendable {
        case finished
        // The user asked it to stop.
        case stopped
        case failed
    }

    let started: Date
    let ended: Date
    let outcome: Outcome
    // The commit each working directory had checked out when the turn began, so the
    // turn's own commits can be told apart from the ones before it.
    var startHeads: [String: String] = [:]

    var duration: TimeInterval { max(0, ended.timeIntervalSince(started)) }

    // A seal meeting an ending this recent is seeing it happen, so it stamps itself in.
    // Anything older is being read back and is simply there.
    func isFresh(now: Date = Date()) -> Bool {
        (0..<2).contains(now.timeIntervalSince(ended))
    }
}
