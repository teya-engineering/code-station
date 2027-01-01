import Foundation
import Testing
@testable import MenuBarApp
@testable import StationCore

// Boards over a real project store, with a clock the test moves by hand.
@MainActor
final class BoardFixture {
    let store: ProjectStore
    let scratch: ScratchDirectory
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
            hands: .init(host: { [unowned self] in hosts[$0] },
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

    func advance(minutes: Double) { clock = clock.addingTimeInterval(minutes * 60) }
}

@MainActor
@Suite struct MessageBoardStoreTests {
    @Test func everyMacStartsWithOneSharedBoardThatNoProjectUsesYet() {
        let fixture = BoardFixture()
        #expect(fixture.boards.boards.map(\.name) == ["Main Board"])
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

    @Test func theSecondSessionReadsTheFirstOnesMessageUntilItIsRemoved() throws {
        let fixture = BoardFixture()
        let (app, api) = (try fixture.project("app"), try fixture.project("api"))
        let board = try fixture.mac(for: app, api)
        let first = try fixture.session(in: app, title: "Fix the parser")
        let second = try fixture.session(in: api, title: "Add retries")

        #expect(fixture.call(.read, from: first) == "Main Board\nNo messages.")
        let posted = fixture.call(.post, ["text": "Running swift test", "minutes": 7], from: first)
        #expect(posted.contains("Posted message #1 on Main Board"))
        #expect(posted.contains("comes down by itself in 7 min"))
        #expect(posted.contains("Nothing else is on Main Board."))

        // The same board is read from both projects.
        fixture.advance(minutes: 2)
        #expect(fixture.call(.read, from: second)
            == "Main Board\n#1 \"Fix the parser\", posted 2 min ago, expires in 5 min: Running swift test")
        #expect(fixture.boards.messages(of: first.id).map(\.board.id) == [board.id])

        #expect(fixture.call(.remove, from: first) == "Removed message #1 from Main Board.")
        #expect(fixture.call(.read, from: second) == "Main Board\nNo messages.")
        let gone = try #require(fixture.boards.board(board.id)?.gone.first)
        #expect(gone.end == .removed)
        #expect(gone.stood == 120)
    }

    @Test func aForgottenMessageComesDownWhenItsTimeIsUp() throws {
        let fixture = BoardFixture()
        let app = try fixture.project("app")
        let board = try fixture.mac(for: app)
        let first = try fixture.session(in: app, title: "First")
        let second = try fixture.session(in: app, title: "Second")
        _ = fixture.call(.post, ["text": "Running swift test", "minutes": 5], from: first)

        fixture.advance(minutes: 4)
        fixture.boards.sweep()
        #expect(fixture.boards.board(board.id)?.messages.count == 1)

        // Nobody has to sweep: the next call sees the board as it is now.
        fixture.advance(minutes: 2)
        #expect(fixture.call(.read, from: second) == "Main Board\nNo messages.")
        let gone = try #require(fixture.boards.board(board.id)?.gone.first)
        #expect(gone.end == .expired)
        #expect(gone.stood == 300)
        #expect(fixture.boards.board(board.id)?.expiredLately(now: fixture.clock) == 1)
        #expect(fixture.call(.remove, ["number": 1], from: first).contains("had already come down"))
    }

    @Test func twoSessionsThatPostAtOnceBothSeeIt() throws {
        let fixture = BoardFixture()
        let app = try fixture.project("app")
        _ = try fixture.mac(for: app)
        let first = try fixture.session(in: app, title: "First")
        let second = try fixture.session(in: app, title: "Second")

        _ = fixture.call(.post, ["text": "Running swift test", "minutes": 5], from: first)
        let answer = fixture.call(.post, ["text": "Running swift test", "minutes": 5], from: second)
        #expect(answer.contains("Also on Main Board:\n#1 \"First\", posted just now, expires in 5 min: Running swift test"))
        #expect(answer.contains("exceed the board's limit"))
    }

    @Test func aSessionGivesItsOwnMessageMoreTimeAndNobodyElses() throws {
        let fixture = BoardFixture()
        let app = try fixture.project("app")
        let board = try fixture.mac(for: app)
        let first = try fixture.session(in: app, title: "First")
        let second = try fixture.session(in: app, title: "Second")
        _ = fixture.call(.post, ["text": "Running swift test", "minutes": 5], from: first)

        fixture.advance(minutes: 4)
        #expect(fixture.call(.post, ["number": 1, "minutes": 10], from: first).contains("comes down by itself in 10 min"))
        fixture.advance(minutes: 6)
        fixture.boards.sweep()
        #expect(fixture.boards.board(board.id)?.messages.map(\.text) == ["Running swift test"])

        #expect(fixture.call(.post, ["number": 1, "minutes": 10], from: second).hasPrefix("ERROR"))
        #expect(fixture.call(.remove, ["number": 1], from: second).hasPrefix("ERROR"))
    }

    @Test func anAgentHasToSayHowLongAndNeverGetsLongerThanTheLimit() throws {
        let fixture = BoardFixture()
        let app = try fixture.project("app")
        let board = try fixture.mac(for: app)
        let session = try fixture.session(in: app, title: "First")

        #expect(fixture.call(.post, ["text": "Port 8080 is taken"], from: session).contains("Say in minutes"))
        #expect(fixture.call(.post, ["minutes": 5], from: session).contains("Write the message first"))
        let answer = fixture.call(.post, ["text": "Port 8080 is taken", "minutes": 600], from: session)
        #expect(answer.contains("in 2 h, which is the longest a message can stay"))
        #expect(fixture.boards.board(board.id)?.messages.first?.timeLeft(now: fixture.clock) == 7_200)
    }

    @Test func thePersonsMessageStaysUntilTheyRemoveItUnlessTheyGiveItATime() throws {
        let fixture = BoardFixture()
        let app = try fixture.project("app")
        let board = try fixture.mac(for: app)
        let session = try fixture.session(in: app, title: "First")

        fixture.boards.post("Never run two builds at once.", minutes: nil, on: board.id)
        fixture.boards.post("Don't touch the database.", minutes: 60, on: board.id)
        #expect(fixture.call(.read, from: session).contains("#1 The person, posted just now, no expiry: Never run two builds at once."))

        fixture.advance(minutes: 61)
        fixture.boards.sweep()
        #expect(fixture.boards.board(board.id)?.messages.map(\.number) == [1])

        // A session removes its own messages only. The person removes any, and can take it back.
        #expect(fixture.call(.remove, ["number": 1], from: session).hasPrefix("ERROR"))
        _ = fixture.call(.post, ["text": "Running swift test", "minutes": 5], from: session)
        let gone = try #require(fixture.boards.remove(3, on: board.id))
        #expect(gone.end == .takenDown)
        fixture.boards.restore(gone, on: board.id)
        #expect(fixture.boards.board(board.id)?.messages.map(\.number) == [1, 3])
        #expect(fixture.boards.board(board.id)?.gone.map(\.id) == [2])
    }

    @Test func aNewProjectOrWorkspaceStartsOnTheFirstBoard() throws {
        let fixture = BoardFixture()
        fixture.store.onAdded = { [boards = fixture.boards!] in boards.added($0) }
        let main = try #require(fixture.boards.mainBoard)
        let app = try fixture.project("app")
        #expect(fixture.boards.boardsTold(in: app.id).map(\.id) == [main.id])

        let workspace = try #require(fixture.store.addWorkspace(name: "Both", projectIDs: [app.id], leadProjectID: app.id))
        #expect(fixture.boards.boardsTold(in: workspace.id).map(\.id) == [main.id])

        // A project put on another board uses only that one.
        let port = fixture.boards.createShared(name: "Port 8080", places: [app.id])
        #expect(fixture.boards.boardsTold(in: app.id).map(\.id) == [port.id])
        #expect(fixture.boards.board(main.id)?.places == [workspace.id])

        // A place that is already on a board stays where it is.
        fixture.boards.added(app.id)
        #expect(fixture.boards.boardsTold(in: app.id).map(\.id) == [port.id])
    }

    @Test func aProjectJoiningABoardLeavesTheOneItWasOnAndAnUndoPutsItBack() throws {
        let fixture = BoardFixture()
        let app = try fixture.project("app")
        let mac = try fixture.mac(for: app)
        let before = fixture.boards.placement(of: app.id)

        let own = try #require(fixture.boards.turnOnOwnBoard(for: app.id))
        #expect(fixture.boards.board(mac.id)?.places.isEmpty == true)
        #expect(fixture.boards.boards(on: app.id).map(\.id) == [own.id])

        let port = fixture.boards.createShared(name: "Port 8080", places: [app.id])
        #expect(fixture.boards.board(own.id)?.places.isEmpty == true)
        #expect(fixture.boards.boards(on: app.id).map(\.id) == [port.id])

        fixture.boards.restorePlacement(of: app.id, to: before)
        #expect(fixture.boards.boards(on: app.id).map(\.id) == [mac.id])
        #expect(fixture.boards.board(port.id)?.places.isEmpty == true)
    }

    @Test func aSavedProjectOnTwoBoardsKeepsTheMoreSpecificOne() throws {
        let scratch = ScratchDirectory(prefix: "boards")
        let fixture = BoardFixture()
        let (mac, port, app) = (UUID(), UUID(), UUID())
        func board(_ id: UUID, _ name: String, main: Bool) -> String {
            """
            {"id":"\(id.uuidString)","name":"\(name)","places":["\(app.uuidString)"],"prompt":"p","includesSwarms":true,
             "isMain":\(main),"messages":[],"nextNumber":1,"gone":[],"createdAt":"2026-12-26T09:47:04Z"}
            """
        }
        let url = scratch.path("boards.json")
        let json = "{\"boards\":[\(board(mac, "This Mac", main: true)),\(board(port, "Port 8080", main: false))],"
            + "\"knowledge\":{},\"seeded\":true}"
        try Data(json.utf8).write(to: url)

        let boards = fixture.make(url: url)
        #expect(boards.board(mac)?.places.isEmpty == true)
        #expect(boards.board(port)?.places == [app])
    }

    @Test func aSessionWithTwoBoardsHasToSayWhichOneItMeans() throws {
        let fixture = BoardFixture()
        let app = try fixture.project("app")
        _ = try fixture.mac(for: app)
        let session = try fixture.session(in: app, title: "First")
        _ = fixture.boards.launch(for: session.id)
        // A session that already knew one board keeps it when told about the next.
        let own = try #require(fixture.boards.turnOnOwnBoard(for: app.id))
        fixture.boards.tellNow([session.id])

        #expect(own.name == "app")
        #expect(!own.isShared)
        #expect(fixture.call(.post, ["text": "swift test", "minutes": 5], from: session).contains("Say which board"))
        #expect(fixture.call(.post, ["text": "swift test", "minutes": 5, "board": "main board"], from: session)
            .contains("Posted message #1 on Main Board"))
        #expect(fixture.call(.read, from: session).contains("app\nNo messages."))
    }

    @Test func aSwarmMemberPostsOnItsOwnersBoardsUnlessTheBoardLeavesSwarmsOut() throws {
        let fixture = BoardFixture()
        let app = try fixture.project("app")
        let board = try fixture.mac(for: app)
        let owner = try fixture.session(in: app, title: "Checkout redesign")
        let member = try fixture.session(in: app, title: "member")
        fixture.hosts[member.id] = owner.id
        _ = fixture.boards.launch(for: owner.id)

        let launch = try #require(fixture.boards.launch(for: member.id))
        #expect(launch.systemPrompt.contains("instead of claiming the machine"))
        _ = fixture.call(.post, ["text": "pnpm test", "minutes": 5], from: member)
        #expect(fixture.boards.board(board.id)?.messages.first?.by.name == "Swarm 1, fix-2")
        // A swarm's members are not sessions the person has to tell.
        #expect(fixture.boards.untold(in: app.id).isEmpty)

        fixture.boards.setIncludesSwarms(false, for: board.id)
        #expect(fixture.boards.launch(for: member.id) == nil)
    }

    @Test func aDeletedSessionTakesItsMessagesWithIt() throws {
        let fixture = BoardFixture()
        let app = try fixture.project("app")
        let board = try fixture.mac(for: app)
        let first = try fixture.session(in: app, title: "First")
        _ = fixture.call(.post, ["text": "swift test", "minutes": 60], from: first)

        try fixture.store.removeSession(first.id).get()
        fixture.boards.removed(.session(first.id))
        #expect(fixture.boards.board(board.id)?.messages.isEmpty == true)
        #expect(fixture.boards.board(board.id)?.gone.first?.end == .sessionDeleted)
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

    @Test func boardsOutliveARelaunchAndMessagesThatRanOutMeanwhileComeDown() throws {
        let scratch = ScratchDirectory(prefix: "boards")
        let url = scratch.path("boards.json")
        let fixture = BoardFixture(url: url)
        let app = try fixture.project("app")
        let board = try fixture.mac(for: app)
        let session = try fixture.session(in: app, title: "First")
        _ = fixture.boards.launch(for: session.id)
        _ = fixture.call(.post, ["text": "swift test", "minutes": 5], from: session)
        _ = fixture.call(.post, ["text": "Port 8080 is taken", "minutes": 90], from: session)
        fixture.boards.post("Keep two cores free.", minutes: nil, on: board.id)
        fixture.boards.delete(try #require(fixture.boards.turnOnOwnBoard(for: app.id)).id)

        fixture.advance(minutes: 30)
        let again = fixture.make(url: url)
        #expect(again.boards.map(\.name) == ["Main Board"])
        #expect(again.board(board.id)?.messages.map(\.text) == ["Port 8080 is taken", "Keep two cores free."])
        #expect(again.board(board.id)?.gone.map(\.end) == [.expired])
        #expect(again.boards(knownTo: session.id).map(\.id) == [board.id])
    }

    @Test func theMainBoardKeepsAnEditedPromptUntilItIsReset() throws {
        let scratch = ScratchDirectory(prefix: "boards")
        let url = scratch.path("boards.json")
        let fixture = BoardFixture(url: url)
        let main = try #require(fixture.boards.mainBoard)

        fixture.boards.setPrompt("Up to two sessions may run the full tests at once.", for: main.id)
        let edited = fixture.make(url: url)
        #expect(edited.mainBoard?.prompt == "Up to two sessions may run the full tests at once.")
        #expect(edited.mainBoard?.customPrompt == true)

        edited.resetPrompt(of: main.id)
        let reset = fixture.make(url: url)
        #expect(reset.mainBoard?.prompt == MessageBoardWords.mainPrompt)
        #expect(reset.mainBoard?.customPrompt == false)

        // Saving the default word for word is the same as never having edited it.
        reset.setPrompt(MessageBoardWords.mainPrompt, for: main.id)
        #expect(reset.mainBoard?.customPrompt == false)
    }

    @Test func aMainBoardPromptTheAppWroteIsBroughtUpToDate() throws {
        let scratch = ScratchDirectory(prefix: "boards")
        let url = scratch.path("boards.json")
        let id = UUID()
        let saved = """
        {"boards":[{"id":"\(id.uuidString)","name":"Main Board","places":[],"prompt":"An older default.",
        "isMain":true,"createdAt":"2026-12-26T09:47:04Z","messages":[],"nextNumber":1,"gone":[]}],
        "knowledge":{},"seeded":true}
        """
        try Data(saved.utf8).write(to: url)

        let fixture = BoardFixture(url: url)
        #expect(fixture.boards.loadError == nil)
        #expect(fixture.boards.board(id)?.prompt == MessageBoardWords.mainPrompt)
    }

    @Test func theFirstBoardCannotBeDeletedOrRenamed() throws {
        let scratch = ScratchDirectory(prefix: "boards")
        let url = scratch.path("boards.json")
        let fixture = BoardFixture(url: url)
        let app = try fixture.project("app")
        let main = try #require(fixture.boards.mainBoard)
        let other = fixture.boards.createShared(name: "Port 8080", places: [app.id])

        fixture.boards.delete(main.id)
        #expect(fixture.boards.boards.map(\.id) == [main.id, other.id])

        fixture.boards.rename(main.id, to: "My Mac")
        fixture.boards.rename(other.id, to: "Port 9090")
        let again = fixture.make(url: url)
        #expect(again.boards.map(\.name) == ["Main Board", "Port 9090"])
        #expect(again.mainBoard?.id == main.id)

        again.delete(other.id)
        #expect(again.boards.map(\.id) == [main.id])
    }

    @Test func aNewSessionIsNotToldAboutTheFirstBoardWhileItIsOff() throws {
        let fixture = BoardFixture()
        let app = try fixture.project("app")
        let board = try fixture.mac(for: app)
        let before = try fixture.session(in: app, title: "Started while on")
        _ = fixture.boards.launch(for: before.id)
        _ = fixture.call(.post, ["text": "swift test", "minutes": 10], from: before)

        fixture.boards.setOff(true, for: board.id)
        // Turning it off takes nothing down, and a session that knows it keeps it.
        #expect(fixture.boards.board(board.id)?.messages.count == 1)
        #expect(fixture.boards.boards(knownTo: before.id).map(\.id) == [board.id])
        #expect(fixture.call(.post, ["text": "Port 8080 is taken", "minutes": 5], from: before).hasPrefix("Posted"))

        let during = try fixture.session(in: app, title: "Started while off")
        #expect(fixture.boards.boardsTold(in: app.id).isEmpty)
        #expect(fixture.boards.launch(for: during.id) == nil)
        #expect(fixture.boards.untold(in: app.id).isEmpty)

        fixture.boards.setOff(false, for: board.id)
        let after = try fixture.session(in: app, title: "Started once on again")
        #expect(fixture.boards.launch(for: after.id) != nil)
        #expect(fixture.boards.boards(knownTo: after.id).map(\.id) == [board.id])
    }

    @Test func onlyTheFirstBoardCanBeTurnedOff() throws {
        let fixture = BoardFixture()
        let app = try fixture.project("app")
        let other = fixture.boards.createShared(name: "Port 8080", places: [app.id])
        fixture.boards.setOff(true, for: other.id)
        #expect(fixture.boards.board(other.id)?.isOff == false)
    }

    // A file written before the first board was marked: the shared board of that name
    // takes the mark, and a list that had lost it gets a new one in first place.
    @Test func aSavedListWithoutAMarkedFirstBoardGetsOne() throws {
        let scratch = ScratchDirectory(prefix: "boards")
        let fixture = BoardFixture()
        func saved(_ boards: String) throws -> MessageBoardStore {
            let url = scratch.path("\(UUID().uuidString).json")
            try Data("{\"boards\":[\(boards)],\"knowledge\":{},\"seeded\":true}".utf8).write(to: url)
            return fixture.make(url: url)
        }
        func board(_ id: UUID, _ name: String) -> String {
            """
            {"id":"\(id.uuidString)","name":"\(name)","places":[],"prompt":"p","includesSwarms":true,
             "messages":[],"nextNumber":1,"gone":[],"createdAt":"2026-12-26T09:47:04Z"}
            """
        }
        let (port, mac) = (UUID(), UUID())

        let kept = try saved(board(port, "Port 8080") + "," + board(mac, "Main Board"))
        #expect(kept.loadError == nil)
        #expect(kept.boards.map(\.id) == [mac, port])
        #expect(kept.mainBoard?.id == mac)

        let lost = try saved(board(port, "Port 8080"))
        #expect(lost.boards.map(\.name) == ["Main Board", "Port 8080"])
        #expect(lost.mainBoard?.isOff == false)
    }

    @Test func theToolsCardCountsMessagesOrBoards() throws {
        let fixture = BoardFixture()
        let app = try fixture.project("app")
        let board = try fixture.mac(for: app)
        #expect(ToolReadings.boards(fixture.boards).text == "1 board")
        #expect(ToolReadings.boards(fixture.boards).colour == nil)

        fixture.boards.createShared(name: "Port 8080", places: [app.id])
        #expect(ToolReadings.boards(fixture.boards).text == "2 boards")

        fixture.boards.post("Keep two cores free.", minutes: nil, on: board.id)
        fixture.boards.post("Schema freeze.", minutes: 30, on: board.id)
        #expect(ToolReadings.boards(fixture.boards).text == "2 messages up")
        #expect(ToolReadings.boards(fixture.boards).colour != nil)

        // The card reads the same while the first board is off.
        fixture.boards.setOff(true, for: board.id)
        #expect(ToolReadings.boards(fixture.boards).text == "2 messages up")
        #expect(MessageBoardWords.summary(of: []) == "No boards")
    }

    @Test func aBoardsPageCanBeOpenedReadyToPostOrRename() throws {
        let fixture = BoardFixture()
        let board = try #require(fixture.boards.mainBoard)
        fixture.store.boardExists = { [boards = fixture.boards!] in boards.board($0) != nil }

        fixture.boards.open(board.id, starting: .posting)
        #expect(fixture.store.selection == .board(board.id))
        #expect(fixture.boards.takePageStart(for: UUID()) == nil)
        #expect(fixture.boards.takePageStart(for: board.id) == .posting)
        #expect(fixture.boards.takePageStart(for: board.id) == nil)
    }

    @Test func theNoteSaysWhatTurningTheFirstBoardOffLeavesUp() throws {
        let fixture = BoardFixture()
        var board = try #require(fixture.boards.mainBoard)
        #expect(MessageBoardWords.turned(board) == "Main Board is on. New sessions will hear about it.")
        board.isOff = true
        #expect(MessageBoardWords.turned(board) == "Main Board is off. New sessions won't hear about it.")
        _ = board.post("Schema freeze.", by: .person, minutes: nil, now: fixture.clock)
        #expect(MessageBoardWords.turned(board)
            == "Main Board is off. New sessions won't hear about it. The 1 message on it stays until it comes down.")
        #expect(MessageBoardWords.staysWhileOff(2) == "Off for new sessions. These messages stay until they come down.")
        #expect(MessageBoardWords.expiredOnOwn(1) == "1 expired on its own")
        #expect(MessageBoardWords.expiredOnOwn(3) == "3 expired on their own")
    }

    @Test func aBoardsFileWithoutMessagesStillLoadsAndGetsTheDefaultPrompt() throws {
        let scratch = ScratchDirectory(prefix: "boards")
        let url = scratch.path("boards.json")
        let id = UUID()
        let saved = """
        {"boards":[{"id":"\(id.uuidString)","name":"This Mac","places":[],"prompt":"Join the queue.",
        "createdAt":"2026-12-26T09:47:04Z","includesSwarms":false,"jobsAtOnce":1,"running":[],"notes":[]}],
        "knowledge":{},"seeded":true}
        """
        try Data(saved.utf8).write(to: url)

        let fixture = BoardFixture(url: url)
        #expect(fixture.boards.loadError == nil)
        let board = try #require(fixture.boards.board(id))
        #expect(board.name == MessageBoardStore.firstBoardName)
        #expect(board.prompt == MessageBoardWords.mainPrompt)
        #expect(board.includesSwarms == false)
        #expect(board.messages.isEmpty)
    }

    @Test func theToolsAnswerOnlyTheSessionTheAddressBelongsTo() async throws {
        let fixture = BoardFixture()
        let app = try fixture.project("app")
        _ = try fixture.mac(for: app)
        let session = try fixture.session(in: app, title: "First")
        _ = fixture.boards.launch(for: session.id)
        let token = try #require(fixture.boards.knowledge[session.id]?.token)

        let listed = await fixture.boards.answer(token: token, request: SwarmJSON(["jsonrpc": "2.0", "id": 1, "method": "tools/list"]))
        let tools = try #require((listed?.value["result"] as? [String: Any])?["tools"] as? [[String: Any]])
        #expect(tools.compactMap { $0["name"] as? String } == ["board_read", "board_post", "board_remove"])
        for tool in tools {
            let hints = try #require(tool["annotations"] as? [String: Bool])
            #expect(hints["openWorldHint"] == false)
            #expect(hints["readOnlyHint"] == (tool["name"] as? String == "board_read"))
        }

        let refused = await fixture.boards.answer(token: "nobody", request: SwarmJSON(["jsonrpc": "2.0", "id": 2, "method": "tools/list"]))
        #expect(refused?.value["error"] != nil)
    }
}

@Suite struct MessageBoardTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func actor(_ name: String) -> MessageBoard.Actor {
        MessageBoard.Actor(sessionID: UUID(), name: name, placeID: nil)
    }

    @Test func aMessageKnowsHowMuchOfItsTimeIsLeft() throws {
        var board = MessageBoard(name: "Main Board", places: [], createdAt: start)
        let message = try board.post("swift test", by: actor("First"), minutes: 10, now: start).get()
        #expect(message.shareLeft(now: start) == 1)
        #expect(message.shareLeft(now: start.addingTimeInterval(450)) == 0.25)
        #expect(message.timeLeft(now: start.addingTimeInterval(900)) == 0)
        #expect(!message.isExpired(now: start.addingTimeInterval(599)))
        #expect(message.isExpired(now: start.addingTimeInterval(600)))
    }

    @Test func aMessageNoticedLateStillCameDownWhenItsTimeRanOut() throws {
        var board = MessageBoard(name: "Main Board", places: [], createdAt: start)
        _ = board.post("swift test", by: actor("First"), minutes: 10, now: start)
        let cameDown = board.sweep(now: start.addingTimeInterval(3_600))
        #expect(cameDown)
        #expect(board.gone.first?.stood == 600)
        let again = board.sweep(now: start.addingTimeInterval(3_600))
        #expect(!again)
    }

    @Test func messagesThatCameDownAreKeptForADay() {
        var board = MessageBoard(name: "Main Board", places: [], createdAt: start)
        let session = actor("First")
        _ = board.post("swift test", by: session, minutes: 10, now: start)
        _ = board.remove(1, by: session, now: start.addingTimeInterval(60))
        board.prune(now: start.addingTimeInterval(23 * 3_600))
        #expect(board.gone.count == 1)
        board.prune(now: start.addingTimeInterval(25 * 3_600))
        #expect(board.isUntouched)
    }

    @Test func theLastDayRollsWithTheClockRatherThanStoppingAtMidnight() {
        var board = MessageBoard(name: "Main Board", places: [], createdAt: start)
        let session = actor("First")
        for (hoursAgo, end) in [(30.0, false), (20.0, false), (2.0, true)] {
            let posted = start.addingTimeInterval(-hoursAgo * 3_600)
            let number = board.nextNumber
            _ = board.post("swift test", by: session, minutes: 5, now: posted)
            if end {
                _ = board.sweep(now: posted.addingTimeInterval(600))
            } else {
                _ = board.remove(number, by: session, now: posted.addingTimeInterval(60))
            }
        }
        _ = board.post("swift build", by: session, minutes: 30, now: start)

        #expect(board.goneLately(now: start).map(\.id) == [3, 2])
        #expect(board.postedLately(now: start) == 3)
        #expect(board.expiredLately(now: start) == 1)
    }

    @Test func mostAtOnceCountsMessagesThatWereUpTogether() {
        var board = MessageBoard(name: "Main Board", places: [], createdAt: start)
        let (first, second, third) = (actor("First"), actor("Second"), actor("Third"))
        let at = { (minutes: Double) in start.addingTimeInterval(minutes * 60) }
        _ = board.post("swift test", by: first, minutes: 10, now: at(0))
        _ = board.post("swift test", by: second, minutes: 10, now: at(2))
        _ = board.remove(1, by: first, now: at(5))
        _ = board.remove(2, by: second, now: at(6))
        // Posted at the moment the last one came down, so never up beside it.
        _ = board.post("swift build", by: third, minutes: 10, now: at(6))
        #expect(board.mostAtOnce(now: at(7)) == 2)

        _ = board.post("swift test", by: first, minutes: 10, now: at(8))
        _ = board.post("swift test", by: second, minutes: 10, now: at(9))
        #expect(board.mostAtOnce(now: at(10)) == 3)
        // A day later the busy stretch has rolled out of the window.
        _ = board.sweep(now: at(30))
        #expect(board.mostAtOnce(now: at(30 + 24 * 60)) == 0)
    }

    @Test func theWordsStayPlain() {
        #expect(MessageBoardWords.inSentence("Main Board") == "the main board")
        #expect(MessageBoardWords.inSentence("Staging database") == "the staging database")
        #expect(MessageBoardWords.inSentence("Docker stack") == "the Docker stack")
        #expect(MessageBoardWords.inSentence("The iOS simulator") == "the iOS simulator")
        #expect(MessageBoardWords.span(231) == "3:51")
        #expect(MessageBoardWords.span(3850) == "1:04:10")
        #expect(MessageBoardWords.spanWords(30) == "under a minute")
        #expect(MessageBoardWords.spanWords(372) == "6 min")
        #expect(MessageBoardWords.spanWords(7_500) == "2 h 5 min")
        #expect(MessageBoardWords.ago(20) == "just now")
        #expect(MessageBoardWords.messages(0) == "No messages")
        #expect(MessageBoardWords.messages(2) == "2 messages")
        #expect(MessageBoardWords.list(["a", "b", "c"]) == "a, b and c")
    }

    @Test func aCallRowSaysWhatTheAgentDidOnTheBoard() throws {
        let read = try #require(MessageBoardToolCall(tool: ToolUse(
            id: "1", name: "mcp__codestation-boards__board_read", input: #"{"board":"Main Board"}"#)))
        #expect(read.argument == "Read Main Board")
        #expect(read.outcome(of: "Main Board\nNo messages.") == "no messages")
        #expect(read.outcome(of: "Main Board\n#1 You, posted just now, expires in 5 min: swift test") == "1 message")
        #expect(read.outcome(of: "Main Board\nNo messages.\n\napp\nNo messages.") == nil)

        let post = try #require(MessageBoardToolCall(tool: ToolUse(
            id: "2", name: "codestation-boards_board_post", input: #"{"text":"./mvnw verify","minutes":7}"#)))
        #expect(post.argument == "Post, ./mvnw verify, 7 min")
        #expect(post.outcome(of: "Posted message #2 on Main Board.\n\nNothing else is on Main Board.") == nil)
        #expect(post.outcome(of: "Posted message #2 on Main Board.\n\nAlso on Main Board:\n#1 \"First\", posted just now, expires in 5 min: swift test\n\nIf one of these") == "1 other message")

        let codex = try #require(MessageBoardToolCall(tool: ToolUse(
            id: "3", name: "MCP", input: "codestation-boards.board_remove")))
        #expect(codex.argument == "Remove a message")
        #expect(MessageBoardToolCall(tool: ToolUse(id: "4", name: "mcp__codestation-swarm__board_read", input: "{}")) == nil)
    }
}

@Suite struct MessageBoardLaunchTests {
    @Test func codexApprovesOnlyTheLocalMessageBoardToolsAndKeepsAutoReview() throws {
        let configuration = AgentLaunchConfiguration(
            agent: .codex, settings: SessionSettings(codexSandboxMode: .approveForMe), defaults: SessionSettings(),
            resume: "existing", swarmBoardURL: "http://127.0.0.1:4000/swarm/xyz",
            messageBoardURL: "http://127.0.0.1:4001/boards/abc")
        let server = try AgentServerLaunch(configuration: configuration, directory: "/tmp/project")
        for arguments in [configuration.arguments, server.arguments] {
            #expect(arguments.filter { $0.contains("approval_mode") } == [
                #"mcp_servers.codestation-boards.tools.board_read.approval_mode="approve""#,
                #"mcp_servers.codestation-boards.tools.board_post.approval_mode="approve""#,
                #"mcp_servers.codestation-boards.tools.board_remove.approval_mode="approve""#,
            ])
            #expect(arguments.contains(#"approvals_reviewer="auto_review""#))
            #expect(arguments.contains(#"sandbox_mode="workspace-write""#))
        }
    }

    @Test func codexAddsNoApprovalsWithoutTheLocalBoard() {
        for url in [nil, "https://example.com/boards/abc", "http://127.0.0.1:4000/swarm/abc"] {
            let configuration = AgentLaunchConfiguration(agent: .codex, settings: SessionSettings(),
                                                         defaults: SessionSettings(), messageBoardURL: url)
            #expect(!configuration.codexOverrides.contains { $0.contains("approval_mode") })
        }
    }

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
