import AppKit
import SwiftUI
import StationCore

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
