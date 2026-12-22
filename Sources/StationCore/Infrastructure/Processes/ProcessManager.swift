import Foundation
import Synchronization
import Observation

package enum RunState: Equatable {
    case stopped
    case running
    case failed(String)

    package var isActive: Bool { self == .running }
}

// Launches and tracks the actual mcp-grafana process for a server. Running state
// is in-memory only: nothing is running right after the app starts.
@MainActor
@Observable
package final class ProcessManager {
    package init() {}
    private var processes: [Server.ID: Process] = [:]
    // The read end of each server's output, kept so its handler can be dropped on exit.
    private var outputs: [Server.ID: FileHandle] = [:]
    // Only a server run in HTTP mode holds a port; its endpoint is read off it.
    private var ports: [Server.ID: Int] = [:]
    package private(set) var states: [Server.ID: RunState] = [:]
    package private(set) var logs: [Server.ID: String] = [:]
    // When each running server started, so the page can say how long it has been up.
    package private(set) var startedAt: [Server.ID: Date] = [:]

    package func state(_ id: Server.ID) -> RunState { states[id] ?? .stopped }

    // Where a server run in HTTP mode answers; nil for one on stdio or not running.
    package func endpoint(for id: Server.ID) -> String? {
        ports[id].map { "http://localhost:\($0)/mcp" }
    }

    package func toggle(_ server: Server) {
        state(server.id).isActive ? stop(server.id) : start(server)
    }

    package func start(_ server: Server) {
        guard !state(server.id).isActive else { return }
        guard let executable = Self.resolve(server.command ?? "") else {
            states[server.id] = .failed(
                "Could not find \"\(server.command ?? "")\" on PATH. Install it (go install github.com/grafana/mcp-grafana/cmd/mcp-grafana@latest) or use an absolute path.")
            return
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        // For Grafana with no transport args, run a reachable HTTP server instead of
        // an idle stdio process. Other servers run exactly as configured.
        let httpMode = server.isGrafana && server.args.isEmpty
        let port = httpMode ? nextPort() : nil
        process.arguments = port.map { ["-t", "streamable-http", "-address", "localhost:\($0)"] }
            ?? server.args

        var env = Self.environment()
        for variable in server.env where !variable.key.isEmpty {
            env[variable.key] = variable.value
        }
        process.environment = env

        let pipe: ProcessPipe
        do {
            pipe = try ProcessPipe()
        } catch {
            states[server.id] = .failed(error.localizedDescription)
            return
        }
        CommandRunner.closeOnExec(pipe)
        process.standardOutput = pipe.fileHandleForWriting
        process.standardError = pipe.fileHandleForWriting
        logs[server.id] = ""

        let id = server.id
        let manager = self
        // A read off a pipe can land in the middle of a multi-byte character, and
        // decoding that half on its own answers nothing, which would drop the whole
        // chunk. Framing on newlines first holds the partial tail back until the rest
        // of it arrives, so no output is lost.
        let lines = LineBuffer()
        pipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            let complete = data.isEmpty ? lines.flush() : lines.lines(from: data)
            guard !complete.isEmpty else { return }
            let text = complete.map { $0 + "\n" }.joined()
            Task { @MainActor in manager.appendLog(id, text) }
        }
        process.terminationHandler = { finished in
            let code = finished.terminationStatus
            Task { @MainActor in manager.processEnded(id, code: code) }
        }

        do {
            try process.run()
            processes[id] = process
            outputs[id] = pipe.fileHandleForReading
            ports[id] = port
            startedAt[id] = Date()
            states[id] = .running
        } catch {
            pipe.fileHandleForReading.readabilityHandler = nil
            process.terminationHandler = nil
            states[id] = .failed(error.localizedDescription)
        }
        // The child has its own copy of the write end now. Ours has to go, or the read end
        // never reaches end of file once the server exits.
        try? pipe.fileHandleForWriting.close()
    }

    package func stop(_ id: Server.ID) {
        guard let process = processes[id] else {
            states[id] = .stopped
            return
        }
        process.terminationHandler = nil
        process.terminate()
        cleanup(id)
        states[id] = .stopped
    }

    package func stopAll() {
        for id in Array(processes.keys) { stop(id) }
    }

    package func startAll(_ servers: [Server]) {
        for server in servers where !state(server.id).isActive { start(server) }
    }

    package func stopAll(_ ids: [Server.ID]) {
        for id in ids where state(id).isActive { stop(id) }
    }

    package func clearLog(_ id: Server.ID) { logs[id] = "" }

    // A server is kept by name, so its log and the reason it last failed follow a rename.
    // Only a stopped one is renamed, so there is no process or port to move.
    package func rename(_ id: Server.ID, to newID: Server.ID) {
        guard id != newID, !state(id).isActive else { return }
        states[newID] = states.removeValue(forKey: id)
        logs[newID] = logs.removeValue(forKey: id)
    }

    package func runningCount(among ids: [Server.ID]) -> Int {
        ids.count { state($0).isActive }
    }

    // MARK: - Private

    private func processEnded(_ id: Server.ID, code: Int32) {
        // Ignore if we already stopped it deliberately.
        guard processes[id] != nil else { return }
        cleanup(id)
        states[id] = code == 0 ? .stopped : .failed("Exited with code \(code). See output below.")
    }

    // Both exit paths land here, so the read handler is cleared here too: a server that
    // exits on its own would otherwise keep its pipe, its dispatch source and the
    // closure's reference to this manager alive for the rest of the app's life.
    private func cleanup(_ id: Server.ID) {
        outputs[id]?.readabilityHandler = nil
        outputs[id] = nil
        processes[id] = nil
        ports[id] = nil
        startedAt[id] = nil
    }

    private func appendLog(_ id: Server.ID, _ text: String) {
        var current = (logs[id] ?? "") + text
        if current.count > 8000 { current = String(current.suffix(8000)) }
        logs[id] = current
    }

    private func nextPort() -> Int {
        let used = Set(ports.values)
        var port = 8000
        while used.contains(port) { port += 1 }
        return port
    }

    // MARK: - Executable resolution

    // A Finder-launched app has a minimal PATH, so search the usual install dirs too.
    nonisolated private static let searchDirs: [String] = {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var dirs = (ProcessInfo.processInfo.environment["PATH"] ?? "")
            .split(separator: ":").map(String.init)
        dirs += ["/opt/homebrew/bin", "/usr/local/bin", "\(home)/go/bin", "\(home)/.local/bin", "/usr/bin", "/bin"]
        return dirs
    }()

    package nonisolated static let searchPath: String = searchDirs.joined(separator: ":")

    // What a command the app starts is given: the app's own environment, with the search
    // path in place of the minimal PATH a Finder launch has.
    package nonisolated static func environment(
        searchPath: String = ProcessManager.searchPath
    ) -> [String: String] {
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = searchPath
        return environment
    }

    // Resolving walks every search directory, and callers ask on hot paths - once per git
    // command, once per plugin row while the Skills sheet redraws. A command that resolved
    // once keeps its path, since the binary does not move while the app runs. A command
    // that did not resolve is looked up again, so installing a CLI takes effect without a
    // restart.
    package nonisolated static func resolve(_ command: String) -> String? {
        guard !command.isEmpty else { return nil }
        if let cached = resolved.value(for: command) { return cached }
        let path = search(command)
        if let path { resolved.store(path, for: command) }
        return path
    }

    nonisolated private static func search(_ command: String) -> String? {
        if command.contains("/") {
            return isExecutableFile(command) ? command : nil
        }
        for dir in searchDirs {
            let path = (dir as NSString).appendingPathComponent(command)
            if isExecutableFile(path) { return path }
        }
        return nil
    }

    nonisolated private static func isExecutableFile(_ path: String) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory)
            && !isDirectory.boolValue
            && FileManager.default.isExecutableFile(atPath: path)
    }

    nonisolated private static let resolved = ResolvedCommands()
}

// Reached from any thread, so it carries its own lock rather than relying on the caller.
private final class ResolvedCommands: Sendable {
    private let paths = Mutex<[String: String]>([:])

    package func value(for command: String) -> String? {
        paths.withLock { $0[command] }
    }

    package func store(_ path: String, for command: String) {
        paths.withLock { $0[command] = path }
    }
}
