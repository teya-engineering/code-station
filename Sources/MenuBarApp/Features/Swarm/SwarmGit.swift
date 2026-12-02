import Foundation

// What a swarm asks of git: whether a worker still holds work the coordinator does not
// have, and bringing a worker's branch into the coordinator's checkout. Each worker works
// on a branch of its own in a worktree of its own, so its work only reaches the rest of
// the swarm when the coordinator merges that branch.
enum SwarmGit {
    // A worker's checkout of one repository, beside the coordinator's checkout of the
    // same repository.
    struct Pair: Sendable, Equatable {
        var projectName: String
        var worktree: String
        var branch: String
        var into: String
    }

    // What would be lost if the worker's worktree went now: changes it never committed,
    // and commits on its branch the coordinator's checkout does not have. Nil when there
    // is nothing.
    static func unlanded(_ pair: Pair) async -> String? {
        guard let tool = Git.tool() else { return Git.notFoundMessage }
        return await Git.offMain {
            var problems: [String] = []
            // A check that fails counts as work that may be lost, never as nothing to lose.
            let status = Git.run(tool, ["-C", pair.worktree, "status", "--porcelain"])
            if !status.ok {
                problems.append("its uncommitted changes could not be checked (\(Self.reason(status)))")
            } else if !status.trimmedText.isEmpty {
                let count = status.trimmedText.split(separator: "\n").count
                problems.append("\(count) uncommitted change\(count == 1 ? "" : "s")")
            }
            let ahead = Git.run(tool, ["-C", pair.into, "rev-list", "--count", "HEAD..\(pair.branch)"])
            if !ahead.ok {
                problems.append("its unmerged commits could not be checked (\(Self.reason(ahead)))")
            } else if let count = Int(ahead.trimmedText), count > 0 {
                problems.append("\(count) commit\(count == 1 ? "" : "s") not merged into \(pair.into)")
            }
            guard !problems.isEmpty else { return nil }
            return "\(pair.projectName): " + problems.joined(separator: " and ")
        }
    }

    // Merges the worker's branch into the coordinator's checkout. Uncommitted work in the
    // worker's worktree is not on the branch, so the merge is refused until the worker
    // commits it. Uncommitted changes in the coordinator's checkout refuse it too, since
    // undoing a merge that conflicts cannot always bring those changes back. A merge that
    // conflicts is undone, and the conflicting files are named so the coordinator can say
    // who should fix them.
    static func merge(_ pair: Pair) async -> Result<String, Swarm.Failure> {
        guard let tool = Git.tool() else { return .failure(Swarm.Failure(Git.notFoundMessage)) }
        return await Git.offMain {
            let status = Git.run(tool, ["-C", pair.worktree, "status", "--porcelain"])
            guard status.ok else {
                return .failure(Swarm.Failure(
                    "\(pair.projectName): could not check \(pair.worktree) for uncommitted changes (\(Self.reason(status)))."))
            }
            guard status.trimmedText.isEmpty else {
                return .failure(Swarm.Failure(
                    "\(pair.projectName): the worker has uncommitted changes in \(pair.worktree). Ask it to commit them first."))
            }
            // Untracked files are left out: git refuses on its own to overwrite one, and
            // undoing a merge leaves them alone.
            let own = Git.run(tool, ["-C", pair.into, "status", "--porcelain", "--untracked-files=no"])
            guard own.ok else {
                return .failure(Swarm.Failure(
                    "\(pair.projectName): could not check \(pair.into) for uncommitted changes (\(Self.reason(own)))."))
            }
            guard own.trimmedText.isEmpty else {
                return .failure(Swarm.Failure(
                    "\(pair.projectName): your checkout \(pair.into) has uncommitted changes. Commit or stash them, then merge again."))
            }
            let ahead = Git.run(tool, ["-C", pair.into, "rev-list", "--count", "HEAD..\(pair.branch)"])
            if ahead.ok, ahead.trimmedText == "0" {
                return .success("\(pair.projectName): nothing to merge from \(pair.branch).")
            }
            let merged = Git.run(tool, ["-C", pair.into, "merge", "--no-ff", "--no-edit", pair.branch])
            guard merged.ok else {
                let conflicts = Git.run(tool, ["-C", pair.into, "diff", "--name-only", "--diff-filter=U"])
                    .trimmedText.split(separator: "\n").map(String.init)
                let aborted = Git.run(tool, ["-C", pair.into, "merge", "--abort"])
                let detail = conflicts.isEmpty
                    ? Self.reason(merged)
                    : "conflicts in " + conflicts.joined(separator: ", ")
                let after = aborted.ok
                    ? "The merge was undone and \(pair.into) is as it was."
                    : "Undoing the merge failed too (\(Self.reason(aborted))), so \(pair.into) may still be mid-merge."
                return .failure(Swarm.Failure(
                    "\(pair.projectName): merging \(pair.branch) failed (\(detail)). \(after)"))
            }
            let head = Git.run(tool, ["-C", pair.into, "rev-parse", "--short", "HEAD"]).trimmedText
            return .success("\(pair.projectName): merged \(pair.branch) into \(pair.into) at \(head).")
        }
    }

    private static func reason(_ result: Git.Output) -> String {
        result.errorText.trimmed.isEmpty ? result.trimmedText : result.errorText.trimmed
    }
}
