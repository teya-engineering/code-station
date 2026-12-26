import Foundation
import Testing
@testable import MenuBarApp
@testable import StationCore

// Boards over a real project store. The turns a board starts are recorded, not run.
@MainActor
final class BoardFixture {
    let store: ProjectStore
    let scratch: ScratchDirectory
    var delivered: [(sessionID: UUID, prompt: String)] = []
    var busy: Set<UUID> = []
    var hosts: [UUID: UUID] = [:]
    var clock = Date(timeIntervalSince1970: 1_800_000_000)
    private(set) var boards: MessageBoardStore!

    init(url: URL? = nil) {
        (store, scratch) = TestStore.make()
        boards = make(url: url)
    }

    func make(url: URL?) -> MessageBoardStore {
        MessageBoardStore(
            store: store,
            hands: .init(isBusy: { [unowned self] in busy.contains($0) },
                         deliver: { [unowned self] in
                             delivered.append(($0, $1))
                             return true
                         },
                         host: { [unowned self] in hosts[$0] },
                         memberName: { [unowned self] in hosts[$0] == nil ? nil : "Swarm 1, fix-2" }),
            url: url,
            now: { [unowned self] in clock })
    }

    func project(_ name: String) throws -> Project {
        let project = try TestStore.project(in: store, named: name)
        store.renameProject(project.id, to: name)
        return try #require(store.project(project.id))
    }

    func session(in project: Project, title: String) throws -> ChatSession {
        let session = try store.insertSession(in: project.id, seed: .init(agent: .claudeCode)).get()
        store.renameSession(session.id, to: title)
        return try #require(store.session(session.id))
    }

    // The board every Mac starts with, turned on for these projects.
    func mac(for projects: Project...) throws -> MessageBoard {
        let board = try #require(boards.boards.first { $0.name == MessageBoardStore.firstBoardName })
        for project in projects { boards.setPlace(project.id, on: true, for: board.id) }
        return try #require(boards.board(board.id))
    }

    func call(_ tool: MessageBoardToolCall.Action, _ input: [String: Any] = [:], from session: ChatSession) -> String {
        switch boards.call(tool.rawValue, arguments: input, from: session.id) {
        case .success(let text): text
        case .failure(let failure): "ERROR: " + failure.message
        }
    }

    func advance(_ seconds: TimeInterval) { clock = clock.addingTimeInterval(seconds) }

    // The store gives a spot back a beat after a turn ends.
    func settle() async {
        for _ in 0..<5 { await Task.yield() }
    }
}

@MainActor
@Suite struct MessageBoardStoreTests {
    @Test func everyMacStartsWithOneSharedBoardThatNoProjectUsesYet() {
        let fixture = BoardFixture()
        #expect(fixture.boards.boards.map(\.name) == ["This Mac"])
        #expect(fixture.boards.boards[0].places.isEmpty)
        #expect(fixture.boards.boards[0].isShared)
    }

    @Test func aNewSessionKnowsTheBoardsOfItsProjectAndNoSessionElsewhereDoes() throws {
        let fixture = BoardFixture()
        let (app, api) = (try fixture.project("app"), try fixture.project("api"))
        let board = try fixture.mac(for: app)
        let here = try fixture.session(in: app, title: "Fix the parser")
        let elsewhere = try fixture.session(in: api, title: "Add retries")

        let launch = try #require(fixture.boards.launch(for: here.id))
        #expect(launch.url.contains("/boards/"))
        #expect(launch.systemPrompt.contains(board.prompt))
        #expect(fixture.boards.boards(knownTo: here.id).map(\.id) == [board.id])
        #expect(fixture.boards.toldAt(here.id) == fixture.clock)

        #expect(fixture.boards.launch(for: elsewhere.id) == nil)
        #expect(fixture.boards.boards(knownTo: elsewhere.id).isEmpty)
    }

    @Test func aSessionThatRanBeforeTheBoardWasTurnedOnIsToldOnlyWhenThePersonSaysSo() throws {
        let fixture = BoardFixture()
        let app = try fixture.project("app")
        let old = try fixture.session(in: app, title: "Old work")
        fixture.store.setAgentSessionID("abc", agent: .claudeCode, for: old.id)
        let board = try fixture.mac(for: app)

        #expect(fixture.boards.launch(for: old.id) == nil)
        #expect(fixture.boards.untold(in: app.id).map(\.id) == [old.id])

        fixture.boards.tellNow([old.id])
        #expect(fixture.boards.untold(in: app.id).isEmpty)
        #expect(fixture.boards.boards(knownTo: old.id).map(\.id) == [board.id])
        let note = try #require(fixture.boards.takeNote(for: old.id))
        #expect(note.contains(board.prompt))
        #expect(fixture.boards.takeNote(for: old.id) == nil)
        #expect(fixture.boards.launch(for: old.id) != nil)
    }

    @Test func aBoardLeftUntickedInTheNewSessionSheetIsNotOneTheSessionMissed() throws {
        let fixture = BoardFixture()
        let app = try fixture.project("app")
        let board = try fixture.mac(for: app)
        let session = try fixture.session(in: app, title: "Quiet work")
        fixture.boards.sessionCreated(session.id, knowing: [], skipping: [board.id])

        #expect(fixture.boards.launch(for: session.id) == nil)
        #expect(fixture.boards.untold(in: app.id).isEmpty)
    }

    @Test func theSecondSessionWaitsAndIsWokenWhenTheFirstSaysItIsDone() throws {
        let fixture = BoardFixture()
        let (app, api) = (try fixture.project("app"), try fixture.project("api"))
        let board = try fixture.mac(for: app, api)
        let first = try fixture.session(in: app, title: "Fix the parser")
        let second = try fixture.session(in: api, title: "Add retries")
        _ = fixture.boards.launch(for: first.id)
        _ = fixture.boards.launch(for: second.id)

        #expect(fixture.call(.join, ["command": "swift test"], from: first).contains("it is your turn"))
        fixture.advance(90)
        let answer = fixture.call(.join, ["command": "./mvnw verify"], from: second)
        #expect(answer.contains("in use by \"Fix the parser\""))
        #expect(answer.contains("1st of 1 in the queue"))
        #expect(answer.contains("End your turn"))
        #expect(fixture.delivered.isEmpty)

        // The same queue is seen from both projects.
        #expect(fixture.boards.boards(on: app.id).first?.waiting.count == 1)
        #expect(fixture.boards.boards(on: api.id).first?.waiting.count == 1)
        #expect(fixture.boards.standing(of: second.id)?.line == "Waiting for This Mac, 1st in queue")
        #expect(fixture.boards.standing(of: first.id)?.line == "Using This Mac")

        fixture.advance(60)
        #expect(fixture.call(.leave, ["result": "96 tests passed"], from: first).contains("free for the next session"))
        let now = try #require(fixture.boards.board(board.id))
        #expect(now.running.map(\.sessionID) == [second.id])
        #expect(now.running.first?.waited == 60)
        #expect(now.waiting.isEmpty)
        #expect(now.history.map(\.said) == ["96 tests passed"])
        #expect(fixture.delivered.map(\.sessionID) == [second.id])
        #expect(fixture.delivered.first?.prompt.contains("./mvnw verify") == true)
        #expect(fixture.boards.moves[board.id]?.byPerson == false)
        #expect(fixture.store.transcript(of: second.id).last?.text.contains("turn on This Mac") == true)
    }

    @Test func aSpotLeftBehindIsFreedWhenTheAgentStopsButAWaitIsKept() async throws {
        let fixture = BoardFixture()
        let app = try fixture.project("app")
        let board = try fixture.mac(for: app)
        let first = try fixture.session(in: app, title: "First")
        let second = try fixture.session(in: app, title: "Second")
        _ = fixture.call(.join, ["command": "swift test"], from: first)
        _ = fixture.call(.join, ["command": "swift test"], from: second)

        // The waiting session ends its turn, which is how it waits.
        fixture.boards.turnEnded(second.id)
        await fixture.settle()
        #expect(fixture.boards.board(board.id)?.waiting.map(\.sessionID) == [second.id])

        fixture.boards.turnEnded(first.id)
        await fixture.settle()
        let now = try #require(fixture.boards.board(board.id))
        #expect(now.running.map(\.sessionID) == [second.id])
        #expect(now.history.first?.cutShort == true)
        #expect(fixture.delivered.map(\.sessionID) == [second.id])
    }

    @Test func aSessionWokenWhileItsOldTurnIsStillEndingKeepsItsSpot() async throws {
        let fixture = BoardFixture()
        let app = try fixture.project("app")
        let board = try fixture.mac(for: app)
        let first = try fixture.session(in: app, title: "First")
        let second = try fixture.session(in: app, title: "Second")
        _ = fixture.call(.join, ["command": "swift test"], from: first)
        _ = fixture.call(.join, ["command": "swift test"], from: second)
        _ = fixture.call(.leave, [:], from: first)

        // Its wake is queued behind the turn that is only now ending.
        fixture.busy = [second.id]
        fixture.boards.turnEnded(second.id)
        await fixture.settle()
        #expect(fixture.boards.board(board.id)?.running.map(\.sessionID) == [second.id])
    }

    @Test func theSwitchKeepsASpotUntilTheSessionSaysItIsDone() async throws {
        let fixture = BoardFixture()
        let app = try fixture.project("app")
        let board = try fixture.mac(for: app)
        fixture.boards.setFreesWhenAgentStops(false, for: board.id)
        let first = try fixture.session(in: app, title: "First")
        _ = fixture.call(.join, ["command": "migrate"], from: first)
        fixture.boards.turnEnded(first.id)
        await fixture.settle()
        #expect(fixture.boards.board(board.id)?.running.count == 1)
    }

    @Test func freeingStartingAndPausingNeverTouchTheRunningJob() throws {
        let fixture = BoardFixture()
        let app = try fixture.project("app")
        let board = try fixture.mac(for: app)
        let sessions = try ["First", "Second", "Third"].map { try fixture.session(in: app, title: $0) }
        for session in sessions { _ = fixture.call(.join, ["command": "swift test"], from: session) }

        fixture.boards.setPaused(true, for: board.id)
        _ = fixture.call(.leave, [:], from: sessions[0])
        #expect(fixture.boards.board(board.id)?.running.isEmpty == true)
        #expect(fixture.boards.board(board.id)?.standing(now: fixture.clock) == .paused)
        #expect(fixture.delivered.isEmpty)

        fixture.boards.moveToFront(sessions[2].id, on: board.id)
        fixture.boards.setPaused(false, for: board.id)
        #expect(fixture.boards.board(board.id)?.running.map(\.sessionID) == [sessions[2].id])
        #expect(fixture.boards.moves[board.id]?.byPerson == true)

        // Start now lets a waiting session run beside the one that has the spot.
        fixture.boards.startNow(sessions[1].id, on: board.id)
        var now = try #require(fixture.boards.board(board.id))
        #expect(Set(now.running.compactMap(\.sessionID)) == [sessions[1].id, sessions[2].id])
        #expect(now.overlapsToday(now: fixture.clock) == 1)
        #expect(fixture.delivered.map(\.sessionID) == [sessions[2].id, sessions[1].id])

        // Free it now takes the spot away and nothing else: no session is stopped or told.
        let job = try #require(now.job(of: sessions[2].id))
        fixture.boards.freeNow(job.id, on: board.id)
        now = try #require(fixture.boards.board(board.id))
        #expect(now.running.map(\.sessionID) == [sessions[1].id])
        #expect(now.history.last?.said == "Freed by you")
        #expect(fixture.delivered.count == 2)
    }

    @Test func freeingASpotWithSomeoneWaitingCountsTheOverlap() throws {
        let fixture = BoardFixture()
        let app = try fixture.project("app")
        let board = try fixture.mac(for: app)
        let first = try fixture.session(in: app, title: "First")
        let second = try fixture.session(in: app, title: "Second")
        _ = fixture.call(.join, ["command": "swift test"], from: first)
        _ = fixture.call(.join, ["command": "swift test"], from: second)
        let job = try #require(fixture.boards.board(board.id)?.lead)
        fixture.boards.freeNow(job.id, on: board.id)
        #expect(fixture.boards.board(board.id)?.overlapsToday(now: fixture.clock) == 1)
        #expect(fixture.boards.board(board.id)?.running.map(\.sessionID) == [second.id])
    }

    @Test func aSessionTakenOutOfTheQueueHearsOfItAtItsNextTurn() throws {
        let fixture = BoardFixture()
        let app = try fixture.project("app")
        let board = try fixture.mac(for: app)
        let first = try fixture.session(in: app, title: "First")
        let second = try fixture.session(in: app, title: "Second")
        _ = fixture.call(.join, ["command": "swift test"], from: first)
        _ = fixture.call(.join, ["command": "swift test"], from: second)

        fixture.boards.stopWaiting(second.id, on: board.id)
        #expect(fixture.boards.board(board.id)?.waiting.isEmpty == true)
        #expect(fixture.boards.takeNote(for: second.id)?.contains("took you out of the queue") == true)
    }

    @Test func aPinnedNoteIsReadAtTheNextCheckAndInterruptsNobody() throws {
        let fixture = BoardFixture()
        let app = try fixture.project("app")
        let board = try fixture.mac(for: app)
        let session = try fixture.session(in: app, title: "First")
        let other = try fixture.session(in: app, title: "Second")

        fixture.boards.pin("Please build with --jobs 4.", on: board.id)
        #expect(fixture.call(.note, ["text": "Port 8080 is taken."], from: session).contains("Pinned note #2"))
        #expect(fixture.delivered.isEmpty)
        let check = fixture.call(.check, from: other)
        #expect(check.contains("#1 You: Please build with --jobs 4."))
        #expect(check.contains("#2 First: Port 8080 is taken."))

        // A session unpins its own notes only. The person unpins any, and can take it back.
        #expect(fixture.call(.unpin, ["number": 2], from: other).hasPrefix("ERROR"))
        let note = try #require(fixture.boards.unpin(2, on: board.id))
        #expect(fixture.boards.board(board.id)?.notes.map(\.number) == [1])
        fixture.boards.restore(note, on: board.id)
        #expect(fixture.boards.board(board.id)?.notes.map(\.number).sorted() == [1, 2])
        #expect(fixture.boards.board(board.id)?.events.contains { $0.verb == "unpinned a note" } == false)
    }

    @Test func aSessionWithTwoBoardsHasToSayWhichOneItMeans() throws {
        let fixture = BoardFixture()
        let app = try fixture.project("app")
        _ = try fixture.mac(for: app)
        let own = try #require(fixture.boards.turnOnOwnBoard(for: app.id))
        let session = try fixture.session(in: app, title: "First")

        #expect(own.name == "app")
        #expect(!own.isShared)
        #expect(fixture.call(.join, ["command": "swift test"], from: session).contains("Say which board"))
        #expect(fixture.call(.join, ["command": "swift test", "board": "this mac"], from: session).contains("your turn"))
        #expect(fixture.call(.check, from: session).contains("app (one job at a time)"))
    }

    @Test func aSwarmMemberWaitsInTheQueueOfItsOwnersBoardsUnlessTheBoardLeavesSwarmsOut() throws {
        let fixture = BoardFixture()
        let app = try fixture.project("app")
        let board = try fixture.mac(for: app)
        let owner = try fixture.session(in: app, title: "Checkout redesign")
        let member = try fixture.session(in: app, title: "member")
        fixture.hosts[member.id] = owner.id
        _ = fixture.boards.launch(for: owner.id)

        let launch = try #require(fixture.boards.launch(for: member.id))
        #expect(launch.systemPrompt.contains("instead of claiming the machine"))
        _ = fixture.call(.join, ["command": "pnpm test"], from: member)
        #expect(fixture.boards.board(board.id)?.running.first?.by.name == "Swarm 1, fix-2")
        // A swarm's members are not sessions the person has to tell.
        #expect(fixture.boards.untold(in: app.id).isEmpty)

        fixture.boards.setIncludesSwarms(false, for: board.id)
        #expect(fixture.boards.launch(for: member.id) == nil)
    }

    @Test func aDeletedSessionGivesItsSpotToTheNextOne() throws {
        let fixture = BoardFixture()
        let app = try fixture.project("app")
        let board = try fixture.mac(for: app)
        let first = try fixture.session(in: app, title: "First")
        let second = try fixture.session(in: app, title: "Second")
        _ = fixture.call(.join, ["command": "swift test"], from: first)
        _ = fixture.call(.join, ["command": "swift test"], from: second)

        try fixture.store.removeSession(first.id).get()
        fixture.boards.removed(.session(first.id))
        #expect(fixture.boards.board(board.id)?.running.map(\.sessionID) == [second.id])
        #expect(fixture.delivered.map(\.sessionID) == [second.id])
    }

    @Test func aRemovedProjectLeavesSharedBoardsAndTakesItsOwnWithIt() throws {
        let fixture = BoardFixture()
        let (app, api) = (try fixture.project("app"), try fixture.project("api"))
        let board = try fixture.mac(for: app, api)
        _ = fixture.boards.turnOnOwnBoard(for: app.id)

        fixture.boards.removed(.project(app.id))
        #expect(fixture.boards.board(board.id)?.places == [api.id])
        #expect(fixture.boards.ownBoard(of: app.id) == nil)
    }

    @Test func aBoardMadeForOneProjectIsSharedOnceASecondJoins() throws {
        let fixture = BoardFixture()
        let (app, api) = (try fixture.project("app"), try fixture.project("api"))
        let own = try #require(fixture.boards.turnOnOwnBoard(for: app.id))
        fixture.boards.setPlace(api.id, on: true, for: own.id)
        #expect(fixture.boards.board(own.id)?.isShared == true)
    }

    @Test func boardsAndWhatEachSessionKnowsOutliveARelaunch() throws {
        let scratch = ScratchDirectory(prefix: "boards")
        let url = scratch.path("boards.json")
        let fixture = BoardFixture(url: url)
        let app = try fixture.project("app")
        let board = try fixture.mac(for: app)
        let session = try fixture.session(in: app, title: "First")
        _ = fixture.boards.launch(for: session.id)
        _ = fixture.call(.join, ["command": "swift test"], from: session)
        fixture.boards.pin("Keep two cores free.", on: board.id)
        fixture.boards.delete(try #require(fixture.boards.turnOnOwnBoard(for: app.id)).id)

        let again = fixture.make(url: url)
        #expect(again.boards.map(\.name) == ["This Mac"])
        #expect(again.board(board.id)?.running.map(\.sessionID) == [session.id])
        #expect(again.board(board.id)?.notes.map(\.text) == ["Keep two cores free."])
        #expect(again.boards(knownTo: session.id).map(\.id) == [board.id])
    }

    @Test func aDeletedFirstBoardDoesNotComeBack() throws {
        let scratch = ScratchDirectory(prefix: "boards")
        let url = scratch.path("boards.json")
        let fixture = BoardFixture(url: url)
        fixture.boards.delete(fixture.boards.boards[0].id)
        #expect(fixture.make(url: url).boards.isEmpty)
    }

    @Test func theToolsAnswerOnlyTheSessionTheAddressBelongsTo() async throws {
        let fixture = BoardFixture()
        let app = try fixture.project("app")
        _ = try fixture.mac(for: app)
        let session = try fixture.session(in: app, title: "First")
        _ = fixture.boards.launch(for: session.id)
        let token = try #require(fixture.boards.knowledge[session.id]?.token)

        let listed = await fixture.boards.answer(token: token, request: SwarmJSON(["jsonrpc": "2.0", "id": 1, "method": "tools/list"]))
        let tools = (listed?.value["result"] as? [String: Any])?["tools"] as? [[String: Any]]
        #expect(tools?.compactMap { $0["name"] as? String }
            == ["board_check", "board_join", "board_leave", "board_note", "board_unpin"])

        let refused = await fixture.boards.answer(token: "nobody", request: SwarmJSON(["jsonrpc": "2.0", "id": 2, "method": "tools/list"]))
        #expect(refused?.value["error"] != nil)
    }
}

@Suite struct MessageBoardTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func actor(_ name: String) -> MessageBoard.Actor {
        MessageBoard.Actor(sessionID: UUID(), name: name, placeID: nil)
    }

    @Test func theUsualTimeIsTheMiddleOfEarlierWholeRunsOfTheSameCommand() {
        var board = MessageBoard(name: "This Mac", places: [], createdAt: start)
        let session = actor("First")
        var clock = start
        for seconds in [300.0, 360, 420] {
            _ = board.join(session, command: "swift test", now: clock)
            clock = clock.addingTimeInterval(seconds)
            _ = board.leave(session.sessionID!, said: "passed", now: clock)
        }
        // A run the person cut short says nothing about how long the command takes.
        _ = board.join(session, command: "swift test", now: clock)
        let job = board.lead!
        _ = board.free(job.id, now: clock.addingTimeInterval(5))

        #expect(board.usualDuration(of: "swift test") == 360)
        #expect(board.usualDuration(of: "swift build") == nil)
    }

    @Test func aJobPastTheWarningTimeReadsAsStuckAndNothingElseChanges() {
        var board = MessageBoard(name: "This Mac", places: [], createdAt: start)
        let session = actor("First")
        _ = board.join(session, command: "swift test", now: start)
        #expect(board.standing(now: start.addingTimeInterval(19 * 60)) == .inUse)
        #expect(board.standing(now: start.addingTimeInterval(21 * 60)) == .stuck)
        #expect(board.running.count == 1)
        #expect(MessageBoardWords.eta(board, now: start.addingTimeInterval(21 * 60)) == "Nothing can start until this finishes")
    }

    @Test func moreJobsAtATimeLetTheHeadOfTheQueueStart() {
        var board = MessageBoard(name: "This Mac", places: [], createdAt: start)
        let sessions = ["First", "Second", "Third"].map(actor)
        for session in sessions { _ = board.join(session, command: "swift test", now: start) }
        #expect(board.running.count == 1)

        board.jobsAtOnce = 2
        let started = board.advance(now: start.addingTimeInterval(30))
        #expect(started.map(\.by.name) == ["Second"])
        #expect(board.waiting.map(\.by.name) == ["Third"])
        #expect(board.overlaps.isEmpty)
    }

    @Test func joiningTwiceChangesNothing() {
        var board = MessageBoard(name: "This Mac", places: [], createdAt: start)
        let (first, second) = (actor("First"), actor("Second"))
        _ = board.join(first, command: "swift test", now: start)
        #expect(board.join(second, command: "swift test", now: start) == .waiting(place: 1))
        #expect(board.join(second, command: "swift test", now: start) == .waiting(place: 1))
        #expect(board.waiting.count == 1)
        if case .alreadyRunning = board.join(first, command: "swift test", now: start) {} else {
            Issue.record("A session that has the spot was not told so")
        }
    }

    @Test func theWordsStayPlain() {
        #expect(MessageBoardWords.inSentence("This Mac") == "this Mac")
        #expect(MessageBoardWords.inSentence("Staging database") == "the staging database")
        #expect(MessageBoardWords.inSentence("Docker stack") == "the Docker stack")
        #expect(MessageBoardWords.inSentence("The iOS simulator") == "the iOS simulator")
        #expect(MessageBoardWords.ordinal(1) == "1st")
        #expect(MessageBoardWords.ordinal(12) == "12th")
        #expect(MessageBoardWords.ordinal(23) == "23rd")
        #expect(MessageBoardWords.span(231) == "3:51")
        #expect(MessageBoardWords.span(3850) == "1:04:10")
        #expect(MessageBoardWords.spanWords(30) == "under a minute")
        #expect(MessageBoardWords.spanWords(372) == "6 min")
        #expect(MessageBoardWords.list(["a", "b", "c"]) == "a, b and c")
        #expect(MessageBoardWords.willKnow(["This Mac"], placeHasBoards: true) == "It will know about This Mac.")
    }

    @Test func aCallRowSaysWhatTheAgentDidOnTheBoard() throws {
        let check = try #require(MessageBoardToolCall(tool: ToolUse(
            id: "1", name: "mcp__codestation-boards__board_check", input: #"{"board":"This Mac"}"#)))
        #expect(check.argument == "Check This Mac")
        let join = try #require(MessageBoardToolCall(tool: ToolUse(
            id: "2", name: "codestation-boards_board_join", input: #"{"command":"./mvnw verify"}"#)))
        #expect(join.argument == "Join the queue, ./mvnw verify")
        let codex = try #require(MessageBoardToolCall(tool: ToolUse(
            id: "3", name: "MCP", input: "codestation-boards.board_leave")))
        #expect(codex.argument == "Done")
        #expect(MessageBoardToolCall(tool: ToolUse(id: "4", name: "mcp__codestation-swarm__board_read", input: "{}")) == nil)
    }
}

@Suite struct MessageBoardLaunchTests {
    @Test func everyAgentIsHandedTheBoardServerBesideItsSwarms() {
        let url = "http://127.0.0.1:4000/boards/abc"
        func configuration(_ agent: AgentKind, swarm: String? = nil) -> AgentLaunchConfiguration {
            AgentLaunchConfiguration(agent: agent, settings: SessionSettings(), defaults: SessionSettings(),
                                     prompt: "hi", swarmBoardURL: swarm, messageBoardURL: url)
        }
        let claude = configuration(.claudeCode, swarm: "http://127.0.0.1:4000/swarm/xyz").arguments
        let config = claude[claude.firstIndex(of: "--mcp-config")! + 1]
        #expect(config.contains(#""codestation-boards":{"type":"http","url":"http://127.0.0.1:4000/boards/abc"}"#))
        #expect(config.contains("codestation-swarm"))
        #expect(claude[claude.firstIndex(of: "--allowedTools")! + 1] == "mcp__codestation-swarm,mcp__codestation-boards")

        let codex = configuration(.codex).arguments
        #expect(codex.contains(#"mcp_servers.codestation-boards.url="http://127.0.0.1:4000/boards/abc""#))

        #expect(configuration(.copilot).copilotSwarmArguments.last?.contains("codestation-boards") == true)
        #expect(AgentLaunchConfiguration(agent: .claudeCode, settings: SessionSettings(), defaults: SessionSettings())
            .arguments.contains("--allowedTools") == false)
    }

    @Test func aSessionWaitingForABoardReadsAsWaitingAndNotAsFinished() {
        #expect(SessionTone(busy: false, finished: true, queued: true) == .waiting)
        #expect(SessionTone(busy: true, queued: true) == .running)
        #expect(SessionTone(busy: false, needsInput: true, queued: true) == .needsYou)
        #expect(SessionTone(busy: false, finished: true) == .needsYou)
    }
}

@Suite struct BoardColourTests {
    @Test func noProjectIsGivenTheBoardColour() {
        let names = (0..<500).map { "project-\($0)" }
        #expect(names.allSatisfy { ProjectWheel.index(for: $0) != ProjectWheel.boardIndex })
    }

    @Test func projectsOffTheBoardColourKeepTheirOwn() {
        let count = UInt64(ProjectWheel.tints.count)
        for name in (0..<200).map({ "project-\($0)" }) {
            let plain = Int(StableHash.fnv1a(name) % count)
            if plain != ProjectWheel.boardIndex { #expect(ProjectWheel.index(for: name) == plain) }
        }
    }
}
