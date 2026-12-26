import Foundation

// What a session is doing, as the one word and colour the whole app agrees on. Waiting is
// its own state rather than a kind of running: the turn is alive and will pick itself up,
// but nothing is being worked on, and a row that says RUNNING for an hour of that is the
// row that sends someone looking for a hang.
//
// A wait only reads as live while it can still end by itself. Once it has gone stale the
// task holding the turn open is never going to report, so the row joins the ones asking
// for someone rather than sitting on a green light for the rest of the day.
package enum SessionTone {
    case running, waiting, needsYou, idle

    // `queued` is a session waiting for its turn on a message board. It has no turn running,
    // but it will start one by itself, so it reads as waiting and not as finished.
    package init(busy: Bool, needsInput: Bool = false, finished: Bool = false,
         waiting: Bool = false, waitIsStale: Bool = false, queued: Bool = false) {
        if needsInput {
            self = .needsYou
        } else if queued, !busy {
            self = .waiting
        } else if finished || (waiting && waitIsStale) {
            self = .needsYou
        } else if waiting {
            self = .waiting
        } else if busy {
            self = .running
        } else {
            self = .idle
        }
    }

    package var word: String {
        switch self {
        case .running: "RUNNING"
        case .waiting: "WAITING"
        case .needsYou: "NEEDS YOU"
        case .idle: "IDLE"
        }
    }
}
