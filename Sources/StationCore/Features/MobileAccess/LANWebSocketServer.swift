import Foundation
import NIOCore
import NIOHTTP1
import NIOPosix
import NIOWebSocket
import Synchronization

package struct LANServerFailure: Error, Equatable, Sendable {
    package let message: String

    package init(message: String) {
        self.message = message
    }
}

package struct LANResource: Sendable {
    package let data: Data
    package let contentType: String

    package init(data: Data, contentType: String) {
        self.data = data
        self.contentType = contentType
    }
}

// What the phone hears back when it trades the secret from its code for a device token.
package enum PairingAnswer: Sendable {
    case paired(token: String)
    case refused
    case busy
}

// A way in for clients outside the app, on one port: a page, its assets and design
// previews over plain HTTP, and the session itself over a WebSocket. The phone's listener
// is open to the local network. The engine socket listens on loopback only and serves no
// page, since its clients bring their own.
package final class LANWebSocketServer: Sendable {
    package typealias ConnectionID = UUID

    // Files from the phone travel inside a prompt as base64, so a message has to fit a few
    // photos. The phone keeps its uploads under 18 MB, which is 24 MB once encoded.
    package static let maximumMessageSize = 25 * 1024 * 1024

    private struct State {
        package var listener: Channel?
        package var starting = false
        package var stopped = false
        package var listenerClosed: EventLoopFuture<Void>?
        package var sockets: [ConnectionID: Channel] = [:]
    }

    private let host: String
    private let page: Data?
    private let resource: @Sendable (String) async -> LANResource?
    private let pair: (@Sendable (_ pairingID: String, _ secret: String) async -> PairingAnswer)?
    private let onOpen: @Sendable (_ connectionID: ConnectionID, _ pairingID: String, _ deviceToken: String?) -> Void
    private let onMessage: @Sendable (ConnectionID, String) -> Void
    private let onClose: @Sendable (ConnectionID) -> Void
    private let state = Mutex(State())

    package init(host: String = "0.0.0.0", page: Data?,
         resource: @escaping @Sendable (String) async -> LANResource? = { _ in nil },
         pair: (@Sendable (String, String) async -> PairingAnswer)? = nil,
         onOpen: @escaping @Sendable (ConnectionID, String, String?) -> Void,
         onMessage: @escaping @Sendable (ConnectionID, String) -> Void,
         onClose: @escaping @Sendable (ConnectionID) -> Void) {
        self.host = host
        self.page = page
        self.resource = resource
        self.pair = pair
        self.onOpen = onOpen
        self.onMessage = onMessage
        self.onClose = onClose
    }

    // Port 0 lets the system pick one.
    package func start(port: Int = 0) async throws -> UInt16 {
        let busy = state.withLock { state in
            defer { state.starting = true }
            return state.starting || state.listener != nil || state.stopped
        }
        guard !busy else { throw LANServerFailure(message: "The listener is already running.") }

        let listener: Channel
        do {
            // Clients are given an IPv4 address, so IPv4 is all that has to listen.
            listener = try await ServerBootstrap(group: LocalHTTP.eventLoops)
                .serverChannelOption(.socketOption(.so_reuseaddr), value: 1)
                .childChannelInitializer { [weak self] channel in
                    let server = self
                    return channel.eventLoop.makeCompletedFuture {
                        guard let server else { throw ChannelError.ioOnClosedChannel }
                        try server.prepare(channel)
                    }
                }
                .bind(host: host, port: port)
                .get()
        } catch {
            state.withLock { $0.starting = false }
            throw LANServerFailure(message: "Could not listen on \(host):\(port): \(error)")
        }

        let kept = state.withLock { state in
            state.starting = false
            guard !state.stopped else { return false }
            state.listener = listener
            return true
        }
        guard kept, let port = listener.localAddress?.port else {
            listener.close(promise: nil)
            throw LANServerFailure(message: kept ? "The listening port could not be read."
                                                 : "The listener stopped.")
        }
        return UInt16(port)
    }

    // The address the listener is bound to, once it is listening.
    package var boundHost: String? {
        state.withLock { $0.listener?.localAddress?.ipAddress }
    }

    package func send(_ text: String, to connectionID: ConnectionID) {
        guard let socket = state.withLock({ $0.sockets[connectionID] }) else { return }
        socket.writeAndFlush(WebSocketFrame(fin: true, opcode: .text, data: ByteBuffer(string: text)),
                             promise: nil)
    }

    package func close(_ connectionID: ConnectionID) {
        guard let socket = state.withLock({ $0.sockets.removeValue(forKey: connectionID) }) else { return }
        onClose(connectionID)
        Self.sayGoodbye(on: socket)
    }

    package func stop() {
        let (listener, sockets) = state.withLock { state in
            state.stopped = true
            defer {
                state.listener = nil
                state.sockets = [:]
            }
            return (state.listener, state.sockets)
        }
        if let listener {
            let closed = listener.close()
            state.withLock { $0.listenerClosed = closed }
        }
        for (connectionID, socket) in sockets {
            onClose(connectionID)
            Self.sayGoodbye(on: socket)
        }
    }

    // The port is only free again once the listener has closed, which happens a moment
    // after `stop` returns. A new listener that wants the same port waits for this first.
    package func waitUntilStopped() async {
        guard let closed = state.withLock({ $0.listenerClosed }) else { return }
        try? await closed.get()
    }

    // Writes on a channel go out in order, so a close sent after an error message still
    // lets the error reach the browser and stop its reconnect loop.
    private static func sayGoodbye(on socket: Channel) {
        socket.writeAndFlush(WebSocketFrame(fin: true, opcode: .connectionClose, data: ByteBuffer()))
            .whenComplete { _ in socket.close(promise: nil) }
    }

    // MARK: - Connections

    // Every connection starts as HTTP. A request for a pairing's socket is upgraded, and
    // then the page handler steps aside for the WebSocket one. Anything else is answered
    // as a page and the connection closes.
    private func prepare(_ channel: Channel) throws {
        let upgrader = NIOWebSocketServerUpgrader(
            maxFrameSize: Self.maximumMessageSize,
            shouldUpgrade: { channel, head in
                let allowed = Self.pairingID(in: head.uri) != nil && Self.comesFromThisServer(head)
                return channel.eventLoop.makeSucceededFuture(allowed ? HTTPHeaders() : nil)
            },
            upgradePipelineHandler: { [weak self] channel, head in
                let server = self
                return channel.eventLoop.makeCompletedFuture {
                    guard let server, let pairingID = Self.pairingID(in: head.uri) else {
                        throw ChannelError.ioOnClosedChannel
                    }
                    try channel.pipeline.syncOperations.addHandler(NIOWebSocketFrameAggregator(
                        minNonFinalFragmentSize: 0,
                        maxAccumulatedFrameCount: 1_000,
                        maxAccumulatedFrameSize: Self.maximumMessageSize))
                    try channel.pipeline.syncOperations.addHandler(SocketHandler(
                        server: server, pairingID: pairingID, deviceToken: Self.deviceToken(in: head)))
                }
            })
        try channel.pipeline.syncOperations.configureHTTPServerPipeline(
            withServerUpgrade: (upgraders: [upgrader], completionHandler: { context in
                context.pipeline.removeHandler(name: PageHandler.name, promise: nil)
            }))
        try channel.pipeline.syncOperations.addHandler(PageHandler(server: self), name: PageHandler.name)
    }

    // A browser always says which page opened a socket. One opened by another site would
    // carry the phone's cookie along with it, so only this server's own page gets in.
    // Clients that are not browsers send no origin and bring their own proof.
    private static func comesFromThisServer(_ head: HTTPRequestHead) -> Bool {
        guard let origin = head.headers.first(name: "Origin") else { return true }
        guard let host = head.headers.first(name: "Host") else { return false }
        return origin == "http://\(host)" || origin == "https://\(host)"
    }

    // The cookie that proves a paired phone. It is only ever sent to its own code's socket,
    // and the page's script cannot read it.
    package static let deviceCookie = "station-device"

    // A month is only how long the phone keeps it. The Mac forgets the token as soon as
    // its code ends, which is what really decides how long it works.
    private static func deviceCookieHeader(token: String, pairingID: String) -> String {
        "\(deviceCookie)=\(token); Path=/socket/\(pairingID); Max-Age=2592000; HttpOnly; SameSite=Strict"
    }

    private static func deviceToken(in head: HTTPRequestHead) -> String? {
        head.headers["Cookie"]
            .flatMap { $0.split(separator: ";") }
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { $0.hasPrefix("\(deviceCookie)=") }
            .map { String($0.dropFirst(deviceCookie.count + 1)) }
    }

    private static func pairingID(in target: String) -> String? {
        let path = LocalHTTP.path(in: target)
        guard path.hasPrefix("/socket/") else { return nil }
        let pairingID = String(path.dropFirst("/socket/".count))
        let short = (1...64).contains(pairingID.count)
            && pairingID.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) && $0.isASCII }
        return short || UUID(uuidString: pairingID) != nil ? pairingID : nil
    }

    private func opened(_ connectionID: ConnectionID, socket: Channel, pairingID: String, deviceToken: String?) {
        let kept = state.withLock { state in
            guard !state.stopped else { return false }
            state.sockets[connectionID] = socket
            return true
        }
        guard kept else {
            socket.close(promise: nil)
            return
        }
        onOpen(connectionID, pairingID, deviceToken)
    }

    private func received(_ text: String, from connectionID: ConnectionID) {
        onMessage(connectionID, text)
    }

    private func lost(_ connectionID: ConnectionID) {
        guard state.withLock({ $0.sockets.removeValue(forKey: connectionID) }) != nil else { return }
        onClose(connectionID)
    }

    // MARK: - Pages

    private func answer(_ head: HTTPRequestHead, body: Data, on channel: Channel) {
        let path = LocalHTTP.path(in: head.uri)
        if head.method == .POST, let pair, let pairingID = Self.pairingID(toPair: path) {
            guard Self.comesFromThisServer(head), let secret = String(data: body, encoding: .utf8) else {
                reply(on: channel, status: .forbidden, body: Data("pairingEnded".utf8))
                return
            }
            Task {
                switch await pair(pairingID, secret) {
                case .paired(let token):
                    reply(on: channel, status: .noContent, body: Data(),
                          extraHeaders: [("Set-Cookie", Self.deviceCookieHeader(token: token, pairingID: pairingID))])
                case .refused:
                    reply(on: channel, status: .forbidden, body: Data("pairingEnded".utf8))
                case .busy:
                    reply(on: channel, status: .serviceUnavailable, body: Data("busy".utf8))
                }
            }
            return
        }
        guard head.method == .GET else {
            reply(on: channel, status: .notFound, body: Data("Not found".utf8))
            return
        }
        if path.hasPrefix("/design/") || path.hasPrefix("/assets/") {
            Task {
                let found = await resource(path)
                reply(on: channel, status: found == nil ? .notFound : .ok,
                      body: found?.data ?? Data(),
                      contentType: found?.contentType ?? "text/plain",
                      design: path.hasPrefix("/design/"))
            }
        } else if path.hasPrefix("/m/") || path.hasPrefix("/mobile/"), let page {
            reply(on: channel, status: .ok, body: page, contentType: "text/html; charset=utf-8")
        } else {
            reply(on: channel, status: .notFound, body: Data("Not found".utf8))
        }
    }

    // `/m/<pairing id>/pair`, where the page trades the secret from its code for a cookie.
    private static func pairingID(toPair path: String) -> String? {
        let parts = path.split(separator: "/", omittingEmptySubsequences: true)
        guard parts.count == 3, parts[0] == "m", parts[2] == "pair" else { return nil }
        return pairingID(in: "/socket/\(parts[1])")
    }

    private func reply(on channel: Channel, status: HTTPResponseStatus, body: Data,
                       contentType: String = "text/plain; charset=utf-8", design: Bool = false,
                       extraHeaders: [(String, String)] = []) {
        let policy = design
            ? "sandbox allow-scripts; default-src 'none'; script-src 'self' 'unsafe-inline'; "
                + "style-src 'self' 'unsafe-inline'; img-src 'self' data:; font-src 'self'; "
                + "frame-src 'self'; connect-src 'none'; form-action 'none'; base-uri 'none'"
            : "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; "
                + "connect-src 'self' ws: wss:; frame-src 'self'; base-uri 'none'; object-src 'none'"
        LocalHTTP.reply(on: channel, status: status, headers: [
            ("Content-Type", contentType),
            ("Cache-Control", "no-store"),
            ("Content-Security-Policy", policy),
            ("Referrer-Policy", "no-referrer"),
            ("X-Content-Type-Options", "nosniff"),
        ] + extraHeaders, body: body)
    }

    // Removable, since the upgrade to a socket takes it out of the pipeline.
    private final class PageHandler: ChannelInboundHandler, RemovableChannelHandler {
        package typealias InboundIn = HTTPServerRequestPart
        package static let name = "page"

        private weak var server: LANWebSocketServer?
        private var head: HTTPRequestHead?
        private var body = Data()
        private var tooLong = false

        package init(server: LANWebSocketServer) {
            self.server = server
        }

        // Only the pairing request has a body, and it holds one short secret, so anything
        // longer is turned away unread.
        package func channelRead(context: ChannelHandlerContext, data: NIOAny) {
            switch unwrapInboundIn(data) {
            case .head(let head):
                self.head = head
                body = Data()
                tooLong = false
            case .body(var buffer):
                guard !tooLong else { return }
                if body.count + buffer.readableBytes > EngineToken.unprovenMessageLimit {
                    tooLong = true
                    body = Data()
                } else if let bytes = buffer.readBytes(length: buffer.readableBytes) {
                    body.append(contentsOf: bytes)
                }
            case .end:
                guard let head else { return }
                self.head = nil
                if tooLong {
                    LocalHTTP.reply(on: context.channel, status: .payloadTooLarge)
                } else {
                    server?.answer(head, body: body, on: context.channel)
                }
                body = Data()
            }
        }
    }

    // MARK: - The socket

    private final class SocketHandler: ChannelInboundHandler {
        package typealias InboundIn = WebSocketFrame

        private let connectionID = ConnectionID()
        private let pairingID: String
        private let deviceToken: String?
        private weak var server: LANWebSocketServer?

        package init(server: LANWebSocketServer, pairingID: String, deviceToken: String?) {
            self.server = server
            self.pairingID = pairingID
            self.deviceToken = deviceToken
        }

        package func handlerAdded(context: ChannelHandlerContext) {
            server?.opened(connectionID, socket: context.channel, pairingID: pairingID, deviceToken: deviceToken)
        }

        package func channelRead(context: ChannelHandlerContext, data: NIOAny) {
            let frame = unwrapInboundIn(data)
            switch frame.opcode {
            case .text:
                server?.received(String(buffer: frame.unmaskedData), from: connectionID)
            case .ping:
                context.writeAndFlush(NIOAny(WebSocketFrame(fin: true, opcode: .pong, data: frame.unmaskedData)),
                                      promise: nil)
            case .pong:
                break
            default:
                // A close from the browser, or binary data the protocol never sends.
                server?.close(connectionID)
            }
        }

        package func channelInactive(context: ChannelHandlerContext) {
            server?.lost(connectionID)
            context.fireChannelInactive()
        }
    }
}
