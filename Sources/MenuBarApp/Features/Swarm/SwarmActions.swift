import SwiftUI
import StationCore

@MainActor
enum SwarmActions {
    // Asks the coordinator to pick up where the team stopped.
    static func resume(_ swarm: Swarm, swarms: SwarmStore, dialogs: DialogPresenter,
                       note: (_ text: String, _ icon: String) -> Void) {
        if swarms.resume(swarm.id) {
            note("Asked the coordinator to resume", "play.fill")
        } else {
            dialogs.show(.notice("Could not resume", message: "Check the coordinator's session."))
        }
    }

    // Stopping ends every turn at once, so it asks first.
    static func confirmStop(_ swarm: Swarm, swarms: SwarmStore, dialogs: DialogPresenter,
                            note: @escaping (_ text: String, _ icon: String) -> Void) {
        dialogs.show(.confirm("Stop all turns?",
                              message: "The board, worktrees and merged changes stay here. "
                                + "Resume asks the coordinator to pick up where the team stopped.",
                              action: "Stop turns", kind: .primary) {
            let stopped = swarms.stopAll(swarm.id)
            note("Stopped \(counted(stopped, "turn"))", "stop.fill")
        })
    }

    // Git can find unmerged work that would be lost with the member's checkout.
    //
    // `began` is called when the person confirms, before the members are removed, and
    // `failed` if the swarm could not be ended after all.
    static func confirmEnd(_ swarm: Swarm, sessionID: UUID, store: ProjectStore,
                           swarms: SwarmStore, dialogs: DialogPresenter,
                           began: @escaping @MainActor () -> Void = {},
                           failed: @escaping @MainActor () -> Void = {}) {
        guard !swarms.handingBack.contains(swarm.id) else { return }
        let session = store.session(swarm.host ?? sessionID)
        let workspace = session?.workspaceID.flatMap { store.workspace($0) }
        let subject = workspace.map { Dialog.Impact.Subject(name: $0.name, kind: .workspace, empty: $0.projectIDs.isEmpty) }
            ?? session.flatMap { store.project($0.projectID) }.map { Dialog.Impact.Subject(name: $0.name) }
        let members = swarm.team.filter { !$0.removed }
        // A swarm with a coordinator of its own loses that coordinator and its worktree
        // too, and with them any merged work the owning session was never given.
        let owned = swarm.host != nil
        let base = swarms.baseBranch(of: swarm.owner)
        Task {
            let unmerged = await swarms.unmerged(in: swarm.id)
            let notHandedBack = owned ? await swarms.notHandedBack(swarm.id) : false
            guard swarms.swarm(swarm.id)?.handedBackAt == swarm.handedBackAt,
                  !swarms.handingBack.contains(swarm.id) else { return }
            var rows: [Dialog.Impact.Row] = []
            if owned, swarm.handedBackAt == nil, swarm.report != nil {
                rows.append(.init(title: "The report awaiting handover", detail: ""))
            }
            if !members.isEmpty {
                let names = members.prefix(2).map { "@\($0.name)" }.joined(separator: " ")
                    + (members.count > 2 ? " +\(members.count - 2)" : "")
                rows.append(.init(title: counted(members.count, "member session"), detail: names))
                rows.append(.init(title: "Member worktrees and scratch folders", detail: ""))
            }
            if owned {
                rows.append(.init(title: "The coordinator, its thread and its worktree", detail: ""))
            }
            rows.append(.init(title: "The board and its \(counted(swarm.posts.count, "post"))", detail: ""))
            rows.append(.init(title: "This session and its conversation", detail: "", kept: true))
            if owned {
                rows.append(.init(title: "The other swarms in this session", detail: "", kept: true))
                if swarm.handedBackAt != nil {
                    rows.append(.init(title: "The handover in chat", detail: "", kept: true))
                }
                if swarm.handBackRanges?.isEmpty != true {
                    rows.append(.init(title: "Changes already merged into the session's checkout", detail: "", kept: true))
                }
            } else {
                rows.append(.init(title: "Everything already merged into \(base ?? "this session's checkout")",
                                  detail: "", kept: true))
            }
            var warnings: [String] = []
            if !unmerged.isEmpty {
                warnings.append("\(unmerged.map { "@" + $0 }.joined(separator: ", ")) "
                    + (unmerged.count == 1 ? "has" : "have")
                    + " work that is not merged. It is deleted with the worktree and cannot be restored.")
            }
            if notHandedBack {
                warnings.append("The swarm's merged work has not been handed back to this session. "
                    + "It is deleted with the coordinator's worktree and cannot be restored.")
            } else if owned, swarm.report != nil, swarm.handedBackAt == nil {
                warnings.append("The coordinator's report has not been handed back to this session. "
                    + "It goes with the board and cannot be restored.")
            }
            let warning = warnings.isEmpty ? "Deleted conversations and board history cannot be restored."
                : warnings.joined(separator: " ")
            dialogs.show(.impact("End \(owned ? swarm.label : "this swarm")?",
                                 message: owned ? "The swarm leaves this session. Its line in the chat stays."
                                     : "The coordinator goes back to being an ordinary session.",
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
