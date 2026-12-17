import Foundation

struct WorkspaceSessionChoice: Equatable {
    var sessionID: UUID
    var projects: [WorkspaceProjectChoice]
    var agent: AgentKind
    var model: String? = nil
    var agentAvatarName: String? = nil
    var mode: SessionMode = .chat
    var branch: String? = nil
    // The projects are copied from an existing session, so the first one leads even if
    // the workspace's own lead has changed since.
    var copyingLayout = false
}

struct WorkspaceProjectChoice: Equatable {
    var projectID: UUID
    var useWorktree: Bool
    // The ref this project's worktree forks from; without one it forks from whatever
    // the project folder has checked out.
    var base: String? = nil
    // The project folder's uncommitted work is copied into the new worktree.
    var carryChanges = false
}
