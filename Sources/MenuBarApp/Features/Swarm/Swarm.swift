import Foundation

// A team of sessions working one task together. The session the person started it in is
// the coordinator; it adds workers and verifiers, each a session of its own, and every
// member talks to the others on one shared board. Nothing is said privately, so the
// board is the whole record of who was asked to do what and what came back.
//
// This is the board itself: who is on it, what was posted, and who each post reaches.
// Running the members and answering their tool calls is SwarmStore's.
struct Swarm: Identifiable, Codable, Equatable, Sendable {
    enum Role: String, Codable, Sendable, CaseIterable {
        case coordinator, worker, verifier
    }

    // What a member is doing, as the Members tab groups it. Waiting costs nothing: the
    // member has no turn running and only a post that names it starts one.
    enum MemberState: String, Codable, Sendable {
        case active, waiting, killed
    }

    struct Member: Identifiable, Codable, Equatable, Sendable {
        var name: String
        var role: Role
        var sessionID: UUID
        var agent: AgentKind
        var model: String?
        // The secret part of the address the member's board tools answer on. It is what
        // tells the board which member is calling, so it is never shown.
        var token: String
        // The newest post the member has been shown. Posts after it that name the member
        // are its unread ones.
        var readThrough = 0
        var removed = false
        var joinedAt = Date()

        var id: String { name }

        // The group a numbered member belongs to: "fix-2" is one of "@fix".
        var group: String? { Swarm.group(of: name) }

        // Removed is the one state the board keeps itself. The rest is whether a turn
        // is running, which only the runner knows.
        func state(busy: Bool) -> MemberState {
            if removed { return .killed }
            return busy ? .active : .waiting
        }
    }

    struct Post: Identifiable, Codable, Equatable, Sendable {
        var number: Int
        var from: String
        // Every member the post reached, after groups and @all were opened up.
        var to: [String]
        var text: String
        var date: Date

        var id: Int { number }
    }

    struct Failure: Error, Equatable, Sendable {
        let message: String
        init(_ message: String) { self.message = message }
    }

    static let everyone = "all"
    static let coordinatorName = "coordinator"
    static let nameLimit = 32

    // The coordinator's session id, which is also how a session finds the swarm it leads.
    var id: UUID
    var task: String
    var createdAt = Date()
    var members: [Member] = []
    var posts: [Post] = []

    init(id: UUID, task: String, coordinator: Member, createdAt: Date = Date()) {
        self.id = id
        self.task = task
        self.createdAt = createdAt
        members = [coordinator]
    }

    // A short name for the header, cut from the task the swarm was given.
    var title: String {
        let line = task.trimmed.split(separator: "\n").first.map(String.init) ?? ""
        return line.count > 60 ? String(line.prefix(60)) + "…" : (line.isEmpty ? "Swarm" : line)
    }

    var coordinator: Member? { members.first { $0.role == .coordinator } }

    func member(named name: String) -> Member? {
        members.first { $0.name == name }
    }

    func member(session sessionID: UUID) -> Member? {
        members.first { $0.sessionID == sessionID }
    }

    func member(token: String) -> Member? {
        members.first { $0.token == token }
    }

    var live: [Member] { members.filter { !$0.removed } }

    // MARK: - Names

    static func group(of name: String) -> String? {
        guard let dash = name.lastIndex(of: "-") else { return nil }
        let number = name[name.index(after: dash)...]
        guard !number.isEmpty, number.allSatisfy(\.isASCII), number.allSatisfy(\.isNumber),
              dash != name.startIndex else { return nil }
        return String(name[..<dash])
    }

    // A name has to read as a mention, so it is what a mention can hold: lower-case
    // letters, digits and dashes. A name is never handed out twice, even after its member
    // is removed, so an old post can always be read back to the member it meant.
    func validate(newName name: String) -> Failure? {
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
    static func mentions(in text: String) -> [String] {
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
    func recipients(of names: [String], from sender: String) -> Result<[String], Failure> {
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
    mutating func post(from sender: String, text: String, to names: [String] = [],
                       at date: Date = Date()) -> Result<Post, Failure> {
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
            let post = Post(number: (posts.last?.number ?? 0) + 1, from: sender, to: reached,
                            text: body, date: date)
            // The sender's cursor stays put: a member that posts mid-turn has not been
            // given what was posted to it since the turn began.
            posts.append(post)
            return .success(post)
        }
    }

    func unread(for name: String) -> [Post] {
        guard let member = member(named: name) else { return [] }
        return posts.filter { $0.number > member.readThrough && $0.to.contains(name) }
    }

    mutating func markRead(_ name: String, through number: Int) {
        guard let index = members.firstIndex(where: { $0.name == name }) else { return }
        members[index].readThrough = max(members[index].readThrough, number)
    }

    // The newest post a member wrote, for the Members tab.
    func latestPost(by name: String) -> Post? {
        posts.last { $0.from == name }
    }

    mutating func add(_ member: Member) {
        members.append(member)
    }

    mutating func remove(_ name: String) {
        guard let index = members.firstIndex(where: { $0.name == name }) else { return }
        members[index].removed = true
    }

    // How a run of posts is read out to an agent: number, sender, who it reached, then the
    // words, oldest first.
    static func transcript(of posts: [Post]) -> String {
        posts.map { post in
            let to = post.to.map { "@\($0)" }.joined(separator: ", ")
            return "#\(post.number) @\(post.from) → \(to)\n\(post.text)"
        }.joined(separator: "\n\n")
    }
}
