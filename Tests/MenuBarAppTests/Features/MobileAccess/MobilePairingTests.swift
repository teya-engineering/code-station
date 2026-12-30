import AppKit
import Foundation
import SwiftUI
import Testing
@testable import MenuBarApp
@testable import StationCore

@MainActor
struct MobilePairingTests {
    private static let asksToRun = #"""
    printf '%s\n' '{"type":"assistant","message":{"content":[{"type":"text","text":"Working."}]}}'
    printf '%s\n' '{"type":"control_request","request_id":"run-tests","request":{"subtype":"can_use_tool","tool_name":"Bash","input":{"command":"./gradlew test"}}}'
    wait_for "$folder/finish"
    """#

    @Test(.enabled(if: LANAddress.currentIPv4() != nil, "Requires a local network interface"))
    func theLinkIsShortAndKeepsItsSecretOutOfThePath() async throws {
        let scratch = ScratchDirectory(prefix: "mobile-link")
        let testPreferences = TestPreferences()
        let store = ProjectStore(preferences: testPreferences.store, storeURL: scratch.path("projects.json"))
        let runner = SessionRunner(store: store, preferences: testPreferences.store, paths: [:])
        let controller = MobileAccessController(store: store, runner: runner, gitStats: GitStatsCache())
        controller.setEnabled(true)
        defer { controller.stop() }

        let share = try await controller.startSharing()
        let components = try #require(URLComponents(url: share.url, resolvingAgainstBaseURL: false))

        #expect(components.path == "/m/\(share.id)")
        #expect(share.id.count == 8)
        #expect(components.fragment?.contains("=") == false)
        #expect(components.fragment?.count == 43, "the secret keeps all 256 bits")
        #expect(controller.expiresAt != nil, "a waiting code counts down")
        #expect(!share.isAway)
    }

    // The dialog is offered the whole window. Its card must stay as tall as what is in it.
    @Test(.enabled(if: LANAddress.currentIPv4() != nil, "Requires a local network interface"))
    func theCardWithTheCodeDoesNotGrowWithTheWindow() async throws {
        let scratch = ScratchDirectory(prefix: "mobile-card")
        let testPreferences = TestPreferences()
        let store = ProjectStore(preferences: testPreferences.store, storeURL: scratch.path("projects.json"))
        let runner = SessionRunner(store: store, preferences: testPreferences.store, paths: [:])
        let controller = MobileAccessController(store: store, runner: runner, gitStats: GitStatsCache())
        controller.setEnabled(true)
        defer { controller.stop() }
        _ = try await controller.startSharing()

        var height: CGFloat = 0
        let window = ZStack {
            MobilePairingDialog()
                .frame(width: PairingMetrics.dialogWidth)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .frame(width: 1400, height: 1100)
        .environment(controller)
        .environment(AppSettings(preferences: testPreferences.store))
        .environment(DialogPresenter())
        .environment(MenuPresenter())
        .environment(store)
        let host = NSHostingView(rootView: window)
        host.frame = NSRect(x: 0, y: 0, width: 1400, height: 1100)
        host.layoutSubtreeIfNeeded()

        #expect(height > PairingMetrics.columnHeight)
        #expect(height < PairingMetrics.columnHeight + 160)
    }

    // The eyes sit in three corners, so a grid read upside down would put one at the
    // bottom right, where a code never has one.
    @Test func theCodeGridStartsAtTheTopLeftEye() throws {
        let url = try #require(URL(string: "http://192.168.1.24:52814/m/k3Xp9QwZ#Zk3vQ9xT1mB7cLr2Yd8NwHsUe0PaFg4JiKoXt6RbVyA"))
        let matrix = try #require(MobilePairingQRCode.matrix(for: url))
        let ring = { (row: Int, column: Int) in (0..<7).allSatisfy { matrix.isDark(row: row, column: column + $0) } }

        #expect(matrix.side == 37, "an 80 character link fits a code 37 squares wide")
        #expect(ring(0, 0))
        #expect(ring(0, matrix.side - 7))
        #expect(ring(matrix.side - 1, 0))
        #expect(!ring(matrix.side - 1, matrix.side - 7))
        #expect(matrix.isInEye(row: 3, column: 3))
        #expect(!matrix.isInEye(row: matrix.side - 1, column: matrix.side - 1))
        let artwork = CodeArtwork(matrix)
        #expect(!artwork.squares.isEmpty)
        #expect(artwork.squares.allSatisfy { !matrix.isInEye(row: $0.row, column: $0.column) })
    }

    @Test(.enabled(if: LANAddress.currentIPv4() != nil, "Requires a local network interface"))
    func aPhoneThatDropsIsAwayAndTheCodeCountsDownAgain() async throws {
        let scratch = ScratchDirectory(prefix: "mobile-away")
        let testPreferences = TestPreferences()
        let store = ProjectStore(preferences: testPreferences.store, storeURL: scratch.path("projects.json"))
        let runner = SessionRunner(store: store, preferences: testPreferences.store, paths: [:])
        let controller = MobileAccessController(store: store, runner: runner, gitStats: GitStatsCache())
        controller.setEnabled(true)
        defer { controller.stop() }
        let share = try await controller.startSharing()
        let components = try #require(URLComponents(url: share.url, resolvingAgainstBaseURL: false))
        let port = try #require(components.port)
        let secret = try #require(components.fragment)

        let token = try #require(try await PhoneSignIn.pair(port: port, id: share.id, secret: secret).token)
        let socket = PhoneSignIn.socket(port: port, id: share.id, token: token)
        #expect(await waitUntil { controller.share?.isConnected == true })
        #expect(controller.expiresAt == nil, "a phone that is on the code is never cut off")
        #expect(controller.share?.connectedAt != nil)

        socket.cancel(with: .goingAway, reason: nil)

        #expect(await waitUntil { controller.share?.isAway == true })
        #expect(controller.expiresAt != nil)
        #expect(PhoneLink.of(controller.share) == .away)
        #expect(PairingPhase.of(controller.share, showingAgain: false, failed: false) == .away)
        #expect(PairingPhase.of(controller.share, showingAgain: true, failed: false) == .code(takeover: false))

        controller.revoke()
        #expect(controller.share == nil)
        #expect(controller.expiresAt == nil)
        #expect(!controller.lastCodeEnded, "stopping by hand is not a code running out")
    }

    @Test(.enabled(if: LANAddress.currentIPv4() != nil, "Requires a local network interface"))
    func aWrongSecretHoldsUpTheNextPhone() async throws {
        let scratch = ScratchDirectory(prefix: "mobile-guess")
        let (controller, share, port, secret) = try await Self.sharing(in: scratch)
        defer { controller.stop() }

        #expect(try await PhoneSignIn.pair(port: port, id: share.id, secret: "a-guess").status == 403)

        let clock = ContinuousClock()
        let started = clock.now
        let paired = try await PhoneSignIn.pair(port: port, id: share.id, secret: secret)
        #expect(paired.status == 204)
        #expect(clock.now - started >= .milliseconds(500), "the right secret waits out the wrong one's penalty")
    }

    // The tab keeps nothing but a cookie the Mac set, so a reload or a reopened tab gets
    // back in without the secret. Only the newest phone on a code can come back.
    @Test(.enabled(if: LANAddress.currentIPv4() != nil, "Requires a local network interface"))
    func theCookieLetsAPhoneBackInUntilAnotherPhoneTakesTheCode() async throws {
        let scratch = ScratchDirectory(prefix: "mobile-cookie")
        let (controller, share, port, secret) = try await Self.sharing(in: scratch)
        defer { controller.stop() }

        let first = try #require(try await PhoneSignIn.pair(port: port, id: share.id, secret: secret).token)
        let tab = PhoneSignIn.socket(port: port, id: share.id, token: first)
        #expect(await waitUntil { controller.share?.isConnected == true })
        tab.cancel(with: .goingAway, reason: nil)
        #expect(await waitUntil { controller.share?.isAway == true })

        let reopened = PhoneSignIn.socket(port: port, id: share.id, token: first)
        #expect(await waitUntil { controller.share?.isConnected == true }, "the cookie alone gets the phone back in")

        let second = try #require(try await PhoneSignIn.pair(port: port, id: share.id, secret: secret).token)
        #expect(second != first)
        let otherPhone = PhoneSignIn.socket(port: port, id: share.id, token: second)
        defer { otherPhone.cancel(with: .normalClosure, reason: nil) }
        let takenOver = try await Self.nextText(reopened)
        #expect(takenOver.contains("another phone"))
        #expect(takenOver.contains("pairingEnded"))

        let stale = PhoneSignIn.socket(port: port, id: share.id, token: first)
        defer { stale.cancel(with: .normalClosure, reason: nil) }
        #expect(try await Self.nextText(stale).contains("pairingEnded"), "the first phone's cookie no longer works")

        let noCookie = PhoneSignIn.socket(port: port, id: share.id, token: nil)
        defer { noCookie.cancel(with: .normalClosure, reason: nil) }
        #expect(try await Self.nextText(noCookie).contains("pairingEnded"))
    }

    private static func sharing(in scratch: ScratchDirectory) async throws
        -> (MobileAccessController, MobileShare, Int, String) {
        let testPreferences = TestPreferences()
        let store = ProjectStore(preferences: testPreferences.store, storeURL: scratch.path("projects.json"))
        let runner = SessionRunner(store: store, preferences: testPreferences.store, paths: [:])
        let controller = MobileAccessController(store: store, runner: runner, gitStats: GitStatsCache(),
                                                signIn: SignInGate(penalty: .seconds(1)))
        controller.setEnabled(true)
        let share = try await controller.startSharing()
        let components = try #require(URLComponents(url: share.url, resolvingAgainstBaseURL: false))
        return (controller, share, try #require(components.port), try #require(components.fragment))
    }

    // The first text that is not the list or a snapshot, which is how a refusal arrives.
    private static func nextText(_ socket: URLSessionWebSocketTask) async throws -> String {
        while true {
            guard case .string(let text) = try await socket.receive() else { continue }
            if !text.contains(#""type":"directory""#), !text.contains(#""type":"snapshot""#) { return text }
        }
    }

    @Test func theDialogPhaseFollowsTheCode() {
        let url = URL(string: "http://192.168.1.24:52814/m/abcdefgh#secret")!
        let waiting = MobileShare(id: "abcdefgh", url: url)
        let connected = MobileShare(id: "abcdefgh", url: url, connectionID: UUID(), connectedAt: .now)

        #expect(PairingPhase.of(nil, showingAgain: false, failed: false) == .off)
        #expect(PairingPhase.of(nil, showingAgain: false, failed: true) == .failed)
        #expect(PairingPhase.of(waiting, showingAgain: false, failed: false) == .code(takeover: false))
        #expect(PairingPhase.of(connected, showingAgain: false, failed: false) == .live)
        #expect(PairingPhase.of(connected, showingAgain: true, failed: false) == .code(takeover: true))
        #expect(PairingPhase.of(connected, showingAgain: false, failed: false).pose == .live)
    }

    @Test func theClockReadsLikeAClock() {
        #expect(PairingClock.text(1_720) == "28:40")
        #expect(PairingClock.text(59.2) == "1:00")
        #expect(PairingClock.text(9) == "0:09")
        #expect(PairingClock.text(3_725) == "1:02:05")
        #expect(PairingClock.text(-4) == "0:00")
    }

    @Test func theListShowsWorkspacesWithTheirOwnSessions() async throws {
        let harness = try RunnerHarness(agent: .claudeCode, script: Self.asksToRun)
        defer { harness.tearDown() }
        let engine = SessionEngine(store: harness.store, runner: harness.runner, gitStats: GitStatsCache())
        var sent: [String] = []
        let clients = EngineClients(store: harness.store, runner: harness.runner, engine: engine,
                                    opensShells: false) { text, _ in sent.append(text) }
        defer { clients.removeAll() }
        let project = harness.session.projectID
        let grouped = try #require(harness.store.addWorkspace(name: "Group", projectIDs: [project],
                                                               leadProjectID: project))
        let empty = try #require(harness.store.addWorkspace(name: "Scratch", projectIDs: [], leadProjectID: nil))
        let led = try await engine.createSession(inWorkspace: grouped.id, worktree: false).get()
        let scratch = try await engine.createSession(inWorkspace: empty.id, worktree: false).get()

        clients.admit(UUID())
        let list = try #require(sent.last { $0.contains("\"type\":\"directory\"") }.flatMap { $0.data(using: .utf8) })
        let directory = try JSONDecoder.iso8601.decode(RemoteDirectory.self, from: list)
        let place = { (id: UUID) in directory.projects.first { $0.id == id.uuidString } }

        #expect(place(grouped.id)?.kind == .workspace)
        #expect(place(grouped.id)?.sessions.map(\.id) == [led.id.uuidString])
        #expect(place(empty.id)?.sessions.map(\.id) == [scratch.id.uuidString],
                "a session in a workspace with no member is listed under the workspace")
        #expect(place(project)?.kind == .project)
        #expect(place(project)?.sessions.map(\.id) == [harness.session.id.uuidString],
                "a workspace session is not listed twice under its lead project")
    }

    @Test func aRequestOnTheListCanBeAnsweredWithoutOpeningItsSession() async throws {
        let harness = try RunnerHarness(agent: .claudeCode, script: Self.asksToRun)
        defer { harness.tearDown() }
        let engine = SessionEngine(store: harness.store, runner: harness.runner, gitStats: GitStatsCache())
        var sent: [String] = []
        let clients = EngineClients(store: harness.store, runner: harness.runner, engine: engine,
                                    opensShells: false) { text, _ in sent.append(text) }
        defer { clients.removeAll() }
        let phone = UUID()
        let id = harness.session.id
        clients.admit(phone)

        engine.send("Work", to: id)
        #expect(await waitUntil { harness.runner.question(id) != nil })
        clients.refresh()

        // The list may already have gone out when the question arrived, so a refresh can
        // have nothing new to send. Read the newest list either way.
        let list = try #require(sent.last { $0.contains("\"type\":\"directory\"") }.flatMap { $0.data(using: .utf8) })
        let directory = try JSONDecoder.iso8601.decode(RemoteDirectory.self, from: list)
        let row = try #require(directory.projects.flatMap(\.sessions).first { $0.id == id.uuidString })
        #expect(row.request?.id == "run-tests")
        #expect(row.request?.kind == "permission")
        #expect(directory.host?.isEmpty == false)

        sent = []
        clients.handle(RemoteCommand(type: .answerPermission, requestID: "an-old-one", answer: .allowOnce,
                                     sessionID: id.uuidString), from: phone)
        #expect(sent.last?.contains("no longer waiting") == true)

        clients.handle(RemoteCommand(type: .answerPermission, requestID: "run-tests", answer: .allowOnce,
                                     sessionID: id.uuidString), from: phone)
        #expect(harness.runner.question(id) == nil)
        #expect(clients.openSession(of: phone) == nil, "answering does not open the session")
    }
}

private extension JSONDecoder {
    static var iso8601: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
