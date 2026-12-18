import Foundation
import StationCore

// Deleting a workspace. The action is offered from the sidebar's context menu and from the
// foot of the workspace's own screen, and both take the same things away with it - every
// session in it, their worktrees, any generated Design files - while the projects it
// groups stay where they are. The description and the work live here rather than in each
// of them: a promise kept in one copy and forgotten in another is a promise the app breaks.
@MainActor
enum WorkspaceRemoval {

    // The removal end to end: ask, do the work, and say so if any of it failed. A caller
    // that borrowed only a piece of this would be one forgotten error report away from a
    // button that looks like it did nothing.
    static func confirm(_ workspace: ProjectWorkspace, in store: ProjectStore,
                        runner: SessionRunner, dialogs: DialogPresenter,
                        worktrees: WorktreeOperations = .live) {
        dialogs.show(confirmation(for: workspace, in: store) {
            Task {
                if case .failure(let failure) = await run(workspace, in: store, runner: runner,
                                                          worktrees: worktrees) {
                    dialogs.show(.notice(failure.title, message: failure.message))
                }
            }
        })
    }

    // A workspace is only a grouping of folders added elsewhere, so the projects stay. Its
    // sessions cannot exist outside it and go with it, worktrees and all, and so does the
    // folder the app made for sessions that had no project.
    static func confirmation(for workspace: ProjectWorkspace, in store: ProjectStore,
                             onConfirm: @escaping () -> Void) -> Dialog {
        let sessions = store.sessions(in: workspace.id)
        let count = sessions.count
        let designs = sessions.count { store.hasDesignArtifacts(for: $0) }
        let worktreeCount = sessions.reduce(0) {
            $0 + store.checkoutProjects(for: $1).compactMap(\.ownedWorktreePath).count
        }
        let projectNames = workspace.projectIDs.compactMap { store.project($0)?.name }

        var rows = [Dialog.Impact.Row(
            title: "\(counted(count, "session")) and \(counted(worktreeCount, "worktree"))",
            detail: count == 0 ? "No sessions or worktrees to remove."
                : "Session history is removed from Code Station."
                    + (worktreeCount > 0 ? " Worktrees are removed from disk." : ""))]
        if designs > 0 {
            rows.append(.init(title: "Generated Design files",
                              detail: "Permanently removed from \(counted(designs, "session"))."))
        }
        let hasOwnFolder = workspace.homeProjectID.flatMap(store.project) != nil
        if hasOwnFolder {
            rows.append(.init(title: "The workspace's own folder",
                              detail: "Deleted from disk, with any files its sessions left in it."))
        }
        // A workspace with nothing in it has no project of its own to name.
        rows.append(projectNames.isEmpty
            ? .init(title: "Your projects stay",
                    detail: "Projects and their folders are not touched.", kept: true)
            : .init(title: projectNames.count == 1 ? "Its project stays" : "Its projects stay",
                    detail: projectNames.joined(separator: ", "), kept: true))
        let warning: String? = if hasOwnFolder {
            "Session history and the workspace's own folder cannot be restored."
        } else if count > 0 {
            "Session history cannot be restored."
        } else {
            nil
        }

        return .impact("Delete \(workspace.name)?",
                       message: "This workspace and its sessions will leave Code Station.",
                       subject: .init(name: workspace.name, kind: .workspace, empty: workspace.projectIDs.isEmpty),
                       rows: rows, warning: warning,
                       action: "Delete workspace", handler: onConfirm)
    }

    // Sessions first, workspace last: a session that refuses to go keeps the workspace it
    // belongs to, so a worktree that cannot be removed is never left behind as a checkout
    // nothing points at.
    static func run(_ workspace: ProjectWorkspace, in store: ProjectStore, runner: SessionRunner,
                    worktrees: WorktreeOperations = .live) async
        -> Result<Void, SessionLifecycle.Failure> {
        let result = await SessionRemoval.run(store.sessions(in: workspace.id), in: store,
                                              runner: runner, worktrees: worktrees)
        if case .success = result { store.removeWorkspace(workspace.id) }
        return result
    }
}
