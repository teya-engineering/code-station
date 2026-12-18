import Foundation

package struct WorkspaceSessionChoice: Equatable {
    package var sessionID: UUID
    package var projects: [WorkspaceProjectChoice]
    package var agent: AgentKind
    package var model: String? = nil
    package var agentAvatarName: String? = nil
    package var mode: SessionMode = .chat
    package var branch: String? = nil
    // The projects are copied from an existing session, so the first one leads even if
    // the workspace's own lead has changed since.
    package var copyingLayout = false
    package var opens = true

    package init(sessionID: UUID, projects: [WorkspaceProjectChoice], agent: AgentKind, model: String? = nil, agentAvatarName: String? = nil, mode: SessionMode = .chat, branch: String? = nil, copyingLayout: Bool = false, opens: Bool = true) {
        self.sessionID = sessionID
        self.projects = projects
        self.agent = agent
        self.model = model
        self.agentAvatarName = agentAvatarName
        self.mode = mode
        self.branch = branch
        self.copyingLayout = copyingLayout
        self.opens = opens
    }
}

package struct WorkspaceProjectChoice: Equatable {
    package var projectID: UUID
    package var useWorktree: Bool
    // The ref this project's worktree forks from; without one it forks from whatever
    // the project folder has checked out.
    package var base: String? = nil
    // The project folder's uncommitted work is copied into the new worktree.
    package var carryChanges = false

    package init(projectID: UUID, useWorktree: Bool, base: String? = nil, carryChanges: Bool = false) {
        self.projectID = projectID
        self.useWorktree = useWorktree
        self.base = base
        self.carryChanges = carryChanges
    }
}
