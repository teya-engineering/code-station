import Foundation

// A message board is made for one thing sessions have to share: this Mac, a staging
// database, a simulator. It holds a queue (some jobs run, the others wait in order),
// pinned notes, and what happened on it.
//
// The board shows the queue and wakes whoever is next. It never stops a job: only the
// agents know which of their commands are heavy, so a spot is something a session asks
// for and gives back.
package struct MessageBoard: Identifiable, Codable, Equatable, Sendable {
    package static let jobsRange = 1...4
    package static let warnRange = 5...60
    package static let warnStep = 5
    package static let nameLimit = 40
    package static let noteLimit = 180
    package static let promptLimit = 400
    // Runs are kept this long, so the usual time of a command has something to go on.
    package static let historyDays = 14
    package static let historyLimit = 400
    package static let eventLimit = 400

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

    // A session using the board now.
    package struct Job: Identifiable, Codable, Equatable, Sendable {
        package var id: UUID
        package var by: Actor
        package var command: String
        package var startedAt: Date
        // How long it stood in the queue first.
        package var waited: TimeInterval

        package var sessionID: UUID? { by.sessionID }
    }

    // A session waiting for its turn.
    package struct Waiter: Identifiable, Codable, Equatable, Sendable {
        package var id: UUID
        package var by: Actor
        package var command: String
        package var since: Date

        package var sessionID: UUID? { by.sessionID }
    }

    // A job that is over.
    package struct Run: Identifiable, Codable, Equatable, Sendable {
        package var id: UUID
        package var by: Actor
        package var command: String
        package var startedAt: Date
        package var endedAt: Date
        package var waited: TimeInterval
        // What the session said about how it went, such as "96 tests passed".
        package var said: String?
        package var failed: Bool
        // The person or a stopped turn ended it, so its length says nothing about how
        // long the command takes.
        package var cutShort: Bool

        package var duration: TimeInterval { endedAt.timeIntervalSince(startedAt) }
    }

    package struct Note: Identifiable, Codable, Equatable, Sendable {
        package var number: Int
        package var by: Actor
        package var text: String
        package var date: Date

        package var id: Int { number }
    }

    // One line of the board's activity.
    package struct Event: Identifiable, Codable, Equatable, Sendable {
        package enum Kind: String, Codable, Sendable { case job, note }

        package var id: UUID
        package var date: Date
        package var by: Actor
        package var kind: Kind
        package var verb: String
        package var command: String?
        // The fact at the end of the line, such as "waited 2:20" or "96 tests passed".
        package var end: String?
        package var duration: TimeInterval?
        package var failed: Bool
        // The job the line belongs to, which ties it to that job's bar in the last hour.
        package var run: UUID?

        package init(date: Date, by: Actor, kind: Kind, verb: String, command: String? = nil,
                     end: String? = nil, duration: TimeInterval? = nil, failed: Bool = false, run: UUID? = nil) {
            id = UUID()
            self.date = date
            self.by = by
            self.kind = kind
            self.verb = verb
            self.command = command
            self.end = end
            self.duration = duration
            self.failed = failed
            self.run = run
        }
    }

    package struct Failure: Error, Equatable, Sendable {
        package var message: String
        package init(_ message: String) { self.message = message }
    }

    // What joining came to.
    package enum Joined: Equatable, Sendable {
        case started(Job)
        case waiting(place: Int)
        case alreadyRunning(Job)
    }

    // What a spot given back came to.
    package enum Left: Equatable, Sendable {
        case finished(Run)
        case stoppedWaiting
        case notOnBoard
    }

    package enum Standing: Equatable, Sendable {
        case free, paused, inUse, stuck
    }

    package var id: UUID
    package var name: String
    // The project or workspace a board was made just for. Nil once it is shared.
    package var owner: UUID?
    // The projects and workspaces whose new sessions are told about the board.
    package var places: [UUID]
    package var prompt: String
    package var jobsAtOnce: Int
    package var freesWhenAgentStops: Bool
    package var warnAfterMinutes: Int
    package var includesSwarms: Bool
    package var paused: Bool
    package var running: [Job]
    package var waiting: [Waiter]
    package var notes: [Note]
    package var nextNote: Int
    package var history: [Run]
    package var events: [Event]
    // Each time a job started while another was still running.
    package var overlaps: [Date]
    package var createdAt: Date

    package init(id: UUID = UUID(), name: String, owner: UUID? = nil, places: [UUID], prompt: String? = nil,
                 jobsAtOnce: Int = 1, createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.owner = owner
        self.places = places
        self.prompt = prompt ?? MessageBoardWords.defaultPrompt(for: name)
        self.jobsAtOnce = jobsAtOnce.clamped(to: Self.jobsRange)
        freesWhenAgentStops = true
        warnAfterMinutes = 20
        includesSwarms = true
        paused = false
        running = []
        waiting = []
        notes = []
        nextNote = 1
        history = []
        events = []
        overlaps = []
        self.createdAt = createdAt
    }

    // MARK: - Reading

    package var isShared: Bool { owner == nil }
    package var isIdle: Bool { running.isEmpty && waiting.isEmpty }
    // Nothing has ever happened on it.
    package var isUntouched: Bool { isIdle && history.isEmpty && notes.isEmpty && events.isEmpty }

    // The job that has run longest, which is the one the board's readings are about.
    package var lead: Job? { running.min { $0.startedAt < $1.startedAt } }

    package func isStuck(_ job: Job, now: Date) -> Bool {
        now.timeIntervalSince(job.startedAt) > TimeInterval(warnAfterMinutes * 60)
    }

    package func standing(now: Date) -> Standing {
        guard !running.isEmpty else { return paused ? .paused : .free }
        return running.contains { isStuck($0, now: now) } ? .stuck : .inUse
    }

    package func job(of sessionID: UUID) -> Job? { running.first { $0.sessionID == sessionID } }

    // A waiting session's place, counted from one.
    package func place(of sessionID: UUID) -> Int? {
        waiting.firstIndex { $0.sessionID == sessionID }.map { $0 + 1 }
    }

    package func uses(_ sessionID: UUID) -> Bool {
        job(of: sessionID) != nil || place(of: sessionID) != nil
    }

    // How long this command usually takes here: the middle of its earlier whole runs.
    package func usualDuration(of command: String) -> TimeInterval? {
        let key = command.trimmingCharacters(in: .whitespacesAndNewlines)
        let times = history.filter { $0.command == key && !$0.cutShort }.map(\.duration).sorted()
        guard !times.isEmpty else { return nil }
        return times[times.count / 2]
    }

    // Roughly when the first one waiting gets its turn. Nil when there is no telling.
    package func timeUntilNext(now: Date) -> TimeInterval? {
        guard !paused, let job = lead, !isStuck(job, now: now), let usual = usualDuration(of: job.command) else {
            return nil
        }
        return usual - now.timeIntervalSince(job.startedAt)
    }

    package func runs(since start: Date) -> [Run] { history.filter { $0.endedAt > start } }

    package func jobsToday(now: Date, calendar: Calendar = .current) -> Int {
        let day = calendar.startOfDay(for: now)
        return history.count { $0.startedAt >= day } + running.count { $0.startedAt >= day }
    }

    package func overlapsToday(now: Date, calendar: Calendar = .current) -> Int {
        let day = calendar.startOfDay(for: now)
        return overlaps.count { $0 >= day }
    }

    package func longestWaitToday(now: Date, calendar: Calendar = .current) -> TimeInterval {
        let day = calendar.startOfDay(for: now)
        let waits = history.filter { $0.startedAt >= day }.map(\.waited) + running.filter { $0.startedAt >= day }.map(\.waited)
        return waits.max() ?? 0
    }

    package func eventsToday(now: Date, calendar: Calendar = .current) -> [Event] {
        let day = calendar.startOfDay(for: now)
        return events.filter { $0.date >= day }.sorted { $0.date > $1.date }
    }

    // MARK: - The queue

    private var hasRoom: Bool { running.count < jobsAtOnce }

    // A session asks for the board. It starts at once when there is room and nobody is
    // ahead of it, and waits otherwise. Asking again changes nothing, so an agent that
    // is unsure whether it joined can simply ask.
    package mutating func join(_ actor: Actor, command: String, now: Date) -> Joined {
        guard let sessionID = actor.sessionID else { return .waiting(place: 0) }
        if let job = job(of: sessionID) { return .alreadyRunning(job) }
        if let place = place(of: sessionID) { return .waiting(place: place) }
        let command = command.trimmingCharacters(in: .whitespacesAndNewlines)
        if hasRoom, !paused, waiting.isEmpty {
            let job = Job(id: UUID(), by: actor, command: command, startedAt: now, waited: 0)
            begin(job, now: now, end: "no wait")
            return .started(job)
        }
        waiting.append(Waiter(id: UUID(), by: actor, command: command, since: now))
        log(Event(date: now, by: actor, kind: .job, verb: "joined the queue", command: command,
                  end: "\(MessageBoardWords.ordinal(waiting.count)) in queue"))
        return .waiting(place: waiting.count)
    }

    // A session gives its spot back, or stops waiting for one.
    package mutating func leave(_ sessionID: UUID, said: String? = nil, failed: Bool = false, now: Date) -> Left {
        if let job = job(of: sessionID) {
            return .finished(finish(job, said: said, failed: failed, cutShort: false, by: job.by, verb: "finished", now: now))
        }
        if let index = waiting.firstIndex(where: { $0.sessionID == sessionID }) {
            let waiter = waiting.remove(at: index)
            log(Event(date: now, by: waiter.by, kind: .job, verb: "stopped waiting", command: waiter.command))
            return .stoppedWaiting
        }
        return .notOnBoard
    }

    // The turn of the session ended with the job still on the board.
    package mutating func turnEnded(for sessionID: UUID, now: Date) -> Run? {
        guard freesWhenAgentStops, let job = job(of: sessionID) else { return nil }
        return finish(job, said: nil, failed: false, cutShort: true, by: job.by, verb: "stopped, so its spot was freed", now: now)
    }

    // The person frees a spot. The job itself keeps running.
    package mutating func free(_ jobID: UUID, now: Date) -> Run? {
        guard let job = running.first(where: { $0.id == jobID }) else { return nil }
        return finish(job, said: "Freed by you", failed: false, cutShort: true, by: .person, verb: "freed it early", now: now)
    }

    // Hands free spots to the sessions at the head of the queue. Returns the jobs that
    // started, for the caller to wake.
    package mutating func advance(now: Date) -> [Job] {
        var started: [Job] = []
        while hasRoom, !paused, !waiting.isEmpty {
            started.append(start(waiting.removeFirst(), now: now))
        }
        return started
    }

    // The person lets a waiting session start without waiting for a spot.
    package mutating func startNow(_ sessionID: UUID, now: Date) -> Job? {
        guard let index = waiting.firstIndex(where: { $0.sessionID == sessionID }) else { return nil }
        return start(waiting.remove(at: index), now: now)
    }

    package mutating func moveToFront(_ sessionID: UUID, now: Date) -> Bool {
        guard let index = waiting.firstIndex(where: { $0.sessionID == sessionID }), index > 0 else { return false }
        let waiter = waiting.remove(at: index)
        waiting.insert(waiter, at: 0)
        log(Event(date: now, by: .person, kind: .job, verb: "moved \(waiter.by.name) to the front"))
        return true
    }

    package mutating func setPaused(_ paused: Bool, now: Date) {
        guard self.paused != paused else { return }
        self.paused = paused
        log(Event(date: now, by: .person, kind: .job, verb: paused ? "paused the queue" : "resumed the queue"))
    }

    // Takes a session that has left the app off the board. True when it held anything.
    package mutating func forget(_ sessionID: UUID, now: Date) -> Bool {
        var changed = false
        if let job = job(of: sessionID) {
            _ = finish(job, said: nil, failed: false, cutShort: true, by: job.by, verb: "was deleted, so its spot was freed", now: now)
            changed = true
        }
        if let index = waiting.firstIndex(where: { $0.sessionID == sessionID }) {
            waiting.remove(at: index)
            changed = true
        }
        return changed
    }

    private mutating func start(_ waiter: Waiter, now: Date) -> Job {
        let waited = now.timeIntervalSince(waiter.since)
        let job = Job(id: UUID(), by: waiter.by, command: waiter.command, startedAt: now, waited: waited)
        begin(job, now: now, end: "waited \(MessageBoardWords.span(waited))")
        return job
    }

    private mutating func begin(_ job: Job, now: Date, end: String) {
        if !running.isEmpty, running.count >= jobsAtOnce { overlaps.append(now) }
        running.append(job)
        log(Event(date: now, by: job.by, kind: .job, verb: "started", command: job.command, end: end, run: job.id))
    }

    private mutating func finish(_ job: Job, said: String?, failed: Bool, cutShort: Bool, by actor: Actor,
                                 verb: String, now: Date) -> Run {
        running.removeAll { $0.id == job.id }
        let said = said?.trimmingCharacters(in: .whitespacesAndNewlines)
        let run = Run(id: job.id, by: job.by, command: job.command, startedAt: job.startedAt, endedAt: now,
                      waited: job.waited, said: said?.isEmpty == false ? said : nil, failed: failed, cutShort: cutShort)
        history.append(run)
        log(Event(date: now, by: actor, kind: .job, verb: verb, end: actor.isPerson ? nil : run.said,
                  duration: run.duration, failed: failed, run: run.id))
        return run
    }

    // MARK: - Notes

    package mutating func pin(_ text: String, by actor: Actor, now: Date) -> Result<Note, Failure> {
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return .failure(Failure("Write the note first.")) }
        let note = Note(number: nextNote, by: actor, text: body, date: now)
        nextNote += 1
        notes.insert(note, at: 0)
        log(Event(date: now, by: actor, kind: .note, verb: "pinned a note", end: "#\(note.number)"))
        return .success(note)
    }

    // A session unpins only its own notes. The person unpins any.
    package mutating func unpin(_ number: Int, by actor: Actor, now: Date) -> Result<Note, Failure> {
        guard let index = notes.firstIndex(where: { $0.number == number }) else {
            return .failure(Failure("There is no note #\(number) on \(name)."))
        }
        guard actor.isPerson || notes[index].by.sessionID == actor.sessionID else {
            return .failure(Failure("Note #\(number) is not yours, so you cannot unpin it."))
        }
        let note = notes.remove(at: index)
        log(Event(date: now, by: actor, kind: .note, verb: "unpinned a note", end: "#\(note.number)"))
        return .success(note)
    }

    // Puts back a note the person has just unpinned, and takes the line about it away.
    package mutating func restore(_ note: Note) {
        guard !notes.contains(where: { $0.number == note.number }) else { return }
        notes.append(note)
        notes.sort { $0.date > $1.date }
        if let index = events.lastIndex(where: { $0.kind == .note && $0.verb == "unpinned a note" && $0.end == "#\(note.number)" }) {
            events.remove(at: index)
        }
    }

    // MARK: - Keeping

    private mutating func log(_ event: Event) {
        events.append(event)
    }

    // Drops what is too old to be shown or learnt from.
    package mutating func prune(now: Date, calendar: Calendar = .current) {
        let today = calendar.startOfDay(for: now)
        let oldest = calendar.date(byAdding: .day, value: -Self.historyDays, to: today) ?? today
        history.removeAll { $0.endedAt < oldest }
        if history.count > Self.historyLimit { history.removeFirst(history.count - Self.historyLimit) }
        events.removeAll { $0.date < today }
        if events.count > Self.eventLimit { events.removeFirst(events.count - Self.eventLimit) }
        overlaps.removeAll { $0 < today }
    }
}

private extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self { min(max(self, range.lowerBound), range.upperBound) }
}

// The words boards are described in, kept in one place so the page, the sidebar, the
// session and what the agents are told never disagree.
package enum MessageBoardWords {
    private static let properNames = ["Docker", "Xcode", "Postgres", "Kafka", "Redis", "iOS", "GPU", "CI"]
    private static let articles = ["the ", "a ", "an ", "this ", "my "]

    // A board's name as it reads in the middle of a sentence: "this Mac", "the staging
    // database", "the Docker stack".
    package static func inSentence(_ name: String) -> String {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = name.first else { return "it" }
        if name == "This Mac" { return "this Mac" }
        let lowered = first.lowercased() + name.dropFirst()
        if articles.contains(where: { name.lowercased().hasPrefix($0) }) { return lowered }
        let proper = properNames.contains { name == $0 || name.hasPrefix($0 + " ") }
        return "the " + (proper ? name : lowered)
    }

    package static func defaultPrompt(for name: String,
                                      before job: String = "Before you run the full tests or a big build") -> String {
        "Other sessions also use \(inSentence(name)). \(job), check this board. If another session is using it, "
            + "join the queue and wait your turn. Say you're done as soon as you finish."
    }

    package static func ownPrompt(for placeName: String) -> String {
        "Other sessions are working in \(placeName) too. Before you run the full tests or a big build, check this "
            + "board. If another session is already running them, join the queue and wait your turn."
    }

    package static func ordinal(_ number: Int) -> String {
        let tens = number % 100
        if (11...13).contains(tens) { return "\(number)th" }
        switch number % 10 {
        case 1: return "\(number)st"
        case 2: return "\(number)nd"
        case 3: return "\(number)rd"
        default: return "\(number)th"
        }
    }

    // A length of time as a clock reading: 3:51, or 1:04:10 past an hour.
    package static func span(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        let (hours, minutes, rest) = (total / 3600, total % 3600 / 60, total % 60)
        let tail = rest < 10 ? "0\(rest)" : "\(rest)"
        guard hours > 0 else { return "\(minutes):\(tail)" }
        return "\(hours):\(minutes < 10 ? "0" : "")\(minutes):\(tail)"
    }

    // A length of time as it is said: "under a minute", "6 min".
    package static func spanWords(_ seconds: TimeInterval) -> String {
        guard seconds >= 50 else { return "under a minute" }
        return "\(max(1, Int((seconds / 60).rounded()))) min"
    }

    package static func rule(_ jobsAtOnce: Int) -> String {
        jobsAtOnce == 1 ? "One job at a time" : "\(jobsAtOnce) jobs at a time"
    }

    package static func reach(_ board: MessageBoard, ownerName: String?) -> String {
        if let ownerName, !board.isShared { return "Only \(ownerName)" }
        return "Shared by \(board.places.count)"
    }

    // When the first one waiting can expect its turn.
    package static func eta(_ board: MessageBoard, now: Date) -> String {
        if board.paused { return "Paused" }
        guard let job = board.lead else { return "Starting now" }
        if board.isStuck(job, now: now) { return "Nothing can start until this finishes" }
        guard let left = board.timeUntilNext(now: now) else { return "Next one starts when this finishes" }
        return left > 45 ? "Next one starts in about \(spanWords(left))" : "Next one starts any moment now"
    }

    // A session's line while it is on a board, for its card and its row.
    package static func waitingLine(board: String, place: Int) -> String {
        "Waiting for \(board), \(ordinal(place)) in queue"
    }

    package static func usingLine(board: String) -> String { "Using \(board)" }

    // What a new session will know, for the foot of the New session sheet.
    package static func willKnow(_ names: [String], placeHasBoards: Bool) -> String {
        guard placeHasBoards else { return "This project has no boards." }
        switch names.count {
        case 0: return "It won't know about any boards."
        case 1: return "It will know about \(names[0])."
        default: return "It will know about \(names.count) boards."
        }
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
