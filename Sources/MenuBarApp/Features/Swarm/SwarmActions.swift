import SwiftUI
import StationCore

@MainActor
enum SwarmActions {
    // A second run needs its own checkout. Creating it only on Start lets Cancel
    // leave the original session and its worktrees alone.
    static func createCoordinator(from lead: ChatSession, store: ProjectStore,
                                  worktrees: WorktreeOperations = .live) async -> Result<ChatSession, SessionLifecycle.Failure> {
        let id = UUID()
        if let workspaceID = lead.workspaceID, let workspace = store.workspace(workspaceID) {
            let projects = store.checkoutProjects(for: lead).map {
                WorkspaceProjectChoice(projectID: $0.projectID, useWorktree: true, base: $0.worktreeBranch)
            }
            let choice = WorkspaceSessionChoice(sessionID: id, projects: projects, agent: lead.agent,
                                                model: lead.settings?.model, agentAvatarName: lead.agentAvatarName,
                                                copyingLayout: true)
            return await SessionLifecycle.createWorkspaceSession(choice, in: workspace, store: store, worktrees: worktrees)
        }
        guard let project = store.project(lead.projectID), lead.workspaceID == nil else {
            return .failure(.init(title: "Could not start", message: "The project or workspace is no longer available."))
        }
        return await SessionLifecycle.createWorktreeSession(
            in: project, id: id, base: lead.worktreeBranch, agent: lead.agent, model: lead.settings?.model,
            agentAvatarName: lead.agentAvatarName, store: store, worktrees: worktrees)
    }

    // Git can find unmerged work that would be lost with the member's checkout.
    //
    // `began` is called when the person confirms, before the members are removed, and
    // `failed` if the swarm could not be ended after all.
    static func confirmEnd(_ swarm: Swarm, sessionID: UUID, store: ProjectStore,
                           swarms: SwarmStore, dialogs: DialogPresenter,
                           began: @escaping @MainActor () -> Void = {},
                           failed: @escaping @MainActor () -> Void = {}) {
        let session = store.session(sessionID)
        let workspace = session?.workspaceID.flatMap { store.workspace($0) }
        let subject = workspace.map { Dialog.Impact.Subject(name: $0.name, kind: .workspace, empty: $0.projectIDs.isEmpty) }
            ?? session.flatMap { store.project($0.projectID) }.map { Dialog.Impact.Subject(name: $0.name) }
        let members = swarm.team.filter { !$0.removed }
        let base = swarms.baseBranch(of: swarm.id)
        Task {
            let unmerged = await swarms.unmerged(in: swarm.id)
            var rows: [Dialog.Impact.Row] = []
            if !members.isEmpty {
                let names = members.prefix(2).map { "@\($0.name)" }.joined(separator: " ")
                    + (members.count > 2 ? " +\(members.count - 2)" : "")
                rows.append(.init(title: counted(members.count, "member session"), detail: names))
                rows.append(.init(title: "Member worktrees and scratch folders", detail: ""))
            }
            rows.append(.init(title: "The board and its \(counted(swarm.posts.count, "post"))", detail: ""))
            rows.append(.init(title: "This session and its conversation", detail: "", kept: true))
            rows.append(.init(title: "Everything already merged into \(base ?? "this session's checkout")",
                              detail: "", kept: true))
            let warning = unmerged.isEmpty ? "Deleted conversations and board history cannot be restored."
                : "\(unmerged.map { "@" + $0 }.joined(separator: ", ")) "
                    + (unmerged.count == 1 ? "has" : "have")
                    + " work that is not merged. It is deleted with the worktree and cannot be restored."
            dialogs.show(.impact("End this swarm?",
                                 message: "The coordinator goes back to being an ordinary session.",
                                 subject: subject, rows: rows, warning: warning, action: "End swarm") {
                began()
                Task {
                    if case .failure(let failure) = await swarms.end(swarm.id) {
                        failed()
                        dialogs.show(.notice("Could not end the swarm", message: failure.message))
                    }
                }
            })
        }
    }

}
