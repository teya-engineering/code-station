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
