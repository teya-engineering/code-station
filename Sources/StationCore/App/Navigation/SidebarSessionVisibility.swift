import Foundation

// How many sessions a project or workspace lists before See more. A fixed number always
// draws that many rows. Dynamic draws a few and adds any session that still has a claim
// on the user, so nothing running, asking or holding fresh changes hides under the fold.
package enum SidebarSessionLimit: Hashable, Sendable, RawRepresentable {
    case dynamic
    case fixed(Int)

    package static let fixedRange = 2...10
    package static let dynamicBase = 3
    // Uncommitted work stays in view this long after the session was last active. After
    // that it is treated as parked, and the card goes back under See more.
    package static let uncommittedWindow: TimeInterval = 2 * 60 * 60

    // Saved as a number, with zero for dynamic, so a number saved before dynamic existed
    // still reads as the same choice.
    package init(rawValue: Int) {
        self = rawValue == 0 ? .dynamic : .fixed(Self.clamped(rawValue))
    }

    package var rawValue: Int {
        switch self {
        case .dynamic: 0
        case .fixed(let count): count
        }
    }

    package static func clamped(_ count: Int) -> Int {
        min(max(count, fixedRange.lowerBound), fixedRange.upperBound)
    }

    package static var choices: [SidebarSessionLimit] {
        [.dynamic] + fixedRange.map(SidebarSessionLimit.fixed)
    }

    package var label: String {
        switch self {
        case .dynamic: "Dynamic"
        case .fixed(let count): "\(count)"
        }
    }

    // Whether a session that is not in the first few rows should still be drawn.
    package static func staysInView(active: Bool, uncommitted: Bool, lastActivity: Date,
                                    now: Date = .now) -> Bool {
        active || (uncommitted && now.timeIntervalSince(lastActivity) < uncommittedWindow)
    }
}

package struct SidebarSessionVisibility {

    package init() {
    }

    private var showingAll: Set<UUID> = []
    private var pinned: [UUID: UUID] = [:]

    // The newest few sessions of a container, plus the one opened from outside the rail
    // when it sits below the fold. Opening a session is not a reason to unfold the whole
    // list behind it, so the tail stays under see-more. The one from below the fold stands
    // in for the oldest card instead of being added after it, so a list always draws the
    // same number of rows and nothing under the pointer moves when the selection changes.
    // In dynamic mode the sessions that `staysInView` keeps are drawn too, in their place
    // in the list, and the stand-in only takes the place of a card nothing else keeps.
    package func visible<Session: Identifiable>(_ sessions: [Session],
                                                in containerID: UUID,
                                                limit: SidebarSessionLimit = .dynamic,
                                                selectedSessionID: UUID? = nil,
                                                staysInView: (Session) -> Bool = { _ in false }) -> [Session]
    where Session.ID == UUID {
        guard !showingAll.contains(containerID) else { return sessions }
        let headCount = switch limit {
        case .dynamic: SidebarSessionLimit.dynamicBase
        case .fixed(let count):
            SidebarSessionLimit.clamped(count)
        }
        let head = sessions.prefix(headCount)
        var shown = Set(head.map(\.id))
        var kept: Set<UUID> = []
        if limit == .dynamic {
            for session in sessions where staysInView(session) {
                shown.insert(session.id)
                kept.insert(session.id)
            }
        }
        if let pinnedID = selectedSessionID ?? pinned[containerID],
           !shown.contains(pinnedID),
           sessions.contains(where: { $0.id == pinnedID }) {
            if let oldest = head.last, !kept.contains(oldest.id) {
                shown.remove(oldest.id)
            }
            shown.insert(pinnedID)
        }
        return sessions.filter { shown.contains($0.id) }
    }

    package mutating func showAll(_ containerID: UUID) {
        showingAll.insert(containerID)
    }

    package mutating func pin(_ sessionID: UUID, in containerID: UUID) {
        pinned[containerID] = sessionID
    }

    package mutating func reset(_ containerID: UUID) {
        showingAll.remove(containerID)
        pinned[containerID] = nil
    }
}
