import Foundation

// The coding agents the app can run a session on. Each is a CLI resolved on PATH, with
// models, sign-in and conversation history of its own; the app speaks each one's stream
// dialect and folds them all onto the same events, so everything past the runner is shared.
package enum AgentKind: String, CaseIterable, Codable, Sendable, Identifiable {
    case claudeCode = "claude"
    case codex = "codex"
    case copilot = "copilot"
    case kiro = "kiro"
    case opencode = "opencode"

    package var id: String { rawValue }

    // The executable the agent is run through. Kiro's CLI is named for the product, not
    // the agent, so it is the one whose command differs from its stored name.
    package var command: String { self == .kiro ? "kiro-cli" : rawValue }

    package var title: String {
        switch self {
        case .claudeCode: "Claude Code"
        case .codex: "Codex"
        case .copilot: "Copilot"
        case .kiro: "Kiro"
        case .opencode: "OpenCode"
        }
    }

    // Who makes the agent, for the places that tell the agents apart by it.
    package var vendor: String {
        switch self {
        case .claudeCode: "Anthropic"
        case .codex: "OpenAI"
        case .copilot: "GitHub"
        case .kiro: "AWS"
        case .opencode: "Anomaly"
        }
    }

    // Beta leads, so a menu that cuts the line short still shows it.
    package var blurb: String { isBeta ? "Beta · \(vendor)'s coding agent." : "\(vendor)'s coding agent." }

    // An agent the app runs but does not yet support in full. It is marked BETA wherever
    // it can be picked, and says what that means where its settings are.
    package var isBeta: Bool { self == .kiro || self == .opencode }

    // What beta means for this agent, in one sentence a person can act on.
    package var betaNote: String? {
        guard isBeta else { return nil }
        let usage = self == .kiro ? "credits" : "cost"
        return "\(title) support is in beta. Sessions, permissions, models, \(usage), Code Station's MCP servers, "
            + "importing past sessions and marketplace skills work. A marketplace package brings only its skills to \(title)."
    }

    package var symbol: String {
        switch self {
        case .claudeCode: "brain.head.profile"
        case .codex: "sparkles"
        case .copilot: "airplane"
        case .kiro: "cloud"
        case .opencode: "chevron.left.forwardslash.chevron.right"
        }
    }

    package var installHint: String {
        switch self {
        case .claudeCode: "npm install -g @anthropic-ai/claude-code"
        case .codex: "npm install -g @openai/codex"
        case .copilot: "npm install -g @github/copilot"
        case .kiro: "brew install --cask kiro-cli"
        case .opencode: "brew install anomalyco/tap/opencode-v2"
        }
    }

    // The oldest release that accepts every argument the app passes. Each one is set by
    // the newest thing the app relies on, noted beside it, so it has to rise when the app
    // starts passing something newer.
    package var minimumVersion: String {
        switch self {
        case .claudeCode: "2.1.154" // --prompt-suggestions
        case .codex: "0.147.0" // --approve-for-me
        case .copilot: "1.0.32" // --session-id
        case .kiro: "3.5.0" // ACP v3 model choice through session/set_config_option
        case .opencode: "2.0.0" // the v2 ACP server and its ordered permissions list
        }
    }

    // Nil when the version cannot be read, so an unfamiliar format never raises a false
    // alarm about a CLI that may well be fine.
    package func isOutdated(_ version: String) -> Bool? {
        Self.precedes(version, minimumVersion)
    }

    // Whether a session on this agent can be given a second model to consult. Only
    // Claude Code has one.
    package var takesAdvisor: Bool { self == .claudeCode }

    // The oldest Claude Code that takes an advisor in a headless run. Kept apart from
    // `minimumVersion` on purpose: the flag is only passed when someone picks an advisor,
    // so an older CLI stays fully supported and simply has no advisor to offer.
    package static let advisorMinimumVersion = "2.1.260"

    // Nil when the version cannot be read, like `isOutdated`.
    package func isTooOldForAdvisor(_ version: String) -> Bool? {
        guard takesAdvisor else { return nil }
        return Self.precedes(version, Self.advisorMinimumVersion)
    }

    private static func precedes(_ version: String, _ floor: String) -> Bool? {
        guard var installed = versionNumbers(version),
              var minimum = versionNumbers(floor) else { return nil }
        let length = max(installed.count, minimum.count)
        installed += Array(repeating: 0, count: length - installed.count)
        minimum += Array(repeating: 0, count: length - minimum.count)
        return installed.lexicographicallyPrecedes(minimum)
    }

    // "0.153.4-alpha.2" reads as 0.153.4: a prerelease counts as the release it leads to.
    private static func versionNumbers(_ version: String) -> [Int]? {
        let core = version.prefix { $0.isNumber || $0 == "." }
        let numbers = core.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard numbers.count >= 2, !numbers.contains(nil) else { return nil }
        return numbers.compactMap { $0 }
    }

    // What signing in means for each CLI, typed into a shell as-is. Kiro's opens its own
    // menu of every way in, an organisation's sign-in included.
    package var loginCommand: String {
        switch self {
        case .claudeCode: "claude /login"
        case .codex: "codex login"
        case .copilot: "copilot login"
        case .kiro: "kiro-cli login"
        case .opencode: "opencode auth login"
        }
    }

    // Whether tool access can be approved interactively. Codex and Copilot keep the
    // access policy chosen in settings, even though their servers accept follow-ups.
    // Kiro and OpenCode ask over ACP for each call their access mode does not already allow.
    package var asksPermissions: Bool { self == .claudeCode || speaksACP }

    // Whether the agent runs as an Agent Client Protocol server over standard input and
    // output. Both such agents share one connection and one stream reader.
    package var speaksACP: Bool { self == .kiro || self == .opencode }

    // Whether a prompt sent during a turn can reach the agent before that turn ends.
    // Claude Code takes a message written to its open input at its next step, and Codex
    // has a request for steering its active turn. Copilot holds a second message until
    // the turn is over, which is no better than the app's own queue. ACP has no way to
    // add to a running prompt, so Kiro and OpenCode wait the same way.
    package var canSteer: Bool { self != .copilot && !speaksACP }

    // Whether the CLI takes an effort level at all. Kiro's and OpenCode's ACP servers have
    // none, so their effort control would offer nothing but "Default" and is left out.
    package var choosesEffort: Bool { !speaksACP }

    // Whether the CLI predicts the next prompt itself and reports it on its stream. The
    // others have to be asked in a run of their own, so a suggestion costs them far more.
    package var predictsPrompts: Bool { self == .claudeCode }

    // Whether the CLI turns a slash command into the words behind it when one arrives in
    // a headless prompt. The others read the line as ordinary text and are left guessing
    // what it meant, so the app expands the command for them before it is sent.
    package var expandsCommands: Bool { self == .claudeCode }

    // Whether a skill or command file named in the middle of a prompt still runs. Claude
    // Code picks one up through its Skill tool as it reads. The app expands only a leading
    // command for the other two, so a later one would reach them as plain words.
    package var readsCommandsMidPrompt: Bool { self == .claudeCode }

    // Whether the CLI keeps one conversation id for the whole session. Claude Code forks
    // a new id on every resumed turn instead, which is what lets a turn be wound back.
    package var reusesConversationID: Bool { self != .claudeCode }
}
