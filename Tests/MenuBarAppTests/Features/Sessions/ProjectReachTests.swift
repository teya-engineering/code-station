import Foundation
import Testing
@testable import MenuBarApp
@testable import StationCore

// A session's agent often carries a fix into a sibling repository. The suggestion to take
// that project into the session is only worth showing when the agent really worked there,
// so a wrong reading costs either a nag or a missed project.
struct ProjectReachTests {

    // A lead project, another project the app knows, and an unrelated folder, as real
    // folders so the paths resolve the way they do in the app.
    private struct Layout {
        let root: String
        let lead: String
        let other: String
        let otherID = UUID()

        var context: ProjectReach.Context {
            .init(candidates: [.init(id: otherID, path: other)], sessionRoots: [lead],
                  workingDirectory: lead)
        }
    }

    private func withLayout(_ body: (Layout) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("reach-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for name in ["lead/.git", "other/.git", "other/src"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(name),
                                                    withIntermediateDirectories: true)
        }
        let path = root.resolvingSymlinksInPath().path
        try body(Layout(root: path, lead: path + "/lead", other: path + "/other"))
    }

    private func call(_ name: String, _ input: [String: Any], result: String = "ok") -> ToolUse {
        let data = try! JSONSerialization.data(withJSONObject: input)
        return ToolUse(id: UUID().uuidString, name: name, input: String(decoding: data, as: UTF8.self),
                       result: result)
    }

    private func bash(_ command: String, result: String = "") -> ToolUse {
        call("Bash", ["command": command], result: result)
    }

    // Each inner list is one turn: a prompt, then a reply holding those calls.
    private func transcript(_ turns: [[ToolUse]]) -> [ChatMessage] {
        turns.flatMap { tools in
            [ChatMessage(role: .user, text: "go"), ChatMessage(role: .assistant, tools: tools)]
        }
    }

    @Test func anEditInAnotherProjectIsSuggested() throws {
        try withLayout { layout in
            let hits = ProjectReach.suggestions(
                in: transcript([[call("Edit", ["file_path": layout.other + "/src/a.swift"])]]),
                context: layout.context)
            #expect(hits.count == 1)
            #expect(hits.first?.projectID == layout.otherID)
            #expect(hits.first?.strongest == .change)
            #expect(hits.first?.checkout == layout.other)
            #expect(hits.first?.madeWorktree == false)
        }
    }

    @Test func workInsideTheSessionsOwnFoldersSaysNothing() throws {
        try withLayout { layout in
            let hits = ProjectReach.scan(
                transcript([[call("Edit", ["file_path": layout.lead + "/a.swift"]),
                             bash("git commit -m fix")]]),
                context: layout.context)
            #expect(hits.isEmpty)
        }
    }

    @Test func aFailedEditCountsForNothing() throws {
        try withLayout { layout in
            var edit = call("Edit", ["file_path": layout.other + "/src/a.swift"])
            edit.isError = true
            #expect(ProjectReach.scan(transcript([[edit]]), context: layout.context).isEmpty)
        }
    }

    // Looking around a sibling repository is what an investigation does. Only a lot of
    // reading, over several files and more than one turn, says the session works there.
    @Test func readsAloneNeedToAddUp() throws {
        try withLayout { layout in
            func reads(_ count: Int, files: Int) -> [ToolUse] {
                (0..<count).map { call("Read", ["file_path": layout.other + "/src/f\($0 % files).swift"]) }
            }
            let oneBurst = ProjectReach.suggestions(in: transcript([reads(20, files: 8)]),
                                                    context: layout.context)
            #expect(oneBurst.isEmpty)

            let fewFiles = ProjectReach.suggestions(in: transcript([reads(6, files: 2), reads(6, files: 2)]),
                                                    context: layout.context)
            #expect(fewFiles.isEmpty)

            let tooFew = ProjectReach.suggestions(in: transcript([reads(4, files: 4), reads(5, files: 5)]),
                                                  context: layout.context)
            #expect(tooFew.isEmpty)

            let enough = ProjectReach.suggestions(in: transcript([reads(5, files: 5), reads(5, files: 5)]),
                                                  context: layout.context)
            #expect(enough.map(\.projectID) == [layout.otherID])
            #expect(enough.first?.strongest == .read)
        }
    }

    @Test func aCommitAfterMovingIntoTheProjectIsAChange() throws {
        try withLayout { layout in
            let hits = ProjectReach.suggestions(
                in: transcript([[bash("cd ../other && git add -A && git commit -m fix")]]),
                context: layout.context)
            #expect(hits.first?.strongest == .change)
            #expect(hits.first?.checkout == layout.other)
        }
    }

    @Test func gitDashCNamesTheCheckout() throws {
        try withLayout { layout in
            let reach = ProjectReach.shellReach("git -C \(layout.other) push origin fix", from: layout.lead)
            #expect(reach.touches == [.init(path: layout.other, signal: .change)])
            let status = ProjectReach.shellReach("git -C \(layout.other) status", from: layout.lead)
            #expect(status.touches == [.init(path: layout.other, signal: .read)])
        }
    }

    // Codex reports a command as the shell line it ran, wrapped in the shell and not JSON.
    @Test func readsCodexsWrappedCommands() throws {
        try withLayout { layout in
            let tool = ToolUse(id: "c", name: "Bash",
                               input: "/bin/zsh -lc \"cd \(layout.other) && git commit -m fix\"",
                               result: "")
            let hits = ProjectReach.suggestions(in: transcript([[tool]]), context: layout.context)
            #expect(hits.first?.strongest == .change)
        }
    }

    @Test func redirectsWriteAndDevNullIsIgnored() throws {
        try withLayout { layout in
            let reach = ProjectReach.shellReach(
                "cat \(layout.lead)/a.txt > \(layout.other)/b.txt 2>/dev/null", from: layout.lead)
            #expect(reach.touches.contains(.init(path: layout.other + "/b.txt", signal: .change)))
            #expect(!reach.touches.contains { $0.path.hasPrefix("/dev") })
        }
    }

    @Test func anOpenedPullRequestIsTheStrongestSignal() throws {
        try withLayout { layout in
            let opened = bash("cd \(layout.other) && gh pr create --fill",
                              result: "https://github.com/acme/other/pull/42\n")
            let hits = ProjectReach.suggestions(
                in: transcript([[call("Read", ["file_path": layout.other + "/README.md"]), opened]]),
                context: layout.context)
            #expect(hits.first?.strongest == .pullRequest)
            #expect(hits.first?.pullRequest?.number == 42)
        }
    }

    // `gh pr create --repo` from the session's own folder names the repository only in
    // the link it prints, so the project is found by its remote.
    @Test func aPullRequestElsewhereIsMatchedByRemote() throws {
        try withLayout { layout in
            try "[remote \"origin\"]\n\turl = git@github.com:Acme/other.git\n"
                .write(toFile: layout.other + "/.git/config", atomically: true, encoding: .utf8)
            let opened = bash("gh pr create --repo acme/other --fill",
                              result: "https://github.com/acme/other/pull/7\n")
            let hits = ProjectReach.suggestions(in: transcript([[opened]]), context: layout.context)
            #expect(hits.map(\.projectID) == [layout.otherID])
            #expect(hits.first?.pullRequest?.number == 7)
        }
    }

    @Test func theInnermostProjectWins() throws {
        try withLayout { layout in
            let nested = UUID()
            try FileManager.default.createDirectory(atPath: layout.other + "/libs/inner",
                                                    withIntermediateDirectories: true)
            var context = layout.context
            context.candidates.append(.init(id: nested, path: layout.other + "/libs/inner"))
            let hits = ProjectReach.suggestions(
                in: transcript([[call("Write", ["file_path": layout.other + "/libs/inner/new.swift"])]]),
                context: context)
            #expect(hits.map(\.projectID) == [nested])
        }
    }

    // A worktree of a known project is that project, wherever it lives. Its `.git` file
    // points back at the repository it came from.
    @Test func aWorktreeOfAKnownProjectCountsAsThatProject() throws {
        try withLayout { layout in
            let worktree = try makeWorktree(of: layout.other, at: layout.root + "/other-fix")
            let hits = ProjectReach.suggestions(
                in: transcript([[call("Edit", ["file_path": worktree + "/src/a.swift"])]]),
                context: layout.context)
            #expect(hits.map(\.projectID) == [layout.otherID])
            #expect(hits.first?.checkout == worktree)
            // Nothing in this session made it, so it is only borrowed.
            #expect(hits.first?.madeWorktree == false)
        }
    }

    @Test func aWorktreeTheAgentMadeIsTheSessionsOwn() throws {
        try withLayout { layout in
            let worktree = try makeWorktree(of: layout.other, at: layout.root + "/other-fix")
            let hits = ProjectReach.suggestions(
                in: transcript([[bash("git -C \(layout.other) worktree add -b fix ../other-fix"),
                                 call("Edit", ["file_path": worktree + "/src/a.swift"])]]),
                context: layout.context)
            #expect(hits.first?.checkout == worktree)
            #expect(hits.first?.madeWorktree == true)
        }
    }

    @Test func aRealGitWorktreeIsRecognised() throws {
        try withLayout { layout in
            let git = "/usr/bin/git"
            guard FileManager.default.isExecutableFile(atPath: git) else { return }
            try FileManager.default.removeItem(atPath: layout.other + "/.git")
            try run(git, ["init", "-q", layout.other])
            try run(git, ["-C", layout.other, "-c", "user.name=t", "-c", "user.email=t@t",
                          "-c", "commit.gpgsign=false", "commit", "-q", "--allow-empty", "-m", "start"])
            let worktree = layout.root + "/real-fix"
            try run(git, ["-C", layout.other, "worktree", "add", "-q", "-b", "fix", worktree])
            let hits = ProjectReach.suggestions(
                in: transcript([[call("Write", ["file_path": worktree + "/new.swift"])]]),
                context: layout.context)
            #expect(hits.map(\.projectID) == [layout.otherID])
            #expect(hits.first?.checkout == worktree)
        }
    }

    @Test func shellLineUnwrapsAndMarksRedirects() {
        #expect(ShellLine.unwrapped("/bin/zsh -lc 'ls -la'") == "ls -la")
        #expect(ShellLine.unwrapped("bash -c \"cd /x && ls\"") == "cd /x && ls")
        #expect(ShellLine.unwrapped("ls -la") == "ls -la")
        let segments = ShellLine.segments("cd /x && echo hi > out.txt | tee -a log")
        #expect(segments.map { $0.map(\.text).filter { !$0.isEmpty } }
            == [["cd", "/x"], ["echo", "hi", "out.txt"], ["tee", "-a", "log"]])
        #expect(segments[1].last?.isRedirect == true)
        #expect(segments[1].first?.isRedirect == false)
    }

    // A `git worktree add` that failed made nothing, and the folder it named is often
    // someone else's worktree. Taking it as the session's own would delete it later.
    @Test func aFailedWorktreeAddMakesNothing() throws {
        try withLayout { layout in
            let worktree = try makeWorktree(of: layout.other, at: layout.root + "/other-fix")
            var add = bash("git -C \(layout.other) worktree add ../other-fix",
                           result: "fatal: '../other-fix' already exists")
            add.isError = true
            let hits = ProjectReach.suggestions(
                in: transcript([[add, call("Edit", ["file_path": worktree + "/src/a.swift"])]]),
                context: layout.context)
            #expect(hits.first?.checkout == worktree)
            #expect(hits.first?.madeWorktree == false)
        }
    }

    // Reading a file in, a heredoc and an arrow in quotes all look like redirects, and
    // none of them writes anything in the project.
    @Test func onlyAnOutputRedirectIsAChange() throws {
        try withLayout { layout in
            for line in ["wc -l < \(layout.other)/src/data.csv",
                         "cd \(layout.other) && rg \"a -> b\" src",
                         "cd \(layout.other) && cat <<'EOF'\ncd /tmp\n> \(layout.other)/x\nEOF\nls src"] {
                let reach = ProjectReach.shellReach(line, from: layout.lead)
                #expect(!reach.touches.isEmpty, "\(line)")
                #expect(reach.touches.allSatisfy { $0.signal == .read }, "\(line)")
                #expect(!reach.touches.contains { $0.path.hasPrefix("/tmp") || $0.path.hasSuffix("EOF") })
            }
            let written = ProjectReach.shellReach("echo hi >> \(layout.other)/log 2>&1", from: layout.lead)
            #expect(written.touches == [.init(path: layout.other + "/log", signal: .change)])
        }
    }

    // Copying a file out of a project only reads it. The copy is what changes.
    @Test func aCopyChangesOnlyWhereItLands() throws {
        try withLayout { layout in
            let out = ProjectReach.shellReach("cp \(layout.other)/config.yml ./config.yml", from: layout.lead)
            #expect(out.touches == [.init(path: layout.other + "/config.yml", signal: .read),
                                    .init(path: layout.lead + "/config.yml", signal: .change)])
            let moved = ProjectReach.shellReach("mv \(layout.other)/a ./a", from: layout.lead)
            #expect(moved.touches.allSatisfy { $0.signal == .change })
        }
    }

    @Test func gitCommandsThatOnlyListAreReads() throws {
        try withLayout { layout in
            func signal(_ rest: String) -> ProjectReach.Signal? {
                ProjectReach.shellReach("git -C \(layout.other) \(rest)", from: layout.lead).touches.first?.signal
            }
            for read in ["worktree list", "stash list", "stash show -p", "tag", "tag -l 'v*'"] {
                #expect(signal(read) == .read, "\(read)")
            }
            for change in ["worktree remove ../x", "stash", "stash -u", "stash pop", "tag v1.2", "tag -d v1"] {
                #expect(signal(change) == .change, "\(change)")
            }
        }
    }

    // One call that names several files is one look, so a couple of busy commands are
    // not enough to call a project the session's own.
    @Test func readsCountCallsNotPaths() throws {
        try withLayout { layout in
            let busy = bash("cd ../other && ls a/ b/ c/ d/ e/ 2>&1 && cat f/x g/y h/z i/w")
            let hits = ProjectReach.scan(transcript([[busy], [bash("ls ../other/src/")]]),
                                         context: layout.context)
            #expect(hits.first?.reads == 2)
            #expect(hits.first?.isWorthSuggesting == false)
        }
    }

    // A fork also lists the repository it came from as `upstream`. A pull request opened
    // on the lead's own repository is the session's work, not the fork's.
    @Test func aPullRequestOnTheLeadsRepositoryIsNotCreditedElsewhere() throws {
        try withLayout { layout in
            try "[remote \"origin\"]\n\turl = git@github.com:acme/lead.git\n"
                .write(toFile: layout.lead + "/.git/config", atomically: true, encoding: .utf8)
            try """
            [remote "origin"]
            \turl = git@github.com:me/lead.git
            [remote "upstream"]
            \turl = git@github.com:acme/lead.git
            """.write(toFile: layout.other + "/.git/config", atomically: true, encoding: .utf8)
            let opened = bash("gh pr create --fill", result: "https://github.com/acme/lead/pull/12\n")
            #expect(ProjectReach.scan(transcript([[opened]]), context: layout.context).isEmpty)

            // Even with no lead remote to compare, an upstream alone does not claim it.
            try FileManager.default.removeItem(atPath: layout.lead + "/.git/config")
            #expect(ProjectReach.scan(transcript([[opened]]), context: layout.context).isEmpty)
        }
    }

    // A pull request in a repository no project holds, from a throwaway clone, is offered
    // as a repository to clone, at the address that clone used.
    @Test func aPullRequestInAnUnknownRepositoryIsOfferedToClone() throws {
        try withLayout { layout in
            let scratch = layout.root + "/scratch"
            try FileManager.default.createDirectory(atPath: scratch + "/.git", withIntermediateDirectories: true)
            try "[remote \"origin\"]\n\turl = git@github.com:acme/grants.git\n"
                .write(toFile: scratch + "/.git/config", atomically: true, encoding: .utf8)
            let opened = bash("cd \(scratch) && gh pr create --draft --fill",
                              result: "https://github.com/acme/grants/pull/42\n")
            let survey = ProjectReach.survey(transcript([[opened]]), context: layout.context)
            #expect(survey.hits.isEmpty)
            #expect(survey.repositories.map(\.name) == ["grants"])
            #expect(survey.repositories.first?.remote == "git@github.com:acme/grants.git")
            #expect(survey.repositories.first?.pullRequest.number == 42)
        }
    }

    // With the clone gone, the address is built from the link, in the form the session's
    // own repository uses.
    @Test func aCloneAddressFollowsTheSessionsOwnRemote() throws {
        try withLayout { layout in
            let opened = bash("gh pr create --repo acme/grants --fill",
                              result: "https://github.com/acme/grants/pull/42\n")
            let overHTTPS = ProjectReach.survey(transcript([[opened]]), context: layout.context)
            #expect(overHTTPS.repositories.first?.remote == "https://github.com/acme/grants.git")

            try "[remote \"origin\"]\n\turl = git@github.com:acme/lead.git\n"
                .write(toFile: layout.lead + "/.git/config", atomically: true, encoding: .utf8)
            let overSSH = ProjectReach.survey(transcript([[opened]]), context: layout.context)
            #expect(overSSH.repositories.first?.remote == "git@github.com:acme/grants.git")
        }
    }

    // Only a pull request says the work is worth keeping. Edits in a stray folder, or a
    // pull request on the session's own repository, offer nothing.
    @Test func onlyAPullRequestElsewhereOffersAClone() throws {
        try withLayout { layout in
            try "[remote \"origin\"]\n\turl = git@github.com:acme/lead.git\n"
                .write(toFile: layout.lead + "/.git/config", atomically: true, encoding: .utf8)
            let stray = call("Edit", ["file_path": layout.root + "/scratch/a.txt"])
            let own = bash("gh pr create --fill", result: "https://github.com/acme/lead/pull/3\n")
            let survey = ProjectReach.survey(transcript([[stray, own]]), context: layout.context)
            #expect(survey.repositories.isEmpty)
        }
    }

    @Test func shellLineHonoursQuotesAndHeredocs() {
        let segments = ShellLine.segments("echo 'a; b' \"c > d\" && cat <<-EOF > out\n\tbody; rm -rf x\n\tEOF\nls")
        #expect(segments.map { $0.map(\.text) } == [["echo", "a; b", "c > d"], ["cat", "out"], ["ls"]])
        #expect(segments[1].last?.redirect == .write)
        #expect(ShellLine.segments("sort < in.txt 2>&1 &> all.log").first
            == [.init(text: "sort"), .init(text: "in.txt", redirect: .read), .init(text: "all.log", redirect: .write)])
    }

    // MARK: - Helpers

    // The layout git writes for `git worktree add`, without running git.
    private func makeWorktree(of project: String, at path: String) throws -> String {
        let admin = project + "/.git/worktrees/" + (path as NSString).lastPathComponent
        try FileManager.default.createDirectory(atPath: admin, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: path + "/src", withIntermediateDirectories: true)
        try "../..\n".write(toFile: admin + "/commondir", atomically: true, encoding: .utf8)
        try "gitdir: \(admin)\n".write(toFile: path + "/.git", atomically: true, encoding: .utf8)
        return path
    }

    private func run(_ executable: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw CocoaError(.executableLoad)
        }
    }
}
