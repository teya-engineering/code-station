import Foundation

// A checkout a session records whose folder is no longer on disk, and which the app still
// has what it needs to build again. Worked out once, so the banner that offers the rebuild,
// the confirmation that describes it and the rebuild itself all speak about the same set of
// folders rather than each deciding for itself.
package struct LostCheckout: Equatable, Sendable {
    package let path: String
    package let branch: String
    package let projectPath: String

    package init(path: String, branch: String, projectPath: String) {
        self.path = path
        self.branch = branch
        self.projectPath = projectPath
    }
}

// A lost checkout paired with where its commits would come from. That pairing is the whole
// of what a rebuild can honestly promise, so it is made before the offer and carried
// through to the work.
package struct PlannedRebuild: Equatable, Sendable {
    package let checkout: LostCheckout
    package let source: GitWorktree.RestoreSource

    package init(checkout: LostCheckout, source: GitWorktree.RestoreSource) {
        self.checkout = checkout
        self.source = source
    }
}

package struct WorktreeOperations: Sendable {
    package let addProject: @Sendable (String, String, UUID, String?, String?) async
        -> Result<GitWorktree.Created, GitWorktree.Failure>
    package let addWorkspaceProject: @Sendable (String, String, UUID, UUID, String?, String?) async
        -> Result<GitWorktree.Created, GitWorktree.Failure>
    package let remove: @Sendable (String, String?, String?) async
        -> Result<Void, GitWorktree.Failure>
    // Defaulted, unlike its neighbours, so the stubs that only ever add or remove a worktree
    // do not have to name an operation they never reach.
    package var restore: @Sendable (PlannedRebuild) async -> Result<Void, GitWorktree.Failure> = {
        await GitWorktree.restore(worktreePath: $0.checkout.path, branch: $0.checkout.branch,
                                  projectPath: $0.checkout.projectPath, from: $0.source)
    }
    // Copies a project folder's uncommitted work (the first path) into a new worktree (the second).
    package var carry: @Sendable (String, String) async -> GitCarryOver.Outcome = {
        await GitCarryOver.apply(from: $0, to: $1)
    }

    package static let live = WorktreeOperations(
        addProject: { path, name, sessionID, base, branch in
            await GitWorktree.add(projectPath: path, projectName: name,
                                  sessionID: sessionID, from: base, branch: branch)
        },
        addWorkspaceProject: { path, name, projectID, sessionID, base, branch in
            await GitWorktree.add(projectPath: path, projectName: name,
                                  projectID: projectID, sessionID: sessionID, from: base,
                                  branch: branch)
        },
        remove: { worktree, project, branch in
            await GitWorktree.remove(worktreePath: worktree,
                                     projectPath: project, branch: branch)
        })
}

@MainActor
package enum SessionLifecycle {
    package struct Failure: Error, Equatable {
        package let title: String
        package let message: String

        package init(title: String, message: String) {
            self.title = title
            self.message = message
        }
    }

    package static func createWorktreeSession(in project: Project, id sessionID: UUID,
                                      base: String?, branch: String? = nil,
                                      agent: AgentKind = .claudeCode,
                                      model: String? = nil, agentAvatarName: String? = nil,
                                      mode: SessionMode = .chat,
                                      carryChanges: Bool = false,
                                      opens: Bool = true,
                                      title: String? = nil,
                                      store: ProjectStore,
                                      composer: SessionComposerStore? = nil,
                                      worktrees: WorktreeOperations = .live) async
        -> Result<ChatSession, Failure> {
        guard store.project(project.id) != nil else {
            return .failure(Failure(
                title: "Could not create the session",
                message: "The project is no longer in the app."))
        }

        let planned = GitWorktree.plan(projectName: project.name, sessionID: sessionID,
                                       branch: branch)
        var reservations = [planned.path]
        store.reserveWorktree(at: planned.path, for: project.id)
        defer {
            for path in reservations {
                store.releaseWorktreeReservation(at: path, for: project.id)
            }
        }

        switch await worktrees.addProject(project.path, project.name, sessionID, base, branch) {
        case .failure(let failure):
            return .failure(Failure(title: "Could not create a worktree",
                                    message: failure.message))
        case .success(let created):
            if !reservations.contains(created.path) {
                reservations.append(created.path)
                store.reserveWorktree(at: created.path, for: project.id)
            }
            let worktree = CreatedWorktree(path: created.path, projectPath: project.path,
                                           branch: created.branch)
            let note = carryChanges
                ? await worktrees.carry(project.path, created.path)
                    .agentNote(projectPath: project.path, base: base)
                : nil
            guard store.project(project.id) != nil else {
                return await creationFailure("The project is no longer in the app.",
                                             created: [worktree], worktrees: worktrees)
            }
            switch store.insertSession(in: project.id,
                                       worktreePath: created.path,
                                       worktreeBranch: created.branch,
                                       seed: .init(id: sessionID, agent: agent, model: model,
                                                   agentAvatarName: agentAvatarName,
                                                   mode: mode, opens: opens, title: title)) {
            case .success(let session):
                if let note { composer?.editDraft(session.id) { $0.text = note } }
                return .success(session)
            case .failure(let failure):
                return await creationFailure(failure.message,
                                             title: "Could not save the session",
                                             created: [worktree], worktrees: worktrees)
            }
        }
    }

    package static func createWorkspaceSession(_ choice: WorkspaceSessionChoice,
                                       in workspace: ProjectWorkspace,
                                       store: ProjectStore,
                                       composer: SessionComposerStore? = nil,
                                       worktrees: WorktreeOperations = .live) async
        -> Result<ChatSession, Failure> {
        var checkouts: [SessionProject] = []
        var notes: [String] = []
        var created: [CreatedWorktree] = []
        var reservations: [(projectID: UUID, path: String)] = []
        defer {
            for reservation in reservations {
                store.releaseWorktreeReservation(at: reservation.path,
                                                 for: reservation.projectID)
            }
        }

        for selected in choice.projects {
            guard let project = store.project(selected.projectID) else {
                return await creationFailure(
                    "One of the workspace projects is no longer in the app.",
                    created: created, worktrees: worktrees)
            }

            guard selected.useWorktree else {
                checkouts.append(SessionProject(projectID: project.id,
                                                worktreePath: nil,
                                                worktreeBranch: nil))
                continue
            }

            let planned = GitWorktree.plan(projectName: project.name, projectID: project.id,
                                           sessionID: choice.sessionID, branch: choice.branch)
            store.reserveWorktree(at: planned.path, for: project.id)
            reservations.append((project.id, planned.path))
            switch await worktrees.addWorkspaceProject(
                project.path, project.name, project.id, choice.sessionID, selected.base,
                choice.branch) {
            case .success(let worktree):
                if worktree.path != planned.path {
                    store.reserveWorktree(at: worktree.path, for: project.id)
                    reservations.append((project.id, worktree.path))
                }
                checkouts.append(SessionProject(projectID: project.id,
                                                worktreePath: worktree.path,
                                                worktreeBranch: worktree.branch))
                created.append(CreatedWorktree(path: worktree.path,
                                               projectPath: project.path,
                                               branch: worktree.branch))
                if selected.carryChanges,
                   let note = await worktrees.carry(project.path, worktree.path)
                       .agentNote(projectPath: project.path, base: selected.base) {
                    notes.append(note)
                }
            case .failure(let failure):
                return await creationFailure(
                    failure.message,
                    title: "Could not create a worktree for \(project.name)",
                    created: created, worktrees: worktrees)
            }
        }

        guard store.workspace(workspace.id) != nil else {
            return await creationFailure(
                "The workspace is no longer in the app.",
                created: created, worktrees: worktrees)
        }

        switch store.insertSession(in: workspace.id, projects: checkouts,
                                   copyingLayout: choice.copyingLayout,
                                   seed: .init(id: choice.sessionID, agent: choice.agent,
                                               model: choice.model,
                                               agentAvatarName: choice.agentAvatarName,
                                               mode: choice.mode, opens: choice.opens,
                                               title: choice.title)) {
        case .success(let session):
            if !notes.isEmpty {
                composer?.editDraft(session.id) { $0.text = notes.joined(separator: "\n\n") }
            }
            return .success(session)
        case .failure(let failure):
            return await creationFailure(
                failure.message,
                title: "Could not save the session",
                created: created, worktrees: worktrees)
        }
    }

    // `existing` attaches a worktree that is already on disk, such as one the agent made
    // while working in the project, instead of the folder or a new worktree.
    package static func attachProject(_ project: Project, to session: ChatSession,
                              useWorktree: Bool, base: String?, carryChanges: Bool,
                              newWorkspaceRemovalDays: Int?,
                              existing: SessionProject? = nil,
                              store: ProjectStore,
                              composer: SessionComposerStore? = nil,
                              worktrees: WorktreeOperations = .live) async
        -> Result<ChatSession, Failure> {
        var checkout = existing
            ?? SessionProject(projectID: project.id, worktreePath: nil, worktreeBranch: nil)
        var created: [CreatedWorktree] = []
        var carried: String?
        var reservations: [String] = []
        defer {
            for path in reservations {
                store.releaseWorktreeReservation(at: path, for: project.id)
            }
        }

        if useWorktree, existing == nil {
            let branch = store.checkoutProjects(for: session).lazy.compactMap(\.worktreeBranch).first
            let planned = GitWorktree.plan(projectName: project.name, projectID: project.id,
                                           sessionID: session.id, branch: branch)
            reservations.append(planned.path)
            store.reserveWorktree(at: planned.path, for: project.id)
            switch await worktrees.addWorkspaceProject(project.path, project.name, project.id,
                                                       session.id, base, branch) {
            case .failure(let failure):
                return .failure(Failure(title: "Could not create a worktree for \(project.name)",
                                        message: failure.message))
            case .success(let worktree):
                if !reservations.contains(worktree.path) {
                    reservations.append(worktree.path)
                    store.reserveWorktree(at: worktree.path, for: project.id)
                }
                checkout.worktreePath = worktree.path
                checkout.worktreeBranch = worktree.branch
                created = [CreatedWorktree(path: worktree.path, projectPath: project.path,
                                           branch: worktree.branch)]
                if carryChanges {
                    carried = await worktrees.carry(project.path, worktree.path)
                        .agentNote(projectPath: project.path, base: base)
                }
            }
        }

        switch store.attachProject(checkout, toSession: session.id,
                                   newWorkspaceRemovalDays: newWorkspaceRemovalDays) {
        case .success(let updated):
            let path = checkout.worktreePath ?? project.path
            let note = (["I attached \(project.name) to this session at \(path). Before editing "
                + "it, read the AGENTS.md or CLAUDE.md files that apply inside it."]
                + [carried].compactMap { $0 }).joined(separator: "\n\n")
            let conversationIDs = [session.id] + [store.designSession(for: session.id)?.id].compactMap { $0 }
            for conversationID in conversationIDs {
                composer?.editDraft(conversationID) {
                    $0.text = $0.text.isEmpty ? note : note + "\n\n" + $0.text
                }
            }

            return .success(updated)
        case .failure(let failure):
            return await creationFailure(failure.message, title: "Could not attach \(project.name)",
                                         created: created, worktrees: worktrees)
        }
    }

    package static func remove(_ session: ChatSession, from store: ProjectStore,
                       runner: SessionRunner,
                       worktrees: WorktreeOperations = .live) async -> Result<Void, Failure> {
        guard let current = store.session(session.id) else { return .success(()) }
        let design = current.isDesignSession ? nil : store.designSession(for: current.id)
        guard runner.beginRemoval(current.id) else {
            return .failure(Failure(
                title: "Could not delete the session",
                message: "Stop this session before deleting it."))
        }
        if let design {
            guard runner.beginRemoval(design.id) else {
                runner.cancelRemoval(current.id)
                return .failure(Failure(
                    title: "Could not delete the session",
                    message: "Stop its Design session before deleting it."))
            }
            switch store.removeSession(design.id) {
            case .success:
                runner.finishRemoval(design.id)
            case .failure(let failure):
                runner.cancelRemoval(design.id)
                runner.cancelRemoval(current.id)
                return .failure(Failure(title: "Could not delete the Design session",
                                        message: failure.message))
            }
        }
        let pending: PendingSessionRemoval
        switch store.prepareSessionRemoval(current.id) {
        case .success(let prepared):
            pending = prepared
            runner.finishRemoval(current.id)
        case .failure(let failure):
            runner.cancelRemoval(current.id)
            return .failure(Failure(title: "Could not delete the session",
                                    message: failure.message))
        }

        return await finish(pending, in: store, worktrees: worktrees)
    }

    // MARK: - Rebuilding a lost checkout

    // Every folder the session works in that is not there any more, in the order the session
    // lists them. A handful of stat calls, cheap enough to keep asking on a timer.
    package static func missingDirectories(of session: ChatSession, in store: ProjectStore) -> [String] {
        store.workingDirectories(for: session).filter {
            !FileManager.default.fileExists(atPath: $0)
        }
    }

    // The lost folders a rebuild could put back, which is fewer than the folders that are
    // gone. A workspace member checked out in the project folder itself has no worktree of
    // its own, so there is nothing here to rebuild: putting the user's own directory back is
    // not something the app can offer.
    package static func rebuildableCheckouts(of session: ChatSession,
                                     in store: ProjectStore) -> [LostCheckout] {
        store.checkoutProjects(for: session).compactMap { checkout in
            // A borrowed worktree is not the session's to put back.
            guard let path = checkout.ownedWorktreePath,
                  !FileManager.default.fileExists(atPath: path),
                  let branch = checkout.worktreeBranch,
                  let project = store.project(checkout.projectID),
                  FileManager.default.fileExists(atPath: project.path) else { return nil }
            return LostCheckout(path: path, branch: branch, projectPath: project.path)
        }
    }

    // Asked before the rebuild is offered, so the confirmation can name the source, and
    // handed to `rebuild` unchanged so the work matches the description. A checkout git
    // cannot answer for drops out: with no answer there is nothing honest to promise.
    package static func planRebuild(_ checkouts: [LostCheckout],
                            source: (String, String) async -> GitWorktree.RestoreSource?
                                = { await GitWorktree.restoreSource(of: $0, projectPath: $1) })
        async -> [PlannedRebuild] {
        var plan: [PlannedRebuild] = []
        for checkout in checkouts {
            guard let found = await source(checkout.branch, checkout.projectPath) else { continue }
            plan.append(PlannedRebuild(checkout: checkout, source: found))
        }
        return plan
    }

    // Nothing is written to the store, which is the point: `GitWorktree.plan` derives a
    // checkout's path and branch from the session id, so what comes back is what the session
    // already records, and a record that was never wrong does not need correcting. The
    // conversation keeps its history because the session was never replaced.
    package static func rebuild(_ plan: [PlannedRebuild],
                        worktrees: WorktreeOperations = .live) async -> Result<Void, Failure> {
        var failures: [String] = []
        for step in plan {
            if case .failure(let failure) = await worktrees.restore(step) {
                failures.append(failure.message)
            }
        }
        guard failures.isEmpty else {
            return .failure(Failure(
                title: failures.count == plan.count ? "Could not rebuild the checkout"
                                                    : "Only some folders came back",
                message: failures.joined(separator: "\n")))
        }
        return .success(())
    }

    // Where the work comes from goes first and is named. Someone pressing the button is
    // asking one question - do I get my commits back - and a sentence about consequences
    // that reads the same whichever case they are in does not answer it.
    package static func rebuildMessage(for plan: [PlannedRebuild]) -> String {
        if plan.count == 1, let only = plan.first {
            let branch = only.checkout.branch
            switch only.source {
            case .localBranch:
                return "\(branch) is still on this machine, so its commits come back. "
                    + "Anything never committed is gone."
            case .remoteBranch(let ref):
                return "\(branch) is gone from this machine, but \(shortRef(ref)) still has it, "
                    + "so its commits come back. Anything never committed is gone."
            case .projectHead:
                return "\(branch) is gone from this machine and from every remote. The folder "
                    + "starts from the project's current checkout, and work committed only on "
                    + "that branch cannot be recovered."
            }
        }

        let kept = plan.count { $0.source.keepsCommits }
        let lost = plan.count - kept
        var lines: [String] = []
        if kept > 0 {
            lines.append(kept == 1
                ? "One still has its branch, here or on a remote, so its commits come back."
                : "\(kept) still have their branch, here or on a remote, so their commits "
                    + "come back.")
        }
        if lost > 0 {
            lines.append((lost == 1 ? "One has lost its branch everywhere and starts"
                                    : "\(lost) have lost their branch everywhere and start")
                + " from the project's current checkout. Work committed only there cannot be "
                + "recovered.")
        }
        return lines.joined(separator: "\n\n")
    }

    // refs/remotes/origin/code-station/abc reads as origin/code-station/abc, the name git uses
    // everywhere else the reader sees it.
    private static func shortRef(_ ref: String) -> String {
        let prefix = "refs/remotes/"
        return ref.hasPrefix(prefix) ? String(ref.dropFirst(prefix.count)) : ref
    }

    @discardableResult
    package static func resumePendingRemovals(
        in store: ProjectStore,
        worktrees: WorktreeOperations = .live
    ) async -> [Failure] {
        // Checkouts moved aside by the last run are unlinked from here, since a deletion
        // the app was killed part way through leaves the folder waiting rather than gone.
        WorktreeTrash.empty()
        var failures: [Failure] = []
        for pending in store.pendingSessionRemovals {
            if case .failure(let failure) = await finish(
                pending, in: store, worktrees: worktrees) {
                failures.append(failure)
            }
        }
        return failures
    }

    private static func finish(
        _ pending: PendingSessionRemoval,
        in store: ProjectStore,
        worktrees: WorktreeOperations
    ) async -> Result<Void, Failure> {
        var failures: [String] = []
        for removal in pending.worktrees {
            switch await worktrees.remove(removal.path, removal.projectPath, removal.branch) {
            case .success:
                break
            case .failure(let failure):
                failures.append(failure.message)
            }
        }
        guard failures.isEmpty else {
            return .failure(Failure(
                title: "Could not delete the session",
                message: failures.joined(separator: "\n")
                    + "\nThe deletion is saved and will be retried when the app opens."))
        }

        switch store.finishSessionRemoval(pending.id) {
        case .success:
            return .success(())
        case .failure(let failure):
            return .failure(Failure(title: "Could not finish deleting the session",
                                    message: failure.message))
        }
    }

    private struct CreatedWorktree {
        package let path: String
        package let projectPath: String?
        package let branch: String?
    }

    // A session or checkout that could not be made leaves nothing behind: the worktrees
    // made for it go too, newest first, and a cleanup that fails is said alongside the reason.
    private static func creationFailure(
        _ message: String,
        title: String = "Could not create the session",
        created: [CreatedWorktree],
        worktrees: WorktreeOperations
    ) async -> Result<ChatSession, Failure> {
        var cleanupFailures: [String] = []
        for worktree in created.reversed() {
            if case .failure(let failure) = await worktrees.remove(
                worktree.path, worktree.projectPath, worktree.branch) {
                cleanupFailures.append(failure.message)
            }
        }
        let detail = cleanupFailures.isEmpty
            ? message
            : message + " Cleanup also failed: " + cleanupFailures.joined(separator: " ")
        return .failure(Failure(title: title, message: detail))
    }
}
