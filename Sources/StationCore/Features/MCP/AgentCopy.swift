import Foundation

// How one agent's own copy of a server compares with what Code Station holds. Each agent
// keeps a copy in its own settings, so a server can work in one agent and be stale or
// missing in another. This is the one answer the row marks, the banner and the overview
// all read, so they never disagree.
package enum AgentCopy: Equatable, Sendable {
    case upToDate
    case outOfDate
    case notAdded
    // The agent cannot hold this kind of server, or not under this name.
    case unsupported
    // The agent's CLI is not installed, so nothing can be read or changed.
    case unavailable

    package static func of(available: Bool, supported: Bool, registered: Bool,
                           outOfSync: Bool) -> AgentCopy {
        guard available else { return .unavailable }
        // An entry the agent can no longer take cannot be updated either, only removed,
        // so it counts as unsupported rather than as an update waiting.
        guard supported else { return .unsupported }
        guard registered else { return .notAdded }
        return outOfSync ? .outOfDate : .upToDate
    }

    package var word: String {
        switch self {
        case .upToDate: "Up to date"
        case .outOfDate: "Update available"
        case .notAdded: "Not added"
        case .unsupported: "Not supported"
        case .unavailable: "Not installed"
        }
    }
}

extension AgentServerRegistry {
    package func copy(of server: Server) -> AgentCopy {
        AgentCopy.of(available: available,
                     supported: server.hasValidName && supports(server),
                     registered: isRegistered(server.name),
                     outOfSync: isOutOfSync(server))
    }
}
