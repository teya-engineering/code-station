import Foundation
import NIOCore
import NIOHTTP1
import NIOPosix
import Synchronization

// The board's tools, served to every member's agent as one MCP server over streamable
// HTTP on the loopback interface. All five agents can be handed an HTTP MCP server for a
// single launch, which is what lets a session join a swarm without anything written to
// the agent's own configuration.
//
// Each member is given its own address, `/swarm/<token>`, and the token is how a call is
// known to come from that member. The server only carries JSON-RPC; what a call does is
// up to the handler, which runs on the main actor.
package final class SwarmBoardServer: Sendable {
    // Takes the member's token and the JSON-RPC request, and returns the reply, or nil
    // for a notification, which gets no reply.
    package typealias Handler = @Sendable (String, SwarmJSON) async -> SwarmJSON?

    package static let serverName = "codestation-swarm"
    package static let pathPrefix = "/swarm/"
    package static let protocolVersion = "2025-06-18"

    private struct State {
        package var listener: Channel?
        package var port: Int?
    }

    private let state = Mutex(State())
    private let handler: Handler
    // The start of every caller's address. Each kind of board the app serves has its own.
    private let pathPrefix: String

    package init(pathPrefix: String = SwarmBoardServer.pathPrefix, handler: @escaping Handler) {
        self.pathPrefix = pathPrefix
        self.handler = handler
    }

    package var port: Int? { state.withLock { $0.port } }

    package func url(for token: String) -> String? {
        port.map { "http://127.0.0.1:\($0)\(pathPrefix)\(token)" }
    }

    // Listens on a port the system picks, once. Later calls return the same port. Binding
    // the loopback interface takes no time worth waiting on asynchronously, and a launch
    // that needs the address is not itself asynchronous.
    @discardableResult
    package func start() throws -> Int {
        if let port { return port }
        let handler = self.handler
        let pathPrefix = self.pathPrefix
        let channel = try ServerBootstrap(group: LocalHTTP.eventLoops)
            .serverChannelOption(.socketOption(.so_reuseaddr), value: 1)
            .childChannelInitializer { channel in
                channel.eventLoop.makeCompletedFuture {
                    try channel.pipeline.syncOperations.configureHTTPServerPipeline()
                    try channel.pipeline.syncOperations.addHandler(RequestHandler(pathPrefix: pathPrefix, handler: handler))
                }
            }
            .bind(host: "127.0.0.1", port: 0).wait()
        let bound = channel.localAddress?.port ?? 0
        let kept = state.withLock { state -> Int in
            if let port = state.port { return port }
            state.listener = channel
            state.port = bound
            return bound
        }
        if kept != bound { channel.close(promise: nil) }
        return kept
    }

    package func stop() {
        let listener = state.withLock { state -> Channel? in
            defer { state.listener = nil; state.port = nil }
            return state.listener
        }
        listener?.close(promise: nil)
    }

    // MARK: - Answering a request

    private final class RequestHandler: ChannelInboundHandler {
        package typealias InboundIn = HTTPServerRequestPart

        private let handler: Handler
        private let pathPrefix: String
        private var head: HTTPRequestHead?
        private var body = ByteBuffer()

        package init(pathPrefix: String, handler: @escaping Handler) {
            self.pathPrefix = pathPrefix
            self.handler = handler
        }

        package func channelRead(context: ChannelHandlerContext, data: NIOAny) {
            switch unwrapInboundIn(data) {
            case .head(let head):
                self.head = head
                body.clear()
            case .body(var chunk):
                body.writeBuffer(&chunk)
            case .end:
                guard let head else { return }
                self.head = nil
                let channel = context.channel
                let path = LocalHTTP.path(in: head.uri)
                guard path.hasPrefix(pathPrefix) else {
                    LocalHTTP.reply(on: channel, status: .notFound)
                    return
                }
                // Streamable HTTP lets a client open a stream of server messages with a
                // GET. The board never sends one unasked, so there is nothing to open.
                guard head.method == .POST else {
                    LocalHTTP.reply(on: channel, status: .methodNotAllowed, headers: [("Allow", "POST")])
                    return
                }
                let token = String(path.dropFirst(pathPrefix.count))
                let data = Data(body.readableBytesView)
                guard let request = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                    let reply = SwarmBoardServer.error(id: NSNull(), code: -32700, message: "The request is not JSON.")
                    SwarmBoardServer.send(reply, on: channel)
                    return
                }
                let handler = self.handler
                let box = SwarmJSON(request)
                Task {
                    let reply = await handler(token, box)
                    channel.eventLoop.execute {
                        if let reply {
                            SwarmBoardServer.send(reply.value, on: channel)
                        } else {
                            LocalHTTP.reply(on: channel, status: .accepted)
                        }
                    }
                }
            }
        }
    }

    private static func send(_ reply: [String: Any], on channel: Channel) {
        let body = (try? JSONSerialization.data(withJSONObject: reply)) ?? Data()
        LocalHTTP.reply(on: channel, status: .ok,
                        headers: [("Content-Type", "application/json")], body: body)
    }

    package static func error(id: Any, code: Int, message: String) -> [String: Any] {
        ["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message]]
    }

    package static func result(id: Any, _ result: [String: Any]) -> [String: Any] {
        ["jsonrpc": "2.0", "id": id, "result": result]
    }
}

// A JSON-RPC message on its way between the event loop and the main actor. Each one is
// only ever read by the one task it is handed to.
package struct SwarmJSON: @unchecked Sendable {
    package let value: [String: Any]
    package init(_ value: [String: Any]) { self.value = value }
}
