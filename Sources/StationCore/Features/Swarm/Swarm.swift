import Foundation

// A team of sessions working one task together. The session the person started it in is
// the coordinator; it adds workers and verifiers, each a session of its own, and every
// member talks to the others on one shared board. Nothing is said privately, so the
// board is the whole record of who was asked to do what and what came back.
//
// This is the board itself: who is on it, what was posted, and who each post reaches.
// Running the members and answering their tool calls is SwarmStore's.
package struct Swarm: Identifiable, Codable, Equatable, Sendable {
    package enum Role: String, Codable, Sendable, CaseIterable {
        case coordinator, worker, verifier
    }

    // What a member is doing, as the board knows it. Waiting costs nothing: the
    // member has no turn running and only a post that names it starts one.
    package enum MemberState: String, Codable, Sendable {
        case active, waiting, killed
    }

    package struct Member: Identifiable, Codable, Equatable, Sendable {
        package var name: String
        package var role: Role
        package var sessionID: UUID
        package var agent: AgentKind
        package var model: String?
        // The secret part of the address the member's board tools answer on. It is what
        // tells the board which member is calling, so it is never shown.
        package var token: String
        // The newest post the member has been shown. Posts after it that name the member
        // are its unread ones.
        package var readThrough = 0
        package var removed = false
        package var joinedAt = Date()
        // When the member was taken off the board. Optional so a board saved before
        // this was kept still loads.
        package var removedAt: Date?
        // What the coordinator took from the member's branch, once it has merged it.
        package var merged: Merge?
        // The bot the member was dealt when it joined, by its file name. It is kept here so
        // a member that is gone still has its face. Nil for the coordinator, which wears
        // its session's bot, and for a member of a board saved before bots were dealt.
        package var bot: String?
        // When the person last stopped the member's turn, kept until a later turn has been
        // told, so the member knows its work may be half done.
        package var stoppedAt: Date?

        package var id: String { name }

        // The group a numbered member belongs to: "fix-2" is one of "@fix".
        package var group: String? { Swarm.group(of: name) }

        // Removed is the one state the board keeps itself. The rest is whether a turn
        // is running, which only the runner knows.
        package func state(busy: Bool) -> MemberState {
            if removed { return .killed }
            return busy ? .active : .waiting
        }
    }

    // How much of a member's work the coordinator merged, added up over every project.
    package struct Merge: Codable, Equatable, Sendable {
        package var date: Date
        package var commits = 0
        package var added = 0
        package var removed = 0

        package init(date: Date, commits: Int = 0, added: Int = 0, removed: Int = 0) {
            self.date = date
            self.commits = commits
            self.added = added
            self.removed = removed
        }
    }

    package struct Post: Identifiable, Codable, Equatable, Sendable {
        // What a post is for, where that is known. A brief is the post that adds a
        // member. A problem and a sign-off are what the sender says they are.
        package enum Kind: String, Codable, Sendable, CaseIterable {
            case brief, problem
            case signOff = "sign_off"

            package var title: String {
                switch self {
                case .brief: "Brief"
                case .problem: "Problem"
                case .signOff: "Sign-off"
                }
            }
        }

        package var number: Int
        package var from: String
        // Every member the post reached, after groups and @all were opened up.
        package var to: [String]
        package var text: String
        package var date: Date
        package var kind: Kind?

        package init(number: Int, from: String, to: [String], text: String, date: Date, kind: Kind? = nil) {
            self.number = number
            self.from = from
            self.to = to
            self.text = text
            self.date = date
            self.kind = kind
        }

        package var id: Int { number }
    }

    // Something a member pins for the whole team, such as a claim on a heavy test run
    // or a fact everyone should keep in mind. Unlike a post it wakes nobody: members see
    // it whenever they read the board or are woken, and it stays up until it is taken down.
    package struct Notice: Identifiable, Codable, Equatable, Sendable {
        package var number: Int
        package var from: String
        package var text: String
        package var date: Date
        // A claim that only holds while its author works, so it comes down by itself
        // when the author's turn ends, even if the author forgets or is stopped.
        package var untilTurnEnds: Bool

        package init(number: Int, from: String, text: String, date: Date, untilTurnEnds: Bool = false) {
            self.number = number
            self.from = from
            self.text = text
            self.date = date
            self.untilTurnEnds = untilTurnEnds
        }

        package var id: Int { number }
    }

    // The person stopping every turn the swarm had running, and whose turns those were.
    package struct Stop: Codable, Equatable, Sendable {
        package var date: Date
        package var members: [String]

        package init(date: Date, members: [String]) {
            self.date = date
            self.members = members
        }
    }

    // The team the person asked for when they started the swarm. The coordinator is told
    // of it in its brief. It is a wish, not a limit the board holds the coordinator to.
    package struct TeamHints: Equatable, Sendable {
        package static let workerChoices = 1...8

        // Nil leaves the number of workers to the coordinator.
        package var workers: Int?
        package var workerAgent: AgentKind
        // Nil for a team with no verifier, whose workers report to the coordinator.
        package var verifierAgent: AgentKind?

        // How many sessions run side by side, the coordinator among them. Nil while the
        // coordinator decides how many workers there are.
        package var sessions: Int? {
            workers.map { $0 + 1 + (verifierAgent == nil ? 0 : 1) }
        }

        package var wish: Wish { Wish(workers: workers ?? 0, verifier: verifierAgent != nil) }

        // The team in one line, for the message that started the swarm.
        package var summary: String {
            let workers = workers.map { "\(counted($0, "worker")) on \(workerAgent.title)" }
                ?? "Workers on \(workerAgent.title), as many as the coordinator picks"
            return workers + (verifierAgent.map { ", verifier on \($0.title)" } ?? "")
        }
    }

    // The part of the asked-for team the board keeps: how many places to hold before
    // anyone has joined.
    package struct Wish: Codable, Equatable, Sendable {
        package var workers = 0
        package var verifier = false
    }

    // A place in the row of heads: a member, or a place held for one that was asked for
    // and has not joined yet.
    package struct Seat: Identifiable, Equatable, Sendable {
        package var id: String
        package var role: Role
        // Nil while the place is still held.
        package var member: String?

        package init(id: String, role: Role, member: String? = nil) {
            self.id = id
            self.role = role
            self.member = member
        }
    }

    // Something that happened to the team, shown between the posts it happened among.
    package struct Event: Identifiable, Equatable, Sendable {
        package enum Kind: String, Sendable { case joined, merged, removed, stopped, reported }

        package var kind: Kind
        package var member: String
        package var agent: AgentKind
        package var date: Date
        package var merge: Merge?
        // For a stop, every member whose turn it cut off. The event itself sits on the
        // coordinator, since the person stops the swarm through it.
        package var stopped: [String] = []
        // Tells apart the stops, since one swarm can be stopped many times.
        package var number = 0

        package init(kind: Kind, member: String, agent: AgentKind, date: Date, merge: Merge? = nil, stopped: [String] = [], number: Int = 0) {
            self.kind = kind
            self.member = member
            self.agent = agent
            self.date = date
            self.merge = merge
            self.stopped = stopped
            self.number = number
        }

        package var id: String { kind == .stopped ? "stopped-\(number)" : "\(kind.rawValue)-\(member)" }
    }

    // What the coordinator says the swarm did, written once the team is done. It is what
    // goes back to the session that owns the swarm, with the merge when there is code.
    package struct Report: Codable, Equatable, Sendable {
        // What was done.
        package var summary: String
        // What was chosen and why, including what was tried and dropped.
        package var decisions: String?
        // Known issues, the verifier's notes and what is left for the session.
        package var open: String?
        // What a swarm that looked into something found, rather than changed.
        package var findings: String?
        package var date: Date

        package init(summary: String, decisions: String? = nil, open: String? = nil, findings: String? = nil,
                     date: Date = Date()) {
            self.summary = summary
            self.decisions = decisions
            self.open = open
            self.findings = findings
            self.date = date
        }

        // The report as one text, with a heading for each part it has.
        package var text: String {
            [("Summary", summary), ("Decisions", decisions), ("Findings", findings), ("Open", open)]
                .compactMap { title, body in
                    guard let body = body?.trimmed, !body.isEmpty else { return nil }
                    return "\(title):\n\(body)"
                }
                .joined(separator: "\n\n")
        }
    }

    // One line of the board as the person reads it: a post, or something that happened
    // to the team.
    package enum FeedItem: Identifiable, Equatable, Sendable {
        case post(Post)
        case event(Event)

        package var id: String {
            switch self {
            case .post(let post): Self.postID(post.number)
            case .event(let event): event.id
            }
        }

        // The id of a post's line on the board, for a view that has only its number.
        package static func postID(_ number: Int) -> String { "post-\(number)" }

        package var date: Date {
            switch self {
            case .post(let post): post.date
            case .event(let event): event.date
            }
        }

        package func involves(_ name: String) -> Bool {
            switch self {
            case .post(let post): post.from == name || post.to.contains(name)
            case .event(let event): event.member == name || event.stopped.contains(name)
            }
        }
    }

    // Where a member stands, as the band says it. Needing the person comes first:
    // a member that waits on an answer has a turn running, but it is not working.
    package enum Standing: String, Sendable, CaseIterable {
        case needsYou, working, standingBy, stoodDown

        package init(state: MemberState, asking: Bool) {
            switch state {
            case .killed: self = .stoodDown
            case .active: self = asking ? .needsYou : .working
            case .waiting: self = asking ? .needsYou : .standingBy
            }
        }

        package var title: String {
            switch self {
            case .needsYou: "Needs you"
            case .working: "Working"
            case .standingBy: "Standing by"
            case .stoodDown: "Stood down"
            }
        }
    }

    package struct Failure: Error, Equatable, Sendable {
        package let message: String
        package init(_ message: String) { self.message = message }
    }

    package static let everyone = "all"
    package static let coordinatorName = "coordinator"
    package static let nameLimit = 32
    // How many swarms one session can lead at once. Each one runs a coordinator and a
    // team on the same machine, so the count is kept small.
    package static let sessionLimit = 5

    // The coordinator's session id, which is also how a session finds the swarm it leads.
    package var id: UUID
    package var task: String
    // The session the person started the swarm from, which owns it. The coordinator is
    // then a hidden session of its own. Nil where the coordinator is the session the
    // person sees.
    package var host: UUID?
    // The numbered name the swarm took when it started, which tells it from the others
    // its session leads.
    package var name: String?
    // When the person handed its result back to the session that owns it.
    package var handedBackAt: Date?
    // Whether the owning session's agent has been told of the result handed back.
    package var handBackTold: Bool?
    // What the owning session's agent is told of it, written as it was handed back.
    package var handBackNote: String?
    // Once the session has merged the work, comparing the two branches shows no diff.
    package var handBackRanges: [SwarmGit.ReviewRange]?
    package var createdAt = Date()
    package var members: [Member] = []
    package var posts: [Post] = []
    // Nil where the person left the team to the coordinator, and on a board saved before
    // the wish was kept.
    package var wish: Wish?
    // Optional so a board saved before stops were kept still loads.
    package var stops: [Stop]?
    // Keep the outcome on the board, never the command or its output.
    package struct Decision: Codable, Equatable, Sendable, Identifiable {
        package let id: UUID
        package let member: String
        package let allowed: Bool
        package let date: Date
    }
    package var decisions: [Decision]?
    package var mergesHeld: Bool?
    // Optional so a board saved before notices were kept still loads.
    package var notices: [Notice]?
    // The last number given to a notice. Numbers are never reused, so taking down an old
    // number never takes down a newer notice.
    package var lastNotice: Int?
    // Optional so a board saved before reports were kept still loads.
    package var report: Report?

    // The handback keeps the keys it was first saved under, so older boards still load.
    private enum CodingKeys: String, CodingKey {
        case id, task, host, name, createdAt, members, posts, wish, stops, decisions, mergesHeld, notices,
             lastNotice, report, handBackNote, handBackRanges
        case handedBackAt = "sharedAt"
        case handBackTold = "shareTold"
    }

    package init(id: UUID, task: String, coordinator: Member, createdAt: Date = Date()) {
        self.id = id
        self.task = task
        self.createdAt = createdAt
        members = [coordinator]
    }

    // A short name for the header, cut from the task the swarm was given.
    package var title: String {
        let line = task.trimmed.split(separator: "\n").first.map(String.init) ?? ""
        return line.count > 60 ? String(line.prefix(60)) + "…" : (line.isEmpty ? "Swarm" : line)
    }

    // What the swarm is called wherever it stands beside others.
    package var label: String { name ?? title }

    // The session whose page and sidebar card show the swarm.
    package var owner: UUID { host ?? id }

    package var coordinator: Member? { members.first { $0.role == .coordinator } }

    package func member(named name: String) -> Member? {
        members.first { $0.name == name }
    }

    package func member(session sessionID: UUID) -> Member? {
        members.first { $0.sessionID == sessionID }
    }

    package func member(token: String) -> Member? {
        members.first { $0.token == token }
    }

    package var live: [Member] { members.filter { !$0.removed } }

    // Everyone but the coordinator, in the order they joined.
    package var team: [Member] { members.filter { $0.role != .coordinator } }

    // The team has done its work and gone: every member was removed. A team that only
    // reviewed or researched has nothing to merge, so a merge is not part of it.
    package var isFinished: Bool {
        !team.isEmpty && team.allSatisfy(\.removed)
    }

    // The team has gone, and there is something to hand back: the team's work, or the
    // coordinator's report when it looked into something without a team.
    package var canHandBack: Bool {
        isFinished || (report != nil && team.allSatisfy(\.removed))
    }

    package var finishedAt: Date? {
        isFinished ? team.compactMap(\.removedAt).max() : nil
    }

    // The row of heads, in an order that holds still while the team joins: the
    // coordinator, the workers and the places held for them, then the verifiers. A team
    // that outgrows the wish just gets longer.
    package var seats: [Seat] {
        func seats(_ role: Role, held: Int) -> [Seat] {
            let joined = members.filter { $0.role == role }.map { Seat(id: $0.name, role: role, member: $0.name) }
            let ghosts = (joined.count..<max(joined.count, held)).map {
                Seat(id: "\(role.rawValue)-seat-\($0)", role: role, member: nil)
            }
            return joined + ghosts
        }
        return seats(.coordinator, held: 1) + seats(.worker, held: wish?.workers ?? 0)
            + seats(.verifier, held: wish?.verifier == true ? 1 : 0)
    }

    // Everything merged so far, added up.
    package var mergedTotal: Merge? {
        let merges = team.compactMap(\.merged)
        guard let last = merges.map(\.date).max() else { return nil }
        return merges.reduce(into: Merge(date: last)) { total, merge in
            total.commits += merge.commits
            total.added += merge.added
            total.removed += merge.removed
        }
    }

    // The board in the order things happened: every post, with the joins, merges and
    // removals between them. A member joins before its brief is posted, so at the same
    // moment an event comes first.
    package var feed: [FeedItem] {
        var events: [Event] = []
        for member in team {
            events.append(Event(kind: .joined, member: member.name, agent: member.agent, date: member.joinedAt))
            if let merge = member.merged {
                events.append(Event(kind: .merged, member: member.name, agent: member.agent,
                                    date: merge.date, merge: merge))
            }
            if member.removed, let date = member.removedAt {
                events.append(Event(kind: .removed, member: member.name, agent: member.agent, date: date))
            }
        }
        if let lead = coordinator {
            for (number, stop) in (stops ?? []).enumerated() {
                events.append(Event(kind: .stopped, member: lead.name, agent: lead.agent, date: stop.date,
                                    stopped: stop.members, number: number))
            }
            if let report {
                events.append(Event(kind: .reported, member: lead.name, agent: lead.agent, date: report.date))
            }
        }
        let items = events.map(FeedItem.event) + posts.map(FeedItem.post)
        return items.enumerated()
            .sorted { $0.element.date == $1.element.date ? $0.offset < $1.offset : $0.element.date < $1.element.date }
            .map(\.element)
    }

    // MARK: - Names

    package static func group(of name: String) -> String? {
        guard let dash = name.lastIndex(of: "-") else { return nil }
        let number = name[name.index(after: dash)...]
        guard !number.isEmpty, number.allSatisfy(\.isASCII), number.allSatisfy(\.isNumber),
              dash != name.startIndex else { return nil }
        return String(name[..<dash])
    }

    // A name has to read as a mention, so it is what a mention can hold: lower-case
    // letters, digits and dashes. A name is never handed out twice, even after its member
    // is removed, so an old post can always be read back to the member it meant.
    package func validate(newName name: String) -> Failure? {
        guard !name.isEmpty, name.count <= Self.nameLimit,
              name.allSatisfy({ $0.isASCII && ($0.isLowercase || $0.isNumber || $0 == "-") }),
              name.first != "-", name.last != "-" else {
            return Failure("A name is 1 to \(Self.nameLimit) lower-case letters, digits or dashes, such as \"parser\" or \"fix-2\".")
        }
        guard name != Self.everyone else {
            return Failure("\"\(name)\" is how a post reaches everyone, so no member can be called it.")
        }
        guard member(named: name) == nil else {
            return Failure("There is already a member called @\(name) on this board. Pick another name.")
        }
        guard !live.contains(where: { $0.group == name }) else {
            return Failure("@\(name) already names the group \(name)-1, \(name)-2…. Pick another name.")
        }
        // A mention finds a member before a group, so the group would never be reached.
        if let group = Self.group(of: name), member(named: group) != nil {
            return Failure("@\(group) is already a member, so @\(group) could never reach the group \(name) would join. Pick another name.")
        }
        return nil
    }

    // MARK: - Mentions

    // Every @name in the text, in the order written, each once. An address in an email or
    // a path does not count: the @ has to start a word, after a space or an opening mark.
    package static func mentions(in text: String) -> [String] {
        var found: [String] = []
        let characters = Array(text)
        var index = 0
        while index < characters.count {
            let starts = characters[index] == "@"
                && (index == 0 || characters[index - 1].isWhitespace
                    || "([{\"'`,;:".contains(characters[index - 1]))
            guard starts else { index += 1; continue }
            var end = index + 1
            while end < characters.count,
                  characters[end].isASCII,
                  characters[end].isLetter || characters[end].isNumber || characters[end] == "-" {
                end += 1
            }
            var name = String(characters[(index + 1)..<end]).lowercased()
            // A sentence can end on a name: "ask @parser-".
            while name.hasSuffix("-") { name.removeLast() }
            if !name.isEmpty, !found.contains(name) { found.append(name) }
            index = end
        }
        return found
    }

    // Who a post addressed to these names reaches: a member by name, every member of a
    // numbered group, or everyone for @all. The sender is never among them, and a removed
    // member cannot be reached. A name nobody answers to is an error rather than a post
    // that silently goes nowhere.
    package func recipients(of names: [String], from sender: String) -> Result<[String], Failure> {
        var reached: [String] = []
        var unknown: [String] = []
        func add(_ name: String) {
            if name != sender, !reached.contains(name) { reached.append(name) }
        }
        for name in names {
            if name == Self.everyone {
                live.forEach { add($0.name) }
            } else if let member = member(named: name) {
                if member.removed {
                    unknown.append("@\(name) (removed)")
                } else {
                    add(name)
                }
            } else {
                let group = live.filter { $0.group == name }
                if group.isEmpty { unknown.append("@\(name)") } else { group.forEach { add($0.name) } }
            }
        }
        guard unknown.isEmpty else {
            let names = live.map { "@\($0.name)" }.joined(separator: ", ")
            return .failure(Failure("Nobody on the board answers to \(unknown.joined(separator: ", ")). "
                + "The members are \(names), and @\(Self.everyone) reaches them all."))
        }
        return .success(reached)
    }

    // MARK: - Posting and reading

    // Adds a post and numbers it. The names it is sent to are the ones given plus every
    // @mention in its text, so a post that says who it is for always reaches them.
    @discardableResult
    package mutating func post(from sender: String, text: String, to names: [String] = [],
                       kind: Post.Kind? = nil, at date: Date = Date()) -> Result<Post, Failure> {
        guard let author = member(named: sender), !author.removed else {
            return .failure(Failure("@\(sender) is not on this board."))
        }
        let body = text.trimmed
        guard !body.isEmpty else { return .failure(Failure("A post needs some text.")) }
        let addressed = names.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "@ ")).lowercased() }
            .filter { !$0.isEmpty }
        // A name in the text that nobody answers to is just text, such as @MainActor in
        // code or a brief that says to report to a member not added yet. It is refused
        // only when the post would reach no one else, which is how a typo shows up.
        let mentioned = Self.mentions(in: body)
        let answered = mentioned.filter { (try? recipients(of: [$0], from: "").get()) != nil }
        var wanted: [String] = []
        for name in addressed + (addressed.isEmpty && answered.isEmpty ? mentioned : answered)
        where !wanted.contains(name) {
            wanted.append(name)
        }
        guard !wanted.isEmpty else {
            return .failure(Failure("Say who the post is for with @name, a group such as @fix, or @\(Self.everyone)."))
        }
        switch recipients(of: wanted, from: sender) {
        case .failure(let failure):
            return .failure(failure)
        case .success(let reached):
            guard !reached.isEmpty else {
                return .failure(Failure("That post only reaches you. Address another member."))
            }
            // A verifier left to itself keeps finding one more thing, and every round
            // costs a worker turn and a fresh build. Past the cap the coordinator decides.
            if kind == .problem, author.role == .verifier,
               let capped = reached.first(where: { problemRounds(to: $0) >= Self.problemRounds }) {
                return .failure(Failure("@\(capped) has already had \(Self.problemRounds) rounds of problems. "
                    + "Sign off to @\(Self.coordinatorName) with what is still open listed as notes, "
                    + "or post it to @\(Self.coordinatorName) alone as a problem so it can decide."))
            }
            let post = Post(number: (posts.last?.number ?? 0) + 1, from: sender, to: reached,
                            text: body, date: date, kind: kind)
            // The sender's cursor stays put: a member that posts mid-turn has not been
            // given what was posted to it since the turn began.
            posts.append(post)
            return .success(post)
        }
    }

    package static let problemRounds = 2

    // How many problem posts a verifier has sent a worker. The coordinator is never
    // counted, since a problem raised to it is how the cap hands it the call.
    package func problemRounds(to name: String) -> Int {
        guard member(named: name)?.role == .worker else { return 0 }
        return posts.filter { post in
            post.kind == .problem && post.to.contains(name) && member(named: post.from)?.role == .verifier
        }.count
    }

    package func unread(for name: String) -> [Post] {
        guard let member = member(named: name) else { return [] }
        return posts.filter { $0.number > member.readThrough && $0.to.contains(name) }
    }

    package mutating func markRead(_ name: String, through number: Int) {
        guard let index = members.firstIndex(where: { $0.name == name }) else { return }
        members[index].readThrough = max(members[index].readThrough, number)
    }

    // The person stopped these members' turns. The coordinator is marked even when its
    // own turn was not running, since it is the one that has to set the team going again.
    package mutating func recordStop(of names: [String], at date: Date = Date()) {
        guard !names.isEmpty else { return }
        stops = (stops ?? []) + [Stop(date: date, members: names)]
        for index in members.indices
        where names.contains(members[index].name) || members[index].role == .coordinator {
            members[index].stoppedAt = members[index].stoppedAt ?? date
        }
    }

    // What a member is told at the start of its next turn about the stops it has not
    // heard of, or nil when there are none.
    package func stopNote(for name: String) -> String? {
        guard let member = member(named: name), let since = member.stoppedAt else { return nil }
        let time = since.formatted(date: .omitted, time: .shortened)
        guard member.role == .coordinator else {
            return "The person stopped your last turn at \(time) before it ended, so its work may be half done. "
                + "Check where you got to before you carry on."
        }
        var stopped: [String] = []
        for stop in stops ?? [] where stop.date >= since {
            for name in stop.members where !stopped.contains(name) { stopped.append(name) }
        }
        let others = stopped.filter { $0 != name }.map { "@\($0)" }
        let whose = others.isEmpty ? "your own turn" : others.joined(separator: ", ")
            + (stopped.contains(name) ? " and your own turn" : "")
        return "The person stopped the swarm at \(time), cutting off \(whose). That work may be half done. "
            + "A stopped member stays stopped until a new post names it. Unless the person says otherwise, "
            + "check where each one got to and post what it should do next."
    }

    package mutating func clearStop(of name: String) {
        guard let index = members.firstIndex(where: { $0.name == name }) else { return }
        members[index].stoppedAt = nil
    }

    // MARK: - Notices

    @discardableResult
    package mutating func pin(from sender: String, text: String, untilTurnEnds: Bool = false,
                              at date: Date = Date()) -> Result<Notice, Failure> {
        guard let author = member(named: sender), !author.removed else {
            return .failure(Failure("@\(sender) is not on this board."))
        }
        let body = text.trimmed
        guard !body.isEmpty else { return .failure(Failure("A notice needs some text.")) }
        let number = (lastNotice ?? 0) + 1
        let notice = Notice(number: number, from: sender, text: body, date: date, untilTurnEnds: untilTurnEnds)
        lastNotice = number
        notices = (notices ?? []) + [notice]
        return .success(notice)
    }

    // A member takes down its own notices. The coordinator can take down anyone's, so a
    // notice left by a member that moved on does not hold the team up.
    @discardableResult
    package mutating func unpin(_ number: Int, by name: String) -> Result<Notice, Failure> {
        guard let notice = notices?.first(where: { $0.number == number }) else {
            return .failure(Failure("There is no notice #\(number) up on the board."))
        }
        guard notice.from == name || member(named: name)?.role == .coordinator else {
            return .failure(Failure("Notice #\(number) is @\(notice.from)'s. Only it or @\(Self.coordinatorName) can take it down."))
        }
        notices?.removeAll { $0.number == number }
        return .success(notice)
    }

    // Takes down a member's notices: only the ones meant to last its turn, or all of them.
    // Says whether any came down.
    @discardableResult
    package mutating func clearNotices(of name: String, onlyTurnClaims: Bool) -> Bool {
        let before = notices?.count ?? 0
        notices?.removeAll { $0.from == name && (!onlyTurnClaims || $0.untilTurnEnds) }
        return (notices?.count ?? 0) != before
    }

    // How the notices are read out to an agent. Whether the author has a turn running is
    // said too, since a claim on a test run from a member that is not working is stale.
    package func noticeboard(isWorking: (String) -> Bool, now: Date = Date()) -> String? {
        guard let notices, !notices.isEmpty else { return nil }
        let lines = notices.map { notice in
            let minutes = Int(now.timeIntervalSince(notice.date) / 60)
            let age = minutes < 1 ? "just now" : "\(minutes) min ago"
            let state = isWorking(notice.from) ? "working" : "not working"
            return "#\(notice.number) @\(notice.from) (\(state), pinned \(age))\n\(notice.text)"
        }
        return "Pinned notices:\n\n" + lines.joined(separator: "\n\n")
    }

    package mutating func add(_ member: Member) {
        members.append(member)
    }

    package mutating func remove(_ name: String, at date: Date = Date()) {
        guard let index = members.firstIndex(where: { $0.name == name }), !members[index].removed else { return }
        members[index].removed = true
        members[index].removedAt = date
        clearNotices(of: name, onlyTurnClaims: false)
    }

    // Records what a merge brought in. A member merged twice keeps the sum.
    package mutating func recordMerge(of name: String, commits: Int, added: Int, removed: Int, at date: Date = Date()) {
        guard let index = members.firstIndex(where: { $0.name == name }) else { return }
        var merge = members[index].merged ?? Merge(date: date)
        merge.date = date
        merge.commits += commits
        merge.added += added
        merge.removed += removed
        members[index].merged = merge
    }

    // How a run of posts is read out to an agent: number, sender, who it reached, then the
    // words, oldest first.
    package static func transcript(of posts: [Post]) -> String {
        posts.map { post in
            let to = post.to.map { "@\($0)" }.joined(separator: ", ")
            return "#\(post.number) @\(post.from) → \(to)\n\(post.text)"
        }.joined(separator: "\n\n")
    }
}
