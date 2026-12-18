import Foundation
import StationCore

// The board as a branch graph. Each member is a lane, each line of the board is a row,
// and time runs down the page. The coordinator's lane is the trunk. A worker's lane
// forks from the trunk where it joined, bends back into it where it was merged, runs on
// dotted until it stands down, and ends there.
//
// Every row says what its own stretch of each lane looks like, so the graph is drawn row
// by row and grows with a row that opens, with nothing measured.
struct Loom: Equatable {
    enum Line: Equatable { case solid, dotted }

    // One lane's stretch of one row. The row's mark sits at a fixed height, and the lane
    // is described above and below it.
    struct Lane: Equatable {
        var index: Int
        var above: Line?
        var below: Line?
        // Bends out of the trunk to its own place, or from there back into the trunk.
        var forks = false
        var merges = false
        // Stops at the mark for good.
        var ends = false
        // How many rows the lane has run since it started. Only said where the board
        // closes, to size what is drawn back up the lane from there.
        var since = 0
    }

    enum Content: Equatable {
        case post(Swarm.Post)
        case event(Swarm.Event)
        // What closes the board: the present moment while the team works, and the
        // receipt once it is done.
        case now
        case receipt
    }

    struct Row: Identifiable, Equatable {
        var id: String
        var content: Content
        var lanes: [Lane]
        // A post's thread: the lane it starts on, the lanes it stops at, and the lanes
        // it passes under on the way.
        var from: Int?
        var to: [Int] = []
        var crossed: [Int] = []
        // The lane an event is about.
        var lane: Int?
    }

    // What is lit while the person points at a row or has picked a member. Everything
    // else is dimmed.
    struct Focus: Equatable {
        var rows: Set<String>
        var lanes: Set<Int>
    }

    static let nowID = "now"
    static let receiptID = "receipt"

    // The members in lane order, the coordinator first, then the team as it joined.
    let names: [String]
    let rows: [Row]

    init(_ swarm: Swarm) {
        let members = swarm.members.filter { $0.role == .coordinator } + swarm.team
        let names = members.map(\.name)
        let feed = swarm.feed
        func place(_ kind: Swarm.Event.Kind, _ name: String) -> Int? {
            feed.firstIndex { item in
                if case .event(let event) = item { event.kind == kind && event.member == name } else { false }
            }
        }
        // Where each lane starts, bends back and ends, as places in the feed. A lane with
        // no end runs to the row that closes the board.
        let spans = members.enumerated().map { index, member -> Span in
            guard index > 0, let joined = place(.joined, member.name) else { return Span() }
            let merged = place(.merged, member.name)
            // A member taken off a board that kept no time for it ends where it was last
            // heard of.
            let ended = place(.removed, member.name) ?? (member.removed ? max(joined, merged ?? joined) : nil)
            return Span(joined: joined, merged: merged, ended: ended)
        }

        var rows = feed.enumerated().map { place, item -> Row in
            let lanes = spans.enumerated().compactMap { $1.lane($0, at: place) }
            switch item {
            case .post(let post):
                let from = names.firstIndex(of: post.from)
                let to = post.to.compactMap { names.firstIndex(of: $0) }
                let reach = ([from].compactMap { $0 } + to)
                let span = (reach.min() ?? 0)...(reach.max() ?? 0)
                let crossed = lanes.map(\.index).filter { span.contains($0) && !reach.contains($0) }
                return Row(id: item.id, content: .post(post), lanes: lanes, from: from, to: to, crossed: crossed)
            case .event(let event):
                return Row(id: item.id, content: .event(event), lanes: lanes,
                           to: event.stopped.compactMap { names.firstIndex(of: $0) },
                           lane: names.firstIndex(of: event.member))
            }
        }
        let open = spans.enumerated().compactMap { index, span -> Lane? in
            guard index == 0 || (span.joined != nil && span.ended == nil) else { return nil }
            return Lane(index: index, above: span.merged == nil ? .solid : .dotted, ends: true,
                        since: span.joined.map { feed.count - $0 - 1 } ?? feed.count)
        }
        rows.append(swarm.isFinished
            ? Row(id: Self.receiptID, content: .receipt, lanes: open)
            : Row(id: Self.nowID, content: .now, lanes: open))
        self.names = names
        self.rows = rows
    }

    // The rows a member had a part in: its posts, the posts that reached it, and what
    // happened to it.
    func rows(with name: String) -> Set<String> {
        guard let lane = names.firstIndex(of: name) else { return [] }
        return Set(rows.filter { $0.from == lane || $0.to.contains(lane) || $0.lane == lane }.map(\.id))
    }

    // A row under the pointer lights its own thread and the lanes it touched. Otherwise a
    // picked member keeps its lane and its rows lit.
    func focus(hovered: String?, picked: String?) -> Focus? {
        if let row = rows.first(where: { $0.id == hovered }) {
            switch row.content {
            case .post:
                return Focus(rows: [row.id], lanes: Set([row.from].compactMap { $0 } + row.to))
            case .event:
                // What happens to a member is the coordinator's doing.
                return Focus(rows: [row.id], lanes: Set([row.lane ?? 0, 0] + row.to))
            case .now, .receipt:
                break
            }
        }
        guard let picked, let lane = names.firstIndex(of: picked) else { return nil }
        return Focus(rows: rows(with: picked), lanes: [lane])
    }

    private struct Span {
        var joined: Int?
        var merged: Int?
        var ended: Int?

        func lane(_ index: Int, at place: Int) -> Lane? {
            // The trunk runs the whole board.
            guard index > 0 else { return Lane(index: 0, above: .solid, below: .solid) }
            guard let joined, place >= joined, place <= ended ?? .max else { return nil }
            let isLast = place == ended
            if place == joined {
                return Lane(index: index, below: isLast ? nil : .solid, forks: true, ends: isLast)
            }
            if place == merged {
                return Lane(index: index, above: .solid, below: isLast ? nil : .dotted, merges: true)
            }
            let line: Line = merged.map { place > $0 } == true ? .dotted : .solid
            return Lane(index: index, above: line, below: isLast ? nil : line, ends: isLast)
        }
    }
}
