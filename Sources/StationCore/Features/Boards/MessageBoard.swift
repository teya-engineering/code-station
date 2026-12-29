import Foundation

// A message board is made for one thing sessions have to share: this Mac, a staging
// database, a simulator. It holds messages, and every message an agent posts has a time
// after which it comes down by itself.
//
// A session about to run something heavy reads the board, posts what it is doing and for
// how long, and removes the message when it is done. A session that forgets, or whose
// process dies, holds nobody up for longer than the time it asked for. The board stops
// nothing: only the agents know which of their commands are heavy.
package struct MessageBoard: Identifiable, Codable, Equatable, Sendable {
    // How long an agent's message may stay up, in minutes.
    package static let minutesRange = 1...120
    package static let nameLimit = 40
    package static let messageLimit = 280
    package static let promptLimit = 400
    package static let goneLimit = 400
    // The stretch the page looks back over, and so how long messages that came down are
    // kept. It rolls with the clock, so the page never empties at midnight.
    package static let goneKept: TimeInterval = 24 * 3_600

    // Who did something on a board: the person, or a session. A session's name and place
    // are kept with it, so a line still reads after the session has been deleted.
    package struct Actor: Codable, Equatable, Sendable {
        package var sessionID: UUID?
        package var name: String
        package var placeID: UUID?

        package static let person = Actor(sessionID: nil, name: "You", placeID: nil)

        package var isPerson: Bool { sessionID == nil }

        package init(sessionID: UUID?, name: String, placeID: UUID?) {
            self.sessionID = sessionID
            self.name = name
            self.placeID = placeID
        }
    }

    package struct Message: Identifiable, Codable, Equatable, Sendable {
        package var number: Int
        package var by: Actor
        package var text: String
        package var postedAt: Date
        // Nil for a message the person wants up until they remove it.
        package var expiresAt: Date?

        package var id: Int { number }
        package var sessionID: UUID? { by.sessionID }

        package func isExpired(now: Date) -> Bool { expiresAt.map { $0 <= now } ?? false }

        package func timeLeft(now: Date) -> TimeInterval? {
            expiresAt.map { max(0, $0.timeIntervalSince(now)) }
        }

        // How much of its time is left, from one down to nothing.
        package func shareLeft(now: Date) -> Double? {
            guard let expiresAt else { return nil }
            let whole = expiresAt.timeIntervalSince(postedAt)
            guard whole > 0 else { return 0 }
            return min(1, max(0, expiresAt.timeIntervalSince(now) / whole))
        }
    }

    // A message that is no longer on the board, and how it came down.
    package struct Gone: Identifiable, Codable, Equatable, Sendable {
        package enum End: String, Codable, Sendable {
            // Its author removed it.
            case removed
            // The person removed a session's message.
            case takenDown
            // Its time ran out with nobody having removed it.
            case expired
            // Its session was deleted.
            case sessionDeleted
        }

        package var message: Message
        package var endedAt: Date
        package var end: End

        package var id: Int { message.number }
        package var stood: TimeInterval { endedAt.timeIntervalSince(message.postedAt) }
    }

    package struct Failure: Error, Equatable, Sendable {
        package var message: String
        package init(_ message: String) { self.message = message }
    }

    package var id: UUID
    package var name: String
    // The project or workspace a board was made just for. Nil once it is shared.
    package var owner: UUID?
    // The projects and workspaces whose new sessions are told about the board.
    package var places: [UUID]
    package var prompt: String
    // The person wrote the prompt. A prompt the app wrote can be brought up to date by
    // the app, but one the person wrote is theirs to keep.
    package var customPrompt: Bool
    package var includesSwarms: Bool
    // The board the app starts with. It is always there, so it cannot be deleted.
    package var isMain: Bool
    // New sessions are not told about a board that is off. Its messages stay up until
    // they come down, and sessions that already know it keep it.
    package var isOff: Bool
    // What is on the board now, oldest first.
    package var messages: [Message]
    package var nextNumber: Int
    package var gone: [Gone]
    package var createdAt: Date

    package init(id: UUID = UUID(), name: String, owner: UUID? = nil, places: [UUID], prompt: String? = nil,
                 createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.owner = owner
        self.places = places
        self.prompt = prompt ?? MessageBoardWords.defaultPrompt(for: name)
        customPrompt = false
        includesSwarms = true
        isMain = false
        isOff = false
        messages = []
        nextNumber = 1
        gone = []
        self.createdAt = createdAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, owner, places, prompt, customPrompt, includesSwarms, isMain, isOff, messages, nextNumber, gone, createdAt
    }

    package init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        name = try values.decode(String.self, forKey: .name)
        owner = try values.decodeIfPresent(UUID.self, forKey: .owner)
        places = try values.decode([UUID].self, forKey: .places)
        includesSwarms = try values.decodeIfPresent(Bool.self, forKey: .includesSwarms) ?? true
        isMain = try values.decodeIfPresent(Bool.self, forKey: .isMain) ?? false
        customPrompt = try values.decodeIfPresent(Bool.self, forKey: .customPrompt) ?? false
        isOff = try values.decodeIfPresent(Bool.self, forKey: .isOff) ?? false
        createdAt = try values.decode(Date.self, forKey: .createdAt)
        nextNumber = try values.decodeIfPresent(Int.self, forKey: .nextNumber) ?? 1
        gone = try values.decodeIfPresent([Gone].self, forKey: .gone) ?? []
        if let saved = try values.decodeIfPresent([Message].self, forKey: .messages) {
            messages = saved
            prompt = try values.decode(String.self, forKey: .prompt)
        } else {
            // A board saved without messages was not written by this model, and its
            // prompt may name tools the board does not have. It starts from the default.
            messages = []
            prompt = owner == nil ? MessageBoardWords.defaultPrompt(for: name) : MessageBoardWords.ownPrompt(for: name)
        }
    }

    // MARK: - Reading

    package var isShared: Bool { owner == nil }
    package var isQuiet: Bool { messages.isEmpty }
    // Nothing has ever been posted on it, as far as it remembers.
    package var isUntouched: Bool { messages.isEmpty && gone.isEmpty }
    // A message has been posted on it at some time, however long ago.
    package var hasHadMessages: Bool { nextNumber > 1 }

    package var newest: Message? { messages.max { $0.postedAt < $1.postedAt } }

    // The next time a message comes down by itself.
    package var nextExpiry: Date? { messages.compactMap(\.expiresAt).min() }

    package func message(_ number: Int) -> Message? { messages.first { $0.number == number } }

    package func messages(of sessionID: UUID) -> [Message] { messages.filter { $0.sessionID == sessionID } }

    package func gone(since start: Date) -> [Gone] { gone.filter { $0.endedAt > start } }

    // What came down in the last day, newest first.
    package func goneLately(now: Date) -> [Gone] {
        gone(since: now.addingTimeInterval(-Self.goneKept)).sorted { $0.endedAt > $1.endedAt }
    }

    package func postedLately(now: Date) -> Int {
        let start = now.addingTimeInterval(-Self.goneKept)
        return messages.count { $0.postedAt >= start } + gone.count { $0.message.postedAt >= start }
    }

    // How many messages ran out of time in the last day. A high count means sessions
    // forget to remove what they post, or ask for too little time.
    package func expiredLately(now: Date) -> Int {
        let start = now.addingTimeInterval(-Self.goneKept)
        return gone.count { $0.end == .expired && $0.endedAt >= start }
    }

    // The most messages that were up at the same moment in the last day. Each message up
    // is one job running, so this shows whether sessions keep to the limit in the prompt.
    package func mostAtOnce(now: Date) -> Int {
        let start = now.addingTimeInterval(-Self.goneKept)
        var edges: [(at: Date, step: Int)] = []
        for item in gone where item.endedAt > start {
            edges += [(item.message.postedAt, 1), (item.endedAt, -1)]
        }
        for message in messages {
            edges += [(message.postedAt, 1), (now, -1)]
        }
        // A message that comes down at the moment another goes up never shared the board
        // with it, so ends are counted before starts.
        edges.sort { $0.at == $1.at ? $0.step < $1.step : $0.at < $1.at }
        var up = 0
        var most = 0
        for edge in edges {
            up += edge.step
            most = max(most, up)
        }
        return most
    }

    // MARK: - Messages

    // Puts a message up. An agent has to say how long it stays, and never gets longer
    // than the limit. The person may leave the time out.
    package mutating func post(_ text: String, by actor: Actor, minutes: Int?, now: Date) -> Result<Message, Failure> {
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return .failure(Failure("Write the message first.")) }
        switch Self.expiry(minutes, for: actor, now: now) {
        case .failure(let failure):
            return .failure(failure)
        case .success(let expiresAt):
            let message = Message(number: nextNumber, by: actor, text: String(body.prefix(Self.messageLimit)),
                                  postedAt: now, expiresAt: expiresAt)
            nextNumber += 1
            messages.append(message)
            return .success(message)
        }
    }

    // Changes a message that is still up: its words, how long it stays, or both. The new
    // time counts from now. A session changes only its own messages.
    package mutating func update(_ number: Int, by actor: Actor, text: String?, minutes: Int?,
                                 now: Date) -> Result<Message, Failure> {
        guard let index = messages.firstIndex(where: { $0.number == number }) else {
            return .failure(Failure(gone.contains { $0.message.number == number }
                ? "Message #\(number) is no longer on \(name). Post a new one."
                : "There is no message #\(number) on \(name)."))
        }
        guard actor.isPerson || messages[index].sessionID == actor.sessionID else {
            return .failure(Failure("Message #\(number) is not yours, so you cannot change it."))
        }
        if let body = text?.trimmingCharacters(in: .whitespacesAndNewlines), !body.isEmpty {
            messages[index].text = String(body.prefix(Self.messageLimit))
        }
        if let minutes {
            switch Self.expiry(minutes, for: actor, now: now) {
            case .failure(let failure): return .failure(failure)
            case .success(let expiresAt): messages[index].expiresAt = expiresAt
            }
        }
        return .success(messages[index])
    }

    // A session removes only its own messages. The person removes any.
    package mutating func remove(_ number: Int, by actor: Actor, now: Date) -> Result<Gone, Failure> {
        guard let index = messages.firstIndex(where: { $0.number == number }) else {
            return .failure(Failure(gone.contains { $0.message.number == number }
                ? "Message #\(number) had already come down, so nothing changed."
                : "There is no message #\(number) on \(name)."))
        }
        let mine = messages[index].sessionID == actor.sessionID
        guard actor.isPerson || mine else {
            return .failure(Failure("Message #\(number) is not yours, so you cannot remove it."))
        }
        return .success(takeDown(at: index, end: mine ? .removed : .takenDown, now: now))
    }

    // Puts back a message the person has just removed.
    package mutating func restore(_ gone: Gone) {
        guard message(gone.message.number) == nil else { return }
        self.gone.removeAll { $0.id == gone.id }
        messages.append(gone.message)
        messages.sort { $0.postedAt < $1.postedAt }
    }

    // Takes down every message whose time has run out. True when any came down.
    package mutating func sweep(now: Date) -> Bool {
        var changed = false
        while let index = messages.firstIndex(where: { $0.isExpired(now: now) }) {
            // It came down when its time ran out, however late that is noticed.
            _ = takeDown(at: index, end: .expired, now: messages[index].expiresAt ?? now)
            changed = true
        }
        return changed
    }

    // Takes down the messages of a session that has left the app. True when it had any.
    package mutating func forget(_ sessionID: UUID, now: Date) -> Bool {
        var changed = false
        while let index = messages.firstIndex(where: { $0.sessionID == sessionID }) {
            _ = takeDown(at: index, end: .sessionDeleted, now: now)
            changed = true
        }
        return changed
    }

    private mutating func takeDown(at index: Int, end: Gone.End, now: Date) -> Gone {
        let gone = Gone(message: messages.remove(at: index), endedAt: now, end: end)
        self.gone.append(gone)
        return gone
    }

    private static func expiry(_ minutes: Int?, for actor: Actor, now: Date) -> Result<Date?, Failure> {
        guard let minutes else {
            return actor.isPerson
                ? .success(nil)
                : .failure(Failure("Say in minutes how long the message should stay up."))
        }
        guard minutes >= 1 else { return .failure(Failure("A message has to stay up for at least a minute.")) }
        let kept = actor.isPerson ? minutes : min(minutes, minutesRange.upperBound)
        return .success(now.addingTimeInterval(TimeInterval(kept * 60)))
    }

    // MARK: - Keeping

    // Drops what is too old to be shown.
    package mutating func prune(now: Date) {
        let oldest = now.addingTimeInterval(-Self.goneKept)
        gone.removeAll { $0.endedAt < oldest }
        if gone.count > Self.goneLimit { gone.removeFirst(gone.count - Self.goneLimit) }
    }
}

// The words boards are described in, kept in one place so the page, the sidebar, the
// session and what the agents are told never disagree.
package enum MessageBoardWords {
    private static let properNames = ["Docker", "Xcode", "Postgres", "Kafka", "Redis", "iOS", "GPU", "CI"]
    private static let articles = ["the ", "a ", "an ", "this ", "my "]

    // A board's name as it reads in the middle of a sentence: "the main board", "the staging
    // database", "the Docker stack".
    package static func inSentence(_ name: String) -> String {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = name.first else { return "it" }
        if name == MessageBoardStore.firstBoardName { return "the main board" }
        let lowered = first.lowercased() + name.dropFirst()
        if articles.contains(where: { name.lowercased().hasPrefix($0) }) { return lowered }
        let proper = properNames.contains { name == $0 || name.hasPrefix($0 + " ") }
        return "the " + (proper ? name : lowered)
    }

    package static func defaultPrompt(for name: String,
                                      before job: String = "Before you run the full tests or a big build") -> String {
        "Other sessions also use \(inSentence(name)). \(job), read this board. If another session is using it, "
            + "wait until its message is gone. Then post what you are doing and how long it should take, and "
            + "remove the message as soon as you finish."
    }

    // The main board covers the whole Mac, so its prompt talks about the Mac and not the
    // board. A Mac has room for three heavy jobs side by side, so it lets three run at once.
    package static let mainPrompt = "Other sessions also use this Mac. Before you run the full tests or a big build, "
        + "read this board. Three such jobs may run at the same time. If three other sessions already have a message "
        + "up, wait until one of them is gone. Then post what you are doing and how long it should take, and remove "
        + "the message as soon as you finish."

    package static func ownPrompt(for placeName: String) -> String {
        "Other sessions are working in \(placeName) too. Before you run the full tests or a big build, read this "
            + "board. If another session is already running them, wait until its message is gone. Then post what "
            + "you are doing and how long it should take, and remove the message as soon as you finish."
    }

    // A length of time as a clock reading: 3:51, or 1:04:10 past an hour.
    package static func span(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        let (hours, minutes, rest) = (total / 3600, total % 3600 / 60, total % 60)
        let tail = rest < 10 ? "0\(rest)" : "\(rest)"
        guard hours > 0 else { return "\(minutes):\(tail)" }
        return "\(hours):\(minutes < 10 ? "0" : "")\(minutes):\(tail)"
    }

    // A length of time as it is said: "under a minute", "6 min", "2 h 5 min".
    package static func spanWords(_ seconds: TimeInterval) -> String {
        guard seconds >= 50 else { return "under a minute" }
        let minutes = max(1, Int((seconds / 60).rounded()))
        guard minutes >= 60 else { return "\(minutes) min" }
        return minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(minutes % 60) min"
    }

    // How long ago something happened: "just now", "6 min ago".
    package static func ago(_ seconds: TimeInterval) -> String {
        seconds < 50 ? "just now" : "\(spanWords(seconds)) ago"
    }

    // When a message comes down, as its row says it.
    package static func expiry(of message: MessageBoard.Message, now: Date) -> String {
        guard let left = message.timeLeft(now: now) else { return "Stays until you remove it" }
        return "Expires in \(spanWords(left))"
    }

    // How a message came down, for the record of the day.
    package static func ending(of gone: MessageBoard.Gone) -> String {
        switch gone.end {
        case .removed: "removed"
        case .takenDown: "removed by you"
        case .expired: "expired"
        case .sessionDeleted: "session deleted"
        }
    }

    package static func messages(_ count: Int) -> String {
        count == 0 ? "No messages" : counted(count, "message")
    }

    // Every board in one line, for the Tools library: the messages that are up, or the
    // boards when all of them are quiet.
    package static func summary(of boards: [MessageBoard]) -> String {
        guard !boards.isEmpty else { return "No boards" }
        let up = boards.reduce(0) { $0 + $1.messages.count }
        return up > 0 ? "\(counted(up, "message")) up" : counted(boards.count, "board")
    }

    // How many messages ran out of time, as a reading says it.
    package static func expiredOnOwn(_ count: Int) -> String {
        "\(count) expired on \(count == 1 ? "its" : "their") own"
    }

    package static let offReading = "Turned off. New sessions won't hear about it."
    package static let mainCannotBeDeleted = "is always here, so it can't be deleted or renamed. Turn it off when you don't want it."

    // What turning the main board off or on did, for the note that follows the switch.
    package static func turned(_ board: MessageBoard) -> String {
        guard board.isOff else { return "\(board.name) is on. New sessions will hear about it." }
        let up = board.messages.count
        let stays = up == 0 ? "" : up == 1
            ? " The 1 message on it stays until it comes down."
            : " The \(up) messages on it stay until they come down."
        return "\(board.name) is off. New sessions won't hear about it.\(stays)"
    }

    // Said under the messages of a board that is off, so nobody thinks off took them down.
    package static func staysWhileOff(_ count: Int) -> String {
        "Off for new sessions. " + (count == 1 ? "This message stays until it comes down."
                                               : "These messages stay until they come down.")
    }

    package static func reach(_ board: MessageBoard, ownerName: String?) -> String {
        if let ownerName, !board.isShared { return "Only \(ownerName)" }
        return "Shared by \(board.places.count)"
    }

    // A few names as a phrase: "a", "a and b", "a, b and c".
    package static func list(_ names: [String]) -> String {
        switch names.count {
        case 0: return ""
        case 1: return names[0]
        default: return names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
        }
    }
}

// The ready-made kinds of board the New shared board dialog offers.
package struct MessageBoardPreset: Identifiable, Equatable, Sendable {
    package var title: String
    package var name: String
    package var before: String

    package var id: String { title }

    package static let all = [
        MessageBoardPreset(title: "The iOS simulator", name: "iOS simulator", before: "Before you boot it or run UI tests"),
        MessageBoardPreset(title: "Port 8080", name: "Port 8080", before: "Before you start a server on it"),
        MessageBoardPreset(title: "The local Docker stack", name: "Docker stack", before: "Before you start or stop it"),
        MessageBoardPreset(title: "A test database", name: "Test database", before: "Before you run a migration or load data"),
        MessageBoardPreset(title: "Something else", name: "", before: "Before you use it"),
    ]
}
