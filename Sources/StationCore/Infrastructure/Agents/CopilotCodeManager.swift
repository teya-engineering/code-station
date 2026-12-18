import Foundation
import Observation

// Keeps the app's MCP definitions registered with the Copilot CLI. The CLI owns
// ~/.copilot/mcp-config.json, so this manager only reads or changes it through
// `copilot mcp` commands, which also give the registry back as JSON.
@MainActor
@Observable
package final class CopilotCodeManager: AgentServerRegistry {
    package static let cliName = "copilot"
    package static let agentTitle = "Copilot"

    package struct Entry: Equatable {
        package var command: String?
        package var args: [String] = []
        package var env: [String: String] = [:]
        package var url: String?
        package var type: String?
        package var headers: [String: String] = [:]
        package var enabled = true
    }

    package let registrar = CLIRegistrar(command: "copilot",
                                 notFoundMessage: "Copilot CLI not found on PATH.")
    package private(set) var entries: [String: Entry] = [:]
    package private(set) var isRefreshing = false
    package private(set) var checkedAt: Date?
    package let available: Bool
    package let serverWork = AgentServerWork()

    private var knownServers: [String: Server] = [:]
    private var refreshID = UUID()

    package init() {
        available = ProcessManager.resolve("copilot") != nil
    }

    package func isRegistered(_ name: String) -> Bool { entries[name] != nil }

    // Copilot takes local servers and remote ones over streamable HTTP or SSE, with
    // headers on either remote kind.
    package func supports(_ server: Server) -> Bool {
        if server.isRemote {
            return ["http", "sse"].contains(server.transport) && server.url?.isEmpty == false
                && server.oauth == nil
        }
        return server.command?.isEmpty == false
    }

    // True when the server exists in Copilot but its command, args, env, URL or headers
    // differ from the definition held by this app.
    package func isOutOfSync(_ server: Server) -> Bool {
        guard let entry = entries[server.name], supports(server) else { return false }
        if server.isRemote {
            return !server.matchesRemote(command: entry.command, url: entry.url,
                                         type: entry.type, headers: entry.headers)
        }
        return localDiffers(server, command: entry.command, args: entry.args, env: entry.env)
    }

    // A refresh started while another is still asking the CLI wins: the older answer is
    // dropped when it arrives.
    package func refresh(_ servers: [Server]) {
        knownServers = Dictionary(uniqueKeysWithValues: servers.map { ($0.name, $0) })
        let id = UUID()
        refreshID = id
        isRefreshing = true
        guard let copilotPath = ProcessManager.resolve("copilot") else {
            entries = [:]
            isRefreshing = false
            return
        }
        Task {
            let listed = await CLIRegistrar.output(copilotPath, ["mcp", "list", "--json"],
                                                    timeout: CopilotServer.replyTimeout)
            guard refreshID == id else { return }
            entries = listed.flatMap { Self.entries(in: Data($0.utf8)) } ?? [:]
            isRefreshing = false
            checkedAt = .now
        }
    }

    // MARK: - Servers Copilot owns

    package func work(on name: String) -> AgentConfiguredServer.Work? {
        serverWork.work[name] ?? (isRefreshing ? .checking : nil)
    }

    package func setEnabled(_ enabled: Bool, for name: String, servers: [Server]) {
        entries[name]?.enabled = enabled
        serverWork.perform(enabled ? .turningOn : .turningOff, on: name) {
            try await AgentServerWork.output("copilot", Self.switchArguments(enabled, for: name),
                                             timeout: .seconds(30))
        } then: { [weak self] _ in
            self?.refresh(servers)
        } otherwise: { [weak self] in
            // The switch moved before the command, so put it back where Copilot has it.
            self?.refresh(servers)
        }
    }

    package nonisolated static func switchArguments(_ enabled: Bool, for name: String) -> [String] {
        ["mcp", enabled ? "enable" : "disable", name]
    }

    package func registrationArguments(for server: Server) -> [String]? {
        Self.addArguments(for: server, executable: resolvedCommand(server))
    }

    package func removalArguments(for name: String) -> [String] { Self.removeArguments(name) }

    package func remember(_ server: Server) { knownServers[server.name] = server }
    package func forget(_ name: String) { knownServers[name] = nil }
    package func rememberOnly(_ servers: [Server]) {
        knownServers = Dictionary(uniqueKeysWithValues: servers.map { ($0.name, $0) })
    }

    package func reload() {
        refresh(Array(knownServers.values).sorted { $0.name < $1.name })
    }

    // Copilot has no single flag that suppresses every configured MCP server, only one
    // per name. A diagnosis that hides servers therefore needs to know which ones are
    // switched on, read from the CLI in the folder the diagnosis will run in so the
    // workspace's own servers are counted too.
    package func enabledServers(in directory: String) async throws -> [DisabledMCPServer] {
        guard let copilotPath = ProcessManager.resolve("copilot") else {
            throw AgentFailure(message: "Copilot CLI not found on PATH.")
        }
        let result: CommandRunner.Output
        do {
            result = try await CommandRunner.run(executable: copilotPath,
                                                 arguments: ["mcp", "list", "--json"],
                                                 currentDirectory: URL(fileURLWithPath: directory),
                                                 environment: CLIRegistrar.environment,
                                                 timeout: CopilotServer.replyTimeout)
        } catch {
            throw AgentFailure(message: "Could not run Copilot: \(error.localizedDescription)")
        }
        guard result.succeeded else {
            let message = result.errorOutput.trimmed
            throw AgentFailure(message: message.isEmpty
                ? "Copilot could not list its MCP servers."
                : message)
        }
        guard let entries = Self.entries(in: Data(result.output.utf8)) else {
            throw AgentFailure(message: "Copilot returned an MCP server list the app could not read.")
        }
        return entries.filter { $0.value.enabled }.map { name, entry in
            DisabledMCPServer(name: name,
                              transport: entry.command != nil ? .stdio : .streamableHTTP)
        }.sorted { $0.name < $1.name }
    }

    // Kept separate from process handling so the supported Copilot CLI forms stay easy
    // to exercise without launching a real CLI in tests.
    package nonisolated static func removeArguments(_ name: String) -> [String] { ["mcp", "remove", name] }

    package nonisolated static func addArguments(for server: Server, executable: String?) -> [String]? {
        if server.isRemote {
            guard ["http", "sse"].contains(server.transport), server.oauth == nil,
                  let url = server.url, !url.isEmpty else { return nil }
            var args = ["mcp", "add", server.name, url]
            if server.transport == "sse" { args += ["--transport", "sse"] }
            for header in server.headers where !header.key.isEmpty {
                args += ["--header", "\(header.key): \(header.value)"]
            }
            return args
        }
        guard let executable, !executable.isEmpty else { return nil }
        var args = ["mcp", "add", server.name]
        for variable in server.env where !variable.key.isEmpty {
            args += ["--env", "\(variable.key)=\(variable.value)"]
        }
        return args + ["--", executable] + server.args
    }

    // What `copilot mcp list --json` printed: every server by name, local ones with a
    // command and remote ones with a URL.
    package nonisolated static func entries(in data: Data) -> [String: Entry]? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let servers = root["mcpServers"] as? [String: Any] else { return nil }
        var entries: [String: Entry] = [:]
        for (name, value) in servers {
            guard let raw = value as? [String: Any] else { continue }
            var entry = Entry()
            entry.command = raw["command"] as? String
            entry.args = raw["args"] as? [String] ?? []
            entry.env = raw["env"] as? [String: String] ?? [:]
            entry.url = raw["url"] as? String
            entry.headers = raw["headers"] as? [String: String] ?? [:]
            entry.enabled = raw["enabled"] as? Bool ?? true
            // "local" is Copilot's word for a command it starts itself; the app calls
            // that stdio and reads a missing type as one, so it is not carried over.
            if let type = raw["type"] as? String, type != "local" { entry.type = type }
            entries[name] = entry
        }
        return entries
    }

    package func unsupportedMessage(_ server: Server) -> String {
        if server.isRemote, !["http", "sse"].contains(server.transport) {
            return "Copilot supports streamable HTTP and SSE MCP servers, not \(server.transport.uppercased())."
        }
        if server.oauth != nil { return OAuthClient.unsupportedMessage(agent: "Copilot") }
        return "\"\(server.name)\" needs a command or url to register."
    }
}
