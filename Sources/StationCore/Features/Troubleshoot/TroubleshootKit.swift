import Foundation

// What the agent takes with it into a diagnosis, as far as it is kept for a project: the
// skills to load, whether it may use MCP servers, and where it looks first. The time
// window is left out, since it belongs to one problem and not to the project.
package struct TroubleshootKit: Codable, Equatable, Sendable {
    package var skills: [String]
    package var mcpServersEnabled: Bool
    // The site name of the deployment, or nil for any.
    package var environment: String?

    package init(skills: [String] = [], mcpServersEnabled: Bool = true, environment: String? = nil) {
        self.skills = skills
        self.mcpServersEnabled = mcpServersEnabled
        self.environment = environment
    }
}

// A brief as it was sent. The transcript holds the words, but not the kit that went with
// them, and the Brief step reads both back once the diagnosis runs.
package struct TroubleshootSentBrief: Codable, Equatable, Sendable {
    package var problem: String
    package var sentAt: Date
    package var timeWindow: String?
    package var skills: [String]
    // The servers the agent was told it has. Empty when MCP was off.
    package var sources: [String]
    // The servers left behind, because the agent could not reach them when it started.
    package var sourcesLeftBehind: [String]
    package var mcpServersEnabled: Bool
    package var attachments: [String]
    // The lines shown under "What the agent is told", as they read when it was sent.
    package var told: [String]

    package init(problem: String, sentAt: Date, timeWindow: String? = nil, skills: [String] = [],
                 sources: [String] = [], sourcesLeftBehind: [String] = [], mcpServersEnabled: Bool = true,
                 attachments: [String] = [], told: [String] = []) {
        self.problem = problem
        self.sentAt = sentAt
        self.timeWindow = timeWindow
        self.skills = skills
        self.sources = sources
        self.sourcesLeftBehind = sourcesLeftBehind
        self.mcpServersEnabled = mcpServersEnabled
        self.attachments = attachments
        self.told = told
    }
}
