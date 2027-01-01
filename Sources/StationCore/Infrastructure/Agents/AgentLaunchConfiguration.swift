import Foundation

package struct AgentLaunchConfiguration: Sendable {
    package let agent: AgentKind
    package let model: String?
    package let effort: String?
    // What this launch does about the advisor, which is not always what was asked for:
    // an advisor the CLI cannot take is launched as off.
    package let advisor: AdvisorChoice.Resolved
    // The advisor the session asked for when this launch goes without it.
    package let droppedAdvisor: String?
    package let codexSandbox: CodexSandboxMode
    package let copilotAccess: CopilotAccessMode
    package let permissionMode: String
    package let settings: SessionSettings
    package let addDirectories: [String]
    package let writableRoots: [String]
    package let resume: String?
    package let newSessionID: String?
    package let prompt: String?
    package let additionalSystemPrompt: String?
    package let suggestsPrompts: Bool
    // The app's MCP servers an ACP session is handed when it opens.
    package let acpMCPServers: [ACPMCPServer]
    // What OpenCode last reported as the running cost of the conversation being resumed.
    package let costBaseline: Double
    // Where a swarm member's board tools answer. Every agent is handed it as one more MCP
    // server for this launch alone, and its tools run without asking.
    package let swarmBoardURL: String?
    // Where the message board tools answer, for a session that knows about any board. It
    // is handed over the same way, and its tools run without asking too.
    package let messageBoardURL: String?

    package init(agent: AgentKind = .claudeCode,
         settings: SessionSettings, defaults: SessionSettings,
         addDirectories: [String] = [], writableRoots: [String] = [],
         resume: String? = nil, newSessionID: String? = nil, prompt: String? = nil,
         additionalSystemPrompt: String? = nil,
         suggestsPrompts: Bool = false, discovered: [ModelChoice.Option]? = nil,
         acpMCPServers: [ACPMCPServer] = [], costBaseline: Double = 0,
         swarmBoardURL: String? = nil, messageBoardURL: String? = nil, withoutAdvisor: Bool = false) {
        self.agent = agent
        self.settings = settings
        // A session keeps its model until the user changes it, even if the app default changes.
        model = ModelChoice.valid(settings.model, for: agent, discovered: discovered)
        effort = EffortChoice.valid(settings.effort ?? defaults.effort, for: agent,
                                    model: model, discovered: discovered)
        // Leaving the flag off is not the same as no advisor: Claude Code would fall back
        // to the one saved in its own settings, which may be the very model that cannot
        // be used. So an advisor that was asked for and cannot be sent is switched off.
        let asked = AdvisorChoice.resolved(session: settings.advisorModel,
                                           appDefault: defaults.advisorModel, agent: agent)
        if withoutAdvisor, let id = asked.model {
            advisor = .off
            droppedAdvisor = id
        } else {
            advisor = asked
            droppedAdvisor = nil
        }
        codexSandbox = (settings.codexSandboxMode ?? defaults.codexSandboxMode ?? .workspaceWrite)
        copilotAccess = (settings.copilotAccessMode ?? defaults.copilotAccessMode ?? .workspace)
        permissionMode = (settings.permissionMode ?? defaults.permissionMode ?? .fallback).rawValue
        self.addDirectories = addDirectories
        self.writableRoots = writableRoots
        self.resume = resume.flatMap { $0.isEmpty ? nil : $0 }
        self.newSessionID = newSessionID.flatMap { $0.isEmpty ? nil : $0 }
        self.prompt = prompt
        self.additionalSystemPrompt = additionalSystemPrompt
        self.suggestsPrompts = suggestsPrompts
        self.acpMCPServers = acpMCPServers
        self.costBaseline = costBaseline
        self.swarmBoardURL = swarmBoardURL
        self.messageBoardURL = messageBoardURL
    }

    // What the launch changes in the environment it inherits from the app, as variables to
    // set and variables to take out. Off sets the one that disables the advisor. A named
    // advisor takes it out, since the app can inherit it and it would quietly switch off
    // an advisor picked here. Following Claude Code's own setting touches nothing, so
    // someone who switched the advisor off through their environment keeps it off.
    package var environmentChanges: (set: [String: String], remove: [String]) {
        guard agent.takesAdvisor else { return ([:], []) }
        switch advisor {
        case .claudeSetting: return ([:], [])
        case .off: return ([AdvisorChoice.disablingVariable: "1"], [])
        case .model: return ([:], [AdvisorChoice.disablingVariable])
        }
    }

    package var copilotPrompt: String {
        [additionalSystemPrompt, prompt].compactMap { $0 }.joined(separator: "\n\n")
    }

    package var arguments: [String] {
        switch agent {
        case .claudeCode:
            let systemPrompt = [AgentInstructions.appendedSystemPrompt, additionalSystemPrompt]
                .compactMap { $0 }.joined(separator: "\n\n")
            // Streaming input lets the app answer permission and user-input requests.
            var arguments = ["-p", "--output-format", "stream-json", "--input-format", "stream-json",
                             "--permission-prompt-tool", "stdio", "--verbose",
                             "--permission-mode", permissionMode,
                             "--append-system-prompt", systemPrompt]
            if let model { arguments += ["--model", model] }
            if let effort { arguments += ["--effort", effort] }
            if let advisor = advisor.model { arguments += ["--advisor", advisor] }
            if suggestsPrompts { arguments += ["--prompt-suggestions", "true"] }
            // The app's boards join whichever servers the session already has, and stay when
            // the person has switched the others off, since a member cannot work without one.
            let board = appServersJSON(type: "http")
            if settings.mcpServersEnabled == false {
                arguments += ["--strict-mcp-config", "--mcp-config", board ?? #"{"mcpServers":{}}"#]
            } else if let board {
                arguments += ["--mcp-config", board]
            }
            if board != nil {
                arguments += ["--allowedTools", appServers.map { "mcp__\($0.name)" }.joined(separator: ",")]
            }
            // Claude has no flag to switch off one server, but a denied server prefix
            // takes every tool of that server away, and keeps its sign-in as it is.
            if settings.mcpServersEnabled != false, let denied = Self.claudeDeniedServers(settings.disabledMCPServers ?? []) {
                arguments += ["--disallowedTools", denied]
            }
            if !addDirectories.isEmpty { arguments += ["--add-dir"] + addDirectories }
            // Forking keeps each checkpoint's conversation intact for rewinding.
            if let resume { arguments += ["--resume", resume, "--fork-session"] }
            return arguments
        case .codex:
            var arguments = ["exec"]
            if let resume { arguments += ["resume", resume] }
            arguments += ["--json", "--skip-git-repo-check"] + codexOverrides
            switch codexSandbox {
            case .workspaceWrite: break
            case .approveForMe:
                arguments += resume == nil ? ["--approve-for-me"] : Self.codexAutoReview
            case .fullAccess:
                arguments.append("--dangerously-bypass-approvals-and-sandbox")
            }
            if let model { arguments += ["--model", model] }
            // The resume subcommand accepts writable_roots but not --add-dir.
            if resume == nil {
                for directory in addDirectories { arguments += ["--add-dir", directory] }
            }
            // Stdin keeps prompts beginning with a dash from being read as flags.
            arguments.append("-")
            return arguments
        case .copilot:
            var arguments = ["-p", copilotPrompt, "--output-format", "json",
                             "--no-auto-update", "--no-color", "--no-ask-user"]
            if let resume { arguments += ["--resume", resume] }
            else if let newSessionID { arguments += ["--session-id", newSessionID] }
            arguments += copilotPermissions + copilotSwarmArguments
            if let model { arguments += ["--model", model] }
            if let effort { arguments += ["--effort", effort] }
            for directory in addDirectories { arguments += ["--add-dir", directory] }
            return arguments
        case .kiro:
            // Kiro always runs as a session server (see AgentServerLaunch); these are the
            // same arguments, for anything that asks before the server launch is made.
            return ["acp", "--agent-engine", "v3"]
        case .opencode:
            // OpenCode, too, always runs as a session server.
            return ["acp"]
        }
    }

    package var codexOverrides: [String] {
        var arguments = ["-c", "model_reasoning_summary=\"detailed\""]
        if let additionalSystemPrompt {
            arguments += ["-c", "developer_instructions=\(Self.tomlQuoted(additionalSystemPrompt))"]
        }
        if codexSandbox != .fullAccess {
            arguments += ["-c", "sandbox_mode=\"workspace-write\""]
            // Worktrees keep their Git metadata outside the working directory.
            if !writableRoots.isEmpty {
                let roots = writableRoots.map(Self.tomlQuoted).joined(separator: ",")
                arguments += ["-c", "sandbox_workspace_write.writable_roots=[\(roots)]"]
            }
        }
        if let effort { arguments += ["-c", "model_reasoning_effort=\(Self.tomlQuoted(effort))"] }
        if settings.mcpServersEnabled == false {
            if let override = Self.disabledMCPServersOverride(settings.disabledMCPServers ?? []) {
                arguments += ["-c", override]
            }
        } else {
            arguments += Self.codexServersSwitchedOff(settings.disabledMCPServers ?? [])
        }
        // A dotted key sets this one server and leaves the rest of the table alone, so it
        // goes after the override above rather than into it.
        for server in appServers {
            arguments += ["-c", "mcp_servers.\(server.name).url=\(Self.tomlQuoted(server.url))"]
        }
        // Codex can mistake a local job notice for a message to an external service.
        if let messageBoardURL, let board = URL(string: messageBoardURL),
           board.host == "127.0.0.1", board.path.hasPrefix(MessageBoardTools.pathPrefix) {
            for action in MessageBoardToolCall.Action.allCases {
                arguments += ["-c", "mcp_servers.\(MessageBoardTools.serverName).tools.\(action.rawValue).approval_mode=\"approve\""]
            }
        }
        return arguments
    }

    package static let codexAutoReview = ["-c", "approval_policy=\"on-failure\"",
                                 "-c", "approvals_reviewer=\"auto_review\""]

    package var copilotPermissions: [String] {
        var arguments = [copilotAccess == .fullAccess ? "--allow-all" : "--allow-all-tools"]
        if settings.mcpServersEnabled == false { arguments.append("--disable-builtin-mcps") }
        for server in settings.disabledMCPServers ?? [] where !server.name.isEmpty {
            arguments += ["--disable-mcp-server", server.name]
        }
        return arguments
    }

    // The MCP servers the app itself runs for this session: its swarm's board and the
    // message boards it knows about.
    package var appServers: [(name: String, url: String)] {
        [swarmBoardURL.map { (SwarmBoardServer.serverName, $0) },
         messageBoardURL.map { (MessageBoardTools.serverName, $0) }].compactMap { $0 }
    }

    // Copilot takes extra servers for one launch as JSON. Its tools are already allowed
    // without asking, and the boards' are listed in full.
    package var copilotSwarmArguments: [String] {
        appServersJSON(type: "http", allTools: true).map { ["--additional-mcp-config", $0] } ?? []
    }

    private func appServersJSON(type: String, allTools: Bool = false) -> String? {
        guard !appServers.isEmpty else { return nil }
        var servers: [String: Any] = [:]
        for entry in appServers {
            var server: [String: Any] = ["type": type, "url": entry.url]
            if allTools { server["tools"] = ["*"] }
            servers[entry.name] = server
        }
        let config = ["mcpServers": servers]
        return (try? JSONSerialization.data(withJSONObject: config, options: [.sortedKeys, .withoutEscapingSlashes]))
            .flatMap { String(data: $0, encoding: .utf8) }
    }

    private static func tomlQuoted(_ value: String) -> String {
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\r")
            .replacingOccurrences(of: "\t", with: "\\t")
        return "\"\(escaped)\""
    }

    // "mcp__a,mcp__b", or nil when no server is kept off.
    package static func claudeDeniedServers(_ servers: [DisabledMCPServer]) -> String? {
        let names = servers.map(\.name).filter { !$0.isEmpty }.sorted()
        return names.isEmpty ? nil : names.map { "mcp__\($0)" }.joined(separator: ",")
    }

    // Turns off some servers and keeps the rest. A dotted key sets one server and leaves
    // the others alone, where the whole-table override below would drop the ones kept.
    // Codex reads a dot in a key as a step into a table, so only plain names fit here.
    package static func codexServersSwitchedOff(_ servers: [DisabledMCPServer]) -> [String] {
        servers.map(\.name).filter(ServerName.isValid).sorted()
            .flatMap { ["-c", "mcp_servers.\($0).enabled=false"] }
    }

    // A plugin-provided server may appear in `codex mcp list` without existing in
    // config.toml. Supplying only `enabled=false` creates a transport-less table that
    // Codex rejects before startup. One inline table preserves every disabled entry and
    // gives it an inert transport, which also prevents a plugin from adding it back.
    package static func disabledMCPServersOverride(
        _ servers: [DisabledMCPServer]
    ) -> String? {
        let entries = servers
            .filter { !$0.name.isEmpty }
            .sorted { $0.name < $1.name }
            .map { server in
                let transport = switch server.transport {
                case .stdio:
                    "command=\"/usr/bin/false\""
                case .streamableHTTP:
                    "url=\"https://disabled.invalid\""
                }
                return "\(tomlQuoted(server.name))={enabled=false,\(transport)}"
            }
        guard !entries.isEmpty else { return nil }
        return "mcp_servers={\(entries.joined(separator: ","))}"
    }

}
