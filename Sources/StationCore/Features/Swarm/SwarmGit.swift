import Foundation

// What a swarm asks of git: whether a worker still holds work the coordinator does not
// have, and bringing a worker's branch into the coordinator's checkout. Each worker works
// on a branch of its own in a worktree of its own, so its work only reaches the rest of
// the swarm when the coordinator merges that branch.
package enum SwarmGit {
    // A worker's checkout of one repository, beside the coordinator's checkout of the
    // same repository.
    package struct Pair: Sendable, Equatable {
        package var projectName: String
        package var worktree: String
        package var branch: String
        package var into: String

        package init(projectName: String, worktree: String, branch: String, into: String) {
            self.projectName = projectName
            self.worktree = worktree
            self.branch = branch
            self.into = into
        }
    }

    // How far a worker's branch is ahead of the coordinator's checkout.
    package struct Progress: Sendable, Equatable {
        package var commits = 0
        package var added = 0
        package var removed = 0

        package init(commits: Int = 0, added: Int = 0, removed: Int = 0) {
            self.commits = commits
            self.added = added
            self.removed = removed
        }

        package static func + (one: Progress, other: Progress) -> Progress {
            Progress(commits: one.commits + other.commits, added: one.added + other.added,
                     removed: one.removed + other.removed)
        }
    }

    // Keep commit ids, not the patch. A review can then be reopened after either
    // checkout has moved, without keeping another copy of the project's files.
    package struct ReviewRange: Codable, Equatable, Sendable {
        package let project: String
        package let root: String
        package let destination: String
        package let base: String
        package let tip: String
        package let commits: Int
        package let singleCommit: String?
    }

    package static func reviewRange(_ pair: Pair, delivered: Bool = false) async throws -> ReviewRange? {
        guard let tool = Git.tool() else { throw GitFailure(message: Git.notFoundMessage) }
        return try await Git.offMain(lane: .interactive) { () -> Result<ReviewRange?, GitFailure> in
            let root = URL(fileURLWithPath: pair.into)
            func read(_ args: [String]) throws(GitFailure) -> String {
                try Git.check(tool, args, in: root).trimmedText
            }
            do {
                let tip = try read(["rev-parse", "--verify", pair.branch])
                var target = try read(["rev-parse", "--verify", "HEAD"])
                let branch = Git.currentBranch(tool, in: root)
                if delivered {
                    // Boards without saved revisions can still be read when the
                    // session's merge has the coordinator's tip as its second parent.
                    let parents = try read(["log", "--first-parent", "--merges", "--format=%P",
                                            "--ancestry-path", "\(tip)..\(target)"])
                    guard let match = parents.split(separator: "\n").first(where: { $0.hasSuffix(" " + tip) }),
                          let before = match.split(separator: " ").first else { return .success(nil) }
                    target = String(before)
                }
                let range = "\(target)..\(tip)"
                let count = try read(["rev-list", "--count", range])
                guard let commits = Int(count), commits > 0 else { return .success(nil) }
                if !delivered, Git.run(tool, ["rev-parse", "--quiet", "--verify", "MERGE_HEAD"], in: root).ok {
                    return .failure(GitFailure(message: "\(pair.projectName) has a merge in progress. Finish it before retrying."))
                }
                let base = try read(["merge-base", target, tip])
                // A worker merge adds a merge commit on top of the worker's commit.
                let changes = try read(["rev-list", "--no-merges", "-n", "2", range]).split(separator: "\n")
                return .success(ReviewRange(project: pair.projectName, root: pair.into,
                                            destination: branch.ok && !delivered ? branch.trimmedText : pair.into,
                                            base: base, tip: tip, commits: commits,
                                            singleCommit: changes.count == 1 ? String(changes[0]) : nil))
            } catch {
                return .failure(GitFailure(message: "\(pair.projectName): \(error.localizedDescription)"))
            }
        }.get()
    }

    // The commits on the worker's branch that the coordinator's checkout does not have,
    // and the lines they change. Nil when git could not say.
    package static func progress(_ pair: Pair) async -> Progress? {
        guard let tool = Git.tool() else { return nil }
        return await Git.offMain {
            let ahead = Git.run(tool, ["-C", pair.into, "rev-list", "--count", "HEAD..\(pair.branch)"])
            guard ahead.ok, let commits = Int(ahead.trimmedText) else { return nil }
            guard commits > 0 else { return Progress() }
            let stat = Git.run(tool, ["-C", pair.into, "diff", "--shortstat", "HEAD...\(pair.branch)"])
            guard stat.ok else { return Progress(commits: commits) }
            let size = Self.shortstat(stat.trimmedText)
            return Progress(commits: commits, added: size.added, removed: size.removed)
        }
    }

    // Reads "3 files changed, 64 insertions(+), 2 deletions(-)". Git leaves out a part
    // that is zero.
    package static func shortstat(_ text: String) -> (added: Int, removed: Int) {
        var added = 0
        var removed = 0
        for part in text.split(separator: ",") {
            guard let count = part.split(separator: " ").first.flatMap({ Int($0) }) else { continue }
            if part.contains("insertion") { added = count }
            if part.contains("deletion") { removed = count }
        }
        return (added, removed)
    }

    // What would be lost if the worker's worktree went now: changes it never committed,
    // and commits on its branch the coordinator's checkout does not have. Nil when there
    // is nothing.
    package static func unlanded(_ pair: Pair) async -> String? {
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

    // How many files in a checkout differ from its last commit, new files among them,
    // since a worktree forked from the branch gets none of them.
    package static func uncommitted(in root: String) async -> Result<Int, Swarm.Failure> {
        guard let tool = Git.tool() else { return .failure(Swarm.Failure(Git.notFoundMessage)) }
        return await Git.offMain {
            let status = Git.run(tool, ["-C", root, "status", "--porcelain"])
            guard status.ok else { return .failure(Swarm.Failure(Self.reason(status))) }
            return .success(status.trimmedText.split(separator: "\n").count)
        }
    }

    // Merges the worker's branch into the coordinator's checkout. Uncommitted work in the
    // worker's worktree is not on the branch, so the merge is refused until the worker
    // commits it. Uncommitted changes in the coordinator's checkout refuse it too, since
    // undoing a merge that conflicts cannot always bring those changes back. A merge that
    // conflicts is undone, and the conflicting files are named so the coordinator can say
    // who should fix them.
    package static func merge(_ pair: Pair) async -> Result<String, Swarm.Failure> {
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
