import Foundation

// How far the agent is trusted to act without asking, as the colour of its shield. Green
// asks before everything, plain only asks about risky steps, amber lets edits through,
// and blue changes nothing at all. Red is kept for access with no limits whatever.
package enum TrustTone: Equatable {
    case asksEverything
    case risky
    case allowsEdits
    case plans
    case unrestricted
}

extension TrustTone {
    package init(_ mode: PermissionMode) {
        self = switch mode {
        case .manual: .asksEverything
        case .auto: .risky
        case .acceptEdits: .allowsEdits
        case .plan: .plans
        }
    }

    package init(_ mode: CodexSandboxMode) {
        self = switch mode {
        case .workspaceWrite: .risky
        case .approveForMe: .allowsEdits
        case .fullAccess: .unrestricted
        }
    }

    package init(_ mode: CopilotAccessMode) {
        self = switch mode {
        case .workspace: .allowsEdits
        case .fullAccess: .unrestricted
        }
    }
}
