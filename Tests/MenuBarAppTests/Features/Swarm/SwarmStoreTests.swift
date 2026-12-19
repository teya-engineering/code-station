import Foundation
import Synchronization
import Testing
@testable import MenuBarApp
@testable import StationCore

// A swarm on real repositories: members are sessions in real Git worktrees, kept in a
// scratch folder, and the turns the board starts are recorded instead of run.
@MainActor
final class SwarmFixture {
    final class Log: Sendable {
        private let items = Mutex<[String]>([])
        func add(_ item: String) { items.withLock { $0.append(item) } }
        var all: [String] { items.withLock { $0 } }
    }

    let store: ProjectStore
    let scratch: ScratchDirectory
    let worktreeRoot = ScratchDirectory(prefix: "swarm-worktrees")
    let removedWorktrees = Log()
    let runner: SessionRunner
    var repos: [GitRepo] = []
    var delivered: [(sessionID: UUID, prompt: String)] = []
    var busy: Set<UUID> = []
    // Stands in for a session that cannot take a prompt, such as one being deleted.
    var dropsDeliveries = false
    var defaults: [AgentKind: SessionSettings] = [:]
    var stopped: [UUID] = []
    var settled: [UUID] = []
    var begun: [(task: String, hints: Swarm.TeamHints)] = []
    private(set) var swarms: SwarmStore!

    init(url: URL? = nil) {
        (store, scratch) = TestStore.make()
        runner = SessionRunner(store: store, preferences: scratch.preferences.store,
                               persistentAgentSessions: false)
        swarms = SwarmStore(store: store, hands: hands(), worktrees: worktrees(), url: url,
                            scratchRoot: scratchRoot)
    }

    // Each fixture keeps its own, since a store clears every folder it does not know of.
    var scratchRoot: URL { scratch.path("swarm-scratch") }

    func hands() -> SwarmStore.Hands {
        SwarmStore.Hands(
            isBusy: { [unowned self] in busy.contains($0) },
            deliver: { [unowned self] in
                guard !dropsDeliveries else { return false }
                delivered.append(($0, $1))
                return true
            },
            removeSession: { [unowned self] session in
                await SessionLifecycle.remove(session, from: store, runner: runner, worktrees: worktrees())
                    .mapError { Swarm.Failure($0.message) }
            },
            availableAgents: { [.claudeCode, .codex, .copilot, .kiro, .opencode] },
            defaults: { [unowned self] in defaults[$0] ?? SessionSettings() },
            // A stopped turn ends, which is what lets its session be deleted.
            stop: { [unowned self] in
                stopped.append($0)
                busy.remove($0)
            },
            teamSettled: { [unowned self] in settled.append($0) },
            begin: { [unowned self] sessionID, task, _, hints in
                begun.append((task, hints))
                if case .failure(let failure) = swarms.start(task: task, coordinator: sessionID, hints: hints) {
                    return failure
                }
                return nil
            })
    }

    // Git's own worktrees, under a scratch folder rather than the person's home.
    func worktrees() -> WorktreeOperations {
        let root = worktreeRoot.url.path
        let removed = removedWorktrees
        @Sendable func add(_ project: String, _ folder: String, _ base: String?, _ branch: String?)
            -> Result<GitWorktree.Created, GitWorktree.Failure> {
            let path = root + "/" + folder
            let branch = branch ?? "code-station/\(folder)"
            do {
                try GitRepo.run(["-C", project, "worktree", "add", path, "-b", branch] + (base.map { [$0] } ?? []),
                                in: URL(fileURLWithPath: project))
                return .success(GitWorktree.Created(path: path, branch: branch))
            } catch {
                return .failure(GitWorktree.Failure(message: "\(error)"))
            }
        }
        return WorktreeOperations(
            addProject: { path, name, sessionID, base, branch in
                add(path, "\(name)-\(sessionID.uuidString.prefix(8))", base, branch)
            },
            addWorkspaceProject: { path, name, projectID, sessionID, base, branch in
                add(path, "\(sessionID.uuidString.prefix(8))/\(name)-\(projectID.uuidString.prefix(8))", base, branch)
            },
            remove: { worktree, project, branch in
                removed.add(worktree)
                guard let project else { return .success(()) }
                _ = try? GitRepo.run(["-C", project, "worktree", "remove", "--force", worktree],
                                     in: URL(fileURLWithPath: project))
                if let branch { _ = try? GitRepo.run(["-C", project, "branch", "-D", branch], in: URL(fileURLWithPath: project)) }
                return .success(())
            })
    }

    func repository(named name: String) throws -> (GitRepo, Project) {
        let repo = try GitRepo()
        repos.append(repo)
        let project = try #require(store.addProject(at: repo.url))
        store.renameProject(project.id, to: name)
        return (repo, try #require(store.project(project.id)))
    }

    // A coordinator in one repository's own folder.
    func coordinator(agent: AgentKind = .claudeCode) throws -> (GitRepo, ChatSession) {
        let (repo, project) = try repository(named: "app")
        let session = try store.insertSession(in: project.id, seed: .init(agent: agent)).get()
        _ = try swarms.start(task: "Add tests for the parser and the API", coordinator: session.id).get()
        return (repo, session)
    }

    func add(_ name: String, role: Swarm.Role = .worker, agent: AgentKind = .claudeCode,
             to swarmID: UUID) async throws -> ChatSession {
        _ = try await swarms.addMember(.init(name: name, role: role, agent: agent, model: nil,
                                             brief: "You own \(name). Report to @coordinator."),
                                       to: swarmID).get()
        let member = try #require(swarms.swarm(swarmID)?.member(named: name))
        return try #require(store.session(member.sessionID))
    }

    func tearDown() {
        swarms.stopServer()
    }
}

@MainActor
struct SwarmStoreTests {
    @Test func startingMakesTheSessionTheCoordinatorAndBriefsItsAgent() throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, project) = try fixture.repository(named: "app")
        let session = try fixture.store.insertSession(in: project.id, seed: .init(agent: .codex)).get()
        let brief = try fixture.swarms.start(task: "Split the parser work", coordinator: session.id).get()
        #expect(brief.contains("Task: Split the parser work"))
        #expect(brief.contains("swarm_add_member"))
        let (swarm, member) = try #require(fixture.swarms.membership(of: session.id))
        #expect(member.role == .coordinator && member.agent == .codex)
        #expect(swarm.members.count == 1 && swarm.posts.isEmpty)
        #expect(!fixture.swarms.isBandTucked(session.id))
        #expect(throws: Swarm.Failure.self) {
            try fixture.swarms.start(task: "again", coordinator: session.id).get()
        }
    }

    @Test func aSwarmNeedsATaskAndAGitRepository() throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let plain = try TestStore.project(in: fixture.store)
        let session = try fixture.store.insertSession(in: plain.id).get()
        #expect(throws: Swarm.Failure.self) { try fixture.swarms.start(task: "go", coordinator: session.id).get() }
        let (_, repo) = try fixture.repository(named: "app")
        let other = try fixture.store.insertSession(in: repo.id).get()
        #expect(throws: Swarm.Failure.self) { try fixture.swarms.start(task: "   ", coordinator: other.id).get() }
        #expect(fixture.swarms.swarms.isEmpty)
    }

    @Test func theTeamThePersonAskedForIsWrittenIntoTheBrief() throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, project) = try fixture.repository(named: "app")
        let session = try fixture.store.insertSession(in: project.id, seed: .init(agent: .claudeCode)).get()
        let brief = try fixture.swarms.start(
            task: "Split the parser work", coordinator: session.id,
            hints: Swarm.TeamHints(workers: 4, workerAgent: .claudeCode, verifierAgent: .codex)).get()
        #expect(brief.contains("asked for 4 workers"))
        #expect(brief.contains("workers on claude and the verifier on codex"))
        #expect(brief.contains("Add one verifier on codex"))
        // The board keeps how many places to hold in the row of heads.
        #expect(fixture.swarms.swarm(session.id)?.wish == Swarm.Wish(workers: 4, verifier: true))
    }

    @Test func aTeamWithNoVerifierReportsToTheCoordinator() throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, project) = try fixture.repository(named: "app")
        let session = try fixture.store.insertSession(in: project.id).get()
        let brief = try fixture.swarms.start(
            task: "Split the parser work", coordinator: session.id,
            hints: Swarm.TeamHints(workers: nil, workerAgent: .copilot, verifierAgent: nil)).get()
        #expect(brief.contains("asked for no verifier"))
        #expect(!brief.contains("When the verifier signs off"))
        #expect(!brief.contains("so split it that way"))
        #expect(brief.contains("workers on copilot."))
        #expect(fixture.swarms.swarm(session.id)?.wish == Swarm.Wish(workers: 0, verifier: false))
    }

    @Test func thePanelIsToldWhyASessionCannotLead() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let plain = try TestStore.project(in: fixture.store)
        fixture.store.renameProject(plain.id, to: "Harbor Notes")
        let session = try fixture.store.insertSession(in: plain.id).get()
        #expect(fixture.swarms.nonGitProjectName(for: session.id) == "Harbor Notes")
        #expect(fixture.swarms.startBlocker(for: session.id)?.message.contains("Harbor Notes") == true)

        let (_, lead) = try fixture.coordinator()
        let worker = try await fixture.add("parser", to: lead.id)
        #expect(fixture.swarms.nonGitProjectName(for: lead.id) == nil)
        #expect(fixture.swarms.startBlocker(for: lead.id)?.message.contains("already leads") == true)
        #expect(fixture.swarms.startBlocker(for: worker.id)?.message.contains("@parser") == true)
    }

    @Test func aPostSaysWhatItIsFor() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, lead) = try fixture.coordinator()
        _ = try await fixture.add("parser", to: lead.id)
        _ = try await fixture.add("verifier", role: .verifier, agent: .codex, to: lead.id)

        _ = try await fixture.swarms.call("board_post", arguments: SwarmJSON(["text": "@parser Parser.swift:88 reads the old table", "kind": "problem"]),
                                          from: "verifier", in: lead.id).get()
        _ = try await fixture.swarms.call("board_post", arguments: SwarmJSON(["text": "@coordinator all of it passes", "kind": "sign_off"]),
                                          from: "verifier", in: lead.id).get()
        // Only adding a member makes a brief, so a member cannot post one.
        _ = try await fixture.swarms.call("board_post", arguments: SwarmJSON(["text": "@coordinator done", "kind": "brief"]),
                                          from: "parser", in: lead.id).get()
        let posts = try #require(fixture.swarms.swarm(lead.id)).posts
        #expect(posts.map(\.kind) == [.brief, .brief, .problem, .signOff, nil])
        let tool = try #require(SwarmTools.definitions(for: .worker).first { $0["name"] as? String == "board_post" })
        let schema = try #require(tool["inputSchema"] as? [String: Any])
        #expect((schema["properties"] as? [String: Any])?["kind"] != nil)
    }

    @Test func theBoardReadsInTheOrderThingsHappened() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, lead) = try fixture.coordinator()
        let worker = try await fixture.add("parser", to: lead.id)
        try GitRepo.run(["commit", "--allow-empty", "-m", "Parse empty input"],
                        in: URL(fileURLWithPath: try #require(worker.worktreePath)))
        _ = try await fixture.swarms.merge("parser", in: lead.id).get()
        _ = try await fixture.swarms.removeMember("parser", from: lead.id).get()

        let swarm = try #require(fixture.swarms.swarm(lead.id))
        #expect(swarm.feed.map(\.id) == ["joined-parser", "post-1", "merged-parser", "removed-parser"])
        #expect(swarm.feed.allSatisfy { $0.involves("parser") })
        #expect(swarm.feed.filter { $0.involves("coordinator") }.map(\.id) == ["post-1"])
    }

    @Test func aMergeIsRecordedWithItsSize() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, lead) = try fixture.coordinator()
        let worker = try await fixture.add("parser", to: lead.id)
        let worktree = URL(fileURLWithPath: try #require(worker.worktreePath))
        try "one\ntwo\nthree\n".write(to: worktree.appendingPathComponent("Parser.txt"), atomically: true, encoding: .utf8)
        try GitRepo.run(["add", "."], in: worktree)
        try GitRepo.run(["commit", "-m", "Add the parser"], in: worktree)

        #expect(await fixture.swarms.progress(of: "parser", in: lead.id)
                == SwarmGit.Progress(commits: 1, added: 3, removed: 0))
        #expect(await fixture.swarms.unmerged(in: lead.id) == ["parser"])
        _ = try await fixture.swarms.merge("parser", in: lead.id).get()

        var swarm = try #require(fixture.swarms.swarm(lead.id))
        let merge = try #require(swarm.member(named: "parser")?.merged)
        #expect(merge.commits == 1 && merge.added == 3 && merge.removed == 0)
        #expect(await fixture.swarms.unmerged(in: lead.id).isEmpty)
        // The team is finished once its members have stood down.
        #expect(!swarm.isFinished)
        _ = try await fixture.swarms.removeMember("parser", from: lead.id).get()
        swarm = try #require(fixture.swarms.swarm(lead.id))
        #expect(swarm.isFinished && swarm.finishedAt != nil)
        #expect(swarm.mergedTotal?.added == 3)
    }

    @Test func aTeamThatMergedNothingStillFinishesOnceItStandsDown() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, lead) = try fixture.coordinator()
        _ = try await fixture.add("reviewer", to: lead.id)
        #expect(!(try #require(fixture.swarms.swarm(lead.id)).isFinished))

        _ = try await fixture.swarms.removeMember("reviewer", from: lead.id).get()
        let swarm = try #require(fixture.swarms.swarm(lead.id))
        #expect(swarm.isFinished && swarm.finishedAt != nil)
        #expect(swarm.mergedTotal == nil)
    }

    @Test func shortstatReadsWhatGitLeavesOut() {
        #expect(SwarmGit.shortstat(" 3 files changed, 64 insertions(+), 2 deletions(-)") == (64, 2))
        #expect(SwarmGit.shortstat(" 1 file changed, 1 insertion(+)") == (1, 0))
        #expect(SwarmGit.shortstat(" 1 file changed, 9 deletions(-)") == (0, 9))
        #expect(SwarmGit.shortstat("") == (0, 0))
    }

    @Test func endingASwarmTakesItsMembersAndBoardAndKeepsTheCoordinator() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, lead) = try fixture.coordinator()
        let parser = try await fixture.add("parser", to: lead.id)
        let verifier = try await fixture.add("verifier", role: .verifier, agent: .codex, to: lead.id)
        let worktree = try #require(parser.worktreePath)
        fixture.busy = [parser.id]

        #expect(fixture.swarms.stopAll(lead.id) == 1)
        #expect(fixture.stopped == [parser.id])
        fixture.busy = [verifier.id, lead.id]
        try await fixture.swarms.end(lead.id).get()

        #expect(fixture.stopped.contains(lead.id) && fixture.stopped.contains(verifier.id))
        #expect(!fixture.busy.contains(lead.id))
        #expect(fixture.swarms.swarm(lead.id) == nil)
        #expect(fixture.swarms.membership(of: lead.id) == nil)
        #expect(fixture.store.session(parser.id) == nil && fixture.store.session(verifier.id) == nil)
        #expect(fixture.removedWorktrees.all.contains(worktree))
        #expect(fixture.store.session(lead.id) != nil)
        // It is an ordinary session again, so it launches without a board and can lead anew.
        #expect(fixture.swarms.launch(for: lead.id) == nil)
        #expect(fixture.swarms.startBlocker(for: lead.id) == nil)
    }

    @Test func endingASwarmDoesNotWakeAMemberWithPostsItWasOwed() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, lead) = try fixture.coordinator()
        let worker = try await fixture.add("sleeper", to: lead.id)
        fixture.busy = [worker.id, lead.id]
        try fixture.swarms.post(from: "coordinator", in: lead.id, text: "@sleeper report when done").get()
        fixture.delivered = []
        // As in the app: a stopped turn ends a moment later and reports it, and a delivered
        // post starts a new turn.
        var hands = fixture.hands()
        hands.stop = { [unowned fixture] id in
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(20))
                fixture.busy.remove(id)
                fixture.swarms.turnEnded(id)
            }
        }
        hands.deliver = { [unowned fixture] id, prompt in
            fixture.delivered.append((id, prompt))
            fixture.busy.insert(id)
            return true
        }
        fixture.swarms.hands = hands

        try await fixture.swarms.end(lead.id).get()

        #expect(fixture.delivered.isEmpty)
        #expect(fixture.store.session(worker.id) == nil)
        #expect(fixture.swarms.swarm(lead.id) == nil)
    }

    @Test func aTuckedBandStaysTucked() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, lead) = try fixture.coordinator()
        _ = try await fixture.add("parser", to: lead.id)
        fixture.swarms.setBandTucked(true, for: lead.id)
        #expect(fixture.swarms.isBandTucked(lead.id))
    }

    @Test func membersAreListedUnderTheirCoordinator() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, lead) = try fixture.coordinator()
        let parser = try await fixture.add("parser", to: lead.id)
        #expect(fixture.swarms.crew(of: lead.id).map(\.name) == ["parser"])
        #expect(fixture.swarms.coordinator(of: parser.id) == lead.id)
        #expect(fixture.swarms.coordinator(of: lead.id) == nil)
        #expect(fixture.swarms.crew(of: parser.id).isEmpty)
        _ = try await fixture.swarms.removeMember("parser", from: lead.id, force: true).get()
        #expect(fixture.swarms.crew(of: lead.id).isEmpty)
    }

    @Test func aMemberThatAsksNeedsThePersonBeforeAnythingElse() {
        #expect(Swarm.Standing(state: .active, asking: true) == .needsYou)
        #expect(Swarm.Standing(state: .active, asking: false) == .working)
        #expect(Swarm.Standing(state: .waiting, asking: false) == .standingBy)
        #expect(Swarm.Standing(state: .killed, asking: true) == .stoodDown)
    }

    @Test func aMemberGetsItsOwnWorktreeOfEveryProjectAndIsBriefedOnTheBoard() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, web) = try fixture.repository(named: "web")
        let (_, api) = try fixture.repository(named: "api")
        let (_, infra) = try fixture.repository(named: "infra")
        let workspace = try #require(fixture.store.addWorkspace(name: "shop", projectIDs: [web.id, api.id, infra.id],
                                                                leadProjectID: web.id))
        let lead = try fixture.store.insertSession(in: workspace.id, projects: [web, api, infra].map {
            SessionProject(projectID: $0.id, worktreePath: nil, worktreeBranch: nil)
        }).get()
        _ = try fixture.swarms.start(task: "Rename the order id across all three", coordinator: lead.id).get()
        fixture.store.selectSession(lead.id)

        let worker = try await fixture.add("web-fix", agent: .copilot, to: lead.id)

        let checkouts = fixture.store.checkoutProjects(for: worker)
        #expect(checkouts.map(\.projectID) == [web.id, api.id, infra.id])
        for checkout in checkouts {
            let path = try #require(checkout.worktreePath)
            #expect(path.hasPrefix(fixture.worktreeRoot.url.path))
            #expect(try GitRepo.run(["branch", "--show-current"], in: URL(fileURLWithPath: path))
                    == "code-station/swarm-\(lead.id.uuidString.prefix(8).lowercased())-web-fix")
        }
        #expect(Set(checkouts.compactMap(\.worktreePath)).count == 3)
        #expect(worker.agent == .copilot)
        // The person is still looking at the coordinator.
        #expect(fixture.store.selection == .session(lead.id))
        let swarm = try #require(fixture.swarms.swarm(lead.id))
        #expect(swarm.posts.map(\.to) == [["web-fix"]])
        #expect(fixture.delivered.map(\.sessionID) == [worker.id])
        #expect(fixture.delivered.first?.prompt.contains("You own web-fix") == true)
    }

    // What each member's agent would be launched with, given the app's defaults.
    private func access(of member: ChatSession, in fixture: SwarmFixture) -> (mode: String, codex: CodexSandboxMode) {
        let launch = AgentLaunchConfiguration(agent: member.agent, settings: member.settings ?? SessionSettings(),
                                              defaults: fixture.defaults[member.agent] ?? SessionSettings())
        return (launch.permissionMode, launch.codexSandbox)
    }

    @Test func membersJudgeRiskThemselvesInsteadOfAskingAboutEveryCommand() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, coordinator) = try fixture.coordinator()

        let claude = try await fixture.add("claude-fix", to: coordinator.id)
        let codex = try await fixture.add("codex-fix", agent: .codex, to: coordinator.id)
        let kiro = try await fixture.add("kiro-fix", agent: .kiro, to: coordinator.id)

        #expect(access(of: claude, in: fixture).mode == PermissionMode.auto.rawValue)
        #expect(access(of: codex, in: fixture).codex == .approveForMe)
        // Kiro has no judge of its own, so it keeps the coordinator's access.
        #expect(access(of: kiro, in: fixture).mode == PermissionMode.acceptEdits.rawValue)
    }

    @Test func anAccessThePersonChoseIsKept() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        fixture.defaults[.codex] = SessionSettings(codexSandboxMode: .fullAccess)
        let (_, coordinator) = try fixture.coordinator()
        fixture.store.setSettings(SessionSettings(permissionMode: .manual), for: coordinator.id)

        let claude = try await fixture.add("claude-fix", to: coordinator.id)
        let codex = try await fixture.add("codex-fix", agent: .codex, to: coordinator.id)

        #expect(access(of: claude, in: fixture).mode == PermissionMode.manual.rawValue)
        #expect(access(of: codex, in: fixture).codex == .fullAccess)
    }

    @Test func aCoordinatorPlanningDoesNotLeaveItsMembersReadOnly() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, coordinator) = try fixture.coordinator()
        fixture.store.setSettings(SessionSettings(permissionMode: .plan), for: coordinator.id)

        let claude = try await fixture.add("claude-fix", to: coordinator.id)
        let kiro = try await fixture.add("kiro-fix", agent: .kiro, to: coordinator.id)

        #expect(access(of: claude, in: fixture).mode == PermissionMode.auto.rawValue)
        #expect(access(of: kiro, in: fixture).mode == PermissionMode.acceptEdits.rawValue)
    }

    @Test func anAgentNameTheAppDoesNotKnowIsRefused() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, lead) = try fixture.coordinator()
        let result = await fixture.swarms.call(
            "swarm_add_member",
            arguments: SwarmJSON(["name": "verifier", "role": "verifier", "agent": "claude-code", "brief": "Check it."]),
            from: Swarm.coordinatorName, in: lead.id)
        #expect(throws: Swarm.Failure.self) { try result.get() }
        if case .failure(let failure) = result { #expect(failure.message.contains("\"claude-code\"")) }
        #expect(fixture.swarms.swarm(lead.id)?.member(named: "verifier") == nil)
    }

    @Test func aMemberWhoseSessionWasDeletedCannotBeReached() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, lead) = try fixture.coordinator()
        let worker = try await fixture.add("parser", to: lead.id)
        _ = try await fixture.add("api", to: lead.id)
        _ = try fixture.store.removeSession(worker.id).get()
        fixture.delivered = []

        let result = fixture.swarms.post(from: "coordinator", in: lead.id, text: "@parser are you there?")
        #expect(throws: Swarm.Failure.self) { try result.get() }
        let everyone = try fixture.swarms.post(from: "coordinator", in: lead.id, text: "@all status please").get()
        #expect(everyone.to == ["api"])
        #expect(fixture.swarms.swarm(lead.id)?.member(named: "parser")?.removed == true)
    }

    @Test func postsADroppedDeliveryMissedWaitForTheNextWake() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, lead) = try fixture.coordinator()
        let worker = try await fixture.add("parser", to: lead.id)
        fixture.delivered = []
        fixture.dropsDeliveries = true

        try fixture.swarms.post(from: "coordinator", in: lead.id, text: "@parser also cover empty input").get()
        #expect(fixture.swarms.swarm(lead.id)?.unread(for: "parser").count == 1)

        fixture.dropsDeliveries = false
        fixture.swarms.turnEnded(worker.id)
        #expect(await waitUntil { fixture.delivered.contains { $0.prompt.contains("empty input") } })
        #expect(fixture.swarms.swarm(lead.id)?.unread(for: "parser").isEmpty == true)
    }

    @Test func aNoticeWakesNobodyButEveryReadAndWakeShowsIt() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, lead) = try fixture.coordinator()
        let parser = try await fixture.add("parser", to: lead.id)
        _ = try await fixture.add("api", to: lead.id)
        fixture.delivered = []
        fixture.busy = [parser.id]

        let pinned = try await fixture.swarms.call("board_pin", arguments: SwarmJSON(
            ["text": "Running the full test suite", "until_turn_ends": true]), from: "parser", in: lead.id).get()
        #expect(pinned.contains("#1"))
        #expect(fixture.delivered.isEmpty)

        let read = try await fixture.swarms.call("board_read", arguments: SwarmJSON([:]), from: "api", in: lead.id).get()
        #expect(read.contains("@parser (working") && read.contains("Running the full test suite"))
        #expect(read.contains("No new posts for you."))

        try fixture.swarms.post(from: "coordinator", in: lead.id, text: "@api also cover empty input").get()
        #expect(fixture.delivered.last?.prompt.contains("Running the full test suite") == true)

        // The claim held only for parser's turn.
        fixture.busy = []
        fixture.swarms.turnEnded(parser.id)
        #expect(fixture.swarms.swarm(lead.id)?.notices?.isEmpty == true)
    }

    @Test func aMemberCannotTakeDownAnothersNotice() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, lead) = try fixture.coordinator()
        _ = try await fixture.add("parser", to: lead.id)
        _ = try await fixture.add("api", to: lead.id)
        _ = try await fixture.swarms.call("board_pin", arguments: SwarmJSON(["text": "Port 8080 is mine"]),
                                          from: "parser", in: lead.id).get()

        let refused = await fixture.swarms.call("board_unpin", arguments: SwarmJSON(["number": 1]), from: "api", in: lead.id)
        #expect(throws: Swarm.Failure.self) { try refused.get() }
        let taken = try await fixture.swarms.call("board_unpin", arguments: SwarmJSON(["number": "#1"]),
                                                  from: "coordinator", in: lead.id).get()
        #expect(taken.contains("#1"))
        #expect(fixture.swarms.swarm(lead.id)?.notices?.isEmpty == true)

        // The person can take down any member's notice from the board.
        _ = try await fixture.swarms.call("board_pin", arguments: SwarmJSON(["text": "Port 9090 is mine"]),
                                          from: "api", in: lead.id).get()
        fixture.delivered = []
        fixture.swarms.takeDownNotice(2, in: lead.id)
        #expect(fixture.swarms.swarm(lead.id)?.notices?.isEmpty == true)
        #expect(fixture.delivered.isEmpty)
    }

    @Test func aPostWakesOnlyTheMembersItNames() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, lead) = try fixture.coordinator()
        let parser = try await fixture.add("fix-1", to: lead.id)
        let api = try await fixture.add("fix-2", to: lead.id)
        let verifier = try await fixture.add("verifier", role: .verifier, agent: .codex, to: lead.id)
        fixture.delivered = []

        try fixture.swarms.post(from: "fix-1", in: lead.id, text: "@verifier ready for review").get()
        #expect(fixture.delivered.map(\.sessionID) == [verifier.id])
        #expect(fixture.delivered.last?.prompt.contains("#4 @fix-1 → @verifier") == true)

        fixture.delivered = []
        try fixture.swarms.post(from: "verifier", in: lead.id, text: "@fix please rerun the tests").get()
        #expect(Set(fixture.delivered.map(\.sessionID)) == [parser.id, api.id])
        #expect(!fixture.delivered.contains { $0.sessionID == lead.id })
        // What woke the member is in its transcript, since the prompt itself is not.
        #expect(fixture.store.transcript(of: api.id).contains { $0.role == .system && $0.text.contains("please rerun") })
    }

    @Test func aBusyMemberGetsItsPostsWhenItsTurnEnds() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, lead) = try fixture.coordinator()
        let worker = try await fixture.add("parser", to: lead.id)
        fixture.delivered = []
        fixture.busy = [worker.id, lead.id]
        func toParser() -> [String] { fixture.delivered.filter { $0.sessionID == worker.id }.map(\.prompt) }

        try fixture.swarms.post(from: "coordinator", in: lead.id, text: "@parser also cover empty input").get()
        // Its own report mid-turn must not swallow what is waiting for it.
        try fixture.swarms.post(from: "parser", in: lead.id, text: "@coordinator first half done").get()
        try fixture.swarms.post(from: "coordinator", in: lead.id, text: "@parser and unicode").get()
        #expect(fixture.delivered.isEmpty)
        #expect(fixture.swarms.state(of: try #require(fixture.swarms.swarm(lead.id)?.member(named: "parser"))) == .active)

        fixture.busy = []
        fixture.swarms.turnEnded(worker.id)
        #expect(await waitUntil { toParser().count == 1 })
        let prompt = try #require(toParser().first)
        #expect(prompt.contains("empty input") && prompt.contains("unicode"))
        #expect(!prompt.contains("first half done"))
        // Ending another turn with nothing new does not wake it again.
        fixture.swarms.turnEnded(worker.id)
        fixture.swarms.turnEnded(lead.id)
        try await Task.sleep(for: .milliseconds(50))
        #expect(toParser().count == 1)
        #expect(fixture.swarms.state(of: try #require(fixture.swarms.swarm(lead.id)?.member(named: "parser"))) == .waiting)
    }

    @Test func aStopIsKeptOnTheBoardAndToldToWhoeverWakesNext() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, lead) = try fixture.coordinator()
        let parser = try await fixture.add("parser", to: lead.id)
        let verifier = try await fixture.add("verifier", role: .verifier, agent: .codex, to: lead.id)
        fixture.delivered = []
        fixture.busy = [parser.id, lead.id]
        func to(_ id: UUID) -> [String] { fixture.delivered.filter { $0.sessionID == id }.map(\.prompt) }

        try fixture.swarms.post(from: "coordinator", in: lead.id, text: "@parser also cover empty input").get()
        #expect(fixture.swarms.stopAll(lead.id) == 2)
        var swarm = try #require(fixture.swarms.swarm(lead.id))
        #expect(swarm.stops?.map(\.members) == [["coordinator", "parser"]])
        let stop = try #require(swarm.feed.last)
        #expect(stop.id == "stopped-0" && stop.involves("parser") && !stop.involves("verifier"))

        // A stop is not undone by the posts the member was already owed.
        fixture.swarms.turnEnded(parser.id)
        try await Task.sleep(for: .milliseconds(50))
        #expect(to(parser.id).isEmpty)

        // A new post wakes it, told first that its last turn was cut off.
        try fixture.swarms.post(from: "coordinator", in: lead.id, text: "@parser check where you got to").get()
        let wake = try #require(to(parser.id).first)
        #expect(wake.hasPrefix("The person stopped your last turn"))
        #expect(wake.contains("empty input") && wake.contains("check where you got to"))
        try fixture.swarms.post(from: "coordinator", in: lead.id, text: "@verifier stand by").get()
        #expect(to(verifier.id).first?.contains("The person stopped") == false)

        // The coordinator's next turn hears who was stopped, once.
        let note = try #require(fixture.swarms.takeStopNote(for: lead.id))
        #expect(note.contains("@parser and your own turn"))
        #expect(fixture.swarms.takeStopNote(for: lead.id) == nil)
        swarm = try #require(fixture.swarms.swarm(lead.id))
        #expect(swarm.members.allSatisfy { $0.stoppedAt == nil })
    }

    @Test func stoppingNothingLeavesNoMark() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, lead) = try fixture.coordinator()
        _ = try await fixture.add("parser", to: lead.id)
        fixture.busy = []

        #expect(fixture.swarms.stopAll(lead.id) == 0)
        #expect(fixture.swarms.swarm(lead.id)?.stops == nil)
        #expect(fixture.swarms.takeStopNote(for: lead.id) == nil)
    }

    @Test func theTeamIsAtWorkWhileAnyMemberHasATurnRunning() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, lead) = try fixture.coordinator()
        let parser = try await fixture.add("parser", to: lead.id)
        let verifier = try await fixture.add("verifier", role: .verifier, to: lead.id)
        #expect(!fixture.swarms.isTeamAtWork(lead.id))

        fixture.busy = [verifier.id]
        #expect(fixture.swarms.isTeamAtWork(lead.id))
        // Only the coordinator speaks for the team.
        #expect(!fixture.swarms.isTeamAtWork(parser.id))
        fixture.busy = [lead.id]
        #expect(!fixture.swarms.isTeamAtWork(lead.id))
    }

    @Test func theSwarmSettlesOnlyWhenTheLastMemberStopsAndNobodyWasWoken() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, lead) = try fixture.coordinator()
        let parser = try await fixture.add("parser", to: lead.id)
        let api = try await fixture.add("api", to: lead.id)

        // Another member is still working.
        fixture.busy = [api.id]
        fixture.swarms.turnEnded(parser.id)
        try await Task.sleep(for: .milliseconds(50))
        #expect(fixture.settled.isEmpty)

        // A report woke the coordinator, whose own turn will say when it ends.
        fixture.busy = [lead.id]
        fixture.swarms.turnEnded(api.id)
        try await Task.sleep(for: .milliseconds(50))
        #expect(fixture.settled.isEmpty)

        // The coordinator's own turn ending is not the team settling.
        fixture.busy = []
        fixture.swarms.turnEnded(lead.id)
        try await Task.sleep(for: .milliseconds(50))
        #expect(fixture.settled.isEmpty)

        fixture.swarms.turnEnded(api.id)
        #expect(await waitUntil { fixture.settled == [lead.id] })
    }

    @Test func aSwarmTurnEndsQuietlyUntilTheTeamHasStopped() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, lead) = try fixture.coordinator()
        let parser = try await fixture.add("parser", to: lead.id)
        fixture.runner.isTeamAtWork = { [swarms = fixture.swarms!] in swarms.isTeamAtWork($0) }
        fixture.runner.isTeamMember = { [swarms = fixture.swarms!] in swarms.coordinator(of: $0) != nil }

        // A member reports to the coordinator, not to the person, unless it failed.
        #expect(fixture.runner.swarmTurnEndsQuietly(parser.id, failed: false))
        #expect(!fixture.runner.swarmTurnEndsQuietly(parser.id, failed: true))

        fixture.busy = [parser.id]
        #expect(fixture.runner.swarmTurnEndsQuietly(lead.id, failed: false))
        #expect(fixture.runner.isWorkingBeside(lead.id))
        #expect(fixture.runner.rowActivity(lead.id, live: lead.id) == .swarm)

        fixture.busy = []
        #expect(!fixture.runner.swarmTurnEndsQuietly(lead.id, failed: false))
        #expect(fixture.runner.rowActivity(lead.id, live: lead.id) == nil)
    }

    @Test func mergingBringsAWorkersCommitsIntoTheCoordinatorsCheckout() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (repo, lead) = try fixture.coordinator()
        let worker = try await fixture.add("parser", to: lead.id)
        let worktree = try #require(worker.worktreePath)
        try "func parse() {}\n".write(toFile: worktree + "/Parser.swift", atomically: true, encoding: .utf8)

        let uncommitted = await fixture.swarms.merge("parser", in: lead.id)
        #expect(throws: Swarm.Failure.self) { try uncommitted.get() }
        #expect(repo.read("Parser.swift") == nil)

        try GitRepo.run(["add", "-A"], in: URL(fileURLWithPath: worktree))
        try GitRepo.run(["commit", "-qm", "Add the parser"], in: URL(fileURLWithPath: worktree))
        let report = try await fixture.swarms.merge("parser", in: lead.id).get()
        #expect(report.contains("merged"))
        #expect(repo.read("Parser.swift") == "func parse() {}\n")
        #expect(try repo.git("log", "--format=%s").contains("Add the parser"))
    }

    @Test func aConflictingMergeIsUndone() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (repo, lead) = try fixture.coordinator()
        let worker = try await fixture.add("parser", to: lead.id)
        let worktree = try #require(worker.worktreePath)
        try "theirs\n".write(toFile: worktree + "/README.md", atomically: true, encoding: .utf8)
        try GitRepo.run(["commit", "-qam", "Theirs"], in: URL(fileURLWithPath: worktree))
        try repo.write("README.md", "ours\n")
        try repo.commit("Ours")
        let before = repo.head

        let result = await fixture.swarms.merge("parser", in: lead.id)
        #expect(throws: Swarm.Failure.self) { try result.get() }
        if case .failure(let failure) = result { #expect(failure.message.contains("README.md")) }
        #expect(repo.head == before)
        #expect(try repo.git("status", "--porcelain").isEmpty)
        #expect(repo.read("README.md") == "ours\n")
    }

    @Test func aMergeIntoACheckoutWithUncommittedChangesIsRefused() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (repo, lead) = try fixture.coordinator()
        let worker = try await fixture.add("parser", to: lead.id)
        let worktree = try #require(worker.worktreePath)
        try "theirs\n".write(toFile: worktree + "/README.md", atomically: true, encoding: .utf8)
        try GitRepo.run(["commit", "-qam", "Theirs"], in: URL(fileURLWithPath: worktree))
        try repo.write("README.md", "my unsaved edit\n")
        let before = repo.head

        let result = await fixture.swarms.merge("parser", in: lead.id)
        #expect(throws: Swarm.Failure.self) { try result.get() }
        if case .failure(let failure) = result { #expect(failure.message.contains("uncommitted")) }
        #expect(repo.head == before)
        #expect(repo.read("README.md") == "my unsaved edit\n")
    }

    @Test func aCheckThatFailsCountsAsWorkThatMayBeLost() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (repo, _) = try fixture.coordinator()
        let pair = SwarmGit.Pair(projectName: "app", worktree: repo.url.path,
                                 branch: "code-station/no-such-branch", into: repo.url.path)
        let problem = await SwarmGit.unlanded(pair)
        #expect(problem?.contains("could not be checked") == true)
    }

    @Test func removingAMemberKeepsUnmergedWorkUnlessForced() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, lead) = try fixture.coordinator()
        let worker = try await fixture.add("parser", to: lead.id)
        let worktree = try #require(worker.worktreePath)
        try "wip\n".write(toFile: worktree + "/Draft.swift", atomically: true, encoding: .utf8)
        try GitRepo.run(["add", "-A"], in: URL(fileURLWithPath: worktree))
        try GitRepo.run(["commit", "-qm", "Draft"], in: URL(fileURLWithPath: worktree))

        let refused = await fixture.swarms.removeMember("parser", from: lead.id)
        #expect(throws: Swarm.Failure.self) { try refused.get() }
        #expect(FileManager.default.fileExists(atPath: worktree))

        fixture.busy = [worker.id]
        let whileBusy = await fixture.swarms.removeMember("parser", from: lead.id, force: true)
        #expect(throws: Swarm.Failure.self) { try whileBusy.get() }
        fixture.busy = []

        _ = try await fixture.swarms.removeMember("parser", from: lead.id, force: true).get()
        #expect(fixture.removedWorktrees.all == [worktree])
        #expect(!FileManager.default.fileExists(atPath: worktree))
        #expect(fixture.store.session(worker.id) == nil)
        let member = try #require(fixture.swarms.swarm(lead.id)?.member(named: "parser"))
        #expect(fixture.swarms.state(of: member) == .killed)
        #expect(fixture.swarms.membership(of: worker.id) == nil)
    }

    // A verifier that builds a worker's change outside its own worktree needs room for a
    // copy, logs and caches. Those go in a folder the app owns and clears with the member,
    // not in one the agent picks and nothing ever removes.
    @Test func aMemberKeepsItsTemporaryFilesInAFolderThatGoesWithIt() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, lead) = try fixture.coordinator()
        let verifier = try await fixture.add("verifier", role: .verifier, agent: .codex, to: lead.id)
        let launch = try #require(fixture.swarms.launch(for: verifier.id))
        let scratch = try #require(launch.scratchDirectory)
        #expect(scratch == fixture.swarms.scratchDirectory(for: verifier.id).path)
        #expect(launch.systemPrompt.contains(scratch))
        try "log\n".write(toFile: scratch + "/build.log", atomically: true, encoding: .utf8)

        _ = try await fixture.swarms.removeMember("verifier", from: lead.id).get()
        #expect(await waitUntil { !FileManager.default.fileExists(atPath: scratch) })
    }

    // A folder left by a member whose session went while the app was closed is cleared
    // on the next launch, and a live member's folder is kept.
    @Test func leftoverScratchIsClearedOnLaunch() async throws {
        let index = ScratchDirectory(prefix: "swarm-index")
        let url = index.path("swarms.json")
        let fixture = SwarmFixture(url: url)
        defer { fixture.tearDown() }
        let (_, lead) = try fixture.coordinator()
        let worker = try await fixture.add("parser", to: lead.id)
        let kept = try #require(fixture.swarms.launch(for: worker.id)?.scratchDirectory)
        let leftover = fixture.scratchRoot.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: leftover, withIntermediateDirectories: true)

        _ = SwarmStore(store: fixture.store, hands: fixture.hands(), url: url, scratchRoot: fixture.scratchRoot)
        #expect(await waitUntil { !FileManager.default.fileExists(atPath: leftover.path) })
        #expect(FileManager.default.fileExists(atPath: kept))
    }

    // A board that cannot be read may still hold swarms. It is left as it is, the folders
    // its members may be using stay, and the store says what went wrong.
    @Test func anUnreadableBoardIsKeptAndReported() async throws {
        let index = ScratchDirectory(prefix: "swarm-index")
        let url = index.path("swarms.json")
        let damaged = Data("not a board".utf8)
        try damaged.write(to: url)
        let fixture = SwarmFixture(url: url)
        defer { fixture.tearDown() }
        let folder = fixture.scratchRoot.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let reopened = SwarmStore(store: fixture.store, hands: fixture.hands(), url: url,
                                  scratchRoot: fixture.scratchRoot)
        #expect(reopened.loadError != nil)

        let (_, lead) = try fixture.repository(named: "app")
        let session = try fixture.store.insertSession(in: lead.id, seed: .init(agent: .claudeCode)).get()
        _ = reopened.start(task: "Add tests", coordinator: session.id)
        #expect(reopened.saveError != nil)
        #expect(try Data(contentsOf: url) == damaged)
        try await Task.sleep(for: .milliseconds(200))
        #expect(FileManager.default.fileExists(atPath: folder.path))
    }

    @Test func aMergedMemberIsRemovedWithItsWorktrees() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, lead) = try fixture.coordinator()
        let worker = try await fixture.add("parser", to: lead.id)
        let worktree = try #require(worker.worktreePath)
        _ = try await fixture.swarms.removeMember("parser", from: lead.id).get()
        #expect(fixture.removedWorktrees.all == [worktree])
        #expect(!FileManager.default.fileExists(atPath: worktree))
    }

    @Test func onlyTheCoordinatorCanChangeTheTeam() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, lead) = try fixture.coordinator()
        _ = try await fixture.add("parser", to: lead.id)
        let tools = ["swarm_add_member": ["name": "sneaky", "role": "worker", "brief": "x"],
                     "swarm_remove_member": ["name": "coordinator"],
                     "swarm_merge": ["name": "parser"]] as [String: [String: Any]]
        for (tool, arguments) in tools {
            let result = await fixture.swarms.call(tool, arguments: SwarmJSON(arguments), from: "parser", in: lead.id)
            #expect(throws: Swarm.Failure.self) { try result.get() }
        }
        #expect(fixture.swarms.swarm(lead.id)?.members.count == 2)
    }

    @Test func theBoardIsKeptAcrossLaunches() async throws {
        let scratch = ScratchDirectory(prefix: "swarm-index")
        let url = scratch.path("swarms.json")
        let fixture = SwarmFixture(url: url)
        defer { fixture.tearDown() }
        let (_, lead) = try fixture.coordinator()
        _ = try await fixture.add("parser", to: lead.id)
        try fixture.swarms.post(from: "parser", in: lead.id, text: "@coordinator done").get()

        let reloaded = SwarmStore(store: fixture.store, hands: fixture.hands(), url: url,
                                  scratchRoot: fixture.scratchRoot)
        let swarm = try #require(reloaded.swarm(lead.id))
        #expect(swarm.posts.map(\.number) == [1, 2])
        #expect(swarm.member(named: "parser")?.readThrough == 1)
    }
}

// The board as the members' agents reach it: MCP over HTTP on the loopback interface,
// one address per member.
@MainActor
struct SwarmBoardServerTests {
    private func call(_ url: String, _ body: [String: Any]) async throws -> [String: Any] {
        var request = URLRequest(url: try #require(URL(string: url)))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, _) = try await URLSession.shared.data(for: request)
        return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func toolCall(_ url: String, _ name: String, _ arguments: [String: Any]) async throws -> (String, Bool) {
        let reply = try await call(url, ["jsonrpc": "2.0", "id": 3, "method": "tools/call",
                                         "params": ["name": name, "arguments": arguments]])
        let result = try #require(reply["result"] as? [String: Any])
        let text = (result["content"] as? [[String: Any]])?.first?["text"] as? String ?? ""
        return (text, result["isError"] as? Bool ?? false)
    }

    @Test func membersUseTheBoardThroughTheirOwnAddress() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, lead) = try fixture.coordinator()
        let worker = try await fixture.add("parser", to: lead.id)
        let leadURL = try #require(fixture.swarms.launch(for: lead.id)?.url)
        let workerURL = try #require(fixture.swarms.launch(for: worker.id)?.url)
        #expect(leadURL != workerURL)
        #expect(leadURL.hasPrefix("http://127.0.0.1:"))
        #expect(fixture.swarms.launch(for: worker.id)?.readableDirectories == [Attachments.folder.path])

        let hello = try await call(workerURL, ["jsonrpc": "2.0", "id": 1, "method": "initialize",
                                               "params": ["protocolVersion": "2025-06-18"]])
        let info = (hello["result"] as? [String: Any])?["serverInfo"] as? [String: Any]
        #expect(info?["name"] as? String == SwarmBoardServer.serverName)

        func names(_ url: String) async throws -> Set<String> {
            let listed = try await call(url, ["jsonrpc": "2.0", "id": 2, "method": "tools/list"])
            let tools = (listed["result"] as? [String: Any])?["tools"] as? [[String: Any]] ?? []
            return Set(tools.compactMap { $0["name"] as? String })
        }
        #expect(try await names(workerURL) == ["board_post", "board_read", "board_pin", "board_unpin", "swarm_members"])
        #expect(try await names(leadURL) == Set(SwarmToolCall.Action.allCases.map(\.rawValue)))

        // The coordinator is mid-turn, so the post waits for it to read rather than
        // waking it. The address says who is posting; nobody can post as another member.
        fixture.busy = [lead.id]
        fixture.delivered = []
        let (posted, failed) = try await toolCall(workerURL, "board_post", ["text": "done, see abc123", "to": ["coordinator"]])
        #expect(!failed, "\(posted)")
        let post = try #require(fixture.swarms.swarm(lead.id)?.posts.last)
        #expect(post.from == "parser" && post.to == ["coordinator"])

        let (read, _) = try await toolCall(leadURL, "board_read", [:])
        #expect(read.contains("@parser → @coordinator") && read.contains("done, see abc123"))
        let (again, _) = try await toolCall(leadURL, "board_read", [:])
        #expect(again == "No new posts for you.")
        // What it read mid-turn is not delivered to it again when the turn ends.
        fixture.busy = []
        fixture.swarms.turnEnded(lead.id)
        try await Task.sleep(for: .milliseconds(50))
        #expect(fixture.delivered.isEmpty)

        let (wrong, isError) = try await toolCall(workerURL, "board_post", ["text": "@nobody hi"])
        #expect(isError && wrong.contains("@nobody"))

        let stranger = leadURL.replacingOccurrences(of: "/swarm/", with: "/swarm/x")
        let refused = try await call(stranger, ["jsonrpc": "2.0", "id": 4, "method": "tools/list"])
        #expect(refused["error"] != nil)
    }
}
