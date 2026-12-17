import Foundation

// One of Code Station's MCP servers, as an ACP session (Kiro or OpenCode) is handed it
// when it opens. Both take servers per session, alongside whatever their own
// configuration loads, so nothing is written to their files and the session's own
// choices hold: with MCP off it is handed none, and a session narrowed to some servers
// gets only those.
package struct ACPMCPServer: Equatable, Sendable {
    package var name: String
    package var command: String?
    package var args: [String] = []
    package var env: [String: String] = [:]
    package var url: String?
    // "http" or "sse" for a remote server.
    package var transport: String = "stdio"
    package var headers: [String: String] = [:]

    // The servers a session is handed: the app's own, less those switched off in the
    // app or for this session, and only the ones the agent can reach.
    package static func handedTo(_ settings: SessionSettings, from servers: [Server], agent: AgentKind = .kiro,
                         resolve: (String) -> String? = { _ in nil }) -> [ACPMCPServer] {
        guard settings.mcpServersEnabled != false else { return [] }
        let allowed = settings.allowedMCPServerNames.map(Set.init)
        let switchedOff = Set((settings.disabledMCPServers ?? []).map(\.name)
            + (settings.disabledMCPServerNames ?? []))
        return servers.compactMap { server in
            guard !server.disabled, !switchedOff.contains(server.name),
                  allowed?.contains(server.name) ?? true else { return nil }
            return ACPMCPServer(server, agent: agent, resolve: resolve)
        }
    }

    package init(name: String, command: String? = nil, args: [String] = [], env: [String: String] = [:],
         url: String? = nil, transport: String = "stdio", headers: [String: String] = [:]) {
        self.name = name
        self.command = command
        self.args = args
        self.env = env
        self.url = url
        self.transport = transport
        self.headers = headers
    }

    // Nil for a server the agent cannot reach: no command and no address, or a transport
    // other than a local command, streamable HTTP or SSE. OpenCode's ACP server does not
    // take SSE. A remote server that signs in with a fixed OAuth client is left out too,
    // since ACP has no field to hand the client over in and the agent's own sign-in would
    // be refused, the way Codex and Copilot refuse it.
    package init?(_ server: Server, agent: AgentKind = .kiro, resolve: (String) -> String?) {
        if let command = server.command?.trimmed, !command.isEmpty {
            self.init(name: server.name, command: resolve(command) ?? command,
                      args: server.args, env: EnvVar.values(server.env))
            return
        }
        guard let url = server.url?.trimmed, !url.isEmpty, server.oauth == nil,
              (agent == .opencode ? ["http"] : ["http", "sse"]).contains(server.transport) else { return nil }
        self.init(name: server.name, url: url, transport: server.transport,
                  headers: EnvVar.values(server.headers))
    }

    // The entry as ACP's session/new takes it: environment and headers as name-value
    // lists, a remote server named by its transport.
    package var acp: [String: Any] {
        func pairs(_ values: [String: String]) -> [[String: String]] {
            values.sorted { $0.key < $1.key }.map { ["name": $0.key, "value": $0.value] }
        }
        if let command {
            return ["name": name, "command": command, "args": args, "env": pairs(env)]
        }
        return ["type": transport, "name": name, "url": url ?? "", "headers": pairs(headers)]
    }
}
