import AppKit
import SwiftUI

// Which of the person's bots each member of a swarm wears. The coordinator keeps its
// session's bot. The rest of the team is dealt the person's other bots in order, so the
// members can be told apart by face, and the deal starts again when there are more
// members than bots.
enum SwarmBots {
    // The bot for the member that joins after `index` others. Nil leaves the choice to
    // the session, which then wears the built-in bot.
    static func deal(to index: Int, coordinator: String?, bots: [String]) -> String? {
        let others = bots.filter { $0 != coordinator }
        guard !others.isEmpty else { return coordinator }
        return others[index % others.count]
    }

    // The bot a member wears. A board saved before bots were dealt falls back to the
    // bot of the member's session.
    @MainActor
    static func avatar(of member: Swarm.Member, session: ChatSession?, avatars: [AgentAvatar]) -> AgentAvatar {
        let name = member.role == .coordinator ? session?.agentAvatarName : member.bot ?? session?.agentAvatarName
        return AgentAvatarSelection.avatar(named: name, from: avatars)
    }
}

// A member's face, for the places that draw its bobblehead or just its head.
struct SwarmFace: Equatable {
    var image: NSImage
    var colour: Color
    var role: MemberTile.Role
    var personality: AgentPersonality

    @MainActor
    init(_ member: Swarm.Member, session: ChatSession?, avatars: [AgentAvatar]) {
        let avatar = SwarmBots.avatar(of: member, session: session, avatars: avatars)
        image = avatar.displayImage(for: member.sessionID)
        colour = member.agent.tint
        role = member.role.tile
        personality = avatar.personality
    }
}

extension Swarm.Role {
    // The shape a member of this role is drawn with.
    var tile: MemberTile.Role {
        switch self {
        case .coordinator: .lead
        case .worker: .worker
        case .verifier: .checker
        }
    }
}
