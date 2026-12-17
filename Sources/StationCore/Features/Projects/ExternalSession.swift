import Foundation

package struct ImportedSessionOrigin: Codable, Equatable, Sendable {
    package let sessionID: String
    package let agent: AgentKind
    package let configDirectory: String

    package init(sessionID: String, agent: AgentKind, configDirectory: String) {
        self.sessionID = sessionID
        self.agent = agent
        self.configDirectory = configDirectory
    }

    package static func key(agent: AgentKind, sessionID: String) -> String {
        "\(agent.rawValue):\(sessionID)"
    }

    // The folder the agent must be pointed at to resume this session, or nil when it
    // already looks there. Claude Code ties its Keychain sign-in to CLAUDE_CONFIG_DIR
    // whenever the variable is set, even to the default folder, so setting it without
    // need signs the user out.
    package func historyOverride(environment: [String: String] = ProcessInfo.processInfo.environment,
                         home: URL = FileManager.default.homeDirectoryForCurrentUser) -> String? {
        let inherited = agent.configDirectory(environment: environment, home: home).path
        func resolved(_ path: String) -> String {
            URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath().path
        }
        return resolved(inherited) == resolved(configDirectory) ? nil : configDirectory
    }
}

package struct ExternalSessionCandidate: Identifiable, Hashable, Sendable {
    package let sessionID: String
    package var agent: AgentKind = .claudeCode
    package let file: URL
    package let cwd: String
    package let title: String?
    package let firstPrompt: String?
    package let startedAt: Date?
    package let lastActivity: Date
    package let gitBranch: String?
    package let bytes: Int
    package var configDirectory: URL? = nil

    package init(sessionID: String, agent: AgentKind = .claudeCode, file: URL, cwd: String, title: String?, firstPrompt: String?, startedAt: Date?, lastActivity: Date, gitBranch: String?, bytes: Int, configDirectory: URL? = nil) {
        self.sessionID = sessionID
        self.agent = agent
        self.file = file
        self.cwd = cwd
        self.title = title
        self.firstPrompt = firstPrompt
        self.startedAt = startedAt
        self.lastActivity = lastActivity
        self.gitBranch = gitBranch
        self.bytes = bytes
        self.configDirectory = configDirectory
    }

    package var id: String { ImportedSessionOrigin.key(agent: agent, sessionID: sessionID) }

    package var origin: ImportedSessionOrigin {
        ImportedSessionOrigin(sessionID: sessionID, agent: agent,
                              configDirectory: (configDirectory ?? file.deletingLastPathComponent()
                                .deletingLastPathComponent().deletingLastPathComponent()).path)
    }

    package var displayTitle: String {
        if let title, !title.isBlank { return title }
        let words = (firstPrompt ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !words.isEmpty else { return "Untitled session" }
        return words.count > 48 ? String(words.prefix(48)) + "…" : words
    }
}

extension AgentKind {
    package var historyEnvironmentVariable: String {
        switch self {
        case .claudeCode: "CLAUDE_CONFIG_DIR"
        case .codex: "CODEX_HOME"
        case .copilot: "COPILOT_HOME"
        case .kiro: "KIRO_HOME"
        case .opencode: "OPENCODE_CONFIG_DIR"
        }
    }

    // The folder the CLI keeps its settings and history in when it inherits the app's
    // environment. An empty variable counts as unset.
    package func configDirectory(environment: [String: String] = ProcessInfo.processInfo.environment,
                         home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        if self == .opencode { return openCodeConfigDirectory(environment: environment, home: home) }
        let fallback = home.appendingPathComponent(".\(rawValue)")
        guard let path = environment[historyEnvironmentVariable], !path.isEmpty else { return fallback }
        guard self == .kiro else { return URL(fileURLWithPath: path) }
        // Kiro ignores a KIRO_HOME that is relative, the root, or holds the home folder.
        let resolvedHome = home.resolvingSymlinksInPath().standardizedFileURL.path
        let candidate = URL(fileURLWithPath: path).standardizedFileURL
        let resolved = candidate.resolvingSymlinksInPath().path
        guard path.hasPrefix("/"), resolved != "/", resolved != resolvedHome,
              !resolvedHome.hasPrefix(resolved + "/") else { return fallback }
        return candidate
    }

    // OpenCode keeps its settings, skills and commands in the standard config folder:
    // `$XDG_CONFIG_HOME/opencode`, or `~/.config/opencode`. Its history sits in a database
    // elsewhere that only its own server reads.
    private func openCodeConfigDirectory(environment: [String: String], home: URL) -> URL {
        if let path = environment[historyEnvironmentVariable], path.hasPrefix("/") {
            return URL(fileURLWithPath: path)
        }
        if let base = environment["XDG_CONFIG_HOME"], base.hasPrefix("/") {
            return URL(fileURLWithPath: base).appendingPathComponent("opencode")
        }
        return home.appendingPathComponent(".config/opencode")
    }
}
