import Foundation
import Observation

// The engine's own way in for clients that are not the phone. It listens on loopback only,
// so nothing on the network can reach it. A client on another machine comes in through a
// tunnel it sets up itself, such as `ssh -L`, which also gives it sign-in and encryption.
//
// A client opens the socket address and proves itself with the token in its first
// message, then speaks the same protocol as the phone. Any number of clients can be in at
// once. The token is made fresh each time the socket starts and is never written down.
@MainActor
@Observable
package final class EngineServer {
    package struct Address: Equatable {
        package let port: UInt16
        package let socketID: UUID
        package let token: String

        package init(port: UInt16, socketID: UUID, token: String) {
            self.port = port
            self.socketID = socketID
            self.token = token
        }

        package var url: String { "ws://127.0.0.1:\(port)/socket/\(socketID.uuidString)" }
    }

    package enum Status: Equatable {
        case off
        case starting
        case listening(Address)
        case failed(String)
    }

    package private(set) var status: Status = .off
    @ObservationIgnored private var clients: EngineClients!
    @ObservationIgnored private var server: LANWebSocketServer?
    // The last listener that was stopped, so a start can wait for its port to be free.
    @ObservationIgnored private var stoppedServer: LANWebSocketServer?
    // Sockets that opened on the current address and have not yet sent its token.
    @ObservationIgnored private var pending: Set<UUID> = []
    // Sockets that sent a token and are waiting for the gate to check it. A socket gets
    // one try, so it cannot queue up guesses of its own.
    @ObservationIgnored private var checking: Set<UUID> = []
    @ObservationIgnored private let signIn: SignInGate
    // Bumped on every start and stop, so a start that finishes after a stop is let go.
    @ObservationIgnored private var generation = 0
    private let preferences: UserDefaults

    package init(store: ProjectStore, runner: SessionRunner, engine: SessionEngine,
         preferences: UserDefaults = .standard, signIn: SignInGate = SignInGate()) {
        self.preferences = preferences
        self.signIn = signIn
        clients = EngineClients(store: store, runner: runner, engine: engine, opensShells: true) { [weak self] text, connectionID in
            self?.server?.send(text, to: connectionID)
        }
    }

    package var clientCount: Int { clients.connections.count }

    package var boundHost: String? { server?.boundHost }

    package func setEnabled(_ enabled: Bool) async {
        if enabled {
            await start()
        } else {
            stop()
        }
    }

    // Uses the port from last time when it is free, so a tunnel set up for it keeps
    // working across launches.
    package func start() async {
        switch status {
        case .starting, .listening: return
        case .off, .failed: break
        }
        generation += 1
        let started = generation
        status = .starting

        let token = EngineToken.make()
        if let stoppedServer {
            await stoppedServer.waitUntilStopped()
            guard generation == started else { return }
            self.stoppedServer = nil
        }
        let socketID = UUID()
        let preferred = Preferences.engineServerPort.read(in: preferences)
        var created = makeServer()
        var port: UInt16?
        var failure: String?
        do {
            port = try await created.start(port: preferred)
        } catch {
            failure = (error as? LANServerFailure)?.message ?? error.localizedDescription
            if preferred != 0 {
                created = makeServer()
                port = try? await created.start(port: 0)
            }
        }

        guard generation == started else {
            created.stop()
            return
        }
        guard let port else {
            created.stop()
            status = .failed(failure ?? "The engine socket could not start.")
            return
        }
        Preferences.engineServerPort.write(Int(port), in: preferences)
        server = created
        status = .listening(Address(port: port, socketID: socketID, token: token))
    }

    package func stop() {
        generation += 1
        clients.removeAll()
        pending.removeAll()
        checking.removeAll()
        if let server {
            server.stop()
            stoppedServer = server
        }
        server = nil
        status = .off
    }

    private func makeServer() -> LANWebSocketServer {
        LANWebSocketServer(
            host: "127.0.0.1", page: nil,
            onOpen: { [weak self] connectionID, socketID, _ in
                Task { @MainActor in self?.opened(connectionID, socketID: socketID) }
            },
            onMessage: { [weak self] connectionID, message in
                Task { @MainActor in self?.received(message, from: connectionID) }
            },
            onClose: { [weak self] connectionID in
                Task { @MainActor in self?.closed(connectionID) }
            })
    }

    private var address: Address? {
        if case .listening(let address) = status { return address }
        return nil
    }

    // An address that is not in use goes through the gate like a wrong token, so it costs
    // a guesser the same wait.
    private func opened(_ connectionID: UUID, socketID: String) {
        guard let address, socketID == address.socketID.uuidString else {
            let taken = signIn.submit { [weak self] in
                guard let self else { return .gone }
                refuse(connectionID, "This address is not in use. Copy the current one from where the engine runs.")
                return .wrong
            }
            if !taken { turnAwayBusy(connectionID) }
            return
        }
        pending.insert(connectionID)
    }

    private func received(_ message: String, from connectionID: UUID) {
        if clients.isAdmitted(connectionID) {
            guard let command = Self.decode(message) else {
                server?.send(EngineClients.error("Code Station could not read that message."), to: connectionID)
                return
            }
            clients.handle(command, from: connectionID)
            return
        }

        // Until it has proved itself, a client has one short thing to say.
        guard pending.remove(connectionID) != nil,
              message.utf8.count <= EngineToken.unprovenMessageLimit else {
            refuse(connectionID, "That token is not valid. Copy the current one from where the engine runs.")
            return
        }
        checking.insert(connectionID)
        let taken = signIn.submit { [weak self] in
            self?.check(message, from: connectionID) ?? .gone
        }
        if !taken {
            checking.remove(connectionID)
            turnAwayBusy(connectionID)
        }
    }

    // Runs when the gate gets to this socket, which may have closed or seen the address
    // change while it waited.
    private func check(_ message: String, from connectionID: UUID) -> SignInGate.Outcome {
        guard checking.remove(connectionID) != nil else { return .gone }
        guard let command = Self.decode(message),
              command.type == .authenticate, command.version == 1,
              let address, let token = command.secret,
              EngineToken.matches(token, address.token) else {
            refuse(connectionID, "That token is not valid. Copy the current one from where the engine runs.")
            return .wrong
        }
        clients.admit(connectionID)
        return .right
    }

    private func closed(_ connectionID: UUID) {
        pending.remove(connectionID)
        checking.remove(connectionID)
        clients.remove(connectionID)
    }

    private func refuse(_ connectionID: UUID, _ message: String) {
        server?.send(EngineClients.error(message, code: "notAuthorized"), to: connectionID)
        server?.close(connectionID)
    }

    private func turnAwayBusy(_ connectionID: UUID) {
        server?.send(EngineClients.error("The engine is busy. Try again in a moment."), to: connectionID)
        server?.close(connectionID)
    }

    private static func decode(_ message: String) -> RemoteCommand? {
        try? JSONDecoder().decode(RemoteCommand.self, from: Data(message.utf8))
    }
}
