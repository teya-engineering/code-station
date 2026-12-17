import SwiftUI
import StationCore

@MainActor
enum SwarmActions {
    // Ending takes the members, their worktrees and the board. The dialog is built once
    // git has said whether any member still holds work that was never merged, since that
    // work is the one thing that cannot be had back.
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
                rows.append(.init(title: "\(counted(members.count, "member session")) and their worktrees",
                                  detail: names))
            }
            rows.append(.init(title: "The board and its \(counted(swarm.posts.count, "post"))", detail: ""))
            rows.append(.init(title: "This session and its conversation", detail: "", kept: true))
            rows.append(.init(title: "Everything already merged into \(base ?? "this session's checkout")",
                              detail: "", kept: true))
            let warning = unmerged.isEmpty ? nil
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
