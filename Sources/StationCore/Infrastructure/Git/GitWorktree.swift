import Foundation

// Creates and removes the git worktrees a session can run in. Each worktree is an
// isolated checkout on its own branch, kept in the app's worktree directory, so several
// sessions of one project can edit files at the same time without racing each other.
package enum GitWorktree {
    package struct Created: Sendable {
        package let path: String
        package let branch: String

        package init(path: String, branch: String) {
            self.path = path
            self.branch = branch
        }
    }

    package typealias Failure = GitFailure

    package struct Orphaned: Identifiable, Sendable, Equatable {
        package let path: String
        package let branch: String?
        package let allocatedBytes: Int64

        package init(path: String, branch: String?, allocatedBytes: Int64) {
            self.path = path
            self.branch = branch
            self.allocatedBytes = allocatedBytes
        }

        package var id: String { path }
    }

    private static let folder = "worktrees"
    private static let cleanupCommandTimeout: TimeInterval = 30

    private static var storageDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".code-station", isDirectory: true)
    }

    // Reading where the checkouts go does not create the folder, so the new session sheet
    // can show the path it would use without leaving anything behind if it is cancelled.
    package static var baseDirectory: URL {
        storageDirectory.appendingPathComponent(folder, isDirectory: true)
    }

    // Session records hold their exact checkout paths and can outlive the root used for new
    // sessions. Every supported root stays owned so those sessions can be restored and
    // cleaned up without moving a live worktree underneath an agent or terminal.
    package static var legacyBaseDirectory: URL {
        AppPaths.support.appendingPathComponent(folder, isDirectory: true)
    }

    private static var ownedBaseDirectories: [URL] { [baseDirectory, legacyBaseDirectory] }

    package static func owns(_ path: String) -> Bool {
        ownedBaseDirectory(containing: path) != nil
    }

    // What adding a worktree for this session would produce. The sheet that offers the
    // choice shows this, so it has to be the same answer `add` acts on rather than a
    // description of it.
    //
    // The project name keeps folders recognisable when browsing the worktrees directory by hand.
    package static func plan(projectName: String, sessionID: UUID, branch: String? = nil) -> Created {
        let suffix = String(sessionID.uuidString.prefix(8)).lowercased()
        let name = safeName(projectName)

        return Created(path: baseDirectory.appendingPathComponent("\(name)-\(suffix)").path,
                       branch: branch ?? "code-station/\(suffix)")
    }

    // Workspace checkouts share a session folder. The project id suffix prevents two
    // repositories with the same display name from choosing the same path.
    package static func plan(projectName: String, projectID: UUID, sessionID: UUID,
                     branch: String? = nil) -> Created {
        let sessionSuffix = String(sessionID.uuidString.prefix(8)).lowercased()
        let projectSuffix = String(projectID.uuidString.prefix(8)).lowercased()
        let folder = baseDirectory.appendingPathComponent(sessionSuffix, isDirectory: true)

        return Created(path: folder.appendingPathComponent("\(safeName(projectName))-\(projectSuffix)").path,
                       branch: branch ?? "code-station/\(sessionSuffix)")
    }

    private static func safeName(_ projectName: String) -> String {
        String(projectName.map { $0.isLetter || $0.isNumber ? $0 : "-" })
    }

    // `base` is the ref the worktree's branch forks from; without one it forks from
    // whatever the project folder has checked out. Naming a ref is what lets a session
    // start from the remote tip while the user's own checkout stays as it is.
    package static func add(projectPath: String, projectName: String, sessionID: UUID,
                    from base: String? = nil, branch: String? = nil) async -> Result<Created, Failure> {
        await add(projectPath: projectPath,
                  planned: plan(projectName: projectName, sessionID: sessionID, branch: branch),
                  from: base)
    }

    package static func add(projectPath: String, projectName: String, projectID: UUID,
                    sessionID: UUID, from base: String? = nil,
                    branch: String? = nil) async -> Result<Created, Failure> {
        await add(projectPath: projectPath,
                  planned: plan(projectName: projectName, projectID: projectID,
                                sessionID: sessionID, branch: branch),
                  from: base)
    }

    // Git is the source of truth for which checkouts belong to a repository. Limiting
    // the result to the app's worktree folder prevents a checkout made by the user from
    // ever appearing as app cleanup, even when no session knows about it.
    package static func orphaned(projectPath: String, excluding activePaths: Set<String>) async
        -> [Orphaned] {
        guard let tool = Git.tool() else { return [] }
        let active = Set(activePaths.map {
            URL(fileURLWithPath: $0).standardizedFileURL.path
        })

        return await Git.offMain(lane: .slow) {
            let output = Git.run(
                tool, ["-C", projectPath, "worktree", "list", "--porcelain", "-z"])
            guard output.ok else { return [] }

            return parseWorktreeList(output.text).compactMap { checkout in
                let path = URL(fileURLWithPath: checkout.path).standardizedFileURL.path
                guard owns(path), !active.contains(path),
                      FileManager.default.fileExists(atPath: path) else { return nil }
                return Orphaned(path: path,
                                branch: checkout.branch,
                                allocatedBytes: allocatedSize(of: path))
            }
            .sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        }
    }

    package static func parseWorktreeList(_ output: String) -> [(path: String, branch: String?)] {
        var worktrees: [(path: String, branch: String?)] = []
        var path: String?
        var branch: String?

        func finish() {
            guard let path else { return }
            worktrees.append((path, branch))
        }

        for field in output.components(separatedBy: "\0") {
            if field.isEmpty {
                finish()
                path = nil
                branch = nil
            } else if field.hasPrefix("worktree ") {
                if path != nil { finish() }
                path = String(field.dropFirst("worktree ".count))
                branch = nil
            } else if field.hasPrefix("branch refs/heads/") {
                branch = String(field.dropFirst("branch refs/heads/".count))
            }
        }
        if path != nil { finish() }
        return worktrees
    }

    private static func allocatedSize(of path: String) -> Int64 {
        let keys: [URLResourceKey] = [
            .isRegularFileKey, .fileAllocatedSizeKey, .totalFileAllocatedSizeKey
        ]
        guard let files = FileManager.default.enumerator(
            at: URL(fileURLWithPath: path),
            includingPropertiesForKeys: keys,
            options: []
        ) else { return 0 }

        var bytes: Int64 = 0
        for case let file as URL in files {
            guard let values = try? file.resourceValues(forKeys: Set(keys)),
                  values.isRegularFile == true else { continue }
            bytes += Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
        }
        return bytes
    }

    private static func add(projectPath: String, planned: Created,
                            from base: String?) async -> Result<Created, Failure> {
        guard let tool = Git.tool() else {
            return .failure(Failure(message: Git.notFoundMessage))
        }

        return await Git.offMain {
            prepareContainingFolder(for: planned.path)
            var arguments = ["-C", projectPath, "worktree", "add", planned.path, "-b", planned.branch]
            // Git would have a branch started from a remote branch track it, and a plain
            // push would then go to that branch's remote, which in a fork is upstream. The
            // branch is the session's own, so it is published to origin under its own name.
            if let base { arguments += ["--no-track", base] }
            return Result { () throws(GitFailure) in try Git.check(tool, arguments) }.map { _ in planned }
        }
    }

    // Kept out of backups: a worktree can be recreated from the repository it came from,
    // and copying every checkout into Time Machine is not worth the room.
    private static func prepareContainingFolder(for path: String) {
        if let base = ownedBaseDirectory(containing: path) {
            _ = AppPaths.directory(at: base, backedUp: false)
        }
        try? FileManager.default.createDirectory(
            at: URL(fileURLWithPath: path).deletingLastPathComponent(),
            withIntermediateDirectories: true)
    }

    private static func ownedBaseDirectory(containing path: String) -> URL? {
        let candidate = URL(fileURLWithPath: path).standardizedFileURL.path
        return ownedBaseDirectories.first { base in
            let root = base.standardizedFileURL.path
            return candidate == root || candidate.hasPrefix(root + "/")
        }
    }

    // Where a rebuilt checkout would get its commits. Read before anything is changed so a
    // confirmation can state the outcome, and handed back to `restore` so what runs is what
    // was promised rather than a second lookup that could answer differently.
    package enum RestoreSource: Sendable, Equatable {
        case localBranch
        case remoteBranch(String)
        // Nothing of the branch is left anywhere, so the checkout starts from whatever the
        // project has, and work committed only on that branch does not come back.
        case projectHead

        package var keepsCommits: Bool { self != .projectHead }
    }

    // Nil where the question cannot be asked at all - no git, no project folder. That is
    // not the same answer as "the branch is gone" and must not be shown as one.
    package static func restoreSource(of branch: String, projectPath: String) async -> RestoreSource? {
        guard let tool = Git.tool(),
              FileManager.default.fileExists(atPath: projectPath) else { return nil }
        return await Git.offMain { source(of: branch, in: projectPath, tool: tool) }
    }

    private static func source(of branch: String, in projectPath: String,
                               tool: Git.Tool) -> RestoreSource {
        // Spelled out with its refs/heads prefix, since a bare name matches a tag just as
        // readily: checking a tag out would leave a detached head on a checkout whose
        // session records a branch.
        if Git.run(tool, ["-C", projectPath, "rev-parse", "--verify", "--quiet",
                                   "refs/heads/" + branch]).ok {
            return .localBranch
        }
        let listed = Git.run(tool, ["-C", projectPath, "for-each-ref",
                                             "--format=%(refname)", "refs/remotes/*/" + branch])
        let refs = listed.text
            .components(separatedBy: "\n")
            .map(\.trimmed)
            .filter { !$0.isEmpty }
        // Origin wins when several remotes carry the name, rather than whichever git listed
        // first. Naming the ref also keeps git from guessing, which it gives up on in
        // exactly that case - and giving up there would fork from the project instead and
        // lose the commits quietly.
        let preferred = refs.first { $0.hasPrefix("refs/remotes/origin/") } ?? refs.first
        return preferred.map(RestoreSource.remoteBranch) ?? .projectHead
    }

    // Builds a checkout again at the path a session already records, for a folder moved or
    // deleted outside the app. `plan` derives that path and branch from the session id, so
    // what comes back is what the session recorded when it was made and nothing saved has
    // to change for the session to work again.
    //
    // This cannot go through `add`: that one always passes `-b`, which fails on a branch
    // that outlived its folder, and it names no start point, which would fork from the
    // project while the work sits on a remote.
    package static func restore(worktreePath: String, branch: String, projectPath: String,
                        from source: RestoreSource) async -> Result<Void, Failure> {
        guard let tool = Git.tool() else {
            return .failure(Failure(message: Git.notFoundMessage))
        }
        guard FileManager.default.fileExists(atPath: projectPath) else {
            return .failure(Failure(
                message: "The project folder at \(projectPath.abbreviatedPath) is missing too, "
                    + "so there is nothing to build the checkout from."))
        }

        return await Git.offMain {
            // `--force` is what clears the registration git keeps when only the folder was
            // deleted, but it also waives the rule that a branch is checked out in one place
            // at a time. That one is not ours to waive - commits in either of two checkouts
            // of a branch make the other look out of date - so it is asked here instead.
            if let existing = liveCheckout(of: branch, in: projectPath, tool: tool),
               existing != URL(fileURLWithPath: worktreePath).standardizedFileURL.path {
                return .failure(Failure(
                    message: "\(branch) is already checked out at \(existing.abbreviatedPath). "
                        + "Two checkouts of one branch make each other look out of date."))
            }

            prepareContainingFolder(for: worktreePath)
            // `--force` rather than `git worktree prune` to clear that stale registration:
            // prune drops every registration whose folder is missing, so rebuilding one
            // session's checkout would deregister another session's whose disk is merely
            // unplugged, and that one is an orphan the moment it comes back.
            var arguments = ["-C", projectPath, "worktree", "add", "--force", worktreePath]
            switch source {
            case .localBranch:
                arguments.append(branch)
            case .remoteBranch(let ref):
                arguments.append(contentsOf: ["-b", branch, ref])
            case .projectHead:
                arguments.append(contentsOf: ["-b", branch])
            }
            return Result { () throws(GitFailure) in try Git.check(tool, arguments) }.map { _ in }
        }
    }

    // The folder a branch is checked out in, when one is still there. A registration whose
    // folder has gone does not count: that is the one being rebuilt.
    private static func liveCheckout(of branch: String, in projectPath: String,
                                     tool: Git.Tool) -> String? {
        let listed = Git.run(
            tool, ["-C", projectPath, "worktree", "list", "--porcelain", "-z"])
        guard listed.ok else { return nil }
        return parseWorktreeList(listed.text)
            .first { $0.branch == branch && FileManager.default.fileExists(atPath: $0.path) }
            .map { URL(fileURLWithPath: $0.path).standardizedFileURL.path }
    }

    // The checkout folder must be gone before its session record is dropped. Git may no
    // longer know about the checkout, so filesystem removal remains the final fallback.
    // Branch deletion and pruning are best effort because a branch with unmerged commits
    // is deliberately kept.
    package static func remove(worktreePath: String, projectPath: String?, branch: String?,
                               claudeHistory: URL = ClaudeHistory.root) async
        -> Result<Void, Failure> {
        let tool = Git.tool()
        let result: Result<Void, Failure> = await Git.offMain {
            // Named while the folder is still there, since the name follows its real path.
            let history = ClaudeHistory.folder(for: worktreePath, root: claudeHistory)
            // The folder goes first and is moved rather than deleted, so the caller waits
            // for a rename instead of for however many files the session left behind. What
            // git is told afterwards is the same either way: a checkout whose folder has
            // gone is what `prune` is for.
            if FileManager.default.fileExists(atPath: worktreePath),
               !WorktreeTrash.accept(worktreePath) {
                do {
                    try FileManager.default.removeItem(atPath: worktreePath)
                } catch {
                    return .failure(Failure(
                        message: "Could not remove \(worktreePath.abbreviatedPath): \(error.localizedDescription)"))
                }
            }
            if let tool, let projectPath {
                // Before the branch, not after: git refuses to delete a branch it still
                // believes a checkout has out.
                _ = Git.run(
                    tool, ["-C", projectPath, "worktree", "prune"],
                    timeout: cleanupCommandTimeout)
                if let branch {
                    _ = Git.run(
                        tool, ["-C", projectPath, "branch", "-d", branch],
                        timeout: cleanupCommandTimeout)
                }
            }
            // A workspace session keeps its checkouts together in a folder of its own,
            // which is left empty once the last of them goes.
            let parent = URL(fileURLWithPath: worktreePath).deletingLastPathComponent()
            let workspaceRoot = parent.deletingLastPathComponent().standardizedFileURL
            if ownedBaseDirectories.contains(where: { $0.standardizedFileURL == workspaceRoot }),
               (try? FileManager.default.contentsOfDirectory(atPath: parent.path).isEmpty) == true {
                try? FileManager.default.removeItem(at: parent)
            }
            if let history { try? FileManager.default.removeItem(at: history) }
            WorktreeTrash.empty()
            return .success(())
        }
        // Codex has to be started to be asked, which takes longer than the removal itself,
        // so nobody waits for it. Only the app's own worktrees are cleared this way, never a
        // folder the person made.
        if case .success = result, owns(worktreePath) {
            Task.detached(priority: .utility) { await CodexHistory.remove(folder: worktreePath) }
        }
        return result
    }
}
