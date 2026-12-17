import Foundation
import Observation

@MainActor
@Observable
package final class SessionAttention {
    package init() {}
    package var finished: Set<UUID> = []
    package var markedUnread: Set<UUID> = []
    // Finished sessions whose news is a second opinion rather than a turn, so the notice
    // can say which. Only read alongside `finished`, so a stale entry says nothing.
    package var secondOpinionReady: Set<UUID> = []
    @ObservationIgnored package var applicationIsActive = true

    @discardableResult
    package func noteTurnEnded(_ sessionID: UUID, isVisible: Bool, isRemote: Bool) -> Bool {
        guard !isRemote, !(applicationIsActive && isVisible) else { return false }
        finished.insert(sessionID)
        return true
    }

    // Every view that reads the set redraws on any write to it, even one that changes
    // nothing, and opening a session clears its mark whether it had one or not.
    package func clearFinished(_ sessionID: UUID) {
        if finished.contains(sessionID) { finished.remove(sessionID) }
    }
}
