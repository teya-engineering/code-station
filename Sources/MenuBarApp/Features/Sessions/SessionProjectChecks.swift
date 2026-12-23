import Foundation
import StationCore

// Why a project needs a look before a session starts from it, in the same few words
// wherever it is said: on the strip's chip, on the card's badge and in the notice.
struct SessionProjectConcern: Equatable {
    let reason: String
    let tone: ConcernTone

    // A failed check comes first, since it makes everything else the report says older
    // than it looks. A stale branch outranks uncommitted work, since it asks for a
    // choice.
    init?(_ report: GitFreshness.Report?) {
        guard let report else { return nil }
        if report.fetchFailed {
            if report.fetchTimedOut {
                reason = "\(report.remoteTitle) did not answer"
            } else if report.fetchFailure != nil {
                reason = "\(report.remoteTitle) refused the fetch"
            } else {
                reason = "\(report.remoteTitle) could not be reached"
            }
            tone = .failed
        } else if report.isStale {
            if report.defaultBranchHasDiverged {
                reason = "Diverged from \(report.remote)"
            } else if report.behind > 0 {
                reason = "\(counted(report.behind, "commit")) behind"
            } else {
                reason = "Not on \(report.defaultBranch ?? "the default branch")"
            }
            tone = .choice
        } else if report.dirty {
            reason = "Uncommitted changes"
            tone = .choice
        } else {
            return nil
        }
    }
}

// The projects of a new session, split by whether each one needs a look. Both
// new-session sheets read it, so the strip, the list and the footer always agree.
struct SessionProjectChecks: Equatable {
    struct Entry: Identifiable, Equatable {
        let id: UUID
        let name: String
        let concern: SessionProjectConcern?
        // A retried fetch just got through. The project keeps its card for a moment, so
        // the notice is seen to leave for a reason.
        var reachedOrigin = false
        // The check against origin has not come back yet.
        var checking = false
    }

    let entries: [Entry]

    // Projects with something still to look at, failed checks first.
    var open: [Entry] {
        let concerned = entries.filter { $0.concern != nil }
        return concerned.filter { $0.concern?.tone == .failed }
            + concerned.filter { $0.concern?.tone != .failed }
    }

    // Projects shown as full cards: the open ones, and one whose retry just got through.
    var flagged: [Entry] {
        let shown = entries.filter { $0.concern != nil || $0.reachedOrigin }
        return shown.filter { $0.concern?.tone == .failed }
            + shown.filter { $0.concern?.tone != .failed }
    }

    var ready: [Entry] {
        entries.filter { $0.concern == nil && !$0.reachedOrigin }
    }

    var failed: [Entry] { entries.filter { $0.concern?.tone == .failed } }

    var isChecking: Bool { entries.contains(where: \.checking) }

    var chips: [ConcernStrip.Chip] {
        open.compactMap { entry in
            entry.concern.map {
                ConcernStrip.Chip(id: entry.id, name: entry.name, reason: $0.reason, tone: $0.tone)
            }
        }
    }

    // `checkable` is how many of the projects have an origin to be checked against.
    func status(checkable: Int) -> ConcernStrip.Status {
        if isChecking {
            let done = max(0, checkable - entries.filter(\.checking).count)
            return .working(entries.count == 1
                ? "Checking this project against origin"
                : "Checked \(done) of \(counted(checkable, "project")) against origin")
        }
        if open.isEmpty {
            return .clear(entries.count == 1
                ? "This project is ready to start."
                : "All \(entries.count) projects are ready to start.")
        }
        return .flagged(count: open.count, of: entries.count)
    }

    // The failed checks once more, as the last thing read before creating. A failed
    // check does not stop the session, so the footer says what it will start from.
    var footerWarning: String? {
        switch failed.count {
        case 0: nil
        case 1: "\(failed[0].name) could not reach origin, so it starts from its last fetch."
        default: "\(failed.count) projects could not reach origin, so they start from their last fetch."
        }
    }
}

// A link's jump to one project's card. The count goes up with every jump, so a second
// click on the same link rings the card again.
struct SessionProjectJump: Equatable {
    let id: UUID
    let count: Int

    static func to(_ id: UUID, after last: SessionProjectJump?) -> SessionProjectJump {
        SessionProjectJump(id: id, count: (last?.count ?? 0) + 1)
    }
}
