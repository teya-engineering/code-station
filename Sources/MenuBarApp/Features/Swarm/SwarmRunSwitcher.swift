import SwiftUI
import StationCore

// How one run in a project or workspace is doing, read the same way the chat's swarm
// seat reads it, so the switcher and the seat never disagree about a run.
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

    init(_ swarm: Swarm, state: (Swarm.Member) -> Swarm.MemberState, question: (UUID) -> PermissionRequest?) {
        id = swarm.id
        title = swarm.title
        posts = swarm.posts.count
        let asking = swarm.live.filter { question($0.sessionID) != nil }
        let working = swarm.live.count { state($0) == .active && question($0.sessionID) == nil }
        status = if let first = asking.first { .asking(member: first.name, others: asking.count - 1) }
            else if swarm.isFinished { .finished }
            else if swarm.mergesHeld == true { .mergesHeld }
            else if swarm.coordinator?.stoppedAt != nil { .stopped }
            else if working > 0 { .working(working) }
            else { .waiting }
    }

    var needsYou: Bool {
        if case .asking = status { true } else { false }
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

// The runs that share a project or workspace with the open one, for the menu on the
// board's title. The open run is listed too, so the person sees where they are.
struct SwarmRunSwitcher {
    let current: UUID
    let runs: [SwarmRunSummary]

    init(current: UUID, swarms: [Swarm], state: (Swarm.Member) -> Swarm.MemberState,
         question: (UUID) -> PermissionRequest?) {
        self.current = current
        runs = swarms.map { SwarmRunSummary($0, state: state, question: question) }
    }

    // Runs other than the open one that wait on the person. The title carries a mark
    // while there are any, so a question is not missed while another board is open.
    var othersAsking: [SwarmRunSummary] {
        runs.filter { $0.id != current && $0.needsYou }
    }

    var markLabel: String? {
        switch othersAsking.count {
        case 0: nil
        case 1: "Another swarm is waiting for you"
        case let count: "\(count) other swarms are waiting for you"
        }
    }

    func entries(select: @escaping (UUID) -> Void, new: @escaping () -> Void) -> [MenuEntry] {
        let rows: [MenuEntry] = runs.map { run in
            .item(run.title, icon: run.icon, iconTint: run.tint, checked: run.id == current,
                  subtitle: run.line) {
                guard run.id != current else { return }
                select(run.id)
            }
        }
        return [.heading("Swarms")] + rows + [.separator, .item("New swarm", icon: "plus", action: new)]
    }
}
