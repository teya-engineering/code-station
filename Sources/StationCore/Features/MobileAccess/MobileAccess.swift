import Foundation
import Observation

// The one code that is out. It always reaches every project, so a phone either has the
// whole app or nothing.
package struct MobileShare: Equatable {
    package let id: String
    package let url: URL
    package var connectionID: UUID?
    // When the phone on the code last joined. Kept after it drops, which is how a phone
    // that is away is told from one that never came.
    package var connectedAt: Date?

    package init(id: String, url: URL, connectionID: UUID? = nil, connectedAt: Date? = nil) {
        self.id = id
        self.url = url
        self.connectionID = connectionID
        self.connectedAt = connectedAt
    }

    package var isConnected: Bool { connectionID != nil }

    // A phone was on the code and has dropped, usually because it was locked. It comes
    // back on its own while the code still works.
    package var isAway: Bool { connectionID == nil && connectedAt != nil }

    // Short enough to keep the link, and so the code, small. The secret in the link is what
    // proves a phone, so this only has to tell one code from the next.
    package static func makeID() -> String {
        let alphabet = Array("ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789")
        var generator = SystemRandomNumberGenerator()
        return String((0..<8).map { _ in alphabet.randomElement(using: &generator)! })
    }
}

// How long a code keeps working while no phone is on it. The clock only runs while the
// code is unused, so a phone that stays connected is never cut off. Locking a phone
// usually closes its socket, which is why a short time here means scanning again often.
package enum MobilePairingLifetime: Int, CaseIterable, Identifiable, Sendable {
    case untilStopped = 0
    case tenMinutes = 600
    case thirtyMinutes = 1_800
    case oneHour = 3_600
    case eightHours = 28_800
    case oneDay = 86_400

    package static let standard = MobilePairingLifetime.thirtyMinutes

    // Picked from the menu in this order, shortest first.
    package static let choices: [MobilePairingLifetime] = [
        .tenMinutes, .thirtyMinutes, .oneHour, .eightHours, .oneDay, .untilStopped
    ]

    package var id: Int { rawValue }

    package var title: String {
        switch self {
        case .untilStopped: "Until I stop sharing"
        case .tenMinutes: "10 minutes"
        case .thirtyMinutes: "30 minutes"
        case .oneHour: "1 hour"
        case .eightHours: "8 hours"
        case .oneDay: "1 day"
        }
    }

    package var summary: String {
        switch self {
        case .untilStopped: "The code works until you stop sharing or quit the app."
        default: "The code ends \(title) after the phone leaves."
        }
    }

    // How long a locked phone keeps coming back on its own, as the end of a sentence.
    package var reconnectWindow: String? {
        self == .untilStopped ? nil : "for \(title)"
    }

    package var duration: Duration? {
        self == .untilStopped ? nil : .seconds(rawValue)
    }
}

extension LANServerFailure {
    // The one failure the pairing dialog draws as a box of its own, with a way to retry.
    package static let noNetwork = LANServerFailure(
        message: "No local network address was found. Connect this Mac to the same Wi-Fi as the phone.")
}

@MainActor
@Observable
package final class MobileAccessController {
    private struct Pairing {
        package var share: MobileShare
        package let secret: String
        // Where the phone had got to when it last dropped, so a reconnect lands back on
        // the session it was reading rather than at the top of the list.
        package var position: EngineClients.Position?
    }

    private let store: ProjectStore
    private let engine: SessionEngine
    private var server: LANWebSocketServer?
    private var port: UInt16?
    private var pairing: Pairing?
    // Sockets that opened on the current code and have not yet sent its secret.
    private var pendingConnections: Set<UUID> = []
    // Sockets that sent a secret and are waiting for the gate to check it. A socket gets
    // one try, so it cannot queue up guesses of its own.
    private var checkingConnections: Set<UUID> = []
    @ObservationIgnored private let signIn: SignInGate
    // Once a phone has proved itself, it is one of the engine's clients like any other.
    @ObservationIgnored private var clients: EngineClients!
    // Each phone's own part of the design preview address, so one phone cannot ask for
    // another's files.
    @ObservationIgnored private var designTokens: [UUID: String] = [:]
    @ObservationIgnored private var designs: [UUID: RemoteDesign] = [:]
    @ObservationIgnored private var lastDesignCheck = Date.distantPast
    private var expiryTask: Task<Void, Never>?
    package private(set) var enabled = false
    // When the code that is out stops working. Nil while a phone is on it, since the clock
    // only runs while none is, and for a code kept until sharing stops.
    package private(set) var expiresAt: Date?
    // The last code ran out with no phone on it. The pairing dialog says so the next time
    // it opens, so a code that vanished is not a mystery.
    package private(set) var lastCodeEnded = false

    // A new length applies to a code that is waiting right now, not only to the next one.
    package var pairingLifetime = MobilePairingLifetime.standard {
        didSet {
            guard pairingLifetime != oldValue, let share, !share.isConnected else { return }
            scheduleExpiry()
        }
    }

    package init(store: ProjectStore, runner: SessionRunner, engine: SessionEngine? = nil, gitStats: GitStatsCache,
                 signIn: SignInGate = SignInGate()) {
        self.store = store
        self.signIn = signIn
        let engine = engine ?? SessionEngine(store: store, runner: runner, gitStats: gitStats)
        self.engine = engine
        clients = EngineClients(store: store, runner: runner, engine: engine, opensShells: false) { [weak self] text, connectionID in
            self?.server?.send(text, to: connectionID)
        }
        clients.onSnapshot = { [weak self] connectionID in self?.sendDesign(to: connectionID) }
        clients.onLeave = { [weak self] connectionID in self?.designs[connectionID] = nil }
        clients.onRefresh = { [weak self] in self?.checkDesigns() }
    }

    package func setEnabled(_ enabled: Bool) {
        guard self.enabled != enabled else { return }
        self.enabled = enabled
        if !enabled { stop() }
    }

    package var share: MobileShare? { pairing?.share }

    // The session the phone is reading. Nil while it is on the list, and while no phone is
    // connected.
    package var openSession: UUID? { clients.connections.first.flatMap(clients.openSession(of:)) }

    package func isConnected(session sessionID: UUID) -> Bool {
        clients.isReading(sessionID)
    }

    // Asking again while a code is out hands back that code.
    package func startSharing() async throws -> MobileShare {
        guard enabled else {
            throw LANServerFailure(message: "Turn on Mobile access in Settings first.")
        }
        if let share { return share }

        let port = try await ensureServer()
        guard let address = LANAddress.currentIPv4() else {
            if pairing == nil { stopServer() }
            throw LANServerFailure.noNetwork
        }

        let pairingID = MobileShare.makeID()
        let secret = EngineToken.make()
        // The secret rides in the fragment, which a browser never sends, so it stays off
        // the network until the page hands it over the socket.
        var components = URLComponents()
        components.scheme = "http"
        components.host = address
        components.port = Int(port)
        components.path = "/m/\(pairingID)"
        components.fragment = secret
        guard let url = components.url else {
            throw LANServerFailure(message: "The mobile access address could not be created.")
        }

        let share = MobileShare(id: pairingID, url: url, connectionID: nil)
        pairing = Pairing(share: share, secret: secret)
        lastCodeEnded = false
        scheduleExpiry()
        return share
    }

    package func revoke() {
        guard pairing != nil else { return }
        lastCodeEnded = false
        end()
    }

    private func end() {
        expiryTask?.cancel()
        expiryTask = nil
        expiresAt = nil
        pairing = nil
        pendingConnections.removeAll()
        checkingConnections.removeAll()
        signIn.clear()
        for connectionID in clients.connections { drop(connectionID) }
        stopServer()
    }

    package func stop() {
        for connectionID in clients.connections { drop(connectionID) }
        pendingConnections.removeAll()
        checkingConnections.removeAll()
        signIn.clear()
        pairing = nil
        expiryTask?.cancel()
        expiryTask = nil
        expiresAt = nil
        stopServer()
    }

    // Forgets a phone and lets go of whatever it was holding. The socket closing comes
    // back as `closed`, which finds nothing left to do.
    private func drop(_ connectionID: UUID) {
        guard forget(connectionID) != nil else { return }
        server?.send(EngineClients.error("Sharing ended. Scan a fresh QR code on your Mac.", code: "pairingEnded"),
                     to: connectionID)
        server?.close(connectionID)
    }

    // Lets go of everything kept for one phone, and says where it was so the caller can
    // put it back there on the code it came in on. Nil for a phone that was not admitted.
    private func forget(_ connectionID: UUID) -> EngineClients.Position? {
        designs[connectionID] = nil
        designTokens[connectionID] = nil
        return clients.remove(connectionID)
    }

    private func ensureServer() async throws -> UInt16 {
        if let port { return port }
        let created = LANWebSocketServer(
            page: MobilePage.data,
            resource: { [weak self] path in
                await self?.resource(path)
            },
            onOpen: { [weak self] connectionID, pairingID in
                Task { @MainActor in self?.opened(connectionID, pairingID: pairingID) }
            },
            onMessage: { [weak self] connectionID, message in
                Task { @MainActor in self?.received(message, from: connectionID) }
            },
            onClose: { [weak self] connectionID in
                Task { @MainActor in self?.closed(connectionID) }
            })
        let port = try await created.start()
        server = created
        self.port = port
        return port
    }

    private func stopServer() {
        server?.stop()
        server = nil
        port = nil
    }

    // A code that is not out goes through the gate like a wrong secret, so the short code
    // in the link cannot be guessed any faster than the secret.
    private func opened(_ connectionID: UUID, pairingID: String) {
        guard pairingID == pairing?.share.id else {
            let taken = signIn.submit { [weak self] in
                self?.refuse(connectionID, "This QR code has expired or was revoked. Scan a fresh code on your Mac.")
                return false
            }
            if !taken { turnAwayBusy(connectionID) }
            return
        }
        pendingConnections.insert(connectionID)
    }

    private func received(_ message: String, from connectionID: UUID) {
        let admitted = clients.isAdmitted(connectionID)
        // A phone that has not proved itself has one short thing to say. Anything else
        // is turned away unread, so a stranger on the network cannot make the app decode
        // megabytes on the main actor.
        if !admitted {
            guard pendingConnections.contains(connectionID),
                  message.utf8.count <= EngineToken.unprovenMessageLimit else {
                refuse(connectionID, "This QR code is not valid. Scan a fresh code on your Mac.")
                return
            }
        }

        guard let data = message.data(using: .utf8),
              let command = try? JSONDecoder().decode(RemoteCommand.self, from: data) else {
            server?.send(EngineClients.error("The phone sent a message Code Station could not read."),
                         to: connectionID)
            return
        }

        if admitted {
            clients.handle(command, from: connectionID)
        } else {
            authenticate(command, connectionID: connectionID)
        }
    }

    private func authenticate(_ command: RemoteCommand, connectionID: UUID) {
        pendingConnections.remove(connectionID)
        checkingConnections.insert(connectionID)
        let taken = signIn.submit { [weak self] in
            self?.check(command, connectionID: connectionID) ?? false
        }
        if !taken {
            checkingConnections.remove(connectionID)
            turnAwayBusy(connectionID)
        }
    }

    // Runs when the gate gets to this socket, which may have closed or seen its code end
    // while it waited.
    private func check(_ command: RemoteCommand, connectionID: UUID) -> Bool {
        guard checkingConnections.remove(connectionID) != nil else { return false }
        guard command.type == .authenticate,
              command.version == 1,
              var pairing,
              let secret = command.secret,
              EngineToken.matches(secret, pairing.secret) else {
            refuse(connectionID, "This QR code is not valid. Scan a fresh code on your Mac.")
            return false
        }

        // One code, one phone: a second scan takes the code over rather than doubling it,
        // and carries on from where the first phone was.
        if let previous = pairing.share.connectionID, previous != connectionID {
            pairing.position = clients.position(of: previous) ?? pairing.position
            drop(previous)
        }
        pairing.share.connectionID = connectionID
        pairing.share.connectedAt = Date()
        self.pairing = pairing
        expiryTask?.cancel()
        expiryTask = nil
        expiresAt = nil
        designTokens[connectionID] = UUID().uuidString
        clients.admit(connectionID, at: pairing.position)
        return true
    }

    private func refuse(_ connectionID: UUID, _ message: String) {
        server?.send(EngineClients.error(message, code: "pairingEnded"), to: connectionID)
        server?.close(connectionID)
    }

    // Says nothing about the code, so the phone keeps it and tries again shortly.
    private func turnAwayBusy(_ connectionID: UUID) {
        server?.send(EngineClients.error("Code Station is busy. Trying again."), to: connectionID)
        server?.close(connectionID)
    }

    private func closed(_ connectionID: UUID) {
        pendingConnections.remove(connectionID)
        checkingConnections.remove(connectionID)
        guard let position = forget(connectionID) else { return }
        if var pairing, pairing.share.connectionID == connectionID {
            pairing.share.connectionID = nil
            pairing.position = position
            self.pairing = pairing
            scheduleExpiry()
        }
    }

    private func scheduleExpiry() {
        guard let pairingID = pairing?.share.id else { return }
        expiryTask?.cancel()
        expiryTask = nil
        expiresAt = nil
        guard let lifetime = pairingLifetime.duration else { return }
        expiresAt = Date().addingTimeInterval(TimeInterval(pairingLifetime.rawValue))
        expiryTask = Task { [weak self] in
            do {
                try await Task.sleep(for: lifetime)
            } catch {
                return
            }
            guard let self, let share = self.share, share.id == pairingID, !share.isConnected else { return }
            self.lastCodeEnded = true
            self.end()
        }
    }

    // MARK: - Design previews

    private func checkDesigns() {
        guard Date().timeIntervalSince(lastDesignCheck) >= 1 else { return }
        lastDesignCheck = Date()
        for connectionID in clients.connections { sendDesign(to: connectionID) }
    }

    private func designDirectory(for connectionID: UUID) -> URL? {
        guard let id = clients.openSession(of: connectionID), let session = store.session(id) else { return nil }
        if let reference = store.implementationDesignDirectory(for: session) { return reference }
        guard let owner = store.designOwner(for: session) else { return nil }
        return store.designDirectory(for: owner)
    }

    private func resource(_ path: String) -> LANResource? {
        if let asset = MobilePage.resource(path) { return asset }
        let parts = path.split(separator: "/", maxSplits: 2).map(String.init)
        guard parts.count == 3, parts[0] == "design",
              let connectionID = designTokens.first(where: { $0.value == parts[1] })?.key,
              let directory = designDirectory(for: connectionID) else { return nil }
        return RemoteDesignArtifacts.resource(parts[2], in: directory)
    }

    private func sendDesign(to connectionID: UUID) {
        guard let id = clients.openSession(of: connectionID),
              let token = designTokens[connectionID] else { return }
        let directory = designDirectory(for: connectionID)
        let revision = directory.flatMap(DesignArtifactRevision.read)
        let screens = directory.map { directory in
            DesignManifest.read(from: directory).screens.compactMap { screen -> RemoteDesign.Screen? in
                guard DesignManifest.safeURL(for: screen, in: directory) != nil else { return nil }
                var allowed = CharacterSet.urlPathAllowed
                allowed.remove(charactersIn: "?#%")
                guard let path = screen.path.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
                return .init(id: screen.id, title: screen.title, url: "/design/\(token)/\(path)",
                             width: screen.width, height: screen.height)
            }
        } ?? []
        let stamp = revision?.files.map { "\($0.path):\($0.modified.timeIntervalSince1970):\($0.size)" }
            .joined(separator: "|") ?? ""
        let session = store.session(id)
        let owner = session.flatMap(store.designOwner)
        // A build linked to a Design session of its own has no conversation behind it to
        // switch to, so the phone is given that session to open instead.
        let separateDesign = owner.flatMap { owner in
            owner.id != id && owner.designSourceSessionID != id ? owner.id.uuidString : nil
        }
        let handedOff = session?.handedOffDesignRevisionID.flatMap { revisionID in
            owner?.designRevisions.first { $0.id == revisionID }?.title
        }
        let design = RemoteDesign(sessionID: id.uuidString, title: "Design preview",
                                  revision: String(StableHash.fnv1a(stamp), radix: 16),
                                  // A Design session talks in its own conversation, so there is
                                  // no second one to switch to.
                                  hasConversation: store.designConversation(for: id).map { $0.id != id } ?? false,
                                  canStartDesign: engine.canStartDesign(for: id),
                                  build: engine.designBuildState(for: id),
                                  kind: session.map(RemoteSessionKind.init) ?? .chat,
                                  designState: engine.designActivity(for: id),
                                  handedOff: handedOff, designSessionID: separateDesign,
                                  screens: screens)
        guard designs[connectionID] != design else { return }
        designs[connectionID] = design
        if let text = EngineClients.encode(design) { server?.send(text, to: connectionID) }
    }
}
