import Foundation
import StationCore

// A workspace made for a short job can remove itself once it has sat with no session for
// the days chosen when it was made. Removing it only removes the grouping: it holds no
// session by then, and its projects and their files stay. It follows the old session
// sweep's promise of a full warning hour, so nothing goes without a countdown first.
// It is its own rule rather than part of old session cleanup: the person turned it on
// for this workspace, so the old session setting does not switch it off.
@MainActor
enum EmptyWorkspaceSweep {
    static let monitorInterval: Duration = .seconds(1)
    static let defaultDays = 7

    // What the sidebar counts down to, and which workspaces go when it ends.
    struct Removal: Equatable {
        let at: Date
        let workspaces: [UUID]

        func goes(_ id: UUID) -> Bool { workspaces.contains(id) }
    }

    // When a workspace has sat empty long enough to be removed, or nil while it is kept:
    // removal is off, it holds a session, or nothing says when it went empty.
    nonisolated static func turnsOldAt(_ workspace: ProjectWorkspace,
                                       holdsSessions: Bool) -> Date? {
        guard let days = workspace.removeWhenEmptyAfterDays, !holdsSessions,
              let since = workspace.emptySince else { return nil }
        return since.addingTimeInterval(Double(OldSessions.resolvedDays(days)) * 86_400)
    }

    nonisolated static func due(_ workspaces: [ProjectWorkspace], now: Date,
                                holdsSessions: (UUID) -> Bool) -> [UUID] {
        workspaces.compactMap { workspace in
            guard let at = turnsOldAt(workspace, holdsSessions: holdsSessions(workspace.id)),
                  at <= now else { return nil }
            return workspace.id
        }
    }

    // One cohort waits at a time, as with old sessions. A workspace that turns old during
    // the hour waits for the next one, so the number on the strip only ever falls.
    struct Buffer {
        private(set) var removal: Removal?

        // Hands back the workspaces whose hour has ended. A workspace that gets a session
        // or is kept for good during the hour drops out of the cohort.
        mutating func step(due: [UUID], now: Date) -> [UUID] {
            if let armed = removal {
                let still = armed.workspaces.filter(due.contains)
                guard !still.isEmpty else {
                    removal = nil
                    return []
                }
                guard now >= armed.at else {
                    if still != armed.workspaces { removal = Removal(at: armed.at, workspaces: still) }
                    return []
                }
                removal = nil
                return still
            }
            if !due.isEmpty {
                removal = Removal(at: now.addingTimeInterval(OldSessionSweep.gracePeriod),
                                  workspaces: due)
            }
            return []
        }
    }

    // One pass: settles the cohort and removes what its hour has run out on. Each one is
    // checked again right before it goes, so a session started a moment ago keeps it.
    @discardableResult
    static func run(store: ProjectStore, buffer: inout Buffer,
                    now: Date = Date()) -> [ProjectWorkspace] {
        let due = due(store.workspaces, now: now,
                      holdsSessions: { store.holdsSessions(workspace: $0) })
        var removed: [ProjectWorkspace] = []
        for id in buffer.step(due: due, now: now) {
            guard let workspace = store.workspace(id),
                  turnsOldAt(workspace, holdsSessions: store.holdsSessions(workspace: id))
                      .map({ $0 <= now }) == true else { continue }
            store.removeWorkspace(id)
            removed.append(workspace)
            SessionLog.note("empty workspace removed days=\(workspace.removeWhenEmptyAfterDays ?? 0)")
        }
        return removed
    }

    // "Removed Fix flaky login tests. Its 3 projects stay."
    nonisolated static func removedNote(_ removed: [ProjectWorkspace]) -> String {
        guard removed.count == 1, let workspace = removed.first else {
            return "Removed \(counted(removed.count, "empty workspace")). Their projects stay."
        }
        return "Removed \(workspace.name). \(projectsStay(workspace.projectIDs.count))"
    }

    nonisolated static func projectsStay(_ count: Int) -> String {
        // A workspace can hold nothing, and then there is nothing to promise.
        guard count > 0 else { return "It holds no projects." }
        return "Its \(counted(count, "project")) \(count == 1 ? "stays" : "stay")."
    }

    // What the sidebar says about a workspace that will remove itself.
    struct LifeLine: Equatable {
        // The whole line in words, which is also what VoiceOver reads.
        let text: String
        // The time left on its own, such as "3 days". Nil while sessions keep the workspace.
        let timeLeft: String?
        // The line as two parts, for a place with room to set them apart: what happens
        // ("Goes in 3 days"), and the sentence that says why. Nil when there is no more to say.
        let when: String
        let why: String?
        // The sentence for the row's hint, which has room to explain the rule.
        let hint: String
        // How much of the wait is left, from 1 down to 0. The final hour is counted on
        // its own, so its last minutes stay readable on the tile's ring.
        let share: Double
        let isFinalHour: Bool
    }

    // The ring keeps a sliver lit to the end, so a workspace about to go never looks
    // like one with no clock.
    private nonisolated static let leastShare = 0.03

    nonisolated static func lifeLine(for workspace: ProjectWorkspace, holdsSessions: Bool,
                                     removalAt: Date?, now: Date = Date()) -> LifeLine? {
        guard let days = workspace.removeWhenEmptyAfterDays.map(OldSessions.resolvedDays) else {
            return nil
        }
        let stay = projectsStay(workspace.projectIDs.count)
        if holdsSessions {
            return LifeLine(
                text: "Kept while it has sessions", timeLeft: nil,
                when: "Kept while it has sessions",
                why: "The \(counted(days, "day")) start when its last session goes.",
                hint: "Removes itself after \(counted(days, "day")) with no session. Kept while it has sessions.",
                share: 1, isFinalHour: false)
        }
        if let removalAt {
            let left = removalAt.timeIntervalSince(now)
            let minutes = max(1, Int(ceil(left / 60)))
            return LifeLine(text: "Goes in \(minutes) min", timeLeft: "\(minutes) min",
                            when: "Goes in \(minutes) min", why: nil,
                            hint: "Goes in \(minutes) min. \(stay)",
                            share: min(1, max(leastShare, left / OldSessionSweep.gracePeriod)),
                            isFinalHour: true)
        }
        guard let turnsOld = turnsOldAt(workspace, holdsSessions: false) else { return nil }
        let left = turnsOld.timeIntervalSince(now)
        let timeLeft = if left <= 0 {
            "within the hour"
        } else if left < 86_400 {
            counted(Int(ceil(left / 3_600)), "hour")
        } else {
            counted(Int(ceil(left / 86_400)), "day")
        }
        let when = left <= 0 ? "Goes within the hour" : "Goes in \(timeLeft)"
        let quietDays = workspace.emptySince.map { Int(max(0, now.timeIntervalSince($0)) / 86_400) } ?? 0
        let why = quietDays > 0
            ? " · no session for \(counted(quietDays, "day"))"
            : " if no session starts"
        return LifeLine(text: when + why, timeLeft: timeLeft,
                        when: when,
                        why: quietDays > 0 ? "No session for \(counted(quietDays, "day"))."
                                           : "If no session starts.",
                        hint: "\(when) if no session starts. \(stay)",
                        share: min(1, max(leastShare, left / (Double(days) * 86_400))),
                        isFinalHour: false)
    }
}
