import Foundation

// A workspace is a reusable group of projects and plain folders, and may hold none. The
// lead member supplies the working directory for every session, while the others are
// attached to the agent. A workspace with no member works in a folder of its own, and
// one with members can be set to do the same, with every member attached.
// Membership is stored here, but each session takes its own snapshot so changing a
// workspace never changes where an existing conversation runs.
package struct ProjectWorkspace: Identifiable, Codable, Equatable, Sendable {
    package var id: UUID
    package var name: String
    package var projectIDs: [UUID]
    // Nil while the workspace has no member, or while it works in its own folder.
    package var leadProjectID: UUID?
    // Sessions work in the workspace's own folder even though it has members, which are
    // all attached and none of which leads. It keeps a first member from taking the lead.
    package var worksInOwnFolder: Bool
    // The folder made for sessions started while there was no member to lead. Nil until
    // one is first needed.
    package var homeProjectID: UUID?
    package var isPinned: Bool
    package var sidebarAvatarIndex: Int?
    // Each session can still override its checkout mode. These are only the choices
    // preselected when a session starts, which keeps repeated workspace setup quick.
    package var worktreeProjectIDs: [UUID]
    package var sidebarPlacement: SidebarPlacement?
    // A workspace made for a short job can remove itself once it has sat with no session
    // for this many days. Nil keeps it until someone deletes it.
    package var removeWhenEmptyAfterDays: Int?
    // When it last became empty: the moment it was made, or the moment its last session
    // went. Only read while it holds no session, since any session keeps it.
    package var emptySince: Date?
    // Holds the workspace's sessions back from cleanup until this moment, the same way a
    // project's snooze does for its own sessions.
    package var snoozedUntil: Date?

    // What the folder made for a workspace with no project is called wherever a session
    // names the place it works in.
    package static let homeName = "Private folder"

    package static func name(joining lead: String, _ attached: String) -> String {
        "\(lead) + \(attached)"
    }

    package init(id: UUID = UUID(), name: String, projectIDs: [UUID], leadProjectID: UUID?,
         worksInOwnFolder: Bool = false, homeProjectID: UUID? = nil, isPinned: Bool = false, sidebarAvatarIndex: Int? = nil,
         worktreeProjectIDs: [UUID]? = nil, removeWhenEmptyAfterDays: Int? = nil,
         emptySince: Date? = nil) {
        self.id = id
        self.name = name
        self.projectIDs = projectIDs
        self.leadProjectID = worksInOwnFolder ? nil : leadProjectID
        self.worksInOwnFolder = worksInOwnFolder
        self.homeProjectID = homeProjectID
        self.isPinned = isPinned
        self.sidebarAvatarIndex = sidebarAvatarIndex
        self.worktreeProjectIDs = worktreeProjectIDs ?? projectIDs
        self.removeWhenEmptyAfterDays = removeWhenEmptyAfterDays
        self.emptySince = emptySince
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, projectIDs, leadProjectID, worksInOwnFolder, homeProjectID, isPinned
        case sidebarAvatarIndex
        case worktreeProjectIDs, sidebarPlacement, removeWhenEmptyAfterDays, emptySince, snoozedUntil
    }

    package init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        projectIDs = try container.decode([UUID].self, forKey: .projectIDs)
        leadProjectID = try container.decodeIfPresent(UUID.self, forKey: .leadProjectID)
        worksInOwnFolder = try container.decodeIfPresent(Bool.self, forKey: .worksInOwnFolder)
            ?? false
        homeProjectID = try container.decodeIfPresent(UUID.self, forKey: .homeProjectID)
        isPinned = try container.decodeIfPresent(Bool.self, forKey: .isPinned) ?? false
        sidebarAvatarIndex = try container.decodeIfPresent(Int.self,
                                                            forKey: .sidebarAvatarIndex)
        // Workspaces written before checkout defaults existed already opened every Git
        // repository as a worktree, so selecting every member preserves that behavior.
        worktreeProjectIDs = try container.decodeIfPresent([UUID].self,
                                                            forKey: .worktreeProjectIDs)
            ?? projectIDs
        sidebarPlacement = try container.decodeIfPresent(SidebarPlacement.self,
                                                         forKey: .sidebarPlacement)
        removeWhenEmptyAfterDays = try container.decodeIfPresent(
            Int.self, forKey: .removeWhenEmptyAfterDays)
        emptySince = try container.decodeIfPresent(Date.self, forKey: .emptySince)
        snoozedUntil = try container.decodeIfPresent(Date.self, forKey: .snoozedUntil)
    }
}

// One project as it was opened for a workspace session. A nil worktree path means the
// project folder itself, which keeps plain folders useful without pretending they can
// be isolated. The first item is always where the session works: the lead project, or
// the workspace's own folder when the session started with no project or with no lead.
package struct SessionProject: Identifiable, Codable, Equatable, Sendable {
    package var projectID: UUID
    package var worktreePath: String?
    package var worktreeBranch: String?
    // False for a worktree the session borrowed: one that was already there when it was
    // attached, made by the person or by another session. Nil means the session's own,
    // which every worktree was before a borrowed one could be attached.
    package var ownsWorktree: Bool?

    package init(projectID: UUID, worktreePath: String? = nil, worktreeBranch: String? = nil,
                 ownsWorktree: Bool? = nil) {
        self.projectID = projectID
        self.worktreePath = worktreePath
        self.worktreeBranch = worktreeBranch
        self.ownsWorktree = ownsWorktree
    }

    package var id: UUID { projectID }

    // The worktree that goes with the session when it is removed. A borrowed one stays.
    package var ownedWorktreePath: String? { ownsWorktree == false ? nil : worktreePath }
}

// Which of a session's projects are walled off in a worktree, and which still share
// the project folder with every other session. It carries names rather than counts so
// the sidebar can say which half is shared.
package struct WorktreeCoverage: Equatable {
    package var isolated: [String] = []
    package var shared: [String] = []

    // Every checkout is a worktree, so nothing this session does can collide with
    // another session.
    package var isComplete: Bool { shared.isEmpty && !isolated.isEmpty }

    // Some checkouts are worktrees and some are project folders. The session looks
    // isolated and is not, which is the case worth pointing out.
    package var isPartial: Bool { !shared.isEmpty && !isolated.isEmpty }
}
