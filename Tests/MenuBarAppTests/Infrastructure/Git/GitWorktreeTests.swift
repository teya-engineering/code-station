import Foundation
import Testing
@testable import MenuBarApp
@testable import StationCore

// Naming a worktree. The new session sheet shows the branch and folder before either
// exists, so what it shows has to be exactly what gets created.
struct GitWorktreeTests {

    private let sessionID = UUID(uuidString: "4F2AB8C1-0000-0000-0000-000000000000")!

    @Test func namesTheBranchAfterTheSession() {
        let plan = GitWorktree.plan(projectName: "Project A", sessionID: sessionID)
        #expect(plan.branch == "code-station/4f2ab8c1")
    }

    // The folder sits next to other worktrees in one directory, so it carries the project
    // name to stay recognisable and the session id to stay unique.
    @Test func keepsTheProjectRecognisableInTheFolderName() {
        let plan = GitWorktree.plan(projectName: "Project A", sessionID: sessionID)
        #expect(plan.path.hasSuffix("/Project-A-4f2ab8c1"))
        #expect(plan.path.hasPrefix(GitWorktree.baseDirectory.path))
    }

    @Test func keepsToolWorkingDirectoriesOutOfApplicationSupport() {
        let plan = GitWorktree.plan(projectName: "Project A", sessionID: sessionID)

        #expect(GitWorktree.baseDirectory.path.hasSuffix("/.code-station/worktrees"))
        #expect(!plan.path.contains("Application Support"))
        #expect(!plan.path.contains(" "))
    }

    @Test func ownsCurrentAndLegacyWorktreesAtPathBoundaries() {
        let current = GitWorktree.baseDirectory.appendingPathComponent("project-12345678").path
        let legacy = GitWorktree.legacyBaseDirectory
            .appendingPathComponent("project-12345678").path

        #expect(GitWorktree.owns(current))
        #expect(GitWorktree.owns(legacy))
        #expect(!GitWorktree.owns(GitWorktree.baseDirectory.path + "-copy/project"))
        #expect(!GitWorktree.owns(GitWorktree.legacyBaseDirectory.path + "-copy/project"))
    }

    // A name is a folder name here, so anything that is not a letter or a number becomes
    // a dash rather than a slash or a space in a path.
    @Test func replacesAnythingThatWouldUpsetAPath() {
        let plan = GitWorktree.plan(projectName: "api/v2 (old)", sessionID: sessionID)
        #expect(plan.path.hasSuffix("/api-v2--old--4f2ab8c1"))
    }

    @Test func groupsWorkspaceCheckoutsUnderTheSession() {
        let projectID = UUID(uuidString: "AABBCCDD-0000-0000-0000-000000000000")!
        let plan = GitWorktree.plan(projectName: "Project A", projectID: projectID,
                                    sessionID: sessionID)

        #expect(plan.path.hasSuffix("/4f2ab8c1/Project-A-aabbccdd"))
        #expect(plan.branch == "code-station/4f2ab8c1")
    }

    @Test func aChosenBranchKeepsTheFolderNamedAfterTheSession() {
        let projectID = UUID(uuidString: "AABBCCDD-0000-0000-0000-000000000000")!
        let single = GitWorktree.plan(projectName: "Project A", sessionID: sessionID,
                                      branch: "feature/login")
        let workspace = GitWorktree.plan(projectName: "Project A", projectID: projectID,
                                         sessionID: sessionID, branch: "feature/login")

        #expect(single.branch == "feature/login")
        #expect(single.path.hasSuffix("/Project-A-4f2ab8c1"))
        #expect(workspace.branch == "feature/login")
        #expect(workspace.path.hasSuffix("/4f2ab8c1/Project-A-aabbccdd"))
    }

    @Test func readsRegisteredWorktreePathsAndBranches() {
        let output = [
            "worktree /repo", "HEAD abc", "branch refs/heads/main", "",
            "worktree /worktrees/one", "HEAD def", "branch refs/heads/code-station/one", "",
            "worktree /worktrees/detached", "HEAD fed", "detached", ""
        ].joined(separator: "\0")

        let worktrees = GitWorktree.parseWorktreeList(output)

        #expect(worktrees.count == 3)
        #expect(worktrees[0].path == "/repo")
        #expect(worktrees[0].branch == "main")
        #expect(worktrees[1].path == "/worktrees/one")
        #expect(worktrees[1].branch == "code-station/one")
        #expect(worktrees[2].path == "/worktrees/detached")
        #expect(worktrees[2].branch == nil)
    }
}
