import Foundation
import StationCore

// The changes between the coordinator and the owning checkout. A worker's
// recorded merge is a separate step, and need not have the same totals.
@MainActor @Observable
final class SwarmReview {
    struct Request: Equatable {
        let pairs: [SwarmGit.Pair]
        let saved: [SwarmGit.ReviewRange]?
        let delivered: Bool
        let busy: Bool
        let refresh: Int
    }

    struct Project: Identifiable {
        let range: SwarmGit.ReviewRange
        let files: [GitChange]
        let note: String?
        var id: String { range.root }
    }

    private(set) var projects: [Project] = []
    private(set) var loading = true
    private(set) var readFailure: String?
    var refresh = 0
    var deliveryFailure: String?

    var commits: Int { projects.reduce(0) { $0 + $1.range.commits } }
    var files: [GitChange] { projects.flatMap(\.files) }
    var destination: String {
        projects.map {
            projects.count == 1 ? $0.range.destination : "\($0.range.project) (\($0.range.destination))"
        }.joined(separator: ", ")
    }

    func load(_ request: Request) async {
        loading = true
        do {
            var ranges = request.saved ?? []
            if request.saved == nil {
                for pair in request.pairs {
                    if let range = try await SwarmGit.reviewRange(pair, delivered: request.delivered) {
                        ranges.append(range)
                    }
                    guard !Task.isCancelled else { return }
                }
            }
            var result: [Project] = []
            for range in ranges {
                let changes = await GitInspector.commitFiles(range.tip, parent: range.base, root: range.root)
                guard !Task.isCancelled else { return }
                result.append(Project(range: range, files: changes.files, note: changes.note))
            }
            projects = result
            readFailure = nil
        } catch {
            guard !Task.isCancelled else { return }
            readFailure = error.localizedDescription
        }
        loading = false
    }

    func blocker(for swarm: Swarm, in store: SwarmStore) -> String? {
        if swarm.handedBackAt != nil { return "Handed back" }
        if store.handingBack.contains(swarm.id) { return "Handing back…" }
        if store.hosted(by: swarm.owner).contains(where: { store.handingBack.contains($0.id) }) {
            return "Wait for the other handover to finish."
        }
        if store.isAtWork(swarm) { return "Wait for the swarm to finish its turn." }
        if store.hands.isBusy(swarm.owner) { return "Wait for the session to finish its turn." }
        if loading { return "Checking the destination…" }
        if readFailure != nil { return "Check the destination before handing back." }
        if projects.isEmpty && swarm.report == nil { return "There is no code or report to hand back." }
        return nil
    }

    func impact(of swarm: Swarm) -> String {
        if swarm.handedBackAt != nil {
            let receipt = projects.isEmpty ? "Handed back to the session." : "Merged into \(destination)."
            return receipt + " The board stays available until you end the swarm."
        }
        if readFailure != nil { return "Could not check the destination." }
        if loading { return "Checking the destination…" }
        if projects.isEmpty {
            return swarm.report == nil ? "There is no code or report to hand back."
                : "Handing back sends the report to chat. There are no commits to merge."
        }
        let action = swarm.report == nil ? " The session receives only the diff." : " The report goes to chat."
        let includesMerge = projects.contains { $0.range.singleCommit != nil && $0.range.commits > 1 }
        let detail = includesMerge ? ", including the swarm merge," : ""
        return "Handing back merges \(counted(commits, "commit"))\(detail) into \(destination)." + action
    }
}

extension Swarm {
    func verdict(from name: String) -> Post? {
        posts.last { $0.from == name && ($0.kind == .signOff || $0.kind == .problem) }
    }
}
