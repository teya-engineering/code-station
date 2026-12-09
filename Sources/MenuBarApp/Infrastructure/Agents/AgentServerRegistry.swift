import Foundation

// What keeping the app's MCP servers registered with one coding agent's CLI comes to.
// The agents differ in the arguments their CLI takes, in which servers it can hold and
// in how its registry is read back. Everything else is the same for all of them and
// lives in the extension below.
@MainActor
protocol AgentServerRegistry: AnyObject {
    // The CLI's name on a command line, and the agent's name in a sentence.
    static var cliName: String { get }
    static var agentTitle: String { get }

    var available: Bool { get }
    var registrar: CLIRegistrar { get }

    func isRegistered(_ name: String) -> Bool
    // Whether the CLI can hold this server at all.
    func supports(_ server: Server) -> Bool
    // A registered server whose command, url or token has changed since it was added.
    func isOutOfSync(_ server: Server) -> Bool

    // The CLI's own `mcp add` and `mcp remove` arguments. A server it cannot add has none.
    func registrationArguments(for server: Server) -> [String]?
    // The same, for a server that takes over the entry held under `name`, so an agent
    // can carry over what that entry holds and the app does not model.
    func registrationArguments(for server: Server, replacing name: String) -> [String]?
    func removalArguments(for name: String) -> [String]
    // Why a server has no add arguments, in words for the person.
    func unsupportedMessage(_ server: Server) -> String

    // A CLI whose registry is read back one server at a time needs to know which servers
    // the app holds. One that reads a whole file back has nothing to keep.
    func remember(_ server: Server)
    func forget(_ name: String)
    func rememberOnly(_ servers: [Server])

    // Reads back what a run of steps left in the CLI's registry.
    func reload()
}

extension AgentServerRegistry {
    func registrationArguments(for server: Server, replacing name: String) -> [String]? {
        registrationArguments(for: server)
    }

    var agentTitle: String { Self.agentTitle }
    var bulkBusy: Bool { registrar.bulkBusy }
    var errors: [String: String] { registrar.errors }

    func isBusy(_ name: String) -> Bool { registrar.isBusy(name) }

    func supports(_ server: Server) -> Bool { true }
    func remember(_ server: Server) {}
    func forget(_ name: String) {}
    func rememberOnly(_ servers: [Server]) {}

    func serversNeedingSync(_ servers: [Server]) -> [Server] {
        servers.filter {
            $0.hasValidName && supports($0) && (!isRegistered($0.name) || isOutOfSync($0))
        }
    }

    // Prefer the absolute path (a Finder-launched app has a minimal PATH), but fall
    // back to the bare command so servers already on PATH still register.
    func resolvedCommand(_ server: Server) -> String? {
        guard let command = server.command, !command.isEmpty else { return nil }
        return ProcessManager.resolve(command) ?? command
    }

    // Whether a server the CLI starts itself differs from what the CLI has saved for it.
    func localDiffers(_ server: Server, command: String?, args: [String],
                      env: [String: String]) -> Bool {
        command != resolvedCommand(server) || args != server.args
            || env != EnvVar.values(server.env)
    }

    // Pasteable shell command shown by "Copy command" (this one is quoted for a shell).
    func addCommand(for server: Server) -> String? {
        guard let arguments = registrationArguments(for: server) else { return nil }
        return ([Self.cliName] + arguments).map(\.shellQuoted).joined(separator: " ")
    }

    func add(_ server: Server) {
        guard let arguments = registrationArguments(for: server) else {
            registrar.errors[server.name] = unsupportedMessage(server)
            return
        }
        remember(server)
        runSteps([arguments], names: [server.name])
    }

    func remove(_ name: String) {
        runSteps([removalArguments(for: name)], names: [name])
    }

    // Remove then add, so a changed command, URL or token replaces the old registration.
    func reregister(_ server: Server) {
        guard let arguments = registrationArguments(for: server) else {
            registrar.errors[server.name] = unsupportedMessage(server)
            return
        }
        remember(server)
        runSteps([removalArguments(for: server.name), arguments], names: [server.name])
    }

    // A renamed server takes the new name and then leaves its old registration, in one
    // run so the two steps cannot race. The old entry goes only once the new one is in,
    // so a failed add leaves the agent with the server it had. One that cannot be added
    // at all keeps the old entry too, and says so.
    func rename(_ oldName: String, to server: Server) {
        forget(oldName)
        remember(server)
        guard isRegistered(oldName) else { return }
        guard let arguments = registrationArguments(for: server, replacing: oldName) else {
            registrar.errors[server.name] = CLIRegistrar.keptMessage(oldName, agent: Self.agentTitle)
            return
        }
        runSteps([arguments, removalArguments(for: oldName)], names: [server.name],
                 stoppingAtFailure: true)
    }

    // Register everything missing and re-register everything out of sync.
    func syncAll(_ servers: [Server]) {
        rememberOnly(servers)
        let plan = CLIRegistrar.plan(serversNeedingSync(servers),
                                     add: { registrationArguments(for: $0) },
                                     remove: { removalArguments(for: $0) },
                                     isRegistered: { isRegistered($0) })
        guard !plan.steps.isEmpty else { return }
        runSteps(plan.steps, names: plan.names)
    }

    private func runSteps(_ steps: [[String]], names: [String], stoppingAtFailure: Bool = false) {
        registrar.run(steps, names: names, stoppingAtFailure: stoppingAtFailure) { [weak self] in
            self?.reload()
        }
    }
}
