import Foundation
import Observation

// The half of registering MCP servers with a coding agent's CLI that is the same for
// every agent: running its `mcp add` and `mcp remove` steps one at a time, and keeping
// track of which servers are being worked on and what went wrong for each. The managers
// decide the arguments and read the CLI's config back afterwards; this runs the steps.
@MainActor
@Observable
package final class CLIRegistrar {
    private let command: String
    private let notFoundMessage: String

    package private(set) var busy: Set<String> = []
    package private(set) var bulkBusy = false
    package var errors: [String: String] = [:]
    package init(command: String, notFoundMessage: String) {
        self.command = command
        self.notFoundMessage = notFoundMessage
    }

    package func isBusy(_ name: String) -> Bool { busy.contains(name) }

    // Said under the new name when a renamed server could not be moved in an agent.
    package nonisolated static func keptMessage(_ oldName: String, agent: String) -> String {
        "\(agent) still has this server as \"\(oldName)\", since it can't be added under the new name."
    }

    // The steps that bring one CLI's registrations in line with what the app holds. None
    // of the CLIs can edit a registration, so one that already exists is removed and added
    // again: that is what lets a changed command, url or token replace the old entry
    // rather than sit beside it. A server whose add arguments cannot be built is left out
    // altogether - there is nothing to run for it, and naming it would mark it busy for a
    // step that never comes.
    package nonisolated static func plan(_ servers: [Server],
                                 add: (Server) -> [String]?,
                                 remove: (String) -> [String],
                                 isRegistered: (String) -> Bool)
        -> (steps: [[String]], names: [String]) {
        var steps: [[String]] = []
        var names: [String] = []
        for server in servers {
            guard let adding = add(server) else { continue }
            if isRegistered(server.name) { steps.append(remove(server.name)) }
            steps.append(adding)
            names.append(server.name)
        }
        return (steps, names)
    }

    // The environment every CLI is started with. A Finder-launched app has a minimal PATH,
    // and the CLIs start servers by name.
    package nonisolated static var environment: [String: String] {
        ProcessManager.environment()
    }

    // What one read of a CLI's registry printed, or nil when the CLI could not be run or
    // said no.
    package nonisolated static func output(_ executable: String, _ arguments: [String],
                                   timeout: Duration) async -> String? {
        guard let result = try? await CommandRunner.run(executable: executable,
                                                        arguments: arguments,
                                                        environment: environment,
                                                        timeout: timeout),
              result.succeeded else { return nil }
        return result.output
    }

    // Runs the binary directly, one step at a time, then calls back so the manager can read
    // what the run left in the CLI's config. No login shell: it would source the user's
    // profile, which can spawn daemons that inherit the output pipe and keep it open,
    // hanging the read forever. Steps run in order so writes to the config never race.
    // `stoppingAtFailure` ends the run at the first step that fails, for steps that only
    // make sense once the one before them has worked.
    package func run(_ steps: [[String]], names: [String], stoppingAtFailure: Bool = false,
             onFinished: @escaping @MainActor () -> Void) {
        guard let executable = ProcessManager.resolve(command) else {
            for name in names { errors[name] = notFoundMessage }
            return
        }
        for name in names { busy.insert(name); errors[name] = nil }
        if names.count > 1 { bulkBusy = true }
        Task {
            let failure = await Self.failure(running: steps, executable: executable,
                                             stoppingAtFailure: stoppingAtFailure)
            for name in names {
                busy.remove(name)
                if let failure { errors[name] = failure }
            }
            bulkBusy = false
            onFinished()
        }
    }

    // What went wrong, if anything. A failing "remove" is fine (the server may not exist
    // yet); only a failing "add" is a real error worth surfacing, and the last one wins.
    // A step that could not be run at all ends the run there.
    private nonisolated static func failure(running steps: [[String]],
                                            executable: String,
                                            stoppingAtFailure: Bool) async -> String? {
        var failure: String?
        for arguments in steps {
            let result: CommandRunner.Output
            do {
                result = try await CommandRunner.run(executable: executable,
                                                     arguments: arguments,
                                                     environment: environment,
                                                     timeout: .seconds(60))
            } catch {
                return error.localizedDescription
            }
            guard !result.succeeded, !arguments.contains("remove") else { continue }
            let output = [result.output, result.errorOutput]
                .map(\.trimmed).filter { !$0.isEmpty }.joined(separator: "\n")
            failure = output.isEmpty ? "Command failed (exit \(result.status))." : output
            if stoppingAtFailure { return failure }
        }
        return failure
    }
}
