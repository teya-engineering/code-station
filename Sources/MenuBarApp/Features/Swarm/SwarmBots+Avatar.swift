import Foundation
import StationCore

extension SwarmBots {
    // The bot a member wears. A board saved before bots were dealt falls back to the
    // bot of the member's session.
    @MainActor
    static func avatar(of member: Swarm.Member, session: ChatSession?, avatars: [AgentAvatar]) -> AgentAvatar {
        let name = member.role == .coordinator ? session?.agentAvatarName : member.bot ?? session?.agentAvatarName
        return AgentAvatarSelection.avatar(named: name, from: avatars)
    }
}
