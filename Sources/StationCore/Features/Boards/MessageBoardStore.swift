import Foundation
import Observation

// What a session's launch is handed on top of its own settings when it knows about any
// board: the address of the board tools, and the words that say how boards work.
package struct MessageBoardLaunch: Equatable, Sendable {
    package var url: String
    package var systemPrompt: String
}

// Every message board, and what makes them work: which sessions know about which board,
// the tools their agents call, and the clock that takes a message down when its time is up.
@MainActor
@Observable
package final class MessageBoardStore {
    // What the store asks of the swarms, kept apart so a board can be tested without them.
    package struct Hands {
        // The session that owns the swarm this one is a member of. Nil for a session
        // with a card of its own.
        package var host: @MainActor (UUID) -> UUID?
        // What a swarm member is called on a board, such as "Swarm 1, fix-2".
        package var memberName: @MainActor (UUID) -> String?

        package init(host: @escaping @MainActor (UUID) -> UUID? = { _ in nil },
                     memberName: @escaping @MainActor (UUID) -> String? = { _ in nil }) {
            self.host = host
            self.memberName = memberName
        }
    }

    // What one session knows. A session with no record has not started yet, and is told
    // about every board of its place when it does.
    package struct Knowledge: Codable, Equatable, Sendable {
        package struct Told: Codable, Equatable, Sendable {
            package var board: UUID
            package var date: Date
        }

        // The end of the session's own address on the board server, which is how a call
        // is known to come from it.
        package var token: String
        package var told: [Told] = []
        // Boards the person left unticked when the session was made.
        package var skipped: [UUID] = []
    }

    private struct Saved: Codable {
        var boards: [MessageBoard]
        var knowledge: [String: Knowledge]
        // Always true. Kept so a build that expects it can still read the file.
        var seeded: Bool
    }

    nonisolated package static let firstBoardName = "Main Board"
    // What the main board was called before, so a list saved without the main mark still finds it.
    private static let formerFirstBoardName = "This Mac"

    package private(set) var boards: [MessageBoard] = []
    package private(set) var knowledge: [UUID: Knowledge] = [:]
    package private(set) var loadError: String?
    package private(set) var saveError: String?
    @ObservationIgnored package let store: ProjectStore
    @ObservationIgnored package var hands: Hands
    @ObservationIgnored package var now: @MainActor () -> Date
    @ObservationIgnored private let url: URL?
    @ObservationIgnored private var server: SwarmBoardServer?
    // What a board's page should start with when it was opened to do one thing, such as
    // post a message. The page takes it once.
    package enum PageStart: Equatable, Sendable { case posting, renaming }
    @ObservationIgnored private var pageStart: (board: UUID, start: PageStart)?
    // What each session's agent is told at the start of its next turn: the boards it has
    // just been told about.
    @ObservationIgnored private var owedNotes: [UUID: [String]] = [:]
    @ObservationIgnored private var sweeper: Task<Void, Never>?

    package init(store: ProjectStore, hands: Hands = Hands(), url: URL? = nil, now: @escaping @MainActor () -> Date = { Date() }) {
        self.store = store
        self.hands = hands
        self.url = url
        self.now = now
        load()
        if loadError == nil {
            let kept = keepMainBoard()
            if keepOneBoardPerPlace() || kept { save() }
        }
        scheduleSweep()
    }

    // Every Mac has one thing its sessions share from the start: itself. That board is
    // always there, keeps first place and keeps the name the app gives it. Its prompt is
    // the app's until the person writes their own, so a better default reaches everyone
    // who kept it. A list saved without one gets its shared board of that name marked,
    // or a new one. True when anything changed.
    private func keepMainBoard() -> Bool {
        var changed = false
        if let index = boards.firstIndex(where: \.isMain) {
            if index != 0 {
                boards.insert(boards.remove(at: index), at: 0)
                changed = true
            }
        } else {
            let names = [Self.firstBoardName, Self.formerFirstBoardName]
            var main = boards.firstIndex { $0.isShared && names.contains($0.name) }.map { boards.remove(at: $0) }
                ?? MessageBoard(name: Self.firstBoardName, places: [], createdAt: now())
            main.isMain = true
            boards.insert(main, at: 0)
            changed = true
        }
        if boards[0].name != Self.firstBoardName {
            boards[0].name = Self.firstBoardName
            changed = true
        }
        if !boards[0].customPrompt, boards[0].prompt != MessageBoardWords.mainPrompt {
            boards[0].prompt = MessageBoardWords.mainPrompt
            changed = true
        }
        return changed
    }

    // A place uses one board at most, so its sessions never have to pick between two.
    // Boards saved before that rule keep the place on its own board first, then on the
    // oldest shared one, and the main board last. True when anything changed.
    private func keepOneBoardPerPlace() -> Bool {
        let order = boards.indices.sorted { Self.rank(boards[$0]) < Self.rank(boards[$1]) }
        var placed = Set<UUID>()
        var changed = false
        for index in order {
            let kept = boards[index].places.filter { placed.insert($0).inserted }
            if kept != boards[index].places {
                boards[index].places = kept
                changed = true
            }
        }
        return changed
    }

    private static func rank(_ board: MessageBoard) -> Int {
        board.isMain ? 2 : board.isShared ? 1 : 0
    }

    // MARK: - Reading

    package func board(_ id: UUID) -> MessageBoard? { boards.first { $0.id == id } }

    package var mainBoard: MessageBoard? { boards.first(where: \.isMain) }

    package func open(_ boardID: UUID, starting start: PageStart) {
        pageStart = (boardID, start)
        store.selectBoard(boardID)
    }

    package func takePageStart(for boardID: UUID) -> PageStart? {
        guard let start = pageStart, start.board == boardID else { return nil }
        pageStart = nil
        return start.start
    }

    // The one board a project or workspace uses.
    package func board(of placeID: UUID) -> MessageBoard? {
        boards.filter { $0.places.contains(placeID) }.min { Self.rank($0) < Self.rank($1) }
    }

    package func uses(_ placeID: UUID, _ board: MessageBoard) -> Bool {
        self.board(of: placeID)?.id == board.id
    }

    // The boards a project or workspace is on. There is never more than one.
    package func boards(on placeID: UUID) -> [MessageBoard] {
        board(of: placeID).map { [$0] } ?? []
    }

    // The board a place was added to by name, which is what an undo puts it back on.
    package func placement(of placeID: UUID) -> UUID? {
        boards.first { $0.places.contains(placeID) }?.id
    }

    package func restorePlacement(of placeID: UUID, to boardID: UUID?) {
        if let boardID, board(boardID) != nil {
            setPlace(placeID, on: true, for: boardID)
            return
        }
        for index in boards.indices { boards[index].places.removeAll { $0 == placeID } }
        save()
    }

    // The boards a new session of a project or workspace is told about: the one it is
    // on, unless that is turned off.
    package func boardsTold(in placeID: UUID) -> [MessageBoard] {
        boards(on: placeID).filter { !$0.isOff }
    }

    // How many messages ran out of time in the last day, over every board, and the first
    // board it happened on.
    package func expiredLately() -> (count: Int, board: UUID?) {
        let date = now()
        let counts = boards.map { ($0.id, $0.expiredLately(now: date)) }
        return (counts.reduce(0) { $0 + $1.1 }, counts.first { $0.1 > 0 }?.0)
    }

    package func ownBoard(of placeID: UUID) -> MessageBoard? { boards.first { $0.owner == placeID } }

    package var sharedBoards: [MessageBoard] { boards.filter(\.isShared) }

    // The boards with a message up, for the strip in the sidebar.
    package var busyBoards: [MessageBoard] { boards.filter { !$0.isQuiet } }

    // The boards a session knows about. A swarm member knows the ones its swarm's owner
    // does, where the board takes swarms.
    package func boards(knownTo sessionID: UUID) -> [MessageBoard] {
        if let host = hands.host(sessionID) {
            return boards(knownTo: host).filter(\.includesSwarms)
        }
        guard let session = store.session(sessionID) else { return [] }
        if let record = knowledge[sessionID] {
            let told = Set(record.told.map(\.board))
            return boards.filter { told.contains($0.id) }
        }
        return Self.hasRun(session) ? [] : boardsTold(in: session.containerID)
    }

    // When the session heard about its boards: the first of them.
    package func toldAt(_ sessionID: UUID) -> Date? {
        knowledge[hands.host(sessionID) ?? sessionID]?.told.map(\.date).min()
    }

    // Sessions of a place that started before one of its boards was turned on.
    package func untold(in placeID: UUID) -> [ChatSession] {
        let here = boardsTold(in: placeID)
        guard !here.isEmpty else { return [] }
        return store.userSessions.filter { session in
            guard session.containerID == placeID, hands.host(session.id) == nil else { return false }
            guard let record = knowledge[session.id] else { return Self.hasRun(session) }
            let settled = Set(record.told.map(\.board)).union(record.skipped)
            return here.contains { !settled.contains($0.id) }
        }
    }

    // The messages a session has up, with the board each is on.
    package func messages(of sessionID: UUID) -> [(board: MessageBoard, message: MessageBoard.Message)] {
        boards.flatMap { board in board.messages(of: sessionID).map { (board, $0) } }
    }

    // How many of a place's sessions there are, and how many messages they have on a
    // board, for the board's own list of places.
    package func counts(of placeID: UUID, on board: MessageBoard) -> (sessions: Int, messages: Int) {
        let ids = Set(store.userSessions.filter { $0.containerID == placeID }.map(\.id))
        let messages = board.messages.count { $0.by.placeID == placeID || $0.sessionID.map(ids.contains) == true }
        return (ids.count, messages)
    }

    package func name(of placeID: UUID) -> String? {
        store.workspace(placeID)?.name ?? store.project(placeID)?.name
    }

    package func ownerName(of board: MessageBoard) -> String? { board.owner.flatMap(name(of:)) }

    // A session as it is named on a board.
    package func actor(for sessionID: UUID) -> MessageBoard.Actor {
        let session = store.session(sessionID)
        let host = hands.host(sessionID).flatMap(store.session)
        let name = hands.memberName(sessionID) ?? session?.title ?? "A session"
        return MessageBoard.Actor(sessionID: sessionID, name: name, placeID: (host ?? session)?.containerID)
    }

    private static func hasRun(_ session: ChatSession) -> Bool {
        AgentKind.allCases.contains { session.agentSessionID(for: $0)?.isEmpty == false }
    }

    // MARK: - Making and changing boards

    @discardableResult
    package func createShared(name: String, places: [UUID], prompt: String? = nil) -> MessageBoard {
        let places = places.uniqued()
        for index in boards.indices { boards[index].places.removeAll(where: places.contains) }
        let board = MessageBoard(name: String(name.trimmed.prefix(MessageBoard.nameLimit)), places: places,
                                 prompt: prompt, createdAt: now())
        boards.append(board)
        save()
        return board
    }

    // Turns on the board a project or workspace keeps for itself, making it the first time.
    @discardableResult
    package func turnOnOwnBoard(for placeID: UUID) -> MessageBoard? {
        guard let placeName = name(of: placeID) else { return nil }
        if let own = ownBoard(of: placeID) {
            setPlace(placeID, on: true, for: own.id)
            return board(own.id)
        }
        for index in boards.indices { boards[index].places.removeAll { $0 == placeID } }
        let board = MessageBoard(name: placeName, owner: placeID, places: [placeID],
                                 prompt: MessageBoardWords.ownPrompt(for: placeName), createdAt: now())
        boards.append(board)
        save()
        return board
    }

    // Tells new sessions of a place about a board, or stops telling them. A place uses one
    // board, so joining one takes it off the board it was on. Sessions that already know
    // keep knowing: what an agent was told cannot be taken back.
    package func setPlace(_ placeID: UUID, on: Bool, for boardID: UUID) {
        guard board(boardID) != nil else { return }
        if on {
            for index in boards.indices where boards[index].id != boardID {
                boards[index].places.removeAll { $0 == placeID }
            }
        }
        update(boardID) { board in
            if on {
                if !board.places.contains(placeID) { board.places.append(placeID) }
                // A board made for one place is shared from the moment a second joins.
                if let owner = board.owner, placeID != owner { board.owner = nil }
            } else {
                board.places.removeAll { $0 == placeID }
            }
        }
        save()
    }

    // The main board keeps the name the app gives it.
    package func rename(_ boardID: UUID, to name: String) {
        guard !name.isBlank, board(boardID)?.isMain == false else { return }
        update(boardID) { $0.name = String(name.trimmed.prefix(MessageBoard.nameLimit)) }
        save()
    }

    package func setPrompt(_ prompt: String, for boardID: UUID) {
        guard !prompt.isBlank, let board = board(boardID) else { return }
        let text = String(prompt.trimmed.prefix(MessageBoard.promptLimit))
        let original = defaultPrompt(of: board)
        update(boardID) {
            $0.prompt = text
            $0.customPrompt = text != original
        }
        save()
    }

    package func resetPrompt(of boardID: UUID) {
        guard let board = board(boardID) else { return }
        let original = defaultPrompt(of: board)
        update(boardID) {
            $0.prompt = original
            $0.customPrompt = false
        }
        save()
    }

    // The prompt the app writes for a board, which a reset goes back to.
    package func defaultPrompt(of board: MessageBoard) -> String {
        if board.isMain { return MessageBoardWords.mainPrompt }
        return ownerName(of: board).map(MessageBoardWords.ownPrompt(for:))
            ?? MessageBoardWords.defaultPrompt(for: board.name)
    }

    package func setIncludesSwarms(_ on: Bool, for boardID: UUID) {
        update(boardID) { $0.includesSwarms = on }
        save()
    }

    // Forgets the messages that have come down. What is up stays.
    package func clearRecord(of boardID: UUID) {
        update(boardID) { $0.gone.removeAll() }
        save()
    }

    // The main board is turned off instead of deleted, so this leaves it alone.
    package func delete(_ boardID: UUID) {
        guard let board = board(boardID), !board.isMain else { return }
        boards.removeAll { $0.id == boardID }
        for sessionID in knowledge.keys {
            knowledge[sessionID]?.told.removeAll { $0.board == boardID }
            knowledge[sessionID]?.skipped.removeAll { $0 == boardID }
        }
        save()
    }

    // Stops telling new sessions about the main board, or starts again. Nothing comes
    // down, and what an agent was told cannot be taken back.
    package func setOff(_ off: Bool, for boardID: UUID) {
        guard board(boardID)?.isMain == true else { return }
        update(boardID) { $0.isOff = off }
        save()
    }

    // A new project, task or workspace starts on the main board, so its sessions share
    // the Mac with the others from the first one. The person can move it or take it off.
    package func added(_ placeID: UUID) {
        guard let main = mainBoard, board(of: placeID) == nil else { return }
        setPlace(placeID, on: true, for: main.id)
    }

    // Puts back a board the person has just deleted.
    package func restore(_ board: MessageBoard) {
        guard self.board(board.id) == nil else { return }
        for index in boards.indices { boards[index].places.removeAll(where: board.places.contains) }
        boards.append(board)
        save()
        scheduleSweep()
    }

    // MARK: - The person's own messages

    // Posts a message from the person. With no minutes it stays up until they remove it.
    @discardableResult
    package func post(_ text: String, minutes: Int?, on boardID: UUID) -> Result<MessageBoard.Message, MessageBoard.Failure> {
        var result: Result<MessageBoard.Message, MessageBoard.Failure> = .failure(.init("That board is no longer in the app."))
        update(boardID) { result = $0.post(text, by: .person, minutes: minutes, now: now()) }
        save()
        scheduleSweep()
        return result
    }

    // The person removes any message, their own or a session's.
    @discardableResult
    package func remove(_ number: Int, on boardID: UUID) -> MessageBoard.Gone? {
        var gone: MessageBoard.Gone?
        update(boardID) { gone = try? $0.remove(number, by: .person, now: now()).get() }
        save()
        return gone
    }

    package func restore(_ gone: MessageBoard.Gone, on boardID: UUID) {
        update(boardID) { $0.restore(gone) }
        save()
        scheduleSweep()
    }

    // MARK: - Expiry

    // Takes down every message whose time is up.
    package func sweep() {
        let date = now()
        var changed = false
        for index in boards.indices where boards[index].sweep(now: date) { changed = true }
        if changed { save() }
        scheduleSweep()
    }

    // Waits for the next message to run out of time, so it comes down without anybody
    // having to look at the board.
    private func scheduleSweep() {
        sweeper?.cancel()
        guard let next = boards.compactMap(\.nextExpiry).min() else { return }
        // Never less than a second, so a clock that disagrees with the wait cannot spin.
        let wait = max(1, next.timeIntervalSince(now()))
        sweeper = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled else { return }
            self?.sweep()
        }
    }

    // MARK: - Who knows what

    // The New session sheet's choice: the boards the session will know, and the ones the
    // person left out.
    package func sessionCreated(_ sessionID: UUID, knowing known: [UUID], skipping skipped: [UUID]) {
        let date = now()
        var record = knowledge[sessionID] ?? Knowledge(token: Self.token())
        record.told = known.map { Knowledge.Told(board: $0, date: date) }
        record.skipped = skipped
        knowledge[sessionID] = record
        save()
    }

    // Tells sessions that started before a board was turned on. An agent's tools are
    // fixed when its process starts, so the prompt reaches each one with its next turn.
    package func tellNow(_ sessionIDs: [UUID]) {
        let date = now()
        for sessionID in sessionIDs {
            guard let session = store.session(sessionID) else { continue }
            var record = knowledge[sessionID] ?? Knowledge(token: Self.token())
            let settled = Set(record.told.map(\.board))
            let fresh = boardsTold(in: session.containerID).filter { !settled.contains($0.id) }
            guard !fresh.isEmpty else { continue }
            record.told += fresh.map { Knowledge.Told(board: $0.id, date: date) }
            record.skipped.removeAll { id in fresh.contains { $0.id == id } }
            knowledge[sessionID] = record
            owe(sessionID, MessageBoardInstructions.toldLate(fresh))
        }
        save()
    }

    // What the runner adds to a session's launch. Nil for a session that knows no board,
    // which then launches exactly as it would without boards.
    package func launch(for sessionID: UUID) -> MessageBoardLaunch? {
        forgetDeletedSessions()
        let owner = hands.host(sessionID)
        if owner == nil, knowledge[sessionID] == nil, let session = store.session(sessionID), !Self.hasRun(session) {
            let date = now()
            knowledge[sessionID] = Knowledge(token: Self.token(), told: boardsTold(in: session.containerID).map {
                Knowledge.Told(board: $0.id, date: date)
            })
            save()
        }
        let known = boards(knownTo: sessionID)
        guard !known.isEmpty else { return nil }
        if knowledge[sessionID] == nil {
            // A swarm member has no boards of its own, but it still needs an address.
            knowledge[sessionID] = Knowledge(token: Self.token())
            save()
        }
        guard let token = knowledge[sessionID]?.token, let url = try? boardServer().url(for: token) else { return nil }
        return MessageBoardLaunch(url: url, systemPrompt: MessageBoardInstructions.systemPrompt(for: known, inSwarm: owner != nil))
    }

    // Hands over, once, what a session's next turn should be told first.
    package func takeNote(for sessionID: UUID) -> String? {
        guard let notes = owedNotes.removeValue(forKey: sessionID), !notes.isEmpty else { return nil }
        return notes.joined(separator: "\n\n")
    }

    private func owe(_ sessionID: UUID, _ note: String) {
        owedNotes[sessionID, default: []].append(note)
    }

    // MARK: - The agents' tools

    // Answers one JSON-RPC request from a session's agent. Nil for a notification.
    package func answer(token: String, request: SwarmJSON) async -> SwarmJSON? {
        let message = request.value
        guard let id = message["id"] else { return nil }
        let method = message["method"] as? String ?? ""
        guard let sessionID = knowledge.first(where: { $0.value.token == token })?.key,
              store.session(sessionID) != nil else {
            return SwarmJSON(SwarmBoardServer.error(id: id, code: -32001, message: "This board address is no longer in use."))
        }
        let params = message["params"] as? [String: Any] ?? [:]
        switch method {
        case "initialize":
            let version = params["protocolVersion"] as? String ?? SwarmBoardServer.protocolVersion
            return SwarmJSON(SwarmBoardServer.result(id: id, [
                "protocolVersion": version,
                "capabilities": ["tools": [String: Any]()],
                "serverInfo": ["name": MessageBoardTools.serverName, "version": "1"],
                "instructions": MessageBoardInstructions.systemPrompt(for: boards(knownTo: sessionID),
                                                                        inSwarm: hands.host(sessionID) != nil),
            ]))
        case "ping":
            return SwarmJSON(SwarmBoardServer.result(id: id, [:]))
        case "tools/list":
            return SwarmJSON(SwarmBoardServer.result(id: id, ["tools": MessageBoardTools.definitions]))
        case "tools/call":
            let name = params["name"] as? String ?? ""
            let arguments = params["arguments"] as? [String: Any] ?? [:]
            let outcome = call(name, arguments: arguments, from: sessionID)
            let text: String
            let isError: Bool
            switch outcome {
            case .success(let said): (text, isError) = (said, false)
            case .failure(let failure): (text, isError) = (failure.message, true)
            }
            return SwarmJSON(SwarmBoardServer.result(id: id, [
                "content": [["type": "text", "text": text]], "isError": isError,
            ]))
        default:
            return SwarmJSON(SwarmBoardServer.error(id: id, code: -32601, message: "The boards do not handle \(method)."))
        }
    }

    package func call(_ tool: String, arguments input: [String: Any], from sessionID: UUID) -> Result<String, MessageBoard.Failure> {
        forgetDeletedSessions()
        sweep()
        guard let action = MessageBoardToolCall.Action(rawValue: tool) else {
            return .failure(.init("The boards have no tool called \(tool)."))
        }
        let known = boards(knownTo: sessionID)
        guard !known.isEmpty else { return .failure(.init("You are not on any board.")) }
        let named = (input["board"] as? String)?.trimmed
        if action == .read, named?.isEmpty != false {
            return .success(known.map { MessageBoardInstructions.report(of: $0, for: sessionID, now: now()) }
                .joined(separator: "\n\n"))
        }
        guard let board = Self.pick(named, from: known) else {
            let names = MessageBoardWords.list(known.map(\.name))
            return .failure(.init(named?.isEmpty == false
                ? "You do not know a board called \"\(named ?? "")\". Your boards: \(names)."
                : "Say which board with the board argument. Your boards: \(names)."))
        }
        let me = actor(for: sessionID)
        let gone = MessageBoard.Failure("That board is gone.")
        switch action {
        case .read:
            return .success(MessageBoardInstructions.report(of: board, for: sessionID, now: now()))
        case .post:
            let minutes = Self.whole(input["minutes"])
            var result: Result<MessageBoard.Message, MessageBoard.Failure> = .failure(gone)
            let number = Self.whole(input["number"])
            update(board.id) {
                result = if let number {
                    $0.update(number, by: me, text: input["text"] as? String, minutes: minutes, now: now())
                } else {
                    $0.post(input["text"] as? String ?? "", by: me, minutes: minutes, now: now())
                }
            }
            save()
            scheduleSweep()
            guard let current = self.board(board.id) else { return .failure(gone) }
            return result.map { message in
                number == nil
                    ? MessageBoardInstructions.posted(message, asked: minutes, on: current, for: sessionID, now: now())
                    : MessageBoardInstructions.updated(message, asked: minutes, now: now())
            }
        case .remove:
            let mine = board.messages(of: sessionID)
            guard let number = Self.whole(input["number"]) ?? (mine.count == 1 ? mine[0].number : nil) else {
                return mine.isEmpty
                    ? .success("You have no message on \(board.name), so nothing changed.")
                    : .failure(.init("Say which message to remove by its number. Yours on \(board.name): "
                        + MessageBoardWords.list(mine.map { "#\($0.number)" }) + "."))
            }
            var result: Result<MessageBoard.Gone, MessageBoard.Failure> = .failure(gone)
            update(board.id) { result = $0.remove(number, by: me, now: now()) }
            save()
            return result.map { MessageBoardInstructions.removed($0, from: board.name) }
        }
    }

    // A whole number an agent sent, which may arrive as a number or as text.
    private static func whole(_ value: Any?) -> Int? {
        if let number = value as? Int { return number }
        if let number = value as? Double { return Int(number.rounded(.up)) }
        return (value as? String).flatMap { Int($0.trimmingCharacters(in: CharacterSet(charactersIn: "# "))) }
    }

    // The board a call means: the one it names, or the only one the session knows.
    private static func pick(_ named: String?, from known: [MessageBoard]) -> MessageBoard? {
        guard let named, !named.isEmpty else { return known.count == 1 ? known[0] : nil }
        return known.first { $0.name.caseInsensitiveCompare(named) == .orderedSame }
    }

    // MARK: - Keeping

    // A session can be deleted without the boards hearing of it. Its messages come down,
    // so nobody waits on a session that will never remove them.
    private func forgetDeletedSessions() {
        var changed = false
        for sessionID in knowledge.keys where store.session(sessionID) == nil {
            knowledge[sessionID] = nil
            owedNotes[sessionID] = nil
            changed = true
        }
        let date = now()
        for index in boards.indices {
            let gone = Set(boards[index].messages.compactMap(\.sessionID)).filter { store.session($0) == nil }
            for sessionID in gone where boards[index].forget(sessionID, now: date) { changed = true }
        }
        if changed { save() }
    }

    // A project, workspace or session has left the app.
    package func removed(_ owner: RemovedOwner) {
        switch owner {
        case .project(let id), .workspace(let id):
            for board in boards where board.places.contains(id) || board.owner == id {
                if board.owner == id {
                    delete(board.id)
                } else {
                    update(board.id) { $0.places.removeAll { $0 == id } }
                }
            }
            save()
        case .session:
            forgetDeletedSessions()
        }
    }

    private func update(_ boardID: UUID, _ change: (inout MessageBoard) -> Void) {
        guard let index = boards.firstIndex(where: { $0.id == boardID }) else { return }
        change(&boards[index])
    }

    private func boardServer() throws -> SwarmBoardServer {
        if let server { return server }
        let made = SwarmBoardServer(pathPrefix: MessageBoardTools.pathPrefix) { [weak self] token, request in
            await self?.answer(token: token, request: request)
        }
        try made.start()
        server = made
        return made
    }

    package func stopServer() {
        server?.stop()
        server = nil
    }

    private static func token() -> String {
        (UUID().uuidString + UUID().uuidString).replacingOccurrences(of: "-", with: "").lowercased()
    }

    private func load() {
        guard let url else { return }
        do {
            guard let saved = try PersistentFile.loadJSON(Saved.self, from: url) else { return }
            boards = saved.boards
            knowledge = Dictionary(uniqueKeysWithValues: saved.knowledge.compactMap { key, value in
                UUID(uuidString: key).map { ($0, value) }
            })
            let date = now()
            for index in boards.indices {
                // Messages that ran out of time while the app was closed come down now.
                _ = boards[index].sweep(now: date)
                boards[index].prune(now: date)
            }
        } catch is DecodingError {
            loadError = "The boards file at \(url.path) could not be parsed. Fix or remove it before using a board."
        } catch {
            loadError = PersistentFile.loadMessage(for: url, error: error)
        }
    }

    // Boards that could not be read are never written over, since the file may still hold
    // boards that a fix would bring back.
    private func save() {
        guard let url else { return }
        guard loadError == nil else {
            saveError = "Board changes were not saved because the existing boards file could not be loaded."
            return
        }
        do {
            let saved = Saved(boards: boards,
                              knowledge: Dictionary(uniqueKeysWithValues: knowledge.map { ($0.key.uuidString, $0.value) }),
                              seeded: true)
            try PersistentFile.saveJSON(saved, to: url)
            saveError = nil
        } catch {
            saveError = PersistentFile.saveMessage(for: url, error: error)
        }
    }
}
