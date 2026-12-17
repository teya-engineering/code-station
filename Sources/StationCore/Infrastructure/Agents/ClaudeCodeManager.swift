import Foundation
import Observation

// Registers servers with the Claude Code CLI so it actually connects to them.
// Detection reads ~/.claude.json directly (fast, no health checks); changes go
// through `claude mcp add/remove` so the CLI owns its config format.
@MainActor
@Observable
package final class ClaudeCodeManager: AgentServerRegistry {
    package static let cliName = "claude"
    package static let agentTitle = "Claude Code"

    package struct Entry: Equatable {
        package var command: String?
        package var args: [String] = []
        package var env: [String: String] = [:]
        package var url: String?
        package var type: String?
        package var headers: [String: String] = [:]
        package var oauth: OAuthClient?
    }

    private let configURL: URL
    package let registrar = CLIRegistrar(command: "claude",
                                 notFoundMessage: "Claude Code CLI not found on PATH.")
    package private(set) var entries: [String: Entry] = [:]
    package let available: Bool

    // What `claude mcp list` last said about each server it reached for. Kept between
    // sheet openings, since a full check takes a few seconds.
    package private(set) var health: [String: AgentConfiguredServer.Health] = [:]
    private var isCheckingAll = false
    package private(set) var checkedAt: Date?
    package let serverWork = AgentServerWork()

    package init() {
        configURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude.json")
        available = ProcessManager.resolve("claude") != nil
        refresh()
    }

    package func isRegistered(_ name: String) -> Bool { entries[name] != nil }

    // A changed token or endpoint needs to replace the agent's saved registration.
    package func isOutOfSync(_ server: Server) -> Bool {
        guard let entry = entries[server.name] else { return false }
        if server.isRemote { return Self.remoteDiffers(server, from: entry) }
        return localDiffers(server, command: entry.command, args: entry.args, env: entry.env)
    }

    // Only Claude Code keeps the OAuth client, so it is compared here and not in
    // `matchesRemote`, which the agents that cannot hold one share. The app's client is
    // the one that counts, so a client Claude Code holds and the app does not is a
    // difference too, and an update removes it.
    package nonisolated static func remoteDiffers(_ server: Server, from entry: Entry) -> Bool {
        !server.matchesRemote(command: entry.command, url: entry.url,
                              type: entry.type, headers: entry.headers)
            || server.oauth != entry.oauth
    }

    // The client Claude Code holds for a server that has none here, which an update
    // would remove. The card names it so the person can copy it in first.
    package func clientOnlyInClaude(_ server: Server) -> OAuthClient? {
        guard server.isRemote, server.oauth == nil else { return nil }
        return entries[server.name]?.oauth
    }

    package func reload() { refresh() }

    package func refresh() {
        guard let data = try? Data(contentsOf: configURL),
              let result = Self.configurationEntries(in: data) else {
            entries = [:]
            return
        }
        entries = result
    }

    package nonisolated static func configurationEntries(in data: Data) -> [String: Entry]? {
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
    // Code stores them, so fields the app does not model are kept. A server the app
    // manages comes only from its own file, so a session signs in with the client the
    // server's page shows.
    package nonisolated static func addingOwnServers(to filtered: Data, from claudeConfig: Data?,
                                             managedNames: Set<String>) -> Data? {
        guard var file = try? JSONSerialization.jsonObject(with: filtered) as? [String: Any]
        else { return nil }
        var servers = file["mcpServers"] as? [String: Any] ?? [:]
        let own = claudeConfig
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            .flatMap { $0["mcpServers"] as? [String: Any] } ?? [:]
        for (name, entry) in own where !managedNames.contains(name) {
            servers[name] = entry
        }
        file["mcpServers"] = servers
        return try? JSONSerialization.data(withJSONObject: file,
                                           options: [.prettyPrinted, .sortedKeys])
    }

    // MARK: - Servers Claude Code owns

    // What Claude Code last said about a server it holds, whoever registered it.
    package func registration(of name: String) -> AgentConfiguredServer.Registration? {
        entries[name].map { .claudeCode($0, health: health[name], work: work(on: name)) }
    }

    // The full list is not counted as work on each server: it waits for the slowest one,
    // so a quick server would read "checking" for as long as the slowest takes.
    package func work(on name: String) -> AgentConfiguredServer.Work? {
        serverWork.work[name]
    }

    // `claude mcp list` connects to every server to report on it, which is the only
    // way to learn whether one needs a sign-in. It takes as long as the slowest server,
    // so the server on screen is also checked by itself.
    package func checkHealth() {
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
    package func checkHealthIfIdle(of name: String) {
        guard available, isRegistered(name), serverWork.work[name] == nil else { return }
        checkHealth(of: name)
    }

    package func checkHealth(of name: String) {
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
    package func signIn(_ name: String) {
        serverWork.perform(.signingIn, on: name) {
            try await AgentServerWork.terminalOutput("claude", ["mcp", "login", name],
                                                     timeout: .seconds(300))
        } then: { [weak self] _ in
            self?.checkHealth(of: name)
        }
    }

    package func signOut(_ name: String) {
        serverWork.perform(.checking, on: name) {
            try await AgentServerWork.output("claude", ["mcp", "logout", name], timeout: .seconds(30))
        } then: { [weak self] _ in
            self?.checkHealth(of: name)
        }
    }

    // Lines read "name: target - ✔ Connected". The target is a URL or a command line,
    // which can hold either separator, so the name ends at the first ": " and the
    // status starts after the last " - ".
    package nonisolated static func health(inList output: String) -> [String: AgentConfiguredServer.Health] {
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

    package nonisolated static func health(inGet output: String) -> AgentConfiguredServer.Health? {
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
    package nonisolated static func health(inStatus status: String) -> AgentConfiguredServer.Health? {
        let words = status.lowercased()
        if words.contains("needs auth") || words.contains("authentication") { return .needsSignIn }
        if words.contains("failed") { return .failed }
        if words.contains("connected") { return .connected }
        return nil
    }

    // MARK: - Arguments

    package func registrationArguments(for server: Server) -> [String]? {
        Self.addArguments(for: server, executable: resolvedCommand(server))
    }

    package nonisolated static func addArguments(for server: Server, executable: String?) -> [String]? {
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

    package func removalArguments(for name: String) -> [String] { ["mcp", "remove", name, "-s", "user"] }

    package func unsupportedMessage(_ server: Server) -> String {
        "\"\(server.name)\" needs a command or url to register."
    }
}
