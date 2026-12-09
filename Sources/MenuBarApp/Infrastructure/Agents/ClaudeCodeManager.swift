import Foundation
import Observation

// Registers servers with the Claude Code CLI so it actually connects to them.
// Detection reads ~/.claude.json directly (fast, no health checks); changes go
// through `claude mcp add/remove` so the CLI owns its config format.
@MainActor
@Observable
final class ClaudeCodeManager: AgentServerRegistry {
    static let cliName = "claude"
    static let agentTitle = "Claude Code"

    struct Entry: Equatable {
        var command: String?
        var args: [String] = []
        var env: [String: String] = [:]
        var url: String?
        var type: String?
        var headers: [String: String] = [:]
        var oauth: OAuthClient?
    }

    private let configURL: URL
    let registrar = CLIRegistrar(command: "claude",
                                 notFoundMessage: "Claude Code CLI not found on PATH.")
    private(set) var entries: [String: Entry] = [:]
    let available: Bool

    // What `claude mcp list` last said about each server it reached for. Kept between
    // sheet openings, since a full check takes a few seconds.
    private(set) var health: [String: AgentConfiguredServer.Health] = [:]
    private var isCheckingAll = false
    private(set) var checkedAt: Date?
    let serverWork = AgentServerWork()

    init() {
        configURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude.json")
        available = ProcessManager.resolve("claude") != nil
        refresh()
    }

    func isRegistered(_ name: String) -> Bool { entries[name] != nil }

    // A changed token or endpoint needs to replace the agent's saved registration.
    func isOutOfSync(_ server: Server) -> Bool {
        guard let entry = entries[server.name] else { return false }
        if server.isRemote { return Self.remoteDiffers(server, from: entry) }
        return localDiffers(server, command: entry.command, args: entry.args, env: entry.env)
    }

    // Only Claude Code keeps the OAuth client, so it is compared here and not in
    // `matchesRemote`, which the agents that cannot hold one share. A server with no
    // client says nothing about the one Claude Code holds, so a client added there by
    // hand is not a difference, and a re-registration for another reason carries it over
    // (see `keepingClient`). The cost is that clearing the client here does not reach
    // Claude Code's copy: removing the server there and adding it again does.
    nonisolated static func remoteDiffers(_ server: Server, from entry: Entry) -> Bool {
        !server.matchesRemote(command: entry.command, url: entry.url,
                              type: entry.type, headers: entry.headers)
            || (server.oauth != nil && server.oauth != entry.oauth)
    }

    func reload() { refresh() }

    func refresh() {
        guard let data = try? Data(contentsOf: configURL),
              let result = Self.configurationEntries(in: data) else {
            entries = [:]
            return
        }
        entries = result
    }

    nonisolated static func configurationEntries(in data: Data) -> [String: Entry]? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let servers = obj["mcpServers"] as? [String: Any] else { return nil }
        var result: [String: Entry] = [:]
        for (name, value) in servers {
            let dict = value as? [String: Any]
            result[name] = Entry(command: dict?["command"] as? String,
                                 args: (dict?["args"] as? [String]) ?? [],
                                 env: (dict?["env"] as? [String: String]) ?? [:],
                                 url: dict?["url"] as? String,
                                 type: dict?["type"] as? String,
                                 headers: (dict?["headers"] as? [String: String]) ?? [:],
                                 oauth: oauthClient(in: dict?["oauth"]))
        }
        return result
    }

    // The "oauth" of an entry, as `claude mcp add --client-id --callback-port` writes it:
    // the client as text and the port as a number. An entry that holds neither has none.
    nonisolated private static func oauthClient(in value: Any?) -> OAuthClient? {
        guard let object = value as? [String: Any] else { return nil }
        return OAuthClient(clientId: object["clientId"] as? String,
                           callbackPort: OAuthClient.port(object["callbackPort"])).normalized
    }

    // A filtered configuration only hides the servers the app manages, since only those
    // carry an environment. Servers added to Claude Code by hand pass through as Claude
    // Code stores them, so fields the app does not model are kept. The ones it does model,
    // OAuth client included, come from its own file for the servers it manages, except
    // that a managed server with no client takes the one Claude Code holds for the same
    // URL, as a registration does (see `keepingClient`).
    nonisolated static func addingOwnServers(to filtered: Data, from claudeConfig: Data?,
                                             managedNames: Set<String>) -> Data? {
        guard var file = try? JSONSerialization.jsonObject(with: filtered) as? [String: Any]
        else { return nil }
        var servers = file["mcpServers"] as? [String: Any] ?? [:]
        let own = claudeConfig
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            .flatMap { $0["mcpServers"] as? [String: Any] } ?? [:]
        for (name, entry) in own {
            if !managedNames.contains(name) {
                servers[name] = entry
            } else if var managed = servers[name] as? [String: Any], managed["oauth"] == nil,
                      let theirs = entry as? [String: Any], let client = theirs["oauth"],
                      managed["url"] != nil, managed["url"] as? String == theirs["url"] as? String {
                managed["oauth"] = client
                servers[name] = managed
            }
        }
        file["mcpServers"] = servers
        return try? JSONSerialization.data(withJSONObject: file,
                                           options: [.prettyPrinted, .sortedKeys])
    }

    // MARK: - Servers Claude Code owns

    // What Claude Code last said about a server it holds, whoever registered it.
    func registration(of name: String) -> AgentConfiguredServer.Registration? {
        entries[name].map { .claudeCode($0, health: health[name], work: work(on: name)) }
    }

    // The full list is not counted as work on each server: it waits for the slowest one,
    // so a quick server would read "checking" for as long as the slowest takes.
    func work(on name: String) -> AgentConfiguredServer.Work? {
        serverWork.work[name]
    }

    // `claude mcp list` connects to every server to report on it, which is the only
    // way to learn whether one needs a sign-in. It takes as long as the slowest server,
    // so the server on screen is also checked by itself.
    func checkHealth() {
        guard available, !isCheckingAll else { return }
        isCheckingAll = true
        Task {
            let output = try? await AgentServerWork.output("claude", ["mcp", "list"],
                                                           timeout: .seconds(90))
            isCheckingAll = false
            guard let output else { return }
            health = Self.health(inList: output)
            checkedAt = .now
        }
    }

    // For a server coming into view. Work already running on it, such as a sign-in
    // waiting on the browser, is left alone rather than replaced.
    func checkHealthIfIdle(of name: String) {
        guard available, isRegistered(name), serverWork.work[name] == nil else { return }
        checkHealth(of: name)
    }

    func checkHealth(of name: String) {
        serverWork.perform(.checking, on: name) {
            try await AgentServerWork.output("claude", ["mcp", "get", name], timeout: .seconds(60))
        } then: { [weak self] output in
            guard let self else { return }
            health[name] = Self.health(inGet: output)
            checkedAt = .now
        }
    }

    // Claude Code opens the browser itself and waits for the sign-in to come back, but
    // only on a terminal: without one it quits at once.
    func signIn(_ name: String) {
        serverWork.perform(.signingIn, on: name) {
            try await AgentServerWork.terminalOutput("claude", ["mcp", "login", name],
                                                     timeout: .seconds(300))
        } then: { [weak self] _ in
            self?.checkHealth(of: name)
        }
    }

    func signOut(_ name: String) {
        serverWork.perform(.checking, on: name) {
            try await AgentServerWork.output("claude", ["mcp", "logout", name], timeout: .seconds(30))
        } then: { [weak self] _ in
            self?.checkHealth(of: name)
        }
    }

    // Lines read "name: target - ✔ Connected". The target is a URL or a command line,
    // which can hold either separator, so the name ends at the first ": " and the
    // status starts after the last " - ".
    nonisolated static func health(inList output: String) -> [String: AgentConfiguredServer.Health] {
        var result: [String: AgentConfiguredServer.Health] = [:]
        for line in output.split(separator: "\n") {
            guard let nameEnd = line.range(of: ": "),
                  let statusStart = line.range(of: " - ", options: .backwards),
                  statusStart.lowerBound > nameEnd.lowerBound,
                  let health = health(inStatus: String(line[statusStart.upperBound...]))
            else { continue }
            result[String(line[..<nameEnd.lowerBound])] = health
        }
        return result
    }

    nonisolated static func health(inGet output: String) -> AgentConfiguredServer.Health? {
        for line in output.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("Status:") {
                return health(inStatus: String(trimmed.dropFirst("Status:".count)))
            }
        }
        return nil
    }

    // Matched on words rather than the marks, which differ between releases. A status
    // the app does not know, such as a project server waiting for approval, is left
    // unread rather than guessed at.
    nonisolated static func health(inStatus status: String) -> AgentConfiguredServer.Health? {
        let words = status.lowercased()
        if words.contains("needs auth") || words.contains("authentication") { return .needsSignIn }
        if words.contains("failed") { return .failed }
        if words.contains("connected") { return .connected }
        return nil
    }

    // MARK: - Arguments

    func registrationArguments(for server: Server) -> [String]? {
        registrationArguments(for: server, replacing: server.name)
    }

    func registrationArguments(for server: Server, replacing name: String) -> [String]? {
        Self.addArguments(for: Self.keepingClient(server, from: entries[name]),
                          executable: resolvedCommand(server))
    }

    // A server with no client here takes the one Claude Code already holds for the same
    // URL, so replacing the entry for a new token or name does not strip a client added
    // there by hand and leave a server that cannot sign in. A new URL is a new server, whose client
    // is not assumed to carry over.
    nonisolated static func keepingClient(_ server: Server, from entry: Entry?) -> Server {
        guard server.isRemote, server.oauth == nil, let entry, let client = entry.oauth,
              entry.url == server.url else { return server }
        var kept = server
        kept.oauth = client
        return kept
    }

    nonisolated static func addArguments(for server: Server, executable: String?) -> [String]? {
        if server.isRemote, let url = server.url {
            var args = ["mcp", "add", "--transport", server.transport, server.name, url, "-s", "user"]
            // Before the headers, whose option takes every value that follows it.
            if let oauth = server.oauth {
                if let clientId = oauth.clientId { args += ["--client-id", clientId] }
                if let port = oauth.callbackPort { args += ["--callback-port", String(port)] }
            }
            for header in server.headers where !header.key.isEmpty {
                args += ["--header", "\(header.key): \(header.value)"]
            }
            return args
        }
        guard let executable else { return nil }
        var args = ["mcp", "add", server.name, "-s", "user"]
        for variable in server.env where !variable.key.isEmpty {
            args += ["-e", "\(variable.key)=\(variable.value)"]
        }
        args += ["--", executable] + server.args
        return args
    }

    func removalArguments(for name: String) -> [String] { ["mcp", "remove", name, "-s", "user"] }

    func unsupportedMessage(_ server: Server) -> String {
        "\"\(server.name)\" needs a command or url to register."
    }
}
