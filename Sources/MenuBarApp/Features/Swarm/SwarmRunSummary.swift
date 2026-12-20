import SwiftUI
import StationCore

// How one swarm is doing, read once so its stop on the rail, its line on the sidebar card
// and its marker in the chat never disagree about it.
struct SwarmRunSummary: Identifiable, Equatable {
    enum Status: Equatable {
        // A member waits on the person. It outranks every other state, since a run
        // that is stopped or finished can still hold a question nobody has answered.
        case asking(member: String, others: Int)
        case finished
        case mergesHeld
        case stopped
        case working(Int)
        case waiting
    }

    let id: UUID
    let title: String
    let status: Status
    let posts: Int
    private let pending: Bool
    // The result is on its way to the session, or already there.
    private let sending: Bool
    private let handedBack: Bool
    // How many members had their work merged, which a finished run says.
    let merged: Int

    init(_ swarm: Swarm, state: (Swarm.Member) -> Swarm.MemberState, question: (UUID) -> PermissionRequest?,
         sending: Bool = false) {
        id = swarm.id
        title = swarm.label
        posts = swarm.posts.count
        pending = swarm.host != nil && swarm.canHandBack && swarm.handedBackAt == nil
        self.sending = sending
        handedBack = swarm.host != nil && swarm.handedBackAt != nil
        merged = swarm.team.count { $0.merged != nil }
        let asking = swarm.live.filter { question($0.sessionID) != nil }
        let working = swarm.live.count { state($0) == .active && question($0.sessionID) == nil }
        status = if let first = asking.first { .asking(member: first.name, others: asking.count - 1) }
            else if swarm.isFinished || (swarm.host != nil && swarm.canHandBack) { .finished }
            else if swarm.mergesHeld == true { .mergesHeld }
            else if swarm.coordinator?.stoppedAt != nil { .stopped }
            else if working > 0 { .working(working) }
            else { .waiting }
    }

    // The run in a tone and a few words, the same on its stop, its sidebar line, its
    // marker in the chat and the band of its room. The longer form adds what a finished
    // run merged. A result that waits to be handed back waits on the person.
    func standing(long: Bool = false) -> SwarmStanding {
        switch status {
        case .asking(_, let others):
            return SwarmStanding(words: "\(others + 1) \(others == 0 ? "needs" : "need") you", tone: .needsYou)
        case .finished:
            if pending {
                return sending ? SwarmStanding(words: "Handing back", tone: .working)
                    : SwarmStanding(words: "Ready to hand back", tone: .needsYou)
            }
            let word = handedBack ? "Handed back" : "Finished"
            return SwarmStanding(words: long && merged > 0 ? "\(word), \(merged) merged" : word, tone: .finished)
        case .mergesHeld: return SwarmStanding(words: "Merges on hold", tone: .needsYou)
        case .stopped: return SwarmStanding(words: "Stopped", tone: .quiet)
        case .working(let count): return SwarmStanding(words: "\(count) working", tone: .working)
        case .waiting: return SwarmStanding(words: "Standing by", tone: .quiet)
        }
    }

    var needsYou: Bool {
        if case .asking = status { true } else { pending && !sending }
    }

    var line: String {
        switch status {
        case .asking(let member, let others):
            others > 0 ? "@\(member) and \(counted(others, "other")) wait for you" : "@\(member) is waiting for you"
        case .finished: "Finished. The board is kept."
        case .mergesHeld: "Merges on hold until you resume"
        case .stopped: "Stopped"
        case .working(let count): "\(count) working, \(counted(posts, "post"))"
        case .waiting: "Waiting, \(counted(posts, "post"))"
        }
    }

    var icon: String {
        switch status {
        case .asking: "hand.raised.fill"
        case .finished: "flag.fill"
        case .mergesHeld, .stopped: "pause.fill"
        case .working, .waiting: "point.3.connected.trianglepath.dotted"
        }
    }

    var tint: Color {
        switch status {
        case .asking, .mergesHeld: Theme.attention
        case .working: Theme.accent
        case .finished, .stopped, .waiting: Theme.dotOff
        }
    }
}
