import Foundation
import Observation

// What the person's own shell exports, read once so an agent can be started with it.
//
// An app opened from Finder or the Dock is handed a bare environment: nothing a shell
// profile exports is in it. An agent started with that runs builds that cannot find the
// Java home, the Docker socket or a registry token the same build finds in a terminal,
// and such a build tends to hang or fail far from the cause.
@MainActor @Observable
package final class ShellEnvironment {
    package enum State: Equatable, Sendable {
        case unread
        case reading
        case read(variables: Int, at: Date)
        case failed(String)
    }

    package private(set) var state: State = .unread
    @ObservationIgnored private var variables: [String: String] = [:]
    @ObservationIgnored private var reads = 0

    package init() {}

    // Says where the output of the profile ends and the environment begins, since a
    // profile is free to print a banner of its own.
    package nonisolated static let marker = "__CODE_STATION_ENVIRONMENT__"

    // A shell describes itself in these, so copying them would tell the agent it sits
    // one level deep in a folder it was never started in.
    private nonisolated static let ownToTheShell: Set<String> = ["PWD", "OLDPWD", "SHLVL", "_"]

    // The profile is the person's own code and may wait on a terminal that is not there.
    package nonisolated static let timeout: Duration = .seconds(10)

    package func load(shell: String = TerminalShell.path,
                      timeout: Duration = ShellEnvironment.timeout) async {
        reads += 1
        let read = reads
        state = .reading
        let started = Date()
        let outcome = await Self.read(shell: shell, timeout: timeout)
        // A second read asked for while this one ran is the one that counts.
        guard read == reads else { return }
        let seconds = String(format: "%.1f", Date().timeIntervalSince(started))
        switch outcome {
        case .success(let found):
            variables = found
            state = .read(variables: found.count, at: Date())
            SessionLog.note("shell environment read shell=\(shell) variables=\(found.count) seconds=\(seconds)")
        case .failure(let failure):
            variables = [:]
            state = .failed(failure.message)
            SessionLog.note("shell environment not read shell=\(shell) seconds=\(seconds) reason=\(failure.message)")
        }
    }

    // What an agent is started with: the app's environment with the shell's on top.
    // Until the shell has been read, or when it could not be, that is the app's alone.
    package func applied(to base: [String: String]) -> [String: String] {
        Self.merge(shell: variables, over: base)
    }

    package struct Failure: Error, Equatable, Sendable {
        package let message: String
    }

    package nonisolated static func read(shell: String, timeout: Duration) async -> Result<[String: String], Failure> {
        // -i and -l together read every file a terminal window would, which is where
        // people keep their exports.
        let command = "printf '%s' \(marker); /usr/bin/env -0; printf '%s' \(marker)"
        do {
            let result = try await CommandRunner.run(
                executable: shell, arguments: ["-ilc", command],
                environment: ProcessManager.environment(), timeout: timeout)
            guard let found = parse(result.output), !found.isEmpty else {
                return .failure(Failure(message: result.succeeded
                    ? "Your shell started but did not list its environment."
                    : "Your shell exited with status \(result.status) before listing its environment."))
            }
            return .success(found)
        } catch CommandRunner.RunError.timedOut {
            return .failure(Failure(
                message: "Your shell took more than \(timeout.components.seconds)s to start."))
        } catch {
            return .failure(Failure(message: error.localizedDescription))
        }
    }

    // The text between the two markers, as NUL-separated NAME=value entries. A value can
    // hold line breaks and equals signs, which is why neither is used to split on.
    package nonisolated static func parse(_ output: String) -> [String: String]? {
        let parts = output.components(separatedBy: marker)
        guard parts.count >= 3 else { return nil }
        var found: [String: String] = [:]
        for entry in parts[parts.count - 2].split(separator: "\0") {
            guard let equals = entry.firstIndex(of: "="), equals != entry.startIndex else { continue }
            found[String(entry[..<equals])] = String(entry[entry.index(after: equals)...])
        }
        return found
    }

    package nonisolated static func merge(shell: [String: String], over base: [String: String]) -> [String: String] {
        var merged = base
        for (name, value) in shell where !ownToTheShell.contains(name) && name != "PATH" {
            merged[name] = value
        }
        // The shell's folders come first, as they would in a terminal. The app's own are
        // kept behind them so a tool it could find before is never lost.
        var seen: Set<Substring> = []
        let folders = ((shell["PATH"] ?? "").split(separator: ":") + (base["PATH"] ?? "").split(separator: ":"))
            .filter { seen.insert($0).inserted }
        if !folders.isEmpty { merged["PATH"] = folders.joined(separator: ":") }
        return merged
    }
}
