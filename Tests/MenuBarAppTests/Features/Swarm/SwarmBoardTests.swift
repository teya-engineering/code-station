import Foundation
import Testing
@testable import MenuBarApp
@testable import StationCore

// The board's own rules: who a post reaches, how posts are numbered, and what each
// member has still to read.
struct SwarmBoardTests {
    private static func member(_ name: String, _ role: Swarm.Role = .worker) -> Swarm.Member {
        Swarm.Member(name: name, role: role, sessionID: UUID(), agent: .claudeCode, token: name + "-token")
    }

    private func board(_ names: [String]) -> Swarm {
        var swarm = Swarm(id: UUID(), task: "Fix the parser and the API",
                          coordinator: Self.member(Swarm.coordinatorName, .coordinator))
        for name in names { swarm.add(Self.member(name)) }
        return swarm
    }

    @Test func postsAreNumberedInTheOrderTheyArrive() throws {
        var swarm = board(["parser", "api"])
        let first = try swarm.post(from: "coordinator", text: "@parser start", at: Date(timeIntervalSince1970: 20)).get()
        let second = try swarm.post(from: "parser", text: "@api the type changed").get()
        let third = try swarm.post(from: "api", text: "@coordinator done").get()
        #expect([first.number, second.number, third.number] == [Int](1...3))
        #expect(swarm.posts.map(\.from) == ["coordinator", "parser", "api"])
    }

    @Test func aMentionReachesOnlyThatMember() throws {
        var swarm = board(["parser", "api", "verifier"])
        let post = try swarm.post(from: "coordinator", text: "Over to you @api, then tell @verifier.").get()
        #expect(post.to == ["api", "verifier"])
        #expect(swarm.unread(for: "parser").isEmpty)
        #expect(swarm.unread(for: "api").map(\.number) == [post.number])
    }

    @Test func aGroupReachesEveryNumberedMemberAndNoOneElse() throws {
        var swarm = board(["fix-1", "fix-2", "fix-10", "fixer", "verifier"])
        let post = try swarm.post(from: "coordinator", text: "@fix pick up your package").get()
        #expect(post.to == ["fix-1", "fix-2", "fix-10"])
    }

    @Test func allReachesEveryoneButTheSender() throws {
        var swarm = board(["parser", "api"])
        let post = try swarm.post(from: "parser", text: "@all I renamed Token to Lexeme").get()
        #expect(post.to == ["coordinator", "api"])
    }

    @Test func namesGivenOutsideTheTextAreAddressedToo() throws {
        var swarm = board(["parser", "api"])
        let post = try swarm.post(from: "coordinator", text: "Your brief follows.", to: ["@parser"]).get()
        #expect(post.to == ["parser"])
    }

    // The coordinator briefs each worker as it adds it, so a brief names members that do
    // not exist yet, and posts quote code full of attributes.
    @Test func aNameNobodyAnswersToInTheTextIsJustText() throws {
        var swarm = board(["parser", "api"])
        let brief = try swarm.post(from: "coordinator", text: "Mark it @MainActor, then report to @verifier.",
                                   to: ["parser"]).get()
        #expect(brief.to == ["parser"])
        let note = try swarm.post(from: "parser", text: "@api the @Observable store moved").get()
        #expect(note.to == ["api"])
    }

    @Test func anAddressInsideAWordIsNotAMention() {
        #expect(Swarm.mentions(in: "mail me at dev@parser.io or see /tmp/@api") == [])
        #expect(Swarm.mentions(in: "@Parser, then @api-tests. Ask @fix-") == ["parser", "api-tests", "fix"])
    }

    @Test func aPostToNobodyIsRefusedRatherThanLost() {
        var swarm = board(["parser"])
        #expect(throws: Swarm.Failure.self) { try swarm.post(from: "coordinator", text: "@pasrer go").get() }
        #expect(throws: Swarm.Failure.self) { try swarm.post(from: "coordinator", text: "no one named").get() }
        #expect(throws: Swarm.Failure.self) { try swarm.post(from: "parser", text: "@parser note to self").get() }
        #expect(swarm.posts.isEmpty)
    }

    @Test func aRemovedMemberCanNoLongerBeReachedOrPost() throws {
        var swarm = board(["fix-1", "fix-2"])
        swarm.remove("fix-1")
        #expect(throws: Swarm.Failure.self) { try swarm.post(from: "coordinator", text: "@fix-1 again").get() }
        #expect(try swarm.post(from: "coordinator", text: "@fix next").get().to == ["fix-2"])
        #expect(throws: Swarm.Failure.self) { try swarm.post(from: "fix-1", text: "@coordinator hi").get() }
    }

    @Test func readingMovesOnlyThatMembersCursor() throws {
        var swarm = board(["parser", "api"])
        try swarm.post(from: "coordinator", text: "@all kickoff").get()
        let second = try swarm.post(from: "coordinator", text: "@parser just you").get()
        swarm.markRead("parser", through: second.number)
        #expect(swarm.unread(for: "parser").isEmpty)
        #expect(swarm.unread(for: "api").map(\.number) == [1])
        // Posting mid-turn is not reading: what was posted to it still waits for it.
        try swarm.post(from: "api", text: "@coordinator on it").get()
        #expect(swarm.unread(for: "api").map(\.number) == [1])
    }

    @Test func namesMustReadAsMentionsAndNeverBeReused() {
        var swarm = board(["fix-1"])
        #expect(swarm.validate(newName: "api-tests") == nil)
        #expect(swarm.validate(newName: "API") != nil)
        #expect(swarm.validate(newName: "all") != nil)
        #expect(swarm.validate(newName: "fix") != nil, "would shadow the fix group")
        #expect(swarm.validate(newName: "fix-1") != nil)
        swarm.remove("fix-1")
        #expect(swarm.validate(newName: "fix-1") != nil, "old posts still name it")
    }

    @Test func aNumberedNameCannotJoinAGroupAMemberAlreadyAnswersTo() {
        let swarm = board(["fix"])
        #expect(swarm.validate(newName: "fix-1") != nil, "@fix would reach the member, never the group")
        #expect(swarm.validate(newName: "parser-1") == nil)
    }

    @Test func aVerifierRaisesProblemsWithAWorkerOnlyUpToTheCapThenTheCoordinatorDecides() throws {
        var swarm = board(["parser", "api"])
        swarm.add(Self.member("verifier", .verifier))
        for round in 1...Swarm.problemRounds {
            try swarm.post(from: "verifier", text: "@parser round \(round)", kind: .problem).get()
        }
        #expect(swarm.problemRounds(to: "parser") == Swarm.problemRounds)
        #expect(throws: Swarm.Failure.self) {
            try swarm.post(from: "verifier", text: "@parser one more thing", kind: .problem).get()
        }
        #expect(throws: Swarm.Failure.self, "a capped worker cannot be reached by copying in someone else") {
            try swarm.post(from: "verifier", text: "@parser @coordinator still broken", kind: .problem).get()
        }
        // The other ways forward stay open: a note, a sign-off, raising it with the
        // coordinator, and problems with a worker that has not hit the cap.
        try swarm.post(from: "verifier", text: "@parser a note").get()
        try swarm.post(from: "verifier", text: "@coordinator still broken", kind: .problem).get()
        try swarm.post(from: "verifier", text: "@coordinator passes with notes", kind: .signOff).get()
        try swarm.post(from: "verifier", text: "@api first round", kind: .problem).get()
        #expect(swarm.problemRounds(to: "coordinator") == 0)
    }

    @Test func onlyAVerifiersProblemsCountTowardTheCap() throws {
        var swarm = board(["parser", "api"])
        for _ in 0...Swarm.problemRounds {
            try swarm.post(from: "api", text: "@parser your type broke mine", kind: .problem).get()
        }
        #expect(swarm.problemRounds(to: "parser") == 0)
    }

    @Test func aMembersStateFollowsItsTurnUntilItIsRemoved() {
        var member = Self.member("parser")
        #expect(member.state(busy: true) == .active)
        #expect(member.state(busy: false) == .waiting)
        member.removed = true
        #expect(member.state(busy: true) == .killed)
    }

    // MARK: - Notices

    @Test func aNoticeWakesNobodyAndNumbersAreNeverReused() throws {
        var swarm = board(["parser", "api"])
        let first = try swarm.pin(from: "parser", text: "Running the full suite").get()
        try swarm.unpin(first.number, by: "parser").get()
        let second = try swarm.pin(from: "api", text: "Port 8080 is mine").get()
        #expect(second.number == first.number + 1)
        #expect(swarm.posts.isEmpty)
        #expect(swarm.unread(for: "api").isEmpty && swarm.unread(for: "coordinator").isEmpty)
        let again = swarm.unpin(first.number, by: "parser")
        #expect(throws: Swarm.Failure.self) { try again.get() }
    }

    @Test func onlyTheAuthorOrTheCoordinatorTakesANoticeDown() throws {
        var swarm = board(["parser", "api"])
        let notice = try swarm.pin(from: "parser", text: "Running the full suite").get()
        let refused = swarm.unpin(notice.number, by: "api")
        #expect(throws: Swarm.Failure.self) { try refused.get() }
        try swarm.unpin(notice.number, by: "coordinator").get()
        #expect(swarm.notices?.isEmpty == true)
    }

    @Test func aNoticeNeedsTextAndALiveAuthor() {
        var swarm = board(["parser"])
        let blank = swarm.pin(from: "parser", text: "  ")
        #expect(throws: Swarm.Failure.self) { try blank.get() }
        swarm.remove("parser")
        let gone = swarm.pin(from: "parser", text: "hello")
        #expect(throws: Swarm.Failure.self) { try gone.get() }
    }

    @Test func aTurnClaimComesDownAtTheTurnsEndAndAFactStays() throws {
        var swarm = board(["parser"])
        try swarm.pin(from: "parser", text: "Running the full suite", untilTurnEnds: true).get()
        try swarm.pin(from: "parser", text: "Token is now Lexeme").get()
        let cleared = swarm.clearNotices(of: "parser", onlyTurnClaims: true)
        #expect(cleared)
        #expect(swarm.notices?.map(\.text) == ["Token is now Lexeme"])
        let clearedAgain = swarm.clearNotices(of: "parser", onlyTurnClaims: true)
        #expect(!clearedAgain)
    }

    @Test func aRemovedMembersNoticesGoWithIt() throws {
        var swarm = board(["parser", "api"])
        try swarm.pin(from: "parser", text: "Port 8080 is mine").get()
        try swarm.pin(from: "api", text: "Port 9090 is mine").get()
        swarm.remove("parser")
        #expect(swarm.notices?.map(\.from) == ["api"])
    }

    @Test func theNoticeboardSaysWhoIsStillWorking() throws {
        var swarm = board(["parser", "api"])
        #expect(swarm.noticeboard(isWorking: { _ in true }) == nil)
        let start = Date(timeIntervalSince1970: 1000)
        try swarm.pin(from: "parser", text: "Running the full suite", at: start).get()
        try swarm.pin(from: "api", text: "Port 9090 is mine", at: start).get()
        let text = try #require(swarm.noticeboard(isWorking: { $0 == "parser" }, now: start.addingTimeInterval(600)))
        #expect(text.contains("#1 @parser (working, pinned 10 min ago)\nRunning the full suite"))
        #expect(text.contains("#2 @api (not working, pinned 10 min ago)"))
    }

    @Test func aBoardSavedBeforeNoticesStillLoads() throws {
        var swarm = board(["parser"])
        swarm.notices = nil
        swarm.lastNotice = nil
        let decoded = try JSONDecoder().decode(Swarm.self, from: JSONEncoder().encode(swarm))
        #expect(decoded.notices == nil)
    }
}
