import Foundation
import Testing
@testable import MenuBarApp
@testable import StationCore

// The git commands behind the changes screen's header: commit, switch, push and pull.
// They act on the user's real repository, so each one is checked against a throwaway
// repo rather than trusted to pass its arguments through correctly.
struct GitActionsTests {

    // Commits made on main by mistake go to a branch of their own on origin, and main
    // returns to what origin has, with uncommitted work in other files left alone.
    @Test func movingCommitsToANewBranchPushesThemAndPutsTheBranchBack() async throws {
        let origin = try GitRepo()
        let clone = try origin.clone()
        let base = clone.head
        try clone.write("feature.txt", "work")
        try clone.commit("feature")
        let work = clone.head
        try clone.write("notes.txt", "not committed")

        let outcome = await GitActions.moveCommits(toNewBranch: "feature", from: "main", backTo: "origin/main",
                                                   at: clone.path)
        #expect(outcome == .moved(checkedOut: false))
        #expect(try clone.git("branch", "--show-current") == "main")
        #expect(clone.head == base)
        #expect(try clone.git("rev-parse", "feature") == work)
        #expect(try origin.git("rev-parse", "feature") == work)
        #expect(try clone.git("rev-parse", "--abbrev-ref", "feature@{u}") == "origin/feature")
        #expect(clone.read("notes.txt") == "not committed")
    }

    // Uncommitted edits to a file the commits also changed cannot go back to main, so the
    // folder follows the commits rather than lose them.
    @Test func movingCommitsKeepsTheFolderOnTheNewBranchWhenItsEditsDependOnThem() async throws {
        let origin = try GitRepo()
        let clone = try origin.clone()
        let base = clone.head
        try clone.write("README.md", "committed")
        try clone.commit("change readme")
        try clone.write("README.md", "committed, then edited")

        let outcome = await GitActions.moveCommits(toNewBranch: "feature", from: "main", backTo: "origin/main",
                                                   at: clone.path)
        #expect(outcome == .moved(checkedOut: true))
        #expect(try clone.git("branch", "--show-current") == "feature")
        #expect(try clone.git("rev-parse", "main") == base)
        #expect(clone.read("README.md") == "committed, then edited")
    }

    @Test func aRefusedPushLeavesTheCommitsWhereTheyWere() async throws {
        let origin = try GitRepo()
        let clone = try origin.clone()
        try clone.write("feature.txt", "work")
        try clone.commit("feature")
        let work = clone.head
        try clone.git("remote", "set-url", "--push", "origin", "/nowhere/at/all")

        let outcome = await GitActions.moveCommits(toNewBranch: "feature", from: "main", backTo: "origin/main",
                                                   at: clone.path)
        guard case .failed = outcome else { Issue.record("expected a failure"); return }
        #expect(clone.head == work)
        #expect(try clone.git("branch", "--show-current") == "main")
        #expect(try clone.git("branch", "--list", "feature").isEmpty)
    }

    @Test func discardPutsAModifiedFileBack() async throws {
        let repo = try GitRepo()
        try repo.write("README.md", "changed")

        let file = try #require(await GitInspector.snapshot(at: repo.path).files.first)
        #expect(await GitActions.discard([file], at: repo.path) == nil)

        #expect(repo.read("README.md") == "hello")
        #expect(await GitInspector.snapshot(at: repo.path).files.isEmpty)
    }

    // Staging half a file and leaving the rest is normal while a session works, and a
    // discard that only cleared the working tree would leave the staged half behind.
    @Test func discardClearsBothTheIndexAndTheWorkingTree() async throws {
        let repo = try GitRepo()
        try repo.write("README.md", "staged")
        try repo.git("add", "README.md")
        try repo.write("README.md", "and then some more")

        let file = try #require(await GitInspector.snapshot(at: repo.path).files.first)
        #expect(file.isStaged && file.isUnstaged)
        #expect(await GitActions.discard([file], at: repo.path) == nil)

        #expect(repo.read("README.md") == "hello")
        #expect(await GitInspector.snapshot(at: repo.path).files.isEmpty)
    }

    // A rename is one row on the screen and two paths in git, so undoing it has to bring
    // the old name back as well as take the new one away.
    @Test func discardUndoesARename() async throws {
        let repo = try GitRepo()
        try repo.git("mv", "README.md", "NOTES.md")

        let file = try #require(await GitInspector.snapshot(at: repo.path).files.first)
        #expect(file.originalPath == "README.md")
        #expect(await GitActions.discard([file], at: repo.path) == nil)

        #expect(repo.read("README.md") == "hello")
        #expect(await GitInspector.snapshot(at: repo.path).files.isEmpty)
    }

    @Test func discardBringsBackADeletedFile() async throws {
        let repo = try GitRepo()
        try FileManager.default.removeItem(at: repo.url.appendingPathComponent("README.md"))

        let file = try #require(await GitInspector.snapshot(at: repo.path).files.first)
        #expect(await GitActions.discard([file], at: repo.path) == nil)

        #expect(repo.read("README.md") == "hello")
    }

    @Test(arguments: [false, true])
    func discardRefusesAReplacementAtADeletedOrRenamedPath(renamed: Bool) async throws {
        let repo = try GitRepo()
        try repo.write("other.txt", "original")
        try repo.commit("Add other file")
        try repo.write("other.txt", "keep this edit")
        if renamed {
            try repo.git("mv", "README.md", "guide.md")
        } else {
            try repo.git("rm", "README.md")
        }
        let selected = await GitInspector.snapshot(at: repo.path).localFiles
        try #require(selected.count == 2)
        try repo.write("README.md", "replacement")
        let before = try repo.git("status", "--porcelain=v1", "-z")

        let error = await GitActions.discard(selected, at: repo.path)

        #expect(error?.contains("README.md") == true)
        #expect(try repo.git("status", "--porcelain=v1", "-z") == before)
        #expect(repo.read("README.md") == "replacement")
        #expect(repo.read("other.txt") == "keep this edit")
    }

    // Git has no copy of an untracked file, so the trash is the only version left of it.
    @Test func discardTrashesAnUntrackedFile() async throws {
        let repo = try GitRepo()
        try repo.write("scratch.txt", "never committed")

        let file = try #require(await GitInspector.snapshot(at: repo.path).files.first)
        #expect(file.isUntracked)
        #expect(await GitActions.discard([file], at: repo.path) == nil)

        #expect(repo.read("scratch.txt") == nil)
        #expect(await GitInspector.snapshot(at: repo.path).files.isEmpty)
    }

    // A file that was staged but never committed has no last commit to go back to.
    // Restoring it from HEAD would delete it outright, so it goes the untracked way.
    @Test func discardTrashesAStagedNewFileInsteadOfDeletingIt() async throws {
        let repo = try GitRepo()
        try repo.write("notes.md", "written today, staged, never committed")
        try repo.git("add", "notes.md")

        let file = try #require(await GitInspector.snapshot(at: repo.path).files.first)
        #expect(file.kind == .added)
        #expect(file.hasNoCommittedVersion)
        let trashed = TrashedItems()
        #expect(await GitActions.discard([file], at: repo.path, trash: trashed.move) == nil)

        #expect(trashed.names == ["notes.md"])
        #expect(trashed.contents == ["written today, staged, never committed"])
        #expect(repo.read("notes.md") == nil)
        #expect(await GitInspector.snapshot(at: repo.path).files.isEmpty)
    }

    @Test func discardUnstagesANewFileThatIsAlreadyGoneFromDisk() async throws {
        let repo = try GitRepo()
        try repo.write("notes.md", "staged then deleted")
        try repo.git("add", "notes.md")
        try FileManager.default.removeItem(at: repo.url.appendingPathComponent("notes.md"))

        let file = try #require(await GitInspector.snapshot(at: repo.path).files.first)
        #expect(await GitActions.discard([file], at: repo.path) == nil)
        #expect(await GitInspector.snapshot(at: repo.path).files.isEmpty)
    }

    // Git will not unstage a file whose staged copy matches neither the last commit
    // nor the disk, unless forced. The later edit goes to the Trash with the rest.
    @Test func discardTrashesANewFileThatWasEditedAfterItWasStaged() async throws {
        let repo = try GitRepo()
        try repo.write("notes.md", "first draft")
        try repo.git("add", "notes.md")
        try repo.write("notes.md", "second draft")

        let file = try #require(await GitInspector.snapshot(at: repo.path).files.first)
        #expect(file.kind == .added && file.isStaged && file.isUnstaged)
        let trashed = TrashedItems()
        #expect(await GitActions.discard([file], at: repo.path, trash: trashed.move) == nil)

        #expect(trashed.contents == ["second draft"])
        #expect(await GitInspector.snapshot(at: repo.path).files.isEmpty)
    }

    @Test func discardRestoresTrackedFilesAndTrashesNewOnesTogether() async throws {
        let repo = try GitRepo()
        try repo.write("README.md", "changed")
        try repo.write("notes.md", "first draft")
        try repo.git("add", "notes.md")
        try repo.write("notes.md", "second draft")

        let chosen = await GitInspector.snapshot(at: repo.path).files
        #expect(chosen.count == 2)
        let trashed = TrashedItems()
        #expect(await GitActions.discard(chosen, at: repo.path, trash: trashed.move) == nil)

        #expect(repo.read("README.md") == "hello")
        #expect(trashed.names == ["notes.md"])
        #expect(await GitInspector.snapshot(at: repo.path).files.isEmpty)
    }

    // Git only reports a copy when its source is changed and staged too. Discarding
    // the copy must leave that change to the source alone.
    @Test func discardingAStagedCopyLeavesItsSourceStaged() async throws {
        let repo = try GitRepo()
        try repo.write("a.txt", "line one\nline two\nline three\n")
        try repo.commit("Add a")
        try repo.git("config", "status.renames", "copies")
        try repo.write("b.txt", "line one\nline two\nline three\n")
        try repo.write("a.txt", "line one\nline two\nline three\nline four\n")
        try repo.git("add", "a.txt", "b.txt")

        let files = await GitInspector.snapshot(at: repo.path).files
        let copy = try #require(files.first { $0.path == "b.txt" })
        #expect(copy.kind == .added && copy.originalPath == "a.txt")
        let trashed = TrashedItems()
        #expect(await GitActions.discard([copy], at: repo.path, trash: trashed.move) == nil)

        #expect(trashed.names == ["b.txt"])
        #expect(try repo.git("status", "--porcelain=v1").trimmingCharacters(in: .whitespacesAndNewlines)
            == "M  a.txt")
    }

    // The confirmation can sit open while the file is committed and edited in a
    // terminal. It now has a committed version, so trashing it would be wrong.
    @Test func discardRefusesANewFileThatWasCommittedWhileTheDialogWasOpen() async throws {
        let repo = try GitRepo()
        try repo.write("notes.md", "first draft")
        try repo.git("add", "notes.md")
        let file = try #require(await GitInspector.snapshot(at: repo.path).files.first)
        try repo.commit("Add notes")
        try repo.write("notes.md", "second draft")

        let trashed = TrashedItems()
        let error = await GitActions.discard([file], at: repo.path, trash: trashed.move)

        #expect(error?.contains("status of notes.md changed") == true)
        #expect(trashed.names.isEmpty)
        #expect(repo.read("notes.md") == "second draft")
        #expect(try repo.git("ls-files", "notes.md").contains("notes.md"))
    }

    @Test func discardTrashesAStagedLinkWhoseTargetIsMissing() async throws {
        let repo = try GitRepo()
        let link = repo.url.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: "missing")
        try repo.git("add", "link")

        let file = try #require(await GitInspector.snapshot(at: repo.path).files.first)
        let trashed = TrashedItems()
        #expect(await GitActions.discard([file], at: repo.path, trash: trashed.move) == nil)

        #expect(trashed.names == ["link"])
        #expect(await GitInspector.snapshot(at: repo.path).files.isEmpty)
    }

    @Test func discardRestoresSelectedFilesAndLeavesOtherChangesAlone() async throws {
        let repo = try GitRepo()
        try repo.write("rename.txt", "rename me")
        try repo.write("delete.txt", "keep me")
        try repo.write("keep.txt", "original")
        try repo.commit("More files")
        try repo.write("README.md", "staged")
        try repo.git("add", "README.md")
        try repo.write("README.md", "unstaged too")
        try repo.git("mv", "rename.txt", "renamed.txt")
        try repo.git("rm", "delete.txt")
        try repo.write("keep.txt", "keep these staged changes")
        try repo.git("add", "keep.txt")
        try repo.write("keep.txt", "keep these unstaged changes too")

        let before = await GitInspector.snapshot(at: repo.path)
        let chosen = before.files.filter { $0.path != "keep.txt" }
        #expect(chosen.count == 3)
        #expect(await GitActions.discard(chosen, at: repo.path) == nil)

        #expect(repo.read("README.md") == "hello")
        #expect(repo.read("rename.txt") == "rename me")
        #expect(repo.read("renamed.txt") == nil)
        #expect(repo.read("delete.txt") == "keep me")
        #expect(repo.read("keep.txt") == "keep these unstaged changes too")
        #expect(try repo.git("show", ":keep.txt") == "keep these staged changes")
        #expect(await GitInspector.snapshot(at: repo.path).files.map(\.path) == ["keep.txt"])
    }

    @Test(arguments: [false, true])
    func discardTrashesSelectedUntrackedFiles(includeTracked: Bool) async throws {
        let repo = try GitRepo()
        try repo.write("one.txt", "first untracked file")
        try repo.write("two.txt", "second untracked file")
        try repo.write("keep.txt", "leave this untracked file alone")
        if includeTracked { try repo.write("README.md", "changed") }

        let chosen = await GitInspector.snapshot(at: repo.path).files.filter { $0.path != "keep.txt" }
        #expect(chosen.count == (includeTracked ? 3 : 2))
        #expect(await GitActions.discard(chosen, at: repo.path) == nil)

        #expect(repo.read("one.txt") == nil)
        #expect(repo.read("two.txt") == nil)
        #expect(repo.read("README.md") == "hello")
        #expect(repo.read("keep.txt") == "leave this untracked file alone")
        #expect(await GitInspector.snapshot(at: repo.path).files.map(\.path) == ["keep.txt"])
    }

    @Test func discardTreatsSelectedPathsLiterally() async throws {
        let repo = try GitRepo()
        try repo.write("[ab].txt", "literal name")
        try repo.write("a.txt", "other file")
        try repo.commit("Files with similar names")
        try repo.write("[ab].txt", "discard this")
        try repo.write("a.txt", "keep this")
        try repo.write("README.md", "discard this too")

        let chosen = await GitInspector.snapshot(at: repo.path).files.filter { $0.path != "a.txt" }
        #expect(await GitActions.discard(chosen, at: repo.path) == nil)

        #expect(repo.read("[ab].txt") == "literal name")
        #expect(repo.read("README.md") == "hello")
        #expect(repo.read("a.txt") == "keep this")
        #expect(await GitInspector.snapshot(at: repo.path).files.map(\.path) == ["a.txt"])
    }

    @Test func discardWithNoSelectionLeavesAllChangesAlone() async throws {
        let repo = try GitRepo()
        try repo.write("README.md", "keep this")

        #expect(await GitActions.discard([], at: repo.path) == "No files are selected.")
        #expect(repo.read("README.md") == "keep this")
    }

    @Test func discardReportsRestoreFailureBeforeTrashingUntrackedFiles() async throws {
        let repo = try GitRepo()
        try repo.write("README.md", "changed")
        try repo.write("untracked.txt", "keep this")
        let chosen = await GitInspector.snapshot(at: repo.path).files
        // Another git process holding the index makes the restore fail.
        try repo.write(".git/index.lock", "")

        let trashed = TrashedItems()
        let error = await GitActions.discard(chosen, at: repo.path, trash: trashed.move)

        #expect(error?.isEmpty == false)
        #expect(trashed.names.isEmpty)
        #expect(repo.read("README.md") == "changed")
        #expect(repo.read("untracked.txt") == "keep this")
    }

    // Before the first commit every staged file is new, and there is no HEAD to restore
    // from, so the whole discard goes the untracked way.
    @Test func discardBeforeTheFirstCommitTrashesStagedAndUntrackedFiles() async throws {
        let repo = try GitRepo(initialCommit: false)
        try repo.write("staged.txt", "no committed version")
        try repo.git("add", "staged.txt")
        try repo.write("untracked.txt", "keep this")

        let chosen = await GitInspector.snapshot(at: repo.path).files
        let trashed = TrashedItems()
        #expect(await GitActions.discard(chosen, at: repo.path, trash: trashed.move) == nil)

        #expect(Set(trashed.names) == ["staged.txt", "untracked.txt"])
        #expect(await GitInspector.snapshot(at: repo.path).files.isEmpty)
    }

    @Test func switchesBetweenBranches() async throws {
        let repo = try GitRepo()
        try repo.git("branch", "feature")

        let error = await GitActions.switchBranch("feature", at: repo.path)
        #expect(error == nil)

        let after = await GitInspector.snapshot(at: repo.path)
        #expect(after.branch == "feature")
        #expect(after.onBranch)
    }

    @Test func reportsWhyASwitchFailed() async throws {
        let repo = try GitRepo()
        let error = await GitActions.switchBranch("no-such-branch", at: repo.path)
        #expect(error?.isEmpty == false)
    }

    @Test func pushPublishesABranchWithNoUpstream() async throws {
        let repo = try GitRepo()
        let remote = try GitRepo.bare()
        try repo.addRemote(remote)

        let before = await GitInspector.snapshot(at: repo.path)
        #expect(before.upstream == nil)

        let error = await GitActions.push(hasUpstream: false, at: repo.path)
        #expect(error == nil)

        let after = await GitInspector.snapshot(at: repo.path)
        #expect(after.upstream == "origin/main")
        #expect(after.ahead == 0)
    }

    @Test func listsCommitsAheadOfTheUpstreamBeforePushing() async throws {
        let repo = try GitRepo()
        let remote = try GitRepo.bare()
        try repo.addRemote(remote)
        try repo.git("push", "-q", "-u", "origin", "HEAD")
        try repo.write("README.md", "ahead now")
        try repo.git("commit", "-qam", "second")

        let preview = await GitActions.commitsToPush(hasUpstream: true, at: repo.path)
        guard case .commits(let commits) = preview else {
            #expect(Bool(false))
            return
        }

        #expect(commits.map(\.subject) == ["second"])
        #expect(commits[0].shortID.count == 8)
    }

    @Test func listsUnpublishedCommitsBeforeTheFirstPush() async throws {
        let repo = try GitRepo()
        let remote = try GitRepo.bare()
        try repo.addRemote(remote)

        let preview = await GitActions.commitsToPush(hasUpstream: false, at: repo.path)
        guard case .commits(let commits) = preview else {
            #expect(Bool(false))
            return
        }

        #expect(commits.map(\.subject) == ["first"])
    }

    @Test func listsOnlyTheNewCommitsForAnUnpublishedBranch() async throws {
        let repo = try GitRepo()
        let remote = try GitRepo.bare()
        try repo.addRemote(remote)
        try repo.git("push", "-q", "-u", "origin", "HEAD")
        try repo.git("switch", "-qc", "session-branch")
        try repo.write("session.txt", "new work")
        try repo.git("add", "session.txt")
        try repo.git("commit", "-qm", "session work")

        let preview = await GitActions.commitsToPush(hasUpstream: false, at: repo.path)
        guard case .commits(let commits) = preview else {
            #expect(Bool(false))
            return
        }

        #expect(commits.map(\.subject) == ["session work"])
    }

    // An old branch on origin, and a new local one that reuses its name from main.
    private func branchReusingAnOldName() throws -> (repo: GitRepo, remote: GitRepo) {
        let remote = try GitRepo.bare()
        let repo = try GitRepo()
        try repo.addRemote(remote)
        try repo.git("push", "-q", "-u", "origin", "HEAD")
        try repo.git("switch", "-qc", "reused")
        try repo.write("old.txt", "old work")
        try repo.commit("old work")
        try repo.git("push", "-q", "origin", "reused")
        try repo.git("switch", "-q", "main")
        try repo.git("branch", "-qD", "reused")
        try repo.git("switch", "-qc", "reused")
        try repo.write("new.txt", "new work")
        try repo.commit("new work")
        return (repo, remote)
    }

    @Test func pushPreviewSpotsAnUnrelatedBranchOfTheSameNameOnOrigin() async throws {
        let (repo, remote) = try branchReusingAnOldName()
        let oldTip = try remote.git("rev-parse", "reused")

        let preview = await GitActions.commitsToPush(hasUpstream: false, at: repo.path)
        guard case .nameOnOrigin(let outgoing, let unrelated, let tip) = preview else {
            #expect(Bool(false), "a name taken on origin has to be reported")
            return
        }
        #expect(outgoing.map(\.subject) == ["new work"])
        #expect(unrelated.map(\.subject) == ["old work"])
        #expect(tip == oldTip)
        #expect(await GitActions.push(hasUpstream: false, at: repo.path) != nil)

        #expect(await GitActions.push(hasUpstream: false, replacing: tip, at: repo.path) == nil)
        #expect(try remote.git("rev-parse", "reused") == repo.head)
        #expect(await GitInspector.snapshot(at: repo.path).upstream == "origin/reused")
    }

    @Test func replacingRefusesWhenOriginMovedSinceTheReview() async throws {
        let (repo, remote) = try branchReusingAnOldName()
        guard case .nameOnOrigin(_, _, let tip) = await GitActions.commitsToPush(hasUpstream: false, at: repo.path) else {
            #expect(Bool(false))
            return
        }
        let other = try remote.clone()
        try other.git("switch", "-q", "reused")
        try other.write("later.txt", "pushed after the review")
        try other.commit("later work")
        try other.git("push", "-q")

        #expect(await GitActions.push(hasUpstream: false, replacing: tip, at: repo.path) != nil)
        #expect(try remote.git("rev-parse", "reused") == other.head)
    }

    @Test func pushPreviewTreatsAnOriginBranchItBuildsOnAsExisting() async throws {
        let (_, remote) = try branchReusingAnOldName()
        let other = try remote.clone()
        try other.git("switch", "-q", "--no-track", "-c", "reused", "origin/reused")
        try other.write("more.txt", "builds on it")
        try other.commit("more work")

        let preview = await GitActions.commitsToPush(hasUpstream: false, at: other.path)
        guard case .nameOnOrigin(let outgoing, let unrelated, _) = preview else {
            #expect(Bool(false), "origin's branch has to be noticed")
            return
        }
        #expect(outgoing.map(\.subject) == ["more work"])
        #expect(unrelated.isEmpty)
    }

    @Test func pushPreviewIgnoresARemoteRefLeftByABranchDeletedOnOrigin() async throws {
        let (repo, remote) = try branchReusingAnOldName()
        let other = try remote.clone()
        try other.git("push", "-q", "origin", "--delete", "reused")
        #expect((try? repo.git("rev-parse", "--verify", "refs/remotes/origin/reused")) != nil)

        let preview = await GitActions.commitsToPush(hasUpstream: false, at: repo.path)
        guard case .commits(let commits) = preview else {
            #expect(Bool(false), "a deleted branch must not count as taken")
            return
        }
        #expect(commits.map(\.subject) == ["new work"])
    }

    @Test func pullBringsInTheRemoteCommits() async throws {
        let remote = try GitRepo.bare()
        let first = try GitRepo()
        try first.addRemote(remote)
        try first.git("push", "-q", "-u", "origin", "HEAD")

        let second = try remote.clone()
        try first.write("README.md", "moved on")
        try first.git("commit", "-qam", "second")
        try first.write("notes.txt", "more remote work")
        try first.git("add", ".")
        try first.git("commit", "-qm", "third")
        try first.git("push", "-q")

        // The behind count reads the tracking ref, so it only moves once a fetch has
        // seen what the remote gained.
        try second.git("fetch", "-q")
        let behind = await GitInspector.snapshot(at: second.path)
        #expect(behind.behind == 2)

        guard case .updated(let commits) = await GitActions.pull(at: second.path) else {
            #expect(Bool(false), "a successful pull has to report its commits")
            return
        }
        #expect(commits.map(\.subject) == ["third", "second"])

        let after = await GitInspector.snapshot(at: second.path)
        #expect(after.behind == 0)
    }

    @Test func fetchRefreshesTheTrackingRefWithoutPulling() async throws {
        let remote = try GitRepo.bare()
        let first = try GitRepo()
        try first.addRemote(remote)
        try first.git("push", "-q", "-u", "origin", "HEAD")

        let second = try remote.clone()
        let headBeforeFetch = second.head
        try first.write("README.md", "moved on")
        try first.git("commit", "-qam", "second")
        try first.git("push", "-q")

        #expect(await GitInspector.snapshot(at: second.path).behind == 0)
        #expect(await GitActions.fetchRemotes(at: second.path) == nil)

        let after = await GitInspector.snapshot(at: second.path)
        #expect(after.behind == 1)
        #expect(second.head == headBeforeFetch)
        #expect(second.read("README.md") == "hello")
    }

    @Test func fetchDropsRemoteBranchesDeletedOnOrigin() async throws {
        let remote = try GitRepo.bare()
        let first = try GitRepo()
        try first.addRemote(remote)
        try first.git("push", "-q", "-u", "origin", "HEAD")
        try first.git("push", "-q", "origin", "HEAD:refs/heads/merged")

        let second = try remote.clone()
        #expect((try? second.git("rev-parse", "--verify", "refs/remotes/origin/merged")) != nil)
        try first.git("push", "-q", "origin", "--delete", "merged")

        #expect(await GitActions.fetchRemotes(at: second.path) == nil)
        #expect((try? second.git("rev-parse", "--verify", "refs/remotes/origin/merged")) == nil)
        #expect((try? second.git("rev-parse", "--verify", "refs/remotes/origin/main")) != nil)
    }

    // In a fork the base lives on upstream, which has to be as fresh as origin for the
    // comparison with it to mean anything.
    @Test func fetchAlsoReadsTheRemoteOfTheProjectsBase() async throws {
        let upstream = try GitRepo.bare()
        let first = try GitRepo()
        try first.addRemote(upstream)
        try first.git("push", "-q", "-u", "origin", "HEAD")
        let fork = try upstream.clone(bare: true)

        let second = try fork.clone()
        try second.addRemote(upstream, named: "upstream")
        try first.write("README.md", "moved on")
        try first.git("commit", "-qam", "second")
        try first.git("push", "-q")

        #expect(await GitActions.fetchRemotes(at: second.path, base: "upstream/main") == nil)
        #expect(try second.git("rev-list", "--count", "main..upstream/main") == "1")
        #expect(try second.git("rev-list", "--count", "main..origin/main") == "0")
    }

    @Test func updateCheckoutCatchesUpWithTheProjectsBase() async throws {
        let upstream = try GitRepo.bare()
        let first = try GitRepo()
        try first.addRemote(upstream)
        try first.git("push", "-q", "-u", "origin", "HEAD")
        let fork = try upstream.clone(bare: true)
        let second = try fork.clone()
        try second.addRemote(upstream, named: "upstream")
        try first.write("README.md", "moved on")
        try first.git("commit", "-qam", "second")
        try first.git("push", "-q")

        #expect(await GitActions.updateCheckout(to: "main", on: "upstream", at: second.path) == nil)
        #expect(try second.git("rev-list", "--count", "main..upstream/main") == "0")
        #expect(second.read("README.md") == "moved on")
    }

    // In a fork both origin and upstream have main. With no local main, git cannot guess
    // which to start from, so the branch is made from the base's remote by name. It does
    // not track upstream, so a plain push still goes to origin.
    @Test func updateCheckoutMakesTheBranchFromTheBaseWhenTwoRemotesHaveIt() async throws {
        let upstream = try GitRepo.bare()
        let first = try GitRepo()
        try first.addRemote(upstream)
        try first.git("push", "-q", "-u", "origin", "HEAD")
        let fork = try upstream.clone(bare: true)
        let second = try fork.clone()
        try second.addRemote(upstream, named: "upstream")
        try second.git("fetch", "-q", "upstream")
        try second.git("switch", "-q", "-c", "work")
        try second.git("branch", "-D", "main")
        try first.write("README.md", "moved on")
        try first.git("commit", "-qam", "second")
        try first.git("push", "-q")

        #expect(await GitActions.updateCheckout(to: "main", on: "upstream", at: second.path) == nil)
        #expect(try second.git("rev-parse", "--abbrev-ref", "HEAD") == "main")
        #expect(second.read("README.md") == "moved on")
        #expect((try? second.git("rev-parse", "--abbrev-ref", "main@{u}")) == nil)
    }

    // One remote failing must not keep the other stale, and the error says which one failed.
    @Test func fetchTriesEveryRemoteAndNamesTheOneThatFailed() async throws {
        let upstream = try GitRepo.bare()
        let first = try GitRepo()
        try first.addRemote(upstream)
        try first.git("push", "-q", "-u", "origin", "HEAD")
        let second = try upstream.clone()
        try second.git("remote", "rename", "origin", "team/fork")
        try second.git("remote", "add", "origin", "/nonexistent/origin.git")
        try first.write("README.md", "moved on")
        try first.git("commit", "-qam", "second")
        try first.git("push", "-q")

        let error = try #require(await GitActions.fetchRemotes(at: second.path, base: "team/fork/main"))
        #expect(error.contains("Could not fetch origin"))
        #expect(!error.contains("team/fork"))
        #expect(try second.git("rev-list", "--count", "main..team/fork/main") == "1")
    }

    @Test func fetchWithoutAnOriginLeavesTheRepositoryAlone() async throws {
        let repo = try GitRepo()
        let head = repo.head

        #expect(await GitActions.fetchRemotes(at: repo.path) == nil)
        #expect(repo.head == head)
    }

    // A tracking ref can be stale, so a pull that trusted it would decide there was
    // nothing to do and quietly leave the branch behind.
    @Test func pullReadsOriginBeforeDecidingThereIsNothingToDo() async throws {
        let remote = try GitRepo.bare()
        let first = try GitRepo()
        try first.addRemote(remote)
        try first.git("push", "-q", "-u", "origin", "HEAD")

        let second = try remote.clone()
        try first.write("README.md", "moved on")
        try first.git("commit", "-qam", "second")
        try first.git("push", "-q")

        // As far as this clone knows, it is level with origin.
        #expect(await GitInspector.snapshot(at: second.path).behind == 0)

        guard case .updated(let commits) = await GitActions.pull(at: second.path) else {
            #expect(Bool(false), "a successful pull has to report its commits")
            return
        }
        #expect(commits.map(\.subject) == ["second"])
        #expect(second.read("README.md") == "moved on")
    }

    @Test func pullSaysSoWhenThereIsNothingToBringIn() async throws {
        let remote = try GitRepo.bare()
        let repo = try GitRepo()
        try repo.addRemote(remote)
        try repo.git("push", "-q", "-u", "origin", "HEAD")

        #expect(await GitActions.pull(at: repo.path) == .upToDate)
    }

    // Git refuses a divergent pull without a configured policy. The app must request a
    // rebase explicitly instead of depending on the user's global Git configuration.
    @Test func pullRebasesLocalCommitsOntoADivergedUpstream() async throws {
        let remote = try GitRepo.bare()
        let first = try GitRepo()
        try first.addRemote(remote)
        try first.git("push", "-q", "-u", "origin", "HEAD")

        let second = try remote.clone()
        try second.write("mine.txt", "local work")
        try second.git("add", ".")
        try second.git("commit", "-qm", "local work")
        try first.write("README.md", "moved on")
        try first.git("commit", "-qam", "second")
        try first.git("push", "-q")

        guard case .updated(let commits) = await GitActions.pull(at: second.path) else {
            #expect(Bool(false), "a successful pull has to report its commits")
            return
        }
        #expect(commits.map(\.subject) == ["second"])

        let after = await GitInspector.snapshot(at: second.path)
        #expect(after.behind == 0)
        // The local commit is kept, replayed on top of what origin gained.
        #expect(after.ahead == 1)
        #expect(second.read("README.md") == "moved on")
        #expect(second.read("mine.txt") == "local work")
    }

    // Sessions leave trees dirty, and a pull that refused to run until the folder was
    // clean would be turned away most of the time it is pressed.
    @Test func pullKeepsUncommittedWorkThroughTheUpdate() async throws {
        let remote = try GitRepo.bare()
        let first = try GitRepo()
        try first.addRemote(remote)
        try first.git("push", "-q", "-u", "origin", "HEAD")

        let second = try remote.clone()
        try second.write("scratch.txt", "half finished")
        try first.write("README.md", "moved on")
        try first.git("commit", "-qam", "second")
        try first.git("push", "-q")

        guard case .updated(let commits) = await GitActions.pull(at: second.path) else {
            #expect(Bool(false), "a successful pull has to report its commits")
            return
        }
        #expect(commits.map(\.subject) == ["second"])
        #expect(second.read("scratch.txt") == "half finished")
        #expect(second.read("README.md") == "moved on")
    }

    // A rebase that cannot finish leaves the branch parked halfway onto origin, which no
    // part of this screen can carry on from, so the press has to undo itself.
    @Test func pullPutsTheBranchBackWhenTheRebaseCannotFinish() async throws {
        let remote = try GitRepo.bare()
        let first = try GitRepo()
        try first.addRemote(remote)
        try first.git("push", "-q", "-u", "origin", "HEAD")

        let second = try remote.clone()
        try second.write("README.md", "my version")
        try second.git("commit", "-qam", "local edit")
        let before = second.head
        try first.write("README.md", "their version")
        try first.git("commit", "-qam", "their edit")
        try first.git("push", "-q")

        guard case .failed(let message) = await GitActions.pull(at: second.path) else {
            #expect(Bool(false), "a conflicting rebase has to report a failure")
            return
        }
        #expect(message.contains("README.md"))

        #expect(second.head == before)
        #expect(second.read("README.md") == "my version")
        // No half-finished rebase and no stash left behind to find later.
        #expect(!FileManager.default.fileExists(
            atPath: second.url.appendingPathComponent(".git/rebase-merge").path))
        let after = await GitInspector.snapshot(at: second.path)
        #expect(after.files.isEmpty)
    }

    // Pushing from behind the upstream is refused by origin every time, so the screen is
    // told before it sends one.
    @Test func pushPreviewReportsABranchThatTrailsOrigin() async throws {
        let remote = try GitRepo.bare()
        let first = try GitRepo()
        try first.addRemote(remote)
        try first.git("push", "-q", "-u", "origin", "HEAD")

        let second = try remote.clone()
        try second.write("mine.txt", "local work")
        try second.git("add", ".")
        try second.git("commit", "-qm", "local work")
        try first.write("README.md", "moved on")
        try first.git("commit", "-qam", "second")
        try first.git("push", "-q")

        let preview = await GitActions.commitsToPush(hasUpstream: true, at: second.path)
        guard case .behindUpstream(let incoming, let commits) = preview else {
            #expect(Bool(false), "a trailing branch has to be reported as behind")
            return
        }
        #expect(incoming.map(\.subject) == ["second"])
        #expect(commits.map(\.subject) == ["local work"])
    }

    // A pushed commit, then amended, so origin holds the version from before the amend.
    private func amendedAfterPush() throws -> (repo: GitRepo, remote: GitRepo, oldTip: String) {
        let remote = try GitRepo.bare()
        let repo = try GitRepo()
        try repo.addRemote(remote)
        try repo.write("work.txt", "first try")
        try repo.commit("work")
        try repo.git("push", "-q", "-u", "origin", "HEAD")
        let oldTip = repo.head
        try repo.write("work.txt", "second try")
        try repo.git("commit", "-qa", "--amend", "--no-edit")

        return (repo, remote, oldTip)
    }

    @Test func anAmendedPushedCommitReplacesItsOldVersionOnOrigin() async throws {
        let (repo, remote, oldTip) = try amendedAfterPush()

        let preview = await GitActions.commitsToPush(hasUpstream: true, at: repo.path)
        guard case .rewroteUpstream(let outgoing, let replaced, let tip) = preview else {
            #expect(Bool(false), "an amended pushed commit has to be reported as rewritten")
            return
        }
        #expect(outgoing.map(\.subject) == ["work"])
        #expect(replaced.map(\.id) == [oldTip])
        #expect(tip == oldTip)

        #expect(await GitActions.push(hasUpstream: true, replacing: tip, at: repo.path) == nil)
        #expect(try remote.git("rev-parse", "main") == repo.head)
    }

    @Test func replacingARewrittenUpstreamRefusesWhenOriginMovedSinceTheReview() async throws {
        let (repo, remote, oldTip) = try amendedAfterPush()
        let other = try remote.clone()
        try other.write("later.txt", "pushed after the review")
        try other.commit("later work")
        try other.git("push", "-q")

        #expect(await GitActions.push(hasUpstream: true, replacing: oldTip, at: repo.path) != nil)
        #expect(try remote.git("rev-parse", "main") == other.head)
    }

    @Test(arguments: ["upstream", "current"])
    func replacingUsesTheReviewedUpstreamWhenTheLocalBranchWasRenamed(pushDefault: String) async throws {
        let (repo, remote, oldTip) = try amendedAfterPush()
        try repo.git("branch", "-m", "local-name")
        try repo.git("config", "push.default", pushDefault)

        let preview = await GitActions.commitsToPush(hasUpstream: true, at: repo.path)
        guard case .rewroteUpstream(_, _, let tip) = preview else {
            Issue.record("Expected a rewrite of the upstream branch")
            return
        }
        #expect(tip == oldTip)
        #expect(await GitActions.push(hasUpstream: true, replacing: tip, at: repo.path) == nil)
        #expect(try remote.git("rev-parse", "main") == repo.head)
        #expect(try remote.git("for-each-ref", "--format=%(refname)", "refs/heads") == "refs/heads/main")
    }

    @Test func replacingARenamedBranchStillRefusesWhenItsUpstreamMoved() async throws {
        let (repo, remote, oldTip) = try amendedAfterPush()
        try repo.git("branch", "-m", "local-name")
        try repo.git("config", "push.default", "upstream")
        let other = try remote.clone()
        try other.write("later.txt", "pushed after the review")
        try other.commit("later work")
        try other.git("push", "-q")

        #expect(await GitActions.push(hasUpstream: true, replacing: oldTip, at: repo.path) != nil)
        #expect(try remote.git("rev-parse", "main") == other.head)
    }

    private func amendedBeforeOriginAdvanced() throws -> (repo: GitRepo, remote: GitRepo, remoteTip: String) {
        let remote = try GitRepo.bare()
        let repo = try GitRepo()
        try repo.addRemote(remote)
        try repo.write("keep.txt", "wanted work")
        try repo.write("remove.txt", "remove in amendment")
        try repo.commit("work")
        try repo.git("push", "-q", "-u", "origin", "HEAD")
        try repo.git("rm", "remove.txt")
        try repo.git("commit", "-q", "--amend", "--no-edit")

        let other = try remote.clone()
        try other.write("later.txt", "new remote work")
        try other.commit("later work")
        try other.git("push", "-q")

        return (repo, remote, other.head)
    }

    @Test func pullRefusesRewrittenAncestorsWhenOriginHasNewerWork() async throws {
        let (repo, remote, remoteTip) = try amendedBeforeOriginAdvanced()
        let amended = repo.head
        try repo.write("README.md", "uncommitted work")

        guard case .failed(let message) = await GitActions.pull(at: repo.path) else {
            Issue.record("Pull must refuse to undo an amendment")
            return
        }
        #expect(message.contains("newer work"))
        #expect(repo.head == amended)
        #expect(repo.read("remove.txt") == nil)
        #expect(repo.read("README.md") == "uncommitted work")
        #expect(try repo.git("stash", "list").isEmpty)
        #expect(try remote.git("rev-parse", "main") == remoteTip)
    }

    @MainActor
    @Test func pushReviewBlocksRewrittenAncestorsWhenOriginHasNewerWork() async throws {
        let (repo, remote, remoteTip) = try amendedBeforeOriginAdvanced()
        let amended = repo.head
        let model = PushReviewModel(root: repo.path, hasUpstream: true)

        await model.load()

        #expect(model.phase == .failed)
        #expect(model.error.contains("newer work"))
        #expect(await model.send() == false)
        #expect(repo.head == amended)
        #expect(repo.read("remove.txt") == nil)
        #expect(try remote.git("rev-parse", "main") == remoteTip)
    }

    @Test func pullRefusesToBringBackCommitsThatWereRewritten() async throws {
        let (repo, _, _) = try amendedAfterPush()
        let before = repo.head

        guard case .failed = await GitActions.pull(at: repo.path) else {
            #expect(Bool(false), "pulling the old version of an amended commit has to be refused")
            return
        }
        #expect(repo.head == before)
    }

    @Test func pullBringsBackCommitsAfterAResetWithNothingNew() async throws {
        let remote = try GitRepo.bare()
        let repo = try GitRepo()
        try repo.addRemote(remote)
        try repo.write("work.txt", "pushed")
        try repo.commit("work")
        try repo.git("push", "-q", "-u", "origin", "HEAD")
        try repo.git("reset", "-q", "--hard", "HEAD~1")

        guard case .updated = await GitActions.pull(at: repo.path) else {
            #expect(Bool(false), "a reset with nothing new has to pull origin's commits back")
            return
        }
        #expect(try remote.git("rev-parse", "main") == repo.head)
    }

    @Test func updateCheckoutMovesUpToTheRemoteTip() async throws {
        let remote = try GitRepo.bare()
        let first = try GitRepo()
        try first.addRemote(remote)
        try first.git("push", "-q", "-u", "origin", "HEAD")

        let second = try remote.clone()
        try first.write("README.md", "moved on")
        try first.git("commit", "-qam", "second")
        try first.git("push", "-q")

        let error = await GitActions.updateCheckout(to: "main", at: second.path)
        #expect(error == nil)

        let after = await GitInspector.snapshot(at: second.path)
        #expect(after.behind == 0)
    }

    // A checkout parked on a feature branch has to land on the default branch and on its
    // latest revision; either half on its own leaves a session forking from stale code.
    @Test func updateCheckoutSwitchesBranchesAndCatchesUp() async throws {
        let remote = try GitRepo.bare()
        let first = try GitRepo()
        try first.addRemote(remote)
        try first.git("push", "-q", "-u", "origin", "HEAD")

        let second = try remote.clone()
        try second.git("switch", "-qc", "feature")
        try first.write("README.md", "moved on")
        try first.git("commit", "-qam", "second")
        try first.git("push", "-q")

        let error = await GitActions.updateCheckout(to: "main", at: second.path)
        #expect(error == nil)

        let after = await GitInspector.snapshot(at: second.path)
        #expect(after.branch == "main")
        #expect(after.behind == 0)
        #expect(after.ahead == 0)
    }

    @Test func updateCheckoutRebasesADivergedDefaultBranch() async throws {
        let remote = try GitRepo.bare()
        let first = try GitRepo()
        try first.addRemote(remote)
        try first.git("push", "-q", "-u", "origin", "HEAD")

        let second = try remote.clone()
        try second.write("local.txt", "diverged")
        try second.git("add", ".")
        try second.git("commit", "-qm", "local work")
        try first.write("README.md", "moved on")
        try first.git("commit", "-qam", "second")
        try first.git("push", "-q")

        let error = await GitActions.updateCheckout(to: "main", at: second.path)
        #expect(error == nil)

        let after = await GitInspector.snapshot(at: second.path)
        #expect(after.ahead == 1)
        #expect(after.behind == 0)
        #expect(second.read("README.md") == "moved on")
        #expect(second.read("local.txt") == "diverged")
    }

    @Test func updateCheckoutRestoresTheOriginalBranchWhenARebaseConflicts() async throws {
        let remote = try GitRepo.bare()
        let first = try GitRepo()
        try first.addRemote(remote)
        try first.git("push", "-q", "-u", "origin", "HEAD")

        let second = try remote.clone()
        try second.write("README.md", "local version")
        try second.git("commit", "-qam", "local edit")
        let mainBefore = second.head
        try second.git("switch", "-qc", "feature")
        try first.write("README.md", "remote version")
        try first.git("commit", "-qam", "remote edit")
        try first.git("push", "-q")

        let error = await GitActions.updateCheckout(to: "main", at: second.path)
        #expect(error?.contains("README.md") == true)

        let after = await GitInspector.snapshot(at: second.path)
        #expect(after.branch == "feature")
        #expect(second.revision("main") == mainBefore)
    }

    @Test func fastForwardBranchKeepsUncommittedWorkOnTheCheckedOutBranch() async throws {
        let remote = try GitRepo.bare()
        let first = try GitRepo()
        try first.addRemote(remote)
        try first.git("push", "-q", "-u", "origin", "HEAD")

        let second = try remote.clone()
        try first.write("remote.txt", "from origin")
        try first.git("add", ".")
        try first.git("commit", "-qm", "remote work")
        try first.git("push", "-q")
        try second.git("fetch", "-q")
        try second.write("README.md", "uncommitted")

        let error = await GitActions.fastForwardBranch("main", to: "origin/main", at: second.path)
        #expect(error == nil)
        #expect(second.revision("main") == second.revision("origin/main"))
        #expect(second.read("remote.txt") == "from origin")
        #expect(second.read("README.md") == "uncommitted")
        #expect(try second.git("stash", "list").isEmpty)
    }

    // Git refuses rather than stash, so the work is left exactly as it was.
    @Test func fastForwardBranchRefusesWhenTheWorkTouchesAnIncomingFile() async throws {
        let remote = try GitRepo.bare()
        let first = try GitRepo()
        try first.addRemote(remote)
        try first.git("push", "-q", "-u", "origin", "HEAD")

        let second = try remote.clone()
        try first.write("README.md", "remote version")
        try first.git("commit", "-qam", "remote edit")
        try first.git("push", "-q")
        try second.git("fetch", "-q")
        let mainBefore = second.revision("main")
        try second.write("README.md", "uncommitted")

        let error = await GitActions.fastForwardBranch("main", to: "origin/main", at: second.path)
        #expect(error?.contains("README.md") == true)
        #expect(second.revision("main") == mainBefore)
        #expect(second.read("README.md") == "uncommitted")
    }

    @Test func fastForwardBranchMovesABranchThatIsNotCheckedOut() async throws {
        let remote = try GitRepo.bare()
        let first = try GitRepo()
        try first.addRemote(remote)
        try first.git("push", "-q", "-u", "origin", "HEAD")

        let second = try remote.clone()
        try second.git("switch", "-qc", "feature")
        try second.write("README.md", "uncommitted")
        try first.write("README.md", "remote version")
        try first.git("commit", "-qam", "remote edit")
        try first.git("push", "-q")
        try second.git("fetch", "-q")

        let error = await GitActions.fastForwardBranch("main", to: "origin/main", at: second.path)
        #expect(error == nil)
        #expect(second.revision("main") == second.revision("origin/main"))
        #expect(try second.git("rev-parse", "--abbrev-ref", "HEAD") == "feature")
        #expect(second.read("README.md") == "uncommitted")
    }

    @Test func fastForwardBranchRefusesToDropLocalCommits() async throws {
        let remote = try GitRepo.bare()
        let first = try GitRepo()
        try first.addRemote(remote)
        try first.git("push", "-q", "-u", "origin", "HEAD")

        let second = try remote.clone()
        try second.write("local.txt", "local")
        try second.git("add", ".")
        try second.git("commit", "-qm", "local work")
        let mainBefore = second.revision("main")
        try second.git("switch", "-qc", "feature")
        try first.write("README.md", "remote version")
        try first.git("commit", "-qam", "remote edit")
        try first.git("push", "-q")
        try second.git("fetch", "-q")

        let error = await GitActions.fastForwardBranch("main", to: "origin/main", at: second.path)
        #expect(error != nil)
        #expect(second.revision("main") == mainBefore)
    }

    @Test func snapshotCountsDrift() async throws {
        let repo = try GitRepo()
        let remote = try GitRepo.bare()
        try repo.addRemote(remote)
        try repo.git("push", "-q", "-u", "origin", "HEAD")
        try repo.write("README.md", "ahead now")
        try repo.git("commit", "-qam", "second")

        let snapshot = await GitInspector.snapshot(at: repo.path)
        #expect(snapshot.upstream == "origin/main")
        #expect(snapshot.ahead == 1)
        #expect(snapshot.behind == 0)
    }

    // MARK: - Selective commits

    @Test func commitsOnlyTheSelectedFiles() async throws {
        let repo = try GitRepo()
        try repo.write("README.md", "chosen")
        try repo.write("later.txt", "not yet")

        let snapshot = await GitInspector.snapshot(at: repo.path)
        let chosen = snapshot.files.filter { $0.path == "README.md" }
        let error = await GitActions.commitSelected(message: "Just the pick", files: chosen,
                                                    at: repo.path)
        #expect(error == nil)

        #expect(repo.committedFiles == ["README.md"])
        let after = await GitInspector.snapshot(at: repo.path)
        #expect(after.files.map(\.path) == ["later.txt"])
        #expect(repo.read("later.txt") == "not yet")
    }

    @Test func selectedUntrackedFilesMakeItIntoTheCommit() async throws {
        let repo = try GitRepo()
        try repo.write("fresh.txt", "brand new")

        let snapshot = await GitInspector.snapshot(at: repo.path)
        let chosen = snapshot.files.filter { $0.path == "fresh.txt" }
        #expect(chosen.first?.kind == .untracked)

        let error = await GitActions.commitSelected(message: "Add fresh", files: chosen,
                                                    at: repo.path)
        #expect(error == nil)
        #expect(repo.committedFiles == ["fresh.txt"])
    }

    // The trap in a partial commit: git add stages the picked paths next to whatever was
    // staged before, and a plain git commit would then sweep the lot in.
    @Test func stagedButUnselectedFilesStayOutOfTheCommitAndStayStaged() async throws {
        let repo = try GitRepo()
        try repo.write("staged.txt", "staged earlier")
        try repo.git("add", "staged.txt")
        try repo.write("chosen.txt", "picked")

        let snapshot = await GitInspector.snapshot(at: repo.path)
        let chosen = snapshot.files.filter { $0.path == "chosen.txt" }
        let error = await GitActions.commitSelected(message: "Only the pick", files: chosen,
                                                    at: repo.path)
        #expect(error == nil)

        #expect(repo.committedFiles == ["chosen.txt"])
        // The unselected file is exactly where it was: staged, uncommitted, unchanged.
        #expect(repo.stagedFiles == ["staged.txt"])
        #expect(repo.read("staged.txt") == "staged earlier")
    }

    @Test func renameTravelsAsOnePairThroughASelectiveCommit() async throws {
        let repo = try GitRepo()
        try repo.git("mv", "README.md", "MANUAL.md")
        try repo.write("other.txt", "left behind")

        let snapshot = await GitInspector.snapshot(at: repo.path)
        let renamed = snapshot.files.filter { $0.kind == .renamed }
        #expect(renamed.first?.originalPath == "README.md")

        let error = await GitActions.commitSelected(message: "Rename the readme",
                                                    files: renamed, at: repo.path)
        #expect(error == nil)

        let record = try repo.git("show", "--name-status", "--format=", "-M", "HEAD")
        #expect(record.contains("R"))
        #expect(record.contains("README.md"))
        #expect(record.contains("MANUAL.md"))
        let after = await GitInspector.snapshot(at: repo.path)
        #expect(after.files.map(\.path) == ["other.txt"])
    }

    // MARK: - Amend

    @Test func selectiveAmendKeepsUnselectedWorkOutOfTheFoldedCommit() async throws {
        let repo = try GitRepo()
        try repo.write("done.txt", "done")
        try repo.commit("Add done")
        try repo.write("extra.txt", "fold me in")
        try repo.write("pending.txt", "still cooking")

        let snapshot = await GitInspector.snapshot(at: repo.path)
        let chosen = snapshot.files.filter { $0.path == "extra.txt" }
        let error = await GitActions.commitSelected(message: "Add done and extra",
                                                    files: chosen, amend: true, at: repo.path)
        #expect(error == nil)

        #expect(repo.commitCount == 2)
        // The amended commit holds its original file and the folded one, nothing else.
        #expect(Set(repo.committedFiles) == ["done.txt", "extra.txt"])
        let after = await GitInspector.snapshot(at: repo.path)
        #expect(after.lastCommitSubject == "Add done and extra")
        #expect(after.files.map(\.path) == ["pending.txt"])
    }

    // MARK: - History

    @Test func historyListsRecentCommitsNewestFirst() async throws {
        let repo = try GitRepo()
        try repo.write("README.md", "two")
        try repo.git("commit", "-qam", "second")
        try repo.write("README.md", "three")
        try repo.git("commit", "-qam", "third")

        let history = await GitInspector.recentCommits(at: repo.path)
        #expect(history.note == nil)
        #expect(history.commits.map(\.subject) == ["third", "second", "first"])

        let newest = history.commits[0]
        #expect(newest.hash.count == 40)
        #expect(newest.hash.hasPrefix(newest.shortHash))
        #expect(newest.author == "Test")
        #expect(!newest.relativeDate.isEmpty)
    }

    @Test func historyHonoursItsLimit() async throws {
        let repo = try GitRepo()
        try repo.write("README.md", "two")
        try repo.git("commit", "-qam", "second")
        try repo.write("README.md", "three")
        try repo.git("commit", "-qam", "third")

        let history = await GitInspector.recentCommits(at: repo.path, limit: 2)
        #expect(history.commits.map(\.subject) == ["third", "second"])
    }

    @Test func historyIsEmptyBeforeTheFirstCommit() async throws {
        let repo = try GitRepo(initialCommit: false)
        let history = await GitInspector.recentCommits(at: repo.path)
        #expect(history.commits.isEmpty)
        #expect(history.note == nil)
    }
}

private extension GitRepo {
    func revision(_ ref: String) -> String {
        (try? git("rev-parse", ref)) ?? ""
    }

    // The files the newest commit touched, straight from git rather than a snapshot.
    var committedFiles: [String] {
        ((try? git("show", "--name-only", "--format=", "HEAD")) ?? "")
            .split(separator: "\n").map(String.init)
    }

    var commitCount: Int {
        Int((try? git("rev-list", "--count", "HEAD")) ?? "") ?? 0
    }

    var stagedFiles: [String] {
        ((try? git("diff", "--cached", "--name-only")) ?? "")
            .split(separator: "\n").map(String.init)
    }

}

// Stands in for the Trash: keeps what it is handed, then removes it from the repo.
private final class TrashedItems: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [(name: String, contents: String)] = []

    var names: [String] { lock.withLock { items.map(\.name) } }
    var contents: [String] { lock.withLock { items.map(\.contents) } }

    func move(_ url: URL) throws {
        // A link to a missing file has no contents to keep, only its name.
        let contents = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        try FileManager.default.removeItem(at: url)
        lock.withLock { items.append((url.lastPathComponent, contents)) }
    }
}
