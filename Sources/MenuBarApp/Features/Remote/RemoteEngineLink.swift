import Darwin
import Foundation
import Observation
import StationCore

// This Mac as a client of the engine on another Mac. It opens an SSH tunnel to the other
// Mac's engine socket, signs in with that socket's token, and from then on speaks the same
// protocol as the phone: the list of sessions, one open session kept current by the feed,
// and the commands that drive it. SSH does the sign-in to the machine and the encryption,
// which is why the socket on the other side only listens on loopback.
@MainActor
@Observable
final class RemoteEngineLink {
    enum Status: Equatable {
        case off
        case connecting
        case connected
        case failed(String)
    }

    // A sentence from the host, such as a command it turned away. The id lets a view show
    // the same sentence twice in a row.
    struct Refusal: Equatable {
        let id = UUID()
        let message: String
    }

    private(set) var status: Status = .off
    private(set) var projects: [RemoteProject] = []
    private(set) var session: RemoteSessionMirror?
    // The session asked for and not yet sent, so a view can show it is on its way.
    private(set) var opening: String?
    private(set) var refusal: Refusal?
    // What the open session has changed, and the one file's diff last asked for. Both are
    // read when asked for, not kept current, since each read runs git on the other Mac.
    private(set) var changes: RemoteChanges?
    private(set) var diff: RemoteDiff?
    private(set) var readingChanges = false
    private(set) var readingDiff: String?
    // The folders of the open session read so far, by their path inside its folder, and
    // the one file open. Read when asked for, like the changes.
    private(set) var folders: [String: RemoteFolder] = [:]
    private(set) var loadingFolders: Set<String> = []
    private(set) var file: RemoteFile?
    private(set) var readingFile: String?
    // A shell in the open session's folder over there, once one has been asked for.
    private(set) var terminal: RemoteTerminal?

    @ObservationIgnored private var socket: URLSessionWebSocketTask?
    @ObservationIgnored private var tunnel: Task<Void, Never>?
    @ObservationIgnored private var listening: Task<Void, Never>?
    // Bumped on every connect and disconnect, so work left over from an earlier link is let go.
    @ObservationIgnored private var generation = 0
    private let tunnelProgram: String
    private let readyTimeout: Duration

    init(tunnelProgram: String = "/usr/bin/ssh", readyTimeout: Duration = .seconds(20)) {
        self.tunnelProgram = tunnelProgram
        self.readyTimeout = readyTimeout
    }

    // The address as Code Station's settings show it on the other Mac. Only its port and
    // socket matter, since the address is always reached through this Mac's end of a tunnel.
    struct Address: Equatable {
        let port: Int
        let socketID: String

        init?(_ text: String) {
            guard let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
                  url.scheme == "ws", let host = url.host(), ["127.0.0.1", "localhost"].contains(host),
                  let port = url.port, (1...65_535).contains(port),
                  url.pathComponents.count == 3, url.pathComponents[1] == "socket",
                  UUID(uuidString: url.pathComponents[2]) != nil else { return nil }
            self.port = port
            socketID = url.pathComponents[2]
        }

        func url(port local: Int) -> URL? { URL(string: "ws://127.0.0.1:\(local)/socket/\(socketID)") }
    }

    // With no SSH host, the address is opened as it is, for a host on this same Mac or a
    // tunnel the person set up themselves.
    func connect(address text: String, token: String, sshHost: String) async {
        disconnect()
        generation += 1
        let started = generation
        status = .connecting

        guard let address = Address(text) else {
            status = .failed("That address does not look like one from Code Station's settings.")
            return
        }
        let token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else {
            status = .failed("Paste the token from Code Station's settings on the other Mac.")
            return
        }
        let host = sshHost.trimmingCharacters(in: .whitespacesAndNewlines)
        // A host that starts with a dash would be read by ssh as one of its own options.
        guard !host.hasPrefix("-"), !host.contains(where: \.isWhitespace) else {
            status = .failed("That SSH host is not valid.")
            return
        }

        var localPort = address.port
        if !host.isEmpty {
            guard let free = Self.freeLocalPort() else {
                status = .failed("No free port on this Mac for the tunnel.")
                return
            }
            localPort = free
            // A tunnel that ends fails the link, which also ends the tries below.
            startTunnel(to: host, local: free, remote: address.port) { [weak self] reason in
                guard let self, generation == started else { return }
                fail(reason ?? "The SSH tunnel closed.")
            }
        }
        guard let url = address.url(port: localPort) else {
            status = .failed("That address does not look like one from Code Station's settings.")
            return
        }

        // The tunnel's end on this Mac only opens once ssh has signed in, so the first few
        // tries can find nothing there yet.
        let deadline = ContinuousClock.now + readyTimeout
        while generation == started {
            let socket = URLSession.shared.webSocketTask(with: url)
            socket.maximumMessageSize = LANWebSocketServer.maximumMessageSize
            socket.resume()
            let signIn = RemoteCommand(type: .authenticate, version: 1, secret: token)
            if let first = try? await Self.signIn(socket, with: signIn) {
                guard generation == started else {
                    socket.cancel(with: .normalClosure, reason: nil)
                    return
                }
                self.socket = socket
                if case .error(let message, let code)? = Self.decode(first), code == "notAuthorized" {
                    fail(message)
                    return
                }
                status = .connected
                receive(first)
                listen(on: socket, generation: started)
                return
            }
            socket.cancel(with: .normalClosure, reason: nil)
            guard ContinuousClock.now < deadline else {
                fail(host.isEmpty ? "Nothing answered at that address." : "The tunnel opened but nothing answered at that address.")
                return
            }
            try? await Task.sleep(for: .milliseconds(300))
        }
    }

    func disconnect() {
        generation += 1
        socket?.cancel(with: .normalClosure, reason: nil)
        socket = nil
        listening?.cancel()
        listening = nil
        tunnel?.cancel()
        tunnel = nil
        projects = []
        session = nil
        opening = nil
        forgetReads()
        status = .off
    }

    // MARK: - Commands

    func open(_ sessionID: String) {
        opening = sessionID
        send(RemoteCommand(type: .openSession, sessionID: sessionID))
    }

    func close() {
        session = nil
        opening = nil
        forgetReads()
        send(RemoteCommand(type: .closeSession))
    }

    func readChanges() {
        guard let sessionID = session?.sessionID else { return }
        readingChanges = true
        send(RemoteCommand(type: .readChanges, sessionID: sessionID))
    }

    func readDiff(_ path: String) {
        guard let sessionID = session?.sessionID else { return }
        readingDiff = path
        send(RemoteCommand(type: .readDiff, sessionID: sessionID, path: path))
    }

    // An empty path is the session's folder itself.
    func readFolder(_ path: String) {
        guard let sessionID = session?.sessionID else { return }
        loadingFolders.insert(path)
        send(RemoteCommand(type: .readFolder, sessionID: sessionID, path: path))
    }

    func readFile(_ path: String) {
        guard let sessionID = session?.sessionID else { return }
        readingFile = path
        send(RemoteCommand(type: .readFile, sessionID: sessionID, path: path))
    }

    // Starts a shell over there, hanging up any earlier one, which the other Mac does too.
    func openTerminal() {
        guard let sessionID = session?.sessionID else { return }
        let terminal = RemoteTerminal(sessionID: sessionID) { [weak self] command in self?.send(command) }
        self.terminal = terminal
        let size = terminal.size
        send(RemoteCommand(type: .openTerminal, sessionID: sessionID, columns: size.columns, rows: size.rows))
    }

    func closeTerminal() {
        guard terminal != nil else { return }
        terminal = nil
        send(RemoteCommand(type: .closeTerminal))
    }

    // The other Mac hangs up a client's shell when it leaves the session, so the one here
    // goes with everything else read for it.
    private func forgetReads() {
        changes = nil
        diff = nil
        readingChanges = false
        readingDiff = nil
        folders = [:]
        loadingFolders = []
        file = nil
        readingFile = nil
        terminal = nil
    }

    func send(prompt: String) {
        send(RemoteCommand(type: .sendPrompt, prompt: prompt, sessionID: session?.sessionID))
    }

    func stop() {
        send(RemoteCommand(type: .stopTurn, sessionID: session?.sessionID))
    }

    func answer(_ requestID: String, with answer: RemoteCommand.Answer,
                answers: [String: String]? = nil, reason: String? = nil) {
        send(RemoteCommand(type: .answerPermission, prompt: reason, requestID: requestID,
                           answer: answer, answers: answers, sessionID: session?.sessionID))
    }

    func createSession(in projectID: String, worktree: Bool, prompt: String) {
        send(RemoteCommand(type: .createSession, prompt: prompt, projectID: projectID, worktree: worktree))
    }

    private func send(_ command: RemoteCommand) {
        guard let socket, let text = EngineClients.encode(command) else { return }
        socket.send(.string(text)) { _ in }
    }

    // MARK: - What the host sends

    private enum Incoming {
        case directory(RemoteDirectory)
        case snapshot(RemoteSnapshot)
        case update(RemoteUpdate)
        case changes(RemoteChanges)
        case diff(RemoteDiff)
        case folder(RemoteFolder)
        case file(RemoteFile)
        case terminalOutput(RemoteTerminalOutput)
        case terminalExit(RemoteTerminalExit)
        case error(String, code: String?)
        case other
    }

    private func receive(_ text: String) {
        switch Self.decode(text) {
        case .directory(let directory)?:
            // The host only sends the list to a client that is not in a session.
            projects = directory.projects
            session = nil
            opening = nil
            forgetReads()
        case .snapshot(let snapshot)?:
            if session?.sessionID != snapshot.sessionID { forgetReads() }
            session = RemoteSessionMirror(snapshot)
            opening = nil
        case .changes(let changes)?:
            guard changes.sessionID == session?.sessionID else { return }
            self.changes = changes
            readingChanges = false
            // A file that is no longer changed has no diff to keep showing.
            if let diff, !changes.files.contains(where: { $0.path == diff.path }) { self.diff = nil }
        case .diff(let diff)?:
            guard diff.sessionID == session?.sessionID, diff.path == readingDiff else { return }
            self.diff = diff
            readingDiff = nil
        case .folder(let folder)?:
            guard folder.sessionID == session?.sessionID else { return }
            folders[folder.path] = folder
            loadingFolders.remove(folder.path)
        case .file(let file)?:
            guard file.sessionID == session?.sessionID, file.path == readingFile else { return }
            self.file = file
            readingFile = nil
        case .terminalOutput(let output)?:
            guard let terminal, terminal.sessionID == output.sessionID,
                  let data = Data(base64Encoded: output.data) else { return }
            terminal.receive(data)
        case .terminalExit(let exit)?:
            guard let terminal, terminal.sessionID == exit.sessionID else { return }
            terminal.ended(status: exit.status)
        case .update(let update)?:
            guard session != nil else { return }
            if session?.apply(update) == false {
                send(RemoteCommand(type: .resync))
            }
        case .error(let message, let code)?:
            if code == "notAuthorized" {
                fail(message)
            } else {
                opening = nil
                readingChanges = false
                readingDiff = nil
                loadingFolders = []
                readingFile = nil
                refusal = Refusal(message: message)
            }
        case .other?, nil:
            break
        }
    }

    private func listen(on socket: URLSessionWebSocketTask, generation started: Int) {
        listening = Task { [weak self] in
            while !Task.isCancelled {
                let message: URLSessionWebSocketTask.Message
                do {
                    message = try await socket.receive()
                } catch {
                    guard let self, generation == started else { return }
                    fail("The connection to the other Mac was lost.")
                    return
                }
                guard let self, generation == started else { return }
                if case .string(let text) = message { receive(text) }
            }
        }
    }

    private func fail(_ message: String) {
        disconnect()
        status = .failed(message)
    }

    // MARK: - The tunnel

    private func startTunnel(to host: String, local: Int, remote: Int,
                             ended: @escaping @MainActor (String?) -> Void) {
        let program = tunnelProgram
        tunnel = Task {
            let arguments = [
                "-N",
                // There is nobody at a terminal to type a password or accept a new host key,
                // so ssh must sign in with a key or the agent, or fail with a reason.
                "-o", "BatchMode=yes",
                "-o", "ExitOnForwardFailure=yes",
                "-o", "ConnectTimeout=10",
                "-o", "ServerAliveInterval=15",
                "-L", "127.0.0.1:\(local):127.0.0.1:\(remote)",
                "--", host
            ]
            let reason: String?
            do {
                let output = try await CommandRunner.run(executable: program, arguments: arguments,
                                                         timeout: nil)
                reason = Self.tunnelFailure(output.errorOutput)
            } catch CommandRunner.RunError.cancelled {
                return
            } catch {
                reason = error.localizedDescription
            }
            guard !Task.isCancelled else { return }
            ended(reason)
        }
    }

    // ssh's last line is the one that says why it stopped.
    private static func tunnelFailure(_ errorOutput: String) -> String? {
        let last = errorOutput.split(whereSeparator: \.isNewline).last.map(String.init)?
            .trimmingCharacters(in: .whitespaces)
        return last.map { "The SSH tunnel closed: \($0)" }
    }

    private static func freeLocalPort() -> Int? {
        let descriptor = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return nil }
        defer { Darwin.close(descriptor) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        address.sin_port = 0
        let length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(descriptor, $0, length) }
        }
        guard bound == 0 else { return nil }
        var chosen = sockaddr_in()
        var chosenLength = length
        let named = withUnsafeMutablePointer(to: &chosen) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(descriptor, $0, &chosenLength) }
        }
        guard named == 0 else { return nil }
        return Int(UInt16(bigEndian: chosen.sin_port))
    }

    // MARK: - Decoding

    private static func signIn(_ socket: URLSessionWebSocketTask, with command: RemoteCommand) async throws -> String {
        guard let text = EngineClients.encode(command) else { throw CancellationError() }
        try await socket.send(.string(text))
        guard case .string(let first) = try await socket.receive() else { throw CancellationError() }
        return first
    }

    private struct Envelope: Decodable {
        let type: String
        let message: String?
        let code: String?
    }

    private static func decode(_ text: String) -> Incoming? {
        let data = Data(text.utf8)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let envelope = try? decoder.decode(Envelope.self, from: data) else { return nil }
        switch envelope.type {
        case "directory": return (try? decoder.decode(RemoteDirectory.self, from: data)).map(Incoming.directory)
        case "snapshot": return (try? decoder.decode(RemoteSnapshot.self, from: data)).map(Incoming.snapshot)
        case "update": return (try? decoder.decode(RemoteUpdate.self, from: data)).map(Incoming.update)
        case "changes": return (try? decoder.decode(RemoteChanges.self, from: data)).map(Incoming.changes)
        case "diff": return (try? decoder.decode(RemoteDiff.self, from: data)).map(Incoming.diff)
        case "folder": return (try? decoder.decode(RemoteFolder.self, from: data)).map(Incoming.folder)
        case "file": return (try? decoder.decode(RemoteFile.self, from: data)).map(Incoming.file)
        case "terminalOutput": return (try? decoder.decode(RemoteTerminalOutput.self, from: data)).map(Incoming.terminalOutput)
        case "terminalExit": return (try? decoder.decode(RemoteTerminalExit.self, from: data)).map(Incoming.terminalExit)
        case "error": return .error(envelope.message ?? "The other Mac turned that away.", code: envelope.code)
        default: return .other
        }
    }
}
