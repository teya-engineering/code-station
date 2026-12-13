import Foundation

// Readings of the board are evidence, not a second source of truth for the mission.
struct SwarmOverview {
    let swarm: Swarm

    var workers: [Swarm.Member] { swarm.team.filter { $0.role == .worker } }
    var verifiers: [Swarm.Member] { swarm.team.filter { $0.role == .verifier } }

    func brief(for member: Swarm.Member) -> String? {
        swarm.posts.first { $0.kind == .brief && $0.to.contains(member.name)
            && $0.from == swarm.coordinator?.name }?.text
    }

    func latest(from name: String) -> Swarm.Post? { swarm.posts.last { $0.from == name } }

    // A later verifier problem supersedes its sign-off. Free-form prose cannot prove
    // which commits were checked, so the UI reports the record without granting a merge.
    var verification: String {
        guard !verifiers.isEmpty else { return "No verifier assigned" }
        let names = Set(verifiers.map(\.name))
        let verdict = swarm.posts.last { names.contains($0.from) && ($0.kind == .signOff || $0.kind == .problem) }
        switch verdict?.kind {
        case .signOff: return "Sign-off posted"
        case .problem: return "Problems reported"
        default: return "Awaiting sign-off"
        }
    }

    var assignments: String {
        guard !workers.isEmpty else { return "Forming the team" }
        let briefed = workers.count { brief(for: $0) != nil }
        return "\(briefed) of \(workers.count) briefed"
    }

    var merges: String {
        let merged = workers.count { $0.merged != nil }
        return merged == 0 ? "Coordinator merges" : "\(merged) of \(workers.count) merged"
    }
}

struct SwarmWorktreeChanges: Identifiable, Equatable {
    let member: String
    let pair: SwarmGit.Pair
    var snapshot: GitSnapshot

    var id: String { pair.worktree }
    var failure: String? {
        switch snapshot.state {
        case .ready: nil
        case .failed(let message): message
        case .missingFolder: "This worktree is no longer available."
        case .gitMissing: Git.notFoundMessage
        case .notARepo: "This folder is no longer a Git repository."
        }
    }
}

extension SwarmStore {
    func changes(in swarmID: UUID) async -> [SwarmWorktreeChanges] {
        guard let swarm = swarm(swarmID),
              let coordinator = swarm.coordinator.flatMap({ store.session($0.sessionID) }) else { return [] }
        var result: [SwarmWorktreeChanges] = []
        for member in swarm.team where member.role == .worker && !member.removed {
            guard let session = store.session(member.sessionID) else { continue }
            for pair in pairs(worker: session, coordinator: coordinator) {
                guard !Task.isCancelled else { return result }
                let snapshot = await SwarmGit.changes(pair)
                result.append(SwarmWorktreeChanges(member: member.name, pair: pair, snapshot: snapshot))
            }
        }
        return result
    }
}
