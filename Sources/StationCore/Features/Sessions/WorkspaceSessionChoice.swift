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
    // Nil when nobody was asked, and the session then knows every board of its workspace.
    package var boards: SessionBoardChoice? = nil
    // Nil or blank leaves the session to be named after its first prompt.
    package var title: String? = nil

    package init(sessionID: UUID, projects: [WorkspaceProjectChoice], agent: AgentKind, model: String? = nil, agentAvatarName: String? = nil, mode: SessionMode = .chat, branch: String? = nil, copyingLayout: Bool = false, opens: Bool = true, boards: SessionBoardChoice? = nil, title: String? = nil) {
        self.title = title
        self.boards = boards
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

// The message boards the person ticked for a new session, and the ones they left out.
package struct SessionBoardChoice: Equatable, Sendable {
    package var known: [UUID]
    package var skipped: [UUID]

    package init(known: [UUID], skipped: [UUID]) {
        self.known = known
        self.skipped = skipped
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
