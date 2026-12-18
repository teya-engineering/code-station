#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif
import Foundation
import StationCore

// Code Station's session engine with no app around it. It keeps the same projects,
// sessions and transcripts the app would, and serves them on the same loopback socket the
// app's "Let other clients connect" setting opens, so a Mac can use it through an SSH
// tunnel the way it uses Code Station on another Mac.
@main
struct StationEngine {
    @MainActor
    static func main() async {
        let options: EngineOptions
        do {
            options = try EngineOptions(arguments: CommandLine.arguments.dropFirst())
        } catch {
            let message = (error as? EngineOptions.Failure)?.message ?? error.localizedDescription
            printError("\(message)\n\n\(EngineOptions.usage)")
            exit(64)
        }
        if options.showsHelp {
            say(EngineOptions.usage)
            exit(0)
        }

        // A session holds a pipe open to a CLI that may exit at any moment. Writing to
        // one that has just gone raises SIGPIPE, which would end the engine with it.
        signal(SIGPIPE, SIG_IGN)
        widenOpenFileLimit()
        SessionLog.note("engine started")
        SessionLog.startMemoryMonitoring()

        let projects = ProjectStore()
        for path in options.projects {
            addProject(at: path, to: projects)
        }

        let runner = SessionRunner(store: projects, configs: ConfigStore())
        let opinionSettled: (UUID) -> Void = { [weak runner] sessionID in
            runner?.secondOpinionSettled(sessionID)
        }
        runner.reviews.onSecondOpinionSettled = opinionSettled
        runner.opinions.onSettled = opinionSettled
        runner.designOpinions.onSettled = opinionSettled
        let engine = SessionEngine(store: projects, runner: runner, gitStats: GitStatsCache())
        let server = EngineServer(store: projects, runner: runner, engine: engine)

        if let port = options.port {
            Preferences.engineServerPort.write(port)
        }
        await server.start()
        guard case .listening(let address) = server.status else {
            if case .failed(let message) = server.status { printError(message) }
            exit(1)
        }
        // The port asked for is a promise to whoever set up a tunnel for it. Ending up on
        // another one would leave that tunnel pointing at nothing, so this is an error.
        if let port = options.port, Int(address.port) != port {
            printError("Port \(port) is in use.")
            server.stop()
            exit(1)
        }

        let connection = ConnectionFile(url: ConnectionFile.location())
        do {
            try connection.write(.init(address: address.url, token: address.token))
        } catch {
            printError("Could not save the token: \(error.localizedDescription)")
            server.stop()
            exit(1)
        }
        reportListening(address: address, connection: connection, projects: projects)
        clearUpAfterEarlierRuns()

        let received = await stopSignal()
        SessionLog.note("engine stopping on signal \(received)")
        connection.remove()
        server.stop()
        runner.stopAll()
        _ = projects.save()
        SessionLog.flush()
        // Linux keeps preferences in memory until asked to write them, and exit skips
        // that, so the port would be forgotten.
        UserDefaults.standard.synchronize()
        exit(0)
    }

    @MainActor
    private static func addProject(at path: String, to projects: ProjectStore) {
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isFolder), isFolder.boolValue else {
            printError("Skipped \(path): there is no folder there.")
            return
        }
        if projects.addProject(at: URL(fileURLWithPath: path)) != nil {
            say("Added project \(path)")
        } else if !projects.projects.contains(where: { $0.path == path }) {
            printError("Skipped \(path): it cannot be a project.")
        }
    }

    @MainActor
    private static func reportListening(address: EngineServer.Address, connection: ConnectionFile,
                                        projects: ProjectStore) {
        let names = projects.projects.map(\.name)
        say("""
            Code Station engine is listening on 127.0.0.1:\(address.port).
              Address: \(address.url)
              Token:   in \(connection.url.path), readable only by this account
              Projects: \(names.isEmpty ? "none yet. Restart with --project PATH to add one." : names.joined(separator: ", "))
            """)
    }

    // Shells and commands from a run that ended without cleaning up are still running
    // and still hold their terminals, so they are closed before anything new starts.
    private static func clearUpAfterEarlierRuns() {
        Task.detached(priority: .utility) {
            let closed = await ShellRegistry.shared.reapOrphans()
            if !closed.isEmpty {
                SessionLog.note("closed \(counted(closed.count, "shell")) left behind by an earlier run")
            }
            let stopped = await ShellRegistry.tasks.reapOrphans()
            if !stopped.isEmpty {
                SessionLog.note("stopped \(counted(stopped.count, "command")) left behind by an earlier run")
            }
        }
    }

    // Waits for Ctrl-C or a stop from the service manager. The signals are taken off
    // their default action first, which would end the process before the sessions stop.
    @MainActor
    private static func stopSignal() async -> Int32 {
        let (received, continuation) = AsyncStream.makeStream(of: Int32.self)
        var sources: [any DispatchSourceSignal] = []
        for number in [SIGINT, SIGTERM] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { continuation.yield(number) }
            source.resume()
            sources.append(source)
        }
        var signals = received.makeAsyncIterator()
        let first = await signals.next() ?? SIGTERM
        sources.forEach { $0.cancel() }
        return first
    }

    // Each agent turn holds several pipes, and a busy engine runs many turns at once.
    // Linux starts a process with room for 1,024 open files, which that soon uses up.
    private static func widenOpenFileLimit() {
        #if canImport(Darwin)
        let resource = RLIMIT_NOFILE
        #else
        let resource = __rlimit_resource_t(RLIMIT_NOFILE.rawValue)
        #endif
        var limit = rlimit()
        guard getrlimit(resource, &limit) == 0 else { return }
        let wanted = min(limit.rlim_max, 65_536)
        guard wanted > limit.rlim_cur else { return }
        limit.rlim_cur = wanted
        _ = setrlimit(resource, &limit)
    }

    // Written straight to the descriptor. Under a service manager stdout is a pipe, and
    // print would hold lines back until a buffer fills.
    private static func say(_ message: String) {
        FileHandle.standardOutput.write(Data((message + "\n").utf8))
    }

    private static func printError(_ message: String) {
        FileHandle.standardError.write(Data((message + "\n").utf8))
    }
}
