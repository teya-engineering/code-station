import Foundation
import Testing
@testable import MenuBarApp
@testable import StationCore

@MainActor
struct RemoteEngineLinkTests {
    private static let works = #"""
    printf '%s\n' '{"type":"assistant","message":{"content":[{"type":"text","text":"Working on it."}]}}'
    wait_for "$folder/finish"
    """#

    // The other Mac, played by an engine socket in this process. The link reaches it
    // directly, the way it would through the near end of a tunnel.
    @MainActor
    private final class Fixture {
        let harness: RunnerHarness
        let server: EngineServer
        let link: RemoteEngineLink

        init(tunnelProgram: String = "/usr/bin/ssh") throws {
            harness = try RunnerHarness(agent: .claudeCode, script: RemoteEngineLinkTests.works)
            let engine = SessionEngine(store: harness.store, runner: harness.runner, gitStats: GitStatsCache())
            server = EngineServer(store: harness.store, runner: harness.runner, engine: engine,
                                  preferences: harness.scratch.preferences.store)
            link = RemoteEngineLink(tunnelProgram: tunnelProgram, readyTimeout: .seconds(2))
        }

        func listening() async throws -> EngineServer.Address {
            await server.start()
            guard case .listening(let address) = server.status else {
                Issue.record("expected the socket to be listening, got \(server.status)")
                throw CancellationError()
            }
            return address
        }

        func connect() async throws {
            let address = try await listening()
            await link.connect(address: address.url, token: address.token, sshHost: "")
            #expect(link.status == .connected)
        }

        func openSession() async throws -> RemoteSessionMirror {
            link.open(harness.session.id.uuidString)
            #expect(await waitUntil { self.link.session != nil })
            return try #require(link.session)
        }

        func tearDown() {
            link.disconnect()
            server.stop()
            harness.tearDown()
        }
    }

    @Test func itSignsInAndListsTheOtherMacsSessions() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }

        try await fixture.connect()

        let sessions = fixture.link.projects.flatMap(\.sessions)
        #expect(sessions.map(\.id) == [fixture.harness.session.id.uuidString])
        #expect(fixture.server.clientCount == 1)
    }

    @Test func aPromptSentFromHereRunsThereAndItsAnswerComesBack() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        try await fixture.connect()
        let opened = try await fixture.openSession()
        #expect(opened.sessionID == fixture.harness.session.id.uuidString)
        #expect(opened.messages.isEmpty)

        fixture.link.send(prompt: "Start")

        #expect(await waitUntil {
            fixture.link.session?.messages.contains { $0.text.contains("Working on it.") } == true
        })
        let messages = try #require(fixture.link.session?.messages)
        #expect(messages.first?.role == "user")
        #expect(messages.first?.text == "Start")
        #expect(fixture.harness.store.transcript(of: fixture.harness.session.id).contains { $0.text == "Start" })
    }

    @Test func aCommandTheOtherMacTurnsAwayIsShown() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        try await fixture.connect()
        _ = try await fixture.openSession()

        fixture.link.send(prompt: "   ")

        #expect(await waitUntil { fixture.link.refusal != nil })
        #expect(fixture.link.refusal?.message == "Write a prompt first.")
        #expect(fixture.link.status == .connected)
    }

    @Test func closingASessionGoesBackToTheList() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        try await fixture.connect()
        _ = try await fixture.openSession()

        fixture.link.close()

        #expect(fixture.link.session == nil)
        #expect(await waitUntil { fixture.server.clientCount == 1 && !fixture.link.projects.isEmpty })
    }

    // A session on the other Mac whose folder is a repository with one file edited and
    // one added.
    private func sessionInARepository(_ fixture: Fixture) throws -> (GitRepo, ChatSession) {
        let repo = try GitRepo()
        try repo.write("README.md", "hello\nworld\n")
        try repo.write("notes.txt", "new\n")
        let project = try #require(fixture.harness.store.addProject(at: repo.url))
        let session = try fixture.harness.store.insertSession(in: project.id, seed: .init(agent: .claudeCode)).get()
        return (repo, session)
    }

    @Test func theOtherMacSaysWhatAnOpenSessionHasChanged() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        let (repo, session) = try sessionInARepository(fixture)
        defer { withExtendedLifetime(repo) {} }
        try await fixture.connect()
        fixture.link.open(session.id.uuidString)
        #expect(await waitUntil { fixture.link.session?.sessionID == session.id.uuidString })

        fixture.link.readChanges()

        #expect(await waitUntil { fixture.link.changes != nil })
        let changes = try #require(fixture.link.changes)
        #expect(changes.branch == "main")
        #expect(changes.note == nil)
        #expect(changes.files.map(\.path).sorted() == ["README.md", "notes.txt"])
        let readme = try #require(changes.files.first { $0.path == "README.md" })
        #expect(readme.status == "M")
        #expect(readme.added == 2)
        #expect(readme.removed == 1)
        #expect(!fixture.link.readingChanges)
    }

    @Test func aChangedFilesDiffComesBackLineByLine() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        let (repo, session) = try sessionInARepository(fixture)
        defer { withExtendedLifetime(repo) {} }
        try await fixture.connect()
        fixture.link.open(session.id.uuidString)
        #expect(await waitUntil { fixture.link.session?.sessionID == session.id.uuidString })

        fixture.link.readDiff("README.md")

        #expect(await waitUntil { fixture.link.diff != nil })
        let diff = try #require(fixture.link.diff)
        #expect(diff.path == "README.md")
        #expect(diff.lines.contains(RemoteDiffLine(kind: "deletion", text: "-hello")))
        #expect(diff.lines.contains(RemoteDiffLine(kind: "addition", text: "+world")))
        #expect(fixture.link.readingDiff == nil)
    }

    @Test func aFileWithNoChangesCannotBeRead() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        let (repo, session) = try sessionInARepository(fixture)
        defer { withExtendedLifetime(repo) {} }
        try await fixture.connect()
        fixture.link.open(session.id.uuidString)
        #expect(await waitUntil { fixture.link.session?.sessionID == session.id.uuidString })

        fixture.link.readDiff("../../etc/hosts")

        #expect(await waitUntil { fixture.link.refusal != nil })
        #expect(fixture.link.refusal?.message == "That file has no changes any more.")
        #expect(fixture.link.diff == nil)
        #expect(fixture.link.readingDiff == nil)
    }

    @Test func aFolderThatIsNotARepositorySaysSo() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        try await fixture.connect()
        _ = try await fixture.openSession()

        fixture.link.readChanges()

        #expect(await waitUntil { fixture.link.changes != nil })
        #expect(fixture.link.changes?.files.isEmpty == true)
        #expect(fixture.link.changes?.note == "This session's folder is not a git repository.")
    }

    @Test func aSessionsFolderCanBeBrowsedOneFolderAtATime() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        let (repo, session) = try sessionInARepository(fixture)
        defer { withExtendedLifetime(repo) {} }
        try repo.write("Sources/App.swift", "print(1)\n")
        try await fixture.connect()
        fixture.link.open(session.id.uuidString)
        #expect(await waitUntil { fixture.link.session?.sessionID == session.id.uuidString })

        fixture.link.readFolder("")
        #expect(await waitUntil { fixture.link.folders[""] != nil })
        let root = try #require(fixture.link.folders[""])
        #expect(root.entries.map(\.name) == ["Sources", "notes.txt", "README.md"])
        #expect(root.entries.first?.isDirectory == true)
        #expect(fixture.link.loadingFolders.isEmpty)

        fixture.link.readFolder("Sources")
        #expect(await waitUntil { fixture.link.folders["Sources"] != nil })
        #expect(fixture.link.folders["Sources"]?.entries.map(\.name) == ["App.swift"])
    }

    @Test func aFileInTheFolderComesBackAsText() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        let (repo, session) = try sessionInARepository(fixture)
        defer { withExtendedLifetime(repo) {} }
        try await fixture.connect()
        fixture.link.open(session.id.uuidString)
        #expect(await waitUntil { fixture.link.session?.sessionID == session.id.uuidString })

        fixture.link.readFile("README.md")

        #expect(await waitUntil { fixture.link.file != nil })
        #expect(fixture.link.file?.text == "hello\nworld\n")
        #expect(fixture.link.file?.note == nil)
        #expect(fixture.link.readingFile == nil)
    }

    @Test(arguments: ["../outside.txt", "/etc/hosts", ".git/config"])
    func aPathOutOfTheFolderIsTurnedAway(path: String) async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        let (repo, session) = try sessionInARepository(fixture)
        defer { withExtendedLifetime(repo) {} }
        try await fixture.connect()
        fixture.link.open(session.id.uuidString)
        #expect(await waitUntil { fixture.link.session?.sessionID == session.id.uuidString })

        fixture.link.readFile(path)

        #expect(await waitUntil { fixture.link.refusal != nil })
        #expect(fixture.link.refusal?.message == "That path is outside the session's folder.")
        #expect(fixture.link.file == nil)
        #expect(fixture.link.readingFile == nil)
    }

    @Test func aLinkThatLeadsOutOfTheFolderIsNotFollowed() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        let (repo, session) = try sessionInARepository(fixture)
        defer { withExtendedLifetime(repo) {} }
        let outside = FileManager.default.temporaryDirectory.appendingPathComponent("outside-\(UUID().uuidString)")
        try "secret\n".write(to: outside, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: outside) }
        try FileManager.default.createSymbolicLink(at: repo.url.appendingPathComponent("shared.txt"),
                                                   withDestinationURL: outside)
        try await fixture.connect()
        fixture.link.open(session.id.uuidString)
        #expect(await waitUntil { fixture.link.session?.sessionID == session.id.uuidString })

        fixture.link.readFile("shared.txt")

        #expect(await waitUntil { fixture.link.refusal != nil })
        #expect(fixture.link.refusal?.message == "That link leads outside the session's folder.")
        #expect(fixture.link.file == nil)
    }

    private func screen(_ terminal: RemoteTerminal?) -> String {
        guard let terminal else { return "" }
        return String(decoding: terminal.surface.getBufferAsData(), as: UTF8.self)
    }

    @Test func aShellOnTheOtherMacRunsInTheSessionsFolder() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        let (repo, session) = try sessionInARepository(fixture)
        defer { withExtendedLifetime(repo) {} }
        try await fixture.connect()
        fixture.link.open(session.id.uuidString)
        #expect(await waitUntil { fixture.link.session?.sessionID == session.id.uuidString })

        fixture.link.openTerminal()
        let terminal = try #require(fixture.link.terminal)
        terminal.surface.send(txt: "printf 'in:%s\\n' \"$(basename \"$PWD\")\"\n")

        let expected = "in:\(repo.url.lastPathComponent)"
        #expect(await waitUntil(timeout: .seconds(30)) { self.screen(fixture.link.terminal).contains(expected) })

        terminal.surface.send(txt: "exit 3\n")
        #expect(await waitUntil(timeout: .seconds(30)) { !terminal.isRunning })
        #expect(terminal.exitStatus == 3)
    }

    @Test func leavingTheSessionHangsUpItsShell() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        let (repo, session) = try sessionInARepository(fixture)
        defer { withExtendedLifetime(repo) {} }
        try await fixture.connect()
        fixture.link.open(session.id.uuidString)
        #expect(await waitUntil { fixture.link.session?.sessionID == session.id.uuidString })
        fixture.link.openTerminal()
        let terminal = try #require(fixture.link.terminal)
        terminal.surface.send(txt: "printf 'pid:%s:\\n' $$\n")
        #expect(await waitUntil(timeout: .seconds(30)) {
            self.screen(fixture.link.terminal).range(of: #"pid:\d+:"#, options: .regularExpression) != nil
        })
        let match = try #require(screen(terminal).firstMatch(of: /pid:(\d+):/))
        let pid = try #require(pid_t(String(match.1)))
        #expect(kill(pid, 0) == 0)

        fixture.link.close()

        #expect(fixture.link.terminal == nil)
        #expect(await waitUntil(timeout: .seconds(10)) { kill(pid, 0) != 0 })
    }

    // The phone is only paired, not signed in to the Mac, so it never gets a shell.
    @Test func thePhoneCannotOpenAShell() async throws {
        let harness = try RunnerHarness(agent: .claudeCode, script: Self.works)
        defer { harness.tearDown() }
        let engine = SessionEngine(store: harness.store, runner: harness.runner, gitStats: GitStatsCache())
        var sent: [String] = []
        let clients = EngineClients(store: harness.store, runner: harness.runner, engine: engine,
                                    opensShells: false) { text, _ in sent.append(text) }
        let phone = UUID()
        clients.admit(phone)
        clients.handle(RemoteCommand(type: .openSession, sessionID: harness.session.id.uuidString), from: phone)
        sent = []

        clients.handle(RemoteCommand(type: .openTerminal, sessionID: harness.session.id.uuidString), from: phone)

        #expect(sent.count == 1)
        #expect(sent.first?.contains("That command is not supported.") == true)
        clients.removeAll()
    }

    @Test func aWrongTokenFailsWithTheOtherMacsReason() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        let address = try await fixture.listening()

        await fixture.link.connect(address: address.url, token: "not-the-token", sshHost: "")

        guard case .failed(let message) = fixture.link.status else {
            Issue.record("expected the link to fail, got \(fixture.link.status)")
            return
        }
        #expect(message.contains("token is not valid"))
        #expect(fixture.server.clientCount == 0)
    }

    @Test func losingTheOtherMacFailsTheLink() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        try await fixture.connect()

        fixture.server.stop()

        #expect(await waitUntil { fixture.link.status == .failed("The connection to the other Mac was lost.") })
        #expect(fixture.link.projects.isEmpty)
    }

    @Test func anAddressOrHostOfTheWrongShapeIsRefusedBeforeAnythingRuns() async throws {
        let link = RemoteEngineLink(tunnelProgram: "/nonexistent")

        await link.connect(address: "http://example.com/socket/x", token: "t", sshHost: "")
        #expect(link.status == .failed("That address does not look like one from Code Station's settings."))

        let address = "ws://127.0.0.1:4000/socket/\(UUID().uuidString)"
        await link.connect(address: address, token: "t", sshHost: "-oProxyCommand=touch /tmp/x")
        #expect(link.status == .failed("That SSH host is not valid."))

        await link.connect(address: address, token: " ", sshHost: "")
        #expect(link.status == .failed("Paste the token from Code Station's settings on the other Mac."))
    }

    @Test func theTunnelForwardsALocalPortToTheOtherMacsLoopback() async throws {
        let scratch = ScratchDirectory(prefix: "remote-tunnel")
        let record = scratch.path("arguments")
        let program = scratch.path("ssh")
        try "#!/bin/sh\nprintf '%s\\n' \"$@\" > '\(record.path)'\nsleep 30\n"
            .write(to: program, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
        let link = RemoteEngineLink(tunnelProgram: program.path, readyTimeout: .seconds(60))
        defer { link.disconnect() }

        let connecting = Task {
            await link.connect(address: "ws://127.0.0.1:4123/socket/\(UUID().uuidString)", token: "t",
                               sshHost: "me@studio.local")
        }
        // The fake ssh writes what it was given and then waits, like a tunnel that is up.
        #expect(await waitUntil {
            (try? String(contentsOf: record, encoding: .utf8))?.hasSuffix("me@studio.local\n") == true
        })
        #expect(link.status == .connecting)
        link.disconnect()
        await connecting.value

        let arguments = try String(contentsOf: record, encoding: .utf8).split(separator: "\n").map(String.init)
        let forward = try #require(arguments.firstIndex(of: "-L").map { arguments[$0 + 1] })
        #expect(forward.hasPrefix("127.0.0.1:"))
        #expect(forward.hasSuffix(":127.0.0.1:4123"))
        #expect(arguments.contains("BatchMode=yes"))
        #expect(Array(arguments.suffix(2)) == ["--", "me@studio.local"])
        #expect(link.status == .off)
    }

    @Test func aTunnelThatCannotOpenSaysWhy() async throws {
        let scratch = ScratchDirectory(prefix: "remote-tunnel")
        let program = scratch.path("ssh")
        try "#!/bin/sh\necho 'ssh: Could not resolve hostname studio.local: nodename nor servname provided' >&2\nexit 255\n"
            .write(to: program, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
        // Long enough that ssh's own answer always comes first, even on a busy machine.
        let link = RemoteEngineLink(tunnelProgram: program.path, readyTimeout: .seconds(120))

        await link.connect(address: "ws://127.0.0.1:4123/socket/\(UUID().uuidString)", token: "t",
                           sshHost: "studio.local")

        #expect(link.status == .failed(
            "The SSH tunnel closed: ssh: Could not resolve hostname studio.local: nodename nor servname provided"))
    }
}
