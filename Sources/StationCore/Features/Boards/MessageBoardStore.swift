import Foundation
import Observation

// What a session's launch is handed on top of its own settings when it knows about any
// board: the address of the board tools, and the words that say how boards work.
package struct MessageBoardLaunch: Equatable, Sendable {
    package var url: String
    package var systemPrompt: String
}

// Where a session stands on a board, for its card, its row and its page.
package enum MessageBoardStanding: Equatable, Sendable {
    case using(board: MessageBoard, job: MessageBoard.Job)
    case waiting(board: MessageBoard, place: Int, waiter: MessageBoard.Waiter)

    package var board: MessageBoard {
        switch self {
        case .using(let board, _), .waiting(let board, _, _): board
        }
    }

    package var isWaiting: Bool {
        if case .waiting = self { return true }
        return false
    }

    package var line: String {
        switch self {
        case .using(let board, _): MessageBoardWords.usingLine(board: board.name)
        case .waiting(let board, let place, _): MessageBoardWords.waitingLine(board: board.name, place: place)
        }
    }
}

// Every message board, and what makes them work: which sessions know about which board,
// the tools their agents call, and the wake that starts a waiting session's turn when a
// spot comes free.
//
// A session that waits has no turn running and costs nothing. It asks for a spot, is told
// its place, and ends its turn. When its place comes up the app starts its next turn.
@MainActor
@Observable
package final class MessageBoardStore {
    // What the store asks of the runner and the swarms, kept apart so a board can be
    // tested without running agents.
    package struct Hands {
        package var isBusy: @MainActor (UUID) -> Bool
        // Starts a turn in the session with this prompt. False when it could not take it.
        package var deliver: @MainActor (UUID, String) -> Bool
        // The session that owns the swarm this one is a member of. Nil for a session
        // with a card of its own.
        package var host: @MainActor (UUID) -> UUID? = { _ in nil }
        // What a swarm member is called on a board, such as "Swarm 1, fix-2".
        package var memberName: @MainActor (UUID) -> String? = { _ in nil }

        package init(isBusy: @escaping @MainActor (UUID) -> Bool,
                     deliver: @escaping @MainActor (UUID, String) -> Bool,
                     host: @escaping @MainActor (UUID) -> UUID? = { _ in nil },
                     memberName: @escaping @MainActor (UUID) -> String? = { _ in nil }) {
            self.isBusy = isBusy
            self.deliver = deliver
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
        var seeded: Bool
    }

    package static let firstBoardName = "This Mac"

    package private(set) var boards: [MessageBoard] = []
    package private(set) var knowledge: [UUID: Knowledge] = [:]
    package private(set) var loadError: String?
    package private(set) var saveError: String?
    // Goes up each time the queue of a board moves on, with whether the person caused it.
    // The page plays the hand-over from this.
    package private(set) var moves: [UUID: Move] = [:]

    package struct Move: Equatable, Sendable {
        package var count: Int
        package var byPerson: Bool
        package var started: [UUID]
    }

    @ObservationIgnored package let store: ProjectStore
    @ObservationIgnored package var hands: Hands
    @ObservationIgnored package var now: @MainActor () -> Date
    @ObservationIgnored private let url: URL?
    @ObservationIgnored private var server: SwarmBoardServer?
    @ObservationIgnored private var seeded = false
    // What each session's agent is told at the start of its next turn: boards it has just
    // been told about, or a spot the person took away.
    @ObservationIgnored private var owedNotes: [UUID: [String]] = [:]

    package init(store: ProjectStore, hands: Hands, url: URL? = nil, now: @escaping @MainActor () -> Date = { Date() }) {
        self.store = store
        self.hands = hands
        self.url = url
        self.now = now
        load()
        if !seeded, loadError == nil {
            // Every Mac has one thing its sessions share from the start: itself.
            boards.append(MessageBoard(name: Self.firstBoardName, places: [], createdAt: now()))
            seeded = true
            save()
        }
    }

    // MARK: - Reading

    package func board(_ id: UUID) -> MessageBoard? { boards.first { $0.id == id } }

    // The boards new sessions of a project or workspace are told about, its own first.
    package func boards(on placeID: UUID) -> [MessageBoard] {
        boards.filter { $0.places.contains(placeID) }.sorted { ($0.owner == placeID ? 0 : 1) < ($1.owner == placeID ? 0 : 1) }
    }

    package func ownBoard(of placeID: UUID) -> MessageBoard? { boards.first { $0.owner == placeID } }

    package var sharedBoards: [MessageBoard] { boards.filter(\.isShared) }

    // The boards with a job running or waiting, for the strip in the sidebar.
    package var busyBoards: [MessageBoard] { boards.filter { !$0.isIdle } }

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
        return Self.hasRun(session) ? [] : boards(on: session.containerID)
    }

    // When the session heard about its boards: the first of them.
    package func toldAt(_ sessionID: UUID) -> Date? {
        knowledge[hands.host(sessionID) ?? sessionID]?.told.map(\.date).min()
    }

    // Sessions of a place that started before one of its boards was turned on.
    package func untold(in placeID: UUID) -> [ChatSession] {
        let here = boards(on: placeID)
        guard !here.isEmpty else { return [] }
        return store.userSessions.filter { session in
            guard session.containerID == placeID, hands.host(session.id) == nil else { return false }
            guard let record = knowledge[session.id] else { return Self.hasRun(session) }
            let settled = Set(record.told.map(\.board)).union(record.skipped)
            return here.contains { !settled.contains($0.id) }
        }
    }

    package func standing(of sessionID: UUID) -> MessageBoardStanding? {
        for board in boards {
            if let job = board.job(of: sessionID) { return .using(board: board, job: job) }
        }
        for board in boards {
            if let index = board.waiting.firstIndex(where: { $0.sessionID == sessionID }) {
                return .waiting(board: board, place: index + 1, waiter: board.waiting[index])
            }
        }
        return nil
    }

    // How many of a place's sessions are on a board, for the board's own list of places.
    package func counts(of placeID: UUID, on board: MessageBoard) -> (sessions: Int, running: Int, waiting: Int) {
        let ids = Set(store.userSessions.filter { $0.containerID == placeID }.map(\.id))
        func here(_ actor: MessageBoard.Actor) -> Bool {
            actor.placeID == placeID || actor.sessionID.map(ids.contains) == true
        }
        return (ids.count, board.running.count { here($0.by) }, board.waiting.count { here($0.by) })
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
    package func createShared(name: String, places: [UUID], prompt: String? = nil, jobsAtOnce: Int = 1) -> MessageBoard {
        let board = MessageBoard(name: String(name.trimmed.prefix(MessageBoard.nameLimit)), places: places.uniqued(),
                                 prompt: prompt, jobsAtOnce: jobsAtOnce, createdAt: now())
        boards.append(board)
        save()
        return board
    }

    // Turns on the board a project or workspace keeps for itself, making it the first time.
    @discardableResult
    package func turnOnOwnBoard(for placeID: UUID) -> MessageBoard? {
        guard let placeName = name(of: placeID) else { return nil }
        if let index = boards.firstIndex(where: { $0.owner == placeID }) {
            if !boards[index].places.contains(placeID) { boards[index].places.append(placeID) }
            save()
            return boards[index]
        }
        let board = MessageBoard(name: placeName, owner: placeID, places: [placeID],
                                 prompt: MessageBoardWords.ownPrompt(for: placeName), createdAt: now())
        boards.append(board)
        save()
        return board
    }

    // Tells new sessions of a place about a board, or stops telling them. Sessions that
    // already know keep knowing: what an agent was told cannot be taken back.
    package func setPlace(_ placeID: UUID, on: Bool, for boardID: UUID) {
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

    package func rename(_ boardID: UUID, to name: String) {
        guard !name.isBlank else { return }
        update(boardID) { $0.name = String(name.trimmed.prefix(MessageBoard.nameLimit)) }
        save()
    }

    package func setPrompt(_ prompt: String, for boardID: UUID) {
        guard !prompt.isBlank else { return }
        update(boardID) { $0.prompt = String(prompt.trimmed.prefix(MessageBoard.promptLimit)) }
        save()
    }

    package func setJobsAtOnce(_ count: Int, for boardID: UUID) {
        let count = min(max(count, MessageBoard.jobsRange.lowerBound), MessageBoard.jobsRange.upperBound)
        update(boardID) { $0.jobsAtOnce = count }
        // More room is room the head of the queue can take at once.
        moveOn(boardID, byPerson: true)
        save()
    }

    package func setWarnAfter(minutes: Int, for boardID: UUID) {
        let minutes = min(max(minutes, MessageBoard.warnRange.lowerBound), MessageBoard.warnRange.upperBound)
        update(boardID) { $0.warnAfterMinutes = minutes }
        save()
    }

    package func setFreesWhenAgentStops(_ on: Bool, for boardID: UUID) {
        update(boardID) { $0.freesWhenAgentStops = on }
        save()
    }

    package func setIncludesSwarms(_ on: Bool, for boardID: UUID) {
        update(boardID) { $0.includesSwarms = on }
        save()
    }

    package func clearActivity(of boardID: UUID) {
        update(boardID) { $0.events.removeAll() }
        save()
    }

    // Deletes a board. Whoever waited on it is told at its next turn that the wait is off.
    package func delete(_ boardID: UUID) {
        guard let board = board(boardID) else { return }
        for waiter in board.waiting {
            guard let sessionID = waiter.sessionID else { continue }
            owe(sessionID, MessageBoardInstructions.boardDeleted(board.name))
        }
        boards.removeAll { $0.id == boardID }
        for sessionID in knowledge.keys {
            knowledge[sessionID]?.told.removeAll { $0.board == boardID }
            knowledge[sessionID]?.skipped.removeAll { $0 == boardID }
        }
        moves[boardID] = nil
        save()
    }

    // Puts back a board the person has just deleted.
    package func restore(_ board: MessageBoard) {
        guard self.board(board.id) == nil else { return }
        boards.append(board)
        save()
    }

    // MARK: - The person's hand on the queue

    package func setPaused(_ paused: Bool, for boardID: UUID) {
        update(boardID) { $0.setPaused(paused, now: now()) }
        if !paused { moveOn(boardID, byPerson: true) }
        save()
    }

    // Lets the next session start. The job that held the spot keeps running, so the two
    // overlap until it is done.
    package func freeNow(_ jobID: UUID, on boardID: UUID) {
        var freed = false
        update(boardID) { freed = $0.free(jobID, now: now()) != nil }
        guard freed else { return }
        let started = moveOn(boardID, byPerson: true)
        if !started.isEmpty { update(boardID) { $0.overlaps.append(now()) } }
        save()
    }

    package func startNow(_ sessionID: UUID, on boardID: UUID) {
        var job: MessageBoard.Job?
        update(boardID) { job = $0.startNow(sessionID, now: now()) }
        guard let job else { return }
        bump(boardID, byPerson: true, started: [job])
        wake(job, on: boardID)
        save()
    }

    package func moveToFront(_ sessionID: UUID, on boardID: UUID) {
        update(boardID) { _ = $0.moveToFront(sessionID, now: now()) }
        save()
    }

    // The person takes a session out of the queue. Its agent ended its turn expecting to
    // be woken, so it is told at its next turn that it no longer waits.
    package func stopWaiting(_ sessionID: UUID, on boardID: UUID) {
        guard let board = board(boardID), board.place(of: sessionID) != nil else { return }
        update(boardID) { _ = $0.leave(sessionID, now: now()) }
        owe(sessionID, MessageBoardInstructions.takenOut(of: board.name))
        save()
    }

    @discardableResult
    package func pin(_ text: String, on boardID: UUID) -> Result<MessageBoard.Note, MessageBoard.Failure> {
        var result: Result<MessageBoard.Note, MessageBoard.Failure> = .failure(.init("That board is no longer in the app."))
        update(boardID) { result = $0.pin(String(text.trimmed.prefix(MessageBoard.noteLimit)), by: .person, now: now()) }
        save()
        return result
    }

    @discardableResult
    package func unpin(_ number: Int, on boardID: UUID) -> MessageBoard.Note? {
        var note: MessageBoard.Note?
        update(boardID) { note = try? $0.unpin(number, by: .person, now: now()).get() }
        save()
        return note
    }

    package func restore(_ note: MessageBoard.Note, on boardID: UUID) {
        update(boardID) { $0.restore(note) }
        save()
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
            let fresh = boards(on: session.containerID).filter { !settled.contains($0.id) }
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
            knowledge[sessionID] = Knowledge(token: Self.token(), told: boards(on: session.containerID).map {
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

    // MARK: - Turns

    // A session's turn has ended. A job it left on a board is given back where the board
    // says so, since a spot held by an agent that has stopped holds everyone else up.
    // The runner reports the end before it lets the session go, so this waits a beat: a
    // session woken for its turn is still busy then and keeps its spot.
    package func turnEnded(_ sessionID: UUID) {
        guard boards.contains(where: { $0.job(of: sessionID) != nil }) else { return }
        Task { @MainActor [weak self] in
            guard let self, !hands.isBusy(sessionID) else { return }
            var freed: [UUID] = []
            for board in boards where board.job(of: sessionID) != nil {
                update(board.id) { if $0.turnEnded(for: sessionID, now: now()) != nil { freed.append(board.id) } }
            }
            for boardID in freed { moveOn(boardID, byPerson: false) }
            if !freed.isEmpty { save() }
        }
    }

    // Hands free spots to the head of the queue and wakes whoever got one.
    @discardableResult
    private func moveOn(_ boardID: UUID, byPerson: Bool) -> [MessageBoard.Job] {
        var started: [MessageBoard.Job] = []
        update(boardID) { started = $0.advance(now: now()) }
        bump(boardID, byPerson: byPerson, started: started)
        for job in started { wake(job, on: boardID) }
        return started
    }

    private func bump(_ boardID: UUID, byPerson: Bool, started: [MessageBoard.Job]) {
        moves[boardID] = Move(count: (moves[boardID]?.count ?? 0) + 1, byPerson: byPerson,
                              started: started.compactMap(\.sessionID))
    }

    // Starts the turn of a session whose place has come up. One that cannot take it has
    // left the app, so its spot goes to the next.
    private func wake(_ job: MessageBoard.Job, on boardID: UUID) {
        guard let board = board(boardID), let sessionID = job.sessionID else { return }
        guard store.session(sessionID) != nil else {
            update(boardID) { _ = $0.forget(sessionID, now: now()) }
            moveOn(boardID, byPerson: false)
            return
        }
        // The prompt itself goes to the agent unseen, so the transcript says what woke it.
        store.append(ChatMessage(role: .system, text: MessageBoardInstructions.turnLine(board.name)), to: sessionID)
        let note = takeNote(for: sessionID)
        let prompt = [note, MessageBoardInstructions.wake(job, on: board)].compactMap { $0 }.joined(separator: "\n\n")
        guard hands.deliver(sessionID, prompt) else {
            update(boardID) { _ = $0.forget(sessionID, now: now()) }
            moveOn(boardID, byPerson: false)
            return
        }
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
        guard let action = MessageBoardToolCall.Action(rawValue: tool) else {
            return .failure(.init("The boards have no tool called \(tool)."))
        }
        let known = boards(knownTo: sessionID)
        guard !known.isEmpty else { return .failure(.init("You are not on any board.")) }
        let named = (input["board"] as? String)?.trimmed
        if action == .check, named?.isEmpty != false {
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
        switch action {
        case .check:
            return .success(MessageBoardInstructions.report(of: board, for: sessionID, now: now()))
        case .join:
            guard let command = (input["command"] as? String)?.trimmed, !command.isEmpty else {
                return .failure(.init("Say in command what you are about to run."))
            }
            var joined: MessageBoard.Joined = .waiting(place: 0)
            update(board.id) { joined = $0.join(me, command: command, now: now()) }
            save()
            guard let current = self.board(board.id) else { return .failure(.init("That board is gone.")) }
            return .success(MessageBoardInstructions.joined(joined, on: current, now: now()))
        case .leave:
            var left: MessageBoard.Left = .notOnBoard
            update(board.id) {
                left = $0.leave(sessionID, said: input["result"] as? String, failed: input["failed"] as? Bool ?? false, now: now())
            }
            if case .finished = left { moveOn(board.id, byPerson: false) }
            save()
            return .success(MessageBoardInstructions.left(left, board: board.name))
        case .note:
            var result: Result<MessageBoard.Note, MessageBoard.Failure> = .failure(.init("That board is gone."))
            update(board.id) { result = $0.pin(input["text"] as? String ?? "", by: me, now: now()) }
            save()
            return result.map { "Pinned note #\($0.number) on \(board.name). Sessions see it the next time they check the board." }
        case .unpin:
            guard let number = (input["number"] as? Int)
                ?? (input["number"] as? String).flatMap({ Int($0.trimmingCharacters(in: CharacterSet(charactersIn: "# "))) }) else {
                return .failure(.init("Say which note to unpin by its number."))
            }
            var result: Result<MessageBoard.Note, MessageBoard.Failure> = .failure(.init("That board is gone."))
            update(board.id) { result = $0.unpin(number, by: me, now: now()) }
            save()
            return result.map { "Unpinned note #\($0.number)." }
        }
    }

    // The board a call means: the one it names, or the only one the session knows.
    private static func pick(_ named: String?, from known: [MessageBoard]) -> MessageBoard? {
        guard let named, !named.isEmpty else { return known.count == 1 ? known[0] : nil }
        return known.first { $0.name.caseInsensitiveCompare(named) == .orderedSame }
    }

    // MARK: - Keeping

    // A session can be deleted without the boards hearing of it. It is taken off every
    // queue, so nobody waits behind a session that will never give its spot back.
    private func forgetDeletedSessions() {
        var changed = false
        for sessionID in knowledge.keys where store.session(sessionID) == nil {
            knowledge[sessionID] = nil
            owedNotes[sessionID] = nil
            changed = true
        }
        for board in boards {
            let gone = (board.running.compactMap(\.sessionID) + board.waiting.compactMap(\.sessionID))
                .filter { store.session($0) == nil }
            guard !gone.isEmpty else { continue }
            update(board.id) { board in gone.forEach { _ = board.forget($0, now: now()) } }
            moveOn(board.id, byPerson: false)
            changed = true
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
            seeded = saved.seeded
            let date = now()
            for index in boards.indices { boards[index].prune(now: date) }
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
                              seeded: seeded)
            try PersistentFile.saveJSON(saved, to: url)
            saveError = nil
        } catch {
            saveError = PersistentFile.saveMessage(for: url, error: error)
        }
    }
}
