import Foundation
import Testing
@testable import MenuBarApp
@testable import StationCore

struct GitBlameTests {
    private static let first = String(repeating: "a", count: 40)
    private static let second = String(repeating: "b", count: 40)

    private func blame(_ marks: [BlameMark], _ text: String) -> FileBlame {
        FileBlame(marks: marks, text: GitBlame.lines(of: text))
    }

    @Test func incrementalOutputIsReadIntoMarksAndCommits() {
        let output = """
        \(Self.first) 1 1 2
        author Marta Figueiredo
        author-mail <marta@example.com>
        author-time 1707905520
        author-tz +0000
        summary Add infra config (#12)
        filename infra.yaml
        \(Self.second) 3 4 1
        author renovate[bot]
        author-time 1764741720
        summary Upgrade Aurora Postgres
        filename infra.yaml
        \(GitBlame.uncommittedHash) 3 3 1
        author Not Committed Yet
        filename infra.yaml
        \(Self.first) 5 5 1
        filename infra.yaml
        """
        let blame = GitBlame.parse(output, lineCount: 5)

        #expect(blame.marks == [.commit(Self.first), .commit(Self.first), .uncommitted,
                                .commit(Self.second), .commit(Self.first)])
        #expect(blame.commits.count == 2)
        let commit = blame.commits[Self.first]
        #expect(commit?.author == "Marta Figueiredo")
        #expect(commit?.date == Date(timeIntervalSince1970: 1_707_905_520))
        #expect(commit?.summary == "Add infra config (#12)")
        #expect(commit?.pullRequest == 12)
        #expect(commit?.shortAuthor == "Figueiredo")
        #expect(blame.commits[Self.second]?.shortAuthor == "renovate")
        #expect(blame.commits[Self.second]?.pullRequest == nil)
    }

    @Test func aMergeCommitNamesItsPullRequest() {
        #expect(BlameCommit(hash: Self.first, summary: "Merge pull request #624 from team/branch").pullRequest == 624)
        #expect(BlameCommit(hash: Self.first, summary: "Fix #12 in the parser").pullRequest == nil)
    }

    @Test func linesAreCountedTheWayGitCountsThem() {
        #expect(GitBlame.lines(of: "one\ntwo\n") == ["one", "two"])
        #expect(GitBlame.lines(of: "one\ntwo") == ["one", "two"])
        #expect(GitBlame.lines(of: "one\n\n") == ["one", ""])
        #expect(GitBlame.lines(of: "").isEmpty)
    }

    @Test func aRealFileIsBlamedLineByLine() async throws {
        let repo = try GitRepo()
        try repo.write("notes.txt", "one\ntwo\nthree\n")
        try repo.commit("Add notes (#7)")
        try repo.write("notes.txt", "one\nTWO\nthree\n")

        guard case .ready(let blame) = await GitBlame.read(repo.url.appendingPathComponent("notes.txt")) else {
            Issue.record("blame was not read")
            return
        }
        #expect(blame.marks == [.commit(repo.head), .uncommitted, .commit(repo.head)])
        #expect(blame.text == ["one", "TWO", "three"])
        let commit = try #require(blame.commits[repo.head])
        #expect(commit.summary == "Add notes (#7)")
        #expect(commit.pullRequest == 7)
        #expect(!commit.author.isEmpty)
        #expect(abs(commit.date.timeIntervalSinceNow) < 600)
    }

    @Test func aFileGitWasNeverGivenIsNew() async throws {
        let repo = try GitRepo()
        try repo.write("fresh.txt", "one\ntwo\n")
        let reading = await GitBlame.read(repo.url.appendingPathComponent("fresh.txt"))
        #expect(reading == .ready(FileBlame(marks: [.newFile, .newFile], text: ["one", "two"])))

        let empty = try GitRepo(initialCommit: false)
        try empty.write("first.txt", "one\n")
        guard case .ready(let blame) = await GitBlame.read(empty.url.appendingPathComponent("first.txt")) else {
            Issue.record("a repository with no commit should read as new")
            return
        }
        #expect(blame.marks == [.newFile])
    }

    @Test func aFileOutsideARepositorySaysWhy() async throws {
        let scratch = ScratchDirectory(prefix: "blame-plain")
        let file = scratch.url.appendingPathComponent("plain.txt")
        try "one\n".write(to: file, atomically: true, encoding: .utf8)
        guard case .unavailable(let reason) = await GitBlame.read(file) else {
            Issue.record("a plain folder has no blame")
            return
        }
        #expect(reason == "plain.txt is not in a git repository.")
    }

    @Test func anEditedLineTurnsUncommittedAndTheRestKeepTheirMarks() {
        let old = blame([.commit("a"), .commit("b"), .commit("b"), .commit("c")], "one\ntwo\nthree\nfour\n")

        #expect(GitBlame.carry(old, to: ["one", "two", "three", "four"]) == old.marks)
        #expect(GitBlame.carry(old, to: ["one", "TWO", "three", "four"])
                == [.commit("a"), .uncommitted, .commit("b"), .commit("c")])
        #expect(GitBlame.carry(old, to: ["one", "two", "new", "three", "four"])
                == [.commit("a"), .commit("b"), .uncommitted, .commit("b"), .commit("c")])
        #expect(GitBlame.carry(old, to: ["one", "four"]) == [.commit("a"), .commit("c")])
        #expect(GitBlame.carry(old, to: ["zero", "one", "two", "three", "four", "five"])
                == [.uncommitted, .commit("a"), .commit("b"), .commit("b"), .commit("c"), .uncommitted])
        #expect(GitBlame.carry(old, to: []).isEmpty)
    }

    @Test func linesKeptInsideARewrittenMiddleKeepTheirMarks() {
        let old = blame([.commit("a"), .commit("b"), .commit("c"), .commit("d"), .commit("e")], "1\n2\n3\n4\n5\n")
        #expect(GitBlame.carry(old, to: ["1", "x", "3", "y", "z", "5"])
                == [.commit("a"), .uncommitted, .commit("c"), .uncommitted, .uncommitted, .commit("e")])
    }

    @Test func aNewFileStaysNewWhileItIsEdited() {
        let old = blame([.newFile, .newFile], "one\ntwo\n")
        #expect(GitBlame.carry(old, to: ["one", "two", "three"]) == [.newFile, .newFile, .newFile])
    }

    @Test func aBlameThatDoesNotFitItsTextMarksEveryLineUncommitted() {
        let old = FileBlame(marks: [.commit("a")], text: ["one", "two"])
        #expect(GitBlame.carry(old, to: ["one", "two"]) == [.uncommitted, .uncommitted])
    }

    @Test func neighbouringLinesOfOneCommitShareARun() {
        let runs = GitBlame.runs(of: [.commit("a"), .commit("a"), .uncommitted, .commit("a"), .commit("b"), .commit("b")])
        #expect(runs == [BlameRun(mark: .commit("a"), start: 0, count: 2),
                         BlameRun(mark: .uncommitted, start: 2, count: 1),
                         BlameRun(mark: .commit("a"), start: 3, count: 1),
                         BlameRun(mark: .commit("b"), start: 4, count: 2)])
        #expect(runs[3].lines == 4..<6)
        #expect(GitBlame.runs(of: []).isEmpty)
    }

    @Test func aRailIsStrongerTheNewerItsCommit() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func step(daysAgo days: Double) -> Int {
            GitBlame.heatStep(of: now.addingTimeInterval(-days * 86_400), now: now)
        }
        #expect([0, 14, 15, 90, 91, 365, 366, 730, 731, 4_000].map(step) == [0, 0, 1, 1, 2, 2, 3, 3, 4, 4])
        #expect(BlameMetrics.heat.count == GitBlame.heatDays.count + 1)
        #expect(BlameMetrics.heat == BlameMetrics.heat.sorted(by: >))
    }

    @Test func onlyAGitHubOriginGetsANewPullRequestPage() {
        #expect(GitBlame.newPullRequestPage(origin: "git@github.com:teya/portal.git", base: "main", branch: "fix/login")
                == URL(string: "https://github.com/teya/portal/compare/main...fix/login?expand=1"))
        #expect(GitBlame.newPullRequestPage(origin: "git@gitlab.com:teya/portal.git", base: "main", branch: "fix") == nil)
    }

    @Test func onlyAGitHubOriginGetsACommitPage() {
        let page = URL(string: "https://github.com/teya/portal/commit/abc123")
        #expect(GitBlame.commitPage(origin: "git@github.com:teya/portal.git", hash: "abc123") == page)
        #expect(GitBlame.commitPage(origin: "https://github.com/teya/portal.git", hash: "abc123") == page)
        #expect(GitBlame.commitPage(origin: "https://github.com/teya/portal/", hash: "abc123") == page)
        #expect(GitBlame.commitPage(origin: "https://token@github.com/teya/portal", hash: "abc123") == page)
        #expect(GitBlame.commitPage(origin: "ssh://git@github.com/teya/portal.git", hash: "abc123") == page)
        #expect(GitBlame.commitPage(origin: "git@gitlab.com:teya/portal.git", hash: "abc123") == nil)
        #expect(GitBlame.commitPage(origin: "/Users/someone/portal", hash: "abc123") == nil)
        #expect(GitBlame.commitPage(origin: "", hash: "abc123") == nil)
    }

    @Test func aCommitsBodyAndSizeAreReadFromShow() async throws {
        let parsed = GitBlame.details(from: "The Tuesday window overlapped.\n\nSunday is quiet.\n\0\n 3 files changed, 6 insertions(+), 1 deletion(-)\n")
        #expect(parsed == BlameCommitDetails(body: "The Tuesday window overlapped.\n\nSunday is quiet.",
                                             added: 6, removed: 1, files: 3))
        #expect(GitBlame.details(from: "\0\n 1 file changed, 2 insertions(+)\n")
                == BlameCommitDetails(body: "", added: 2, removed: 0, files: 1))

        let repo = try GitRepo()
        try repo.write("a.txt", "one\ntwo\n")
        try repo.git("add", "-A")
        try repo.git("commit", "-qm", "Add a file", "-m", "Because one was needed.")
        let details = await GitBlame.details(of: repo.head, in: repo.url)
        #expect(details == BlameCommitDetails(body: "Because one was needed.", added: 2, removed: 0, files: 1))
    }

    @Test func theLastChangeToAPathIsItsNewestCommit() async throws {
        let repo = try GitRepo()
        try repo.write("docs/guide.md", "one\n")
        try repo.commit("Add the guide")
        let older = repo.head
        try repo.write("src/main.swift", "print(1)\n")
        try repo.commit("Add main")
        try repo.write("scratch.txt", "not committed")

        #expect(await GitBlame.lastChange(of: repo.url.appendingPathComponent("docs"))?.hash == older)
        let main = await GitBlame.lastChange(of: repo.url.appendingPathComponent("src/main.swift"))
        #expect(main?.hash == repo.head)
        #expect(main?.summary == "Add main")
        #expect(await GitBlame.lastChange(of: repo.url.appendingPathComponent("scratch.txt")) == nil)
    }
}
