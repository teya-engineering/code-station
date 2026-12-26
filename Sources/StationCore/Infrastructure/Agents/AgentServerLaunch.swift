import Foundation

package struct AgentServerLaunch: Sendable {
    package enum LaunchError: Error { case unsupportedAgent }

    package let agent: AgentKind
    package let arguments: [String]
    package let sessionParameters: Data
    package let resume: Bool
    package let fullAccess: Bool
    package let directories: [String]
    // The folder the agent runs in, which Kiro's edits are measured against when the
    // session's access mode lets edits through without asking.
    package let directory: String
    package let permissionMode: PermissionMode
    // The model to switch to once the session is open. Kiro and OpenCode take it as a
    // session option rather than with the session's own parameters.
    package let model: String?
    // Settings the process is started with on top of the app's own environment.
    package let environment: [String: String]
    // What OpenCode's running cost total stood at for this conversation before this
    // process, so only what grows after it is counted.
    package let costBaseline: Double
    // Whether the session is a swarm member, whose board tools run without asking.
    package let hasSwarmBoard: Bool
    // Whether the session knows about a message board, whose tools run without asking.
    package let hasMessageBoard: Bool

    package init(configuration: AgentLaunchConfiguration, directory: String) throws {
        agent = configuration.agent
        resume = configuration.resume != nil
        directories = configuration.addDirectories
        self.directory = directory
        permissionMode = PermissionMode(stored: configuration.permissionMode)
        model = configuration.model
        costBaseline = configuration.costBaseline
        hasSwarmBoard = configuration.swarmBoardURL != nil
        hasMessageBoard = configuration.messageBoardURL != nil
        var environment: [String: String] = [:]
        var parameters: [String: Any] = [:]
        if let model = configuration.model { parameters["model"] = model }

        switch agent {
        case .codex:
            fullAccess = configuration.codexSandbox == .fullAccess
            arguments = ["app-server"] + configuration.codexOverrides
                + (configuration.codexSandbox == .approveForMe ? AgentLaunchConfiguration.codexAutoReview : [])
            parameters["cwd"] = directory
            if fullAccess { parameters["sandbox"] = "danger-full-access" }
            if configuration.codexSandbox != .approveForMe { parameters["approvalPolicy"] = "never" }
            parameters["runtimeWorkspaceRoots"] = [directory] + directories
            if let resumeID = configuration.resume { parameters["threadId"] = resumeID }
            else { parameters["experimentalRawEvents"] = false }
        case .copilot:
            fullAccess = configuration.copilotAccess == .fullAccess
            arguments = ["--headless", "--stdio", "--no-auto-update", "--log-level", "none"]
                + configuration.copilotPermissions + configuration.copilotSwarmArguments
            parameters["workingDirectory"] = directory
            parameters["streaming"] = false
            parameters["requestPermission"] = true
            parameters["requestUserInput"] = true
            if configuration.prompt != nil || configuration.additionalSystemPrompt != nil {
                parameters["initialPrompt"] = configuration.copilotPrompt
            }
            parameters["additionalDirectories"] = directories
            parameters["sessionId"] = configuration.resume ?? configuration.newSessionID
            parameters["reasoningEffort"] = configuration.effort
        case .kiro:
            // Pinned to the V3 engine: the one the protocol here was written against, and
            // Kiro's default. V2 frames its requests and extensions differently.
            fullAccess = false
            arguments = ["acp", "--agent-engine", "v3"]
            // Opening and loading both take the servers, so a resumed session has them too.
            parameters = ["cwd": directory, "mcpServers": configuration.acpMCPServers.map(\.acp)]
            if let resumeID = configuration.resume { parameters["sessionId"] = resumeID }
            if configuration.prompt != nil || configuration.additionalSystemPrompt != nil {
                parameters["initialPrompt"] = configuration.copilotPrompt
            }
        case .opencode:
            fullAccess = false
            arguments = ["acp"]
            parameters = ["cwd": directory, "mcpServers": configuration.acpMCPServers.map(\.acp)]
            // The session's folders outside the one it runs in, which OpenCode would
            // otherwise ask about on every read.
            if !directories.isEmpty { parameters["additionalDirectories"] = directories }
            if let resumeID = configuration.resume { parameters["sessionId"] = resumeID }
            if configuration.prompt != nil || configuration.additionalSystemPrompt != nil {
                parameters["initialPrompt"] = configuration.copilotPrompt
            }
            environment[OpenCodeConfig.environmentVariable] = OpenCodeConfig.session(directory: directory)
            environment["OPENCODE_DISABLE_AUTOUPDATE"] = "1"
        case .claudeCode:
            throw LaunchError.unsupportedAgent
        }
        self.environment = environment
        sessionParameters = try JSONSerialization.data(withJSONObject: parameters)
    }
}
