import Foundation
import Testing
@testable import MenuBarApp
@testable import StationCore

@MainActor
struct EngineServerTests {
    @MainActor
    private final class Fixture {
        let harness: RunnerHarness
        let server: EngineServer

        init() throws {
            harness = try RunnerHarness(agent: .claudeCode, script: "wait_for \"$folder/finish\"")
            let engine = SessionEngine(store: harness.store, runner: harness.runner, gitStats: GitStatsCache())
            server = EngineServer(store: harness.store, runner: harness.runner, engine: engine,
                                  preferences: harness.scratch.preferences.store)
        }

        func tearDown() {
            server.stop()
            harness.tearDown()
        }
    }

    private func listening(_ server: EngineServer) throws -> EngineServer.Address {
        guard case .listening(let address) = server.status else {
            Issue.record("expected the socket to be listening, got \(server.status)")
            throw CancellationError()
        }
        return address
    }

    private func connect(_ url: String) throws -> URLSessionWebSocketTask {
        let socket = URLSession.shared.webSocketTask(with: try #require(URL(string: url)))
        socket.maximumMessageSize = LANWebSocketServer.maximumMessageSize
        socket.resume()
        return socket
    }

    private func signIn(_ socket: URLSessionWebSocketTask, token: String) async throws {
        try await socket.send(.string(#"{"type":"authenticate","version":1,"secret":"\#(token)"}"#))
    }

    // The next message as JSON, or nil once the socket has closed.
    private func next(_ socket: URLSessionWebSocketTask) async -> [String: Any]? {
        guard case .string(let text)? = try? await socket.receive() else { return nil }
        return (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any]
    }

    @Test func aClientWithTheTokenGetsTheListAndCanOpenASession() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        await fixture.server.start()
        let address = try listening(fixture.server)
        #expect(address.url.hasPrefix("ws://127.0.0.1:\(address.port)/socket/"))

        let socket = try connect(address.url)
        defer { socket.cancel(with: .normalClosure, reason: nil) }
        try await signIn(socket, token: address.token)

        let list = try #require(await next(socket))
        #expect(list["type"] as? String == "directory")
        let projects = try #require(list["projects"] as? [[String: Any]])
        let sessions = projects.flatMap { $0["sessions"] as? [[String: Any]] ?? [] }
        #expect(sessions.contains { $0["id"] as? String == fixture.harness.session.id.uuidString })
        #expect(fixture.server.clientCount == 1)

        try await socket.send(.string(#"{"type":"openSession","sessionID":"\#(fixture.harness.session.id.uuidString)"}"#))
        let snapshot = try #require(await next(socket))
        #expect(snapshot["type"] as? String == "snapshot")
        #expect(snapshot["sessionID"] as? String == fixture.harness.session.id.uuidString)
    }

    @Test func aWrongTokenIsTurnedAwayAndTheSocketClosed() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        await fixture.server.start()
        let address = try listening(fixture.server)

        let socket = try connect(address.url)
        defer { socket.cancel(with: .normalClosure, reason: nil) }
        try await signIn(socket, token: "not-the-token")

        let refusal = try #require(await next(socket))
        #expect(refusal["type"] as? String == "error")
        #expect(refusal["code"] as? String == "notAuthorized")
        #expect(await next(socket) == nil)
        #expect(fixture.server.clientCount == 0)
    }

    @Test func aCommandBeforeTheTokenIsTurnedAway() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        await fixture.server.start()
        let address = try listening(fixture.server)

        let socket = try connect(address.url)
        defer { socket.cancel(with: .normalClosure, reason: nil) }
        try await socket.send(.string(#"{"type":"openSession","sessionID":"\#(fixture.harness.session.id.uuidString)"}"#))

        #expect(await next(socket)?["code"] as? String == "notAuthorized")
        #expect(await next(socket) == nil)
    }

    @Test func anOldAddressIsTurnedAway() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        await fixture.server.start()
        let address = try listening(fixture.server)

        let socket = try connect("ws://127.0.0.1:\(address.port)/socket/\(UUID().uuidString)")
        defer { socket.cancel(with: .normalClosure, reason: nil) }

        #expect(await next(socket)?["code"] as? String == "notAuthorized")
    }

    @Test func severalClientsCanBeInAtOnce() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        await fixture.server.start()
        let address = try listening(fixture.server)

        let first = try connect(address.url)
        let second = try connect(address.url)
        defer {
            first.cancel(with: .normalClosure, reason: nil)
            second.cancel(with: .normalClosure, reason: nil)
        }
        try await signIn(first, token: address.token)
        try await signIn(second, token: address.token)

        #expect(await next(first)?["type"] as? String == "directory")
        #expect(await next(second)?["type"] as? String == "directory")
        #expect(fixture.server.clientCount == 2)
    }

    @Test func aRestartKeepsThePortButNotTheToken() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        await fixture.server.start()
        let before = try listening(fixture.server)

        // A freed port can be taken by any other socket on the machine in the moment before
        // the restart, and then a new one is the right answer. A few tries tell that apart
        // from a restart that never keeps the port.
        var after = before
        for _ in 0..<3 {
            fixture.server.stop()
            #expect(fixture.server.status == .off)
            await fixture.server.start()
            after = try listening(fixture.server)
            if after.port == before.port { break }
        }

        #expect(after.port == before.port)
        #expect(after.token != before.token)
        #expect(after.socketID != before.socketID)
    }

    @Test func stoppingClosesEveryClient() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        await fixture.server.start()
        let address = try listening(fixture.server)

        let socket = try connect(address.url)
        defer { socket.cancel(with: .normalClosure, reason: nil) }
        try await signIn(socket, token: address.token)
        #expect(await next(socket)?["type"] as? String == "directory")

        fixture.server.stop()

        #expect(await next(socket) == nil)
        #expect(fixture.server.clientCount == 0)
    }

    @Test func itListensOnThisMacOnly() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        await fixture.server.start()
        _ = try listening(fixture.server)

        #expect(fixture.server.boundHost == "127.0.0.1")
    }
}
