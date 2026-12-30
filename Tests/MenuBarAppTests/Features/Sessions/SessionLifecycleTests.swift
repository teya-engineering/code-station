import Darwin
import Foundation
import Testing
@testable import MenuBarApp
@testable import StationCore

@MainActor
struct SessionLifecycleTests {
    private let testPreferences = TestPreferences()
    private let store: ProjectStore
    private let scratch: ScratchDirectory

    init() {
        (store, scratch) = TestStore.make()
    }

    @Test func recordsAProjectSessionOnlyAfterItsWorktreeExists() async throws {
        let project = try TestStore.project(in: store, named: "project")
        let sessionID = UUID()
        let projectPath = project.path
        let projectName = project.name
        let worktrees = WorktreeOperations(
            addProject: { path, name, receivedID, base, branch in
                #expect(path == projectPath)
                #expect(name == projectName)
                #expect(receivedID == sessionID)
                #expect(base == "origin/main")
                #expect(branch == "feature/login")
                return .success(GitWorktree.Created(path: "/worktrees/project",
                                                    branch: "feature/login"))
            },
            addWorkspaceProject: { _, _, _, _, _, _ in
                .failure(GitWorktree.Failure(message: "Unexpected workspace operation"))
            },
            remove: { _, _, _ in
                .failure(GitWorktree.Failure(message: "Unexpected removal"))
            })

        let result = await SessionLifecycle.createWorktreeSession(
            in: project, id: sessionID, base: "origin/main", branch: "feature/login",
            agent: .codex, model: "gpt-5.6-terra",
            agentAvatarName: "agent-avatar-2.png", mode: .design, title: "Login work",
            store: store, worktrees: worktrees)

        let session = try result.get()
        #expect(session.id == sessionID)
        #expect(session.title == "Login work")
        #expect(session.titleRevision != nil)
        #expect(session.worktreePath == "/worktrees/project")
        #expect(session.agent == .codex)
        #expect(session.settings?.model == "gpt-5.6-terra")
        #expect(session.agentAvatarName == "agent-avatar-2.png")
        #expect(session.mode == .design)
        #expect(store.session(sessionID)?.worktreeBranch == "feature/login")
    }

    @Test func protectsAWorktreeWhileItsSessionIsBeingCreated() async throws {
        let project = try TestStore.project(in: store, named: "project")
        let sessionID = UUID()
        let planned = GitWorktree.plan(projectName: project.name, sessionID: sessionID)
        let worktrees = WorktreeOperations(
            addProject: { _, _, _, _, _ in
                let isProtected = await MainActor.run {
                    store.protectsWorktree(at: planned.path)
                }
                #expect(isProtected)
                return .success(planned)
            },
            addWorkspaceProject: { _, _, _, _, _, _ in
                .failure(GitWorktree.Failure(message: "Unexpected workspace operation"))
            },
            remove: { _, _, _ in
                .failure(GitWorktree.Failure(message: "Unexpected removal"))
            })

        let result = await SessionLifecycle.createWorktreeSession(
            in: project, id: sessionID, base: nil, store: store, worktrees: worktrees)

        let session = try result.get()
        #expect(session.worktreePath == planned.path)
        #expect(store.creatingWorktreePaths.isEmpty)
        #expect(store.protectsWorktree(at: planned.path))
    }

    @Test func rollsBackWorkspaceWorktreesWhenCreationFails() async throws {
        let first = try project(named: "first")
        let second = try project(named: "second")
        let workspace = store.addWorkspace(name: "Workspace",
                                           projectIDs: [first.id, second.id],
                                           leadProjectID: first.id)!
        let recorder = RemovalRecorder()
        let choice = WorkspaceSessionChoice(
            sessionID: UUID(),
            projects: [
                WorkspaceProjectChoice(projectID: first.id, useWorktree: true),
                WorkspaceProjectChoice(projectID: second.id, useWorktree: true)
            ],
            agent: .codex)
        let worktrees = WorktreeOperations(
            addProject: { _, _, _, _, _ in
                .failure(GitWorktree.Failure(message: "Unexpected project operation"))
            },
            addWorkspaceProject: { _, name, _, _, _, _ in
                guard name == "first" else {
                    let firstIsProtected = await MainActor.run {
                        store.protectsWorktree(at: "/worktrees/first")
                    }
                    #expect(firstIsProtected)
                    return .failure(GitWorktree.Failure(message: "Second checkout failed"))
                }
                return .success(GitWorktree.Created(path: "/worktrees/first",
                                                    branch: "code-station/test"))
            },
            remove: { path, _, _ in
                await recorder.record(path)
                return .success(())
            })

        let result = await SessionLifecycle.createWorkspaceSession(
            choice, in: workspace, store: store, worktrees: worktrees)

        guard case .failure(let failure) = result else {
            Issue.record("Expected workspace creation to fail")
            return
        }
        #expect(failure.title == "Could not create a worktree for second")
        #expect(failure.message == "Second checkout failed")
        #expect(store.sessions.isEmpty)
        #expect(store.creatingWorktreePaths.isEmpty)
        #expect(await recorder.recordedPaths() == ["/worktrees/first"])
    }

    @Test func forksEachWorkspaceCheckoutFromItsChosenBase() async throws {
        let first = try project(named: "first")
        let second = try project(named: "second")
        let workspace = store.addWorkspace(name: "Workspace",
                                           projectIDs: [first.id, second.id],
                                           leadProjectID: first.id)!
        let recorder = BaseRecorder()
        let choice = WorkspaceSessionChoice(
            sessionID: UUID(),
            projects: [
                WorkspaceProjectChoice(projectID: first.id, useWorktree: true,
                                       base: "origin/main"),
                WorkspaceProjectChoice(projectID: second.id, useWorktree: true)
            ],
            agent: .claudeCode,
            mode: .design,
            branch: "feature/login",
            title: "Login work")
        let worktrees = WorktreeOperations(
            addProject: { _, _, _, _, _ in
                .failure(GitWorktree.Failure(message: "Unexpected project operation"))
            },
            addWorkspaceProject: { _, name, _, _, base, branch in
                #expect(branch == "feature/login")
                await recorder.record(name: name, base: base)
                return .success(GitWorktree.Created(path: "/worktrees/\(name)",
                                                    branch: "code-station/test"))
            },
            remove: { _, _, _ in
                .failure(GitWorktree.Failure(message: "Unexpected removal"))
            })

        let result = await SessionLifecycle.createWorkspaceSession(
            choice, in: workspace, store: store, worktrees: worktrees)

        let session = try result.get()
        #expect(session.mode == .design)
        #expect(session.title == "Login work")
        #expect(await recorder.bases() == ["first": "origin/main", "second": nil])
    }

    @Test func rollsBackAWorktreeWhenTheSessionIndexCannotBeSaved() async throws {
        let project = try TestStore.project(in: store)
        let recorder = RemovalRecorder()
        let worktrees = WorktreeOperations(
            addProject: { _, _, _, _, _ in
                .success(GitWorktree.Created(path: "/worktrees/project",
                                             branch: "code-station/test"))
            },
            addWorkspaceProject: { _, _, _, _, _, _ in
                .failure(GitWorktree.Failure(message: "Unexpected workspace operation"))
            },
            remove: { path, _, _ in
                await recorder.record(path)
                return .success(())
            })
        // The index cannot be written once its folder has become a plain file.
        try FileManager.default.removeItem(at: scratch.url)
        try Data("not a directory".utf8).write(to: scratch.url)

        let result = await SessionLifecycle.createWorktreeSession(
            in: project, id: UUID(), base: nil, store: store, worktrees: worktrees)

        guard case .failure(let failure) = result else {
            Issue.record("Expected persistence to fail")
            return
        }
        #expect(failure.title == "Could not save the session")
        #expect(store.sessions.isEmpty)
        #expect(store.creatingWorktreePaths.isEmpty)
        #expect(await recorder.recordedPaths() == ["/worktrees/project"])
    }

    // Work that did not land cleanly is handed to the agent as a ready request, so the
    // user sees it the moment the session opens and can send it as it is.
    @Test func leavesTheCarryOverNoteInTheNewSessionsComposer() async throws {
        let project = try TestStore.project(in: store, named: "project")
        let composer = SessionComposerStore()
        let sessionID = UUID()
        var worktrees = WorktreeOperations(
            addProject: { _, _, _, _, _ in
                .success(GitWorktree.Created(path: "/worktrees/project",
                                             branch: "code-station/test"))
            },
            addWorkspaceProject: { _, _, _, _, _, _ in
                .failure(GitWorktree.Failure(message: "Unexpected workspace operation"))
            },
            remove: { _, _, _ in .success(()) })
        worktrees.carry = { folder, worktree in
            #expect(worktree == "/worktrees/project")
            return GitCarryOver.Outcome(conflicts: ["shared.txt"])
        }

        _ = try await SessionLifecycle.createWorktreeSession(
            in: project, id: sessionID, base: "origin/main", carryChanges: true,
            store: store, composer: composer, worktrees: worktrees).get()

        #expect(composer.draft(sessionID).text.contains("- shared.txt"))
        #expect(composer.draft(sessionID).text.contains("origin/main"))
    }

    @Test func attachesAProjectInAWorktreeOnTheSessionsBranch() async throws {
        let session = try workspaceSession(branch: "feature/login")
        let third = try project(named: "third")
        let planned = GitWorktree.plan(projectName: third.name, projectID: third.id,
                                       sessionID: session.id, branch: "feature/login")
        let composer = SessionComposerStore()
        composer.editDraft(session.id) { $0.text = "Half a thought" }
        let sessionID = session.id
        var worktrees = WorktreeOperations(
            addProject: { _, _, _, _, _ in
                .failure(GitWorktree.Failure(message: "Unexpected project operation"))
            },
            addWorkspaceProject: { _, _, _, receivedID, _, branch in
                #expect(receivedID == sessionID)
                #expect(branch == "feature/login")
                return .success(planned)
            },
            remove: { _, _, _ in .failure(GitWorktree.Failure(message: "Unexpected removal")) })
        worktrees.carry = { _, _ in GitCarryOver.Outcome(conflicts: ["shared.txt"]) }

        let updated = try await SessionLifecycle.attachProject(
            third, to: session, useWorktree: true, base: nil, carryChanges: true,
            newWorkspaceRemovalDays: nil, store: store, composer: composer, worktrees: worktrees).get()

        #expect(updated.sessionProjects?.last == SessionProject(
            projectID: third.id, worktreePath: planned.path, worktreeBranch: "feature/login"))
        #expect(store.workingDirectories(for: updated).last == planned.path)
        #expect(store.workspace(try #require(session.workspaceID))?.projectIDs.last == third.id)
        let draft = composer.draft(session.id).text
        #expect(draft.hasPrefix("I attached third to this session at \(planned.path)."))
        #expect(draft.contains("- shared.txt"))
        #expect(draft.hasSuffix("Half a thought"))
    }

    // A worktree that was already on disk is attached as it is. Only one the session made
    // goes with it: a borrowed one belongs to whoever made it.
    @Test func attachesAnExistingWorktreeAndKeepsABorrowedOneOnRemoval() async throws {
        let session = try workspaceSession(branch: "feature/login")
        let third = try project(named: "third")
        let fourth = try project(named: "fourth")
        let refuseAdds = operationsForRemoval { .success(()) }
        let borrowed = SessionProject(projectID: third.id, worktreePath: "/elsewhere/third-fix",
                                      worktreeBranch: "fix", ownsWorktree: false)
        let made = SessionProject(projectID: fourth.id, worktreePath: "/elsewhere/fourth-fix",
                                  worktreeBranch: "fix")

        let composer = SessionComposerStore()
        _ = try await SessionLifecycle.attachProject(
            third, to: session, useWorktree: false, base: nil, carryChanges: false,
            newWorkspaceRemovalDays: nil, existing: borrowed, store: store, composer: composer,
            worktrees: refuseAdds).get()
        let updated = try await SessionLifecycle.attachProject(
            fourth, to: try #require(store.session(session.id)), useWorktree: false, base: nil,
            carryChanges: false, newWorkspaceRemovalDays: nil, existing: made, store: store,
            worktrees: refuseAdds).get()

        #expect(Array(try #require(updated.sessionProjects).suffix(2)) == [borrowed, made])
        #expect(store.workingDirectories(for: updated).contains("/elsewhere/third-fix"))
        #expect(composer.draft(session.id).text.contains("at /elsewhere/third-fix."))

        let pending = try store.prepareSessionRemoval(session.id).get()
        let removed = pending.worktrees.map(\.path)
        #expect(removed.contains("/worktrees/first"))
        #expect(removed.contains("/elsewhere/fourth-fix"))
        #expect(!removed.contains("/elsewhere/third-fix"))
    }

    @Test func suggestsAProjectTheAgentWorkedInUntilItIsTurnedDown() async throws {
        let lead = try project(named: "lead")
        let other = try project(named: "other")
        let session = store.newSession(in: lead.id)
        let input = try JSONSerialization.data(withJSONObject: ["file_path": other.path + "/a.swift"])
        store.append(ChatMessage(role: .user, text: "Fix it everywhere"), to: session.id)
        store.append(ChatMessage(role: .assistant, tools: [
            ToolUse(id: "e", name: "Edit", input: String(decoding: input, as: UTF8.self), result: "ok")
        ]), to: session.id)

        await store.refreshProjectReach(session.id)
        #expect(store.reachSuggestions(for: session.id).map(\.projectID) == [other.id])

        store.dismissReach(other.id, in: session.id)
        #expect(store.reachSuggestions(for: session.id).isEmpty)
        #expect(store.session(session.id)?.dismissedReachProjectIDs == [other.id])
        let saved = try JSONEncoder().encode(try #require(store.session(session.id)))
        #expect(try JSONDecoder().decode(ChatSession.self, from: saved).dismissedReachProjectIDs == [other.id])
    }

    @Test func suggestsCloningARepositoryUntilItIsTurnedDown() async throws {
        let lead = try project(named: "lead")
        let session = store.newSession(in: lead.id)
        let input = try JSONSerialization.data(withJSONObject: ["command": "gh pr create --repo acme/grants --fill"])
        store.append(ChatMessage(role: .user, text: "Fix the grants too"), to: session.id)
        store.append(ChatMessage(role: .assistant, tools: [
            ToolUse(id: "p", name: "Bash", input: String(decoding: input, as: UTF8.self),
                    result: "https://github.com/acme/grants/pull/9\n")
        ]), to: session.id)

        await store.refreshProjectReach(session.id)
        let repository = try #require(store.repositorySuggestions(for: session.id).first)
        #expect(repository.name == "grants")

        store.dismissReach(repository: repository.id, in: session.id)
        #expect(store.repositorySuggestions(for: session.id).isEmpty)
        let saved = try JSONEncoder().encode(try #require(store.session(session.id)))
        #expect(try JSONDecoder().decode(ChatSession.self, from: saved).dismissedReachRepositories
            == [repository.id])
    }

    // A worktree one session made and another borrowed is still in use when its maker
    // goes. It stays on disk and passes to the borrower, which removes it in turn.
    @Test func aWorktreeAnotherSessionBorrowedOutlivesItsMaker() async throws {
        let maker = try workspaceSession(branch: "feature/login")
        let first = try #require(store.checkoutProjects(for: maker).first)
        let borrowed = SessionProject(projectID: first.projectID, worktreePath: "/worktrees/first",
                                      worktreeBranch: "feature/login", ownsWorktree: false)
        let borrower = try store.insertSession(in: try #require(maker.workspaceID),
                                               projects: [borrowed]).get()

        #expect(store.worktreesGoing(with: maker).isEmpty)
        let pending = try store.prepareSessionRemoval(maker.id).get()
        #expect(!pending.worktrees.map(\.path).contains("/worktrees/first"))

        let heir = try #require(store.session(borrower.id))
        #expect(store.checkoutProjects(for: heir).first?.ownsWorktree == nil)
        _ = store.finishSessionRemoval(maker.id)
        let heirs = try store.prepareSessionRemoval(borrower.id).get()
        #expect(heirs.worktrees.map(\.path) == ["/worktrees/first"])
    }

    // A run of a task cannot take in another project, so its agent's work elsewhere is
    // not offered either.
    @Test func aTaskRunIsNotOfferedProjectsToAttach() async throws {
        let other = try project(named: "other")
        let task = try store.addTask(named: "Release", prompt: "Ship it", in: scratch.path("tasks")).get()
        let run = store.newSession(in: task.id)
        let input = try JSONSerialization.data(withJSONObject: ["file_path": other.path + "/a.swift"])
        store.append(ChatMessage(role: .user, text: "Go"), to: run.id)
        store.append(ChatMessage(role: .assistant, tools: [
            ToolUse(id: "e", name: "Edit", input: String(decoding: input, as: UTF8.self), result: "ok")
        ]), to: run.id)

        await store.refreshProjectReach(run.id)
        #expect(!store.canAttachProjects(to: run))
        #expect(store.reachSuggestions(for: run.id).isEmpty)
    }

    @Test func attachingNotifiesBothConversationsAndKeepsTheirDrafts() async throws {
        let lead = try project(named: "lead")
        let session = store.newSession(in: lead.id)
        let design = try store.startDesign(for: session.id).get()
        let other = try project(named: "other")
        let composer = SessionComposerStore()
        composer.editDraft(session.id) { $0.text = "Build draft" }
        composer.editDraft(design.id) { $0.text = "Design draft" }

        let updated = try await SessionLifecycle.attachProject(
            other, to: session, useWorktree: false, base: nil, carryChanges: false,
            newWorkspaceRemovalDays: nil, store: store, composer: composer).get()

        let updatedDesign = try #require(store.session(design.id))
        #expect(updatedDesign.workspaceID == updated.workspaceID)
        #expect(updatedDesign.sessionProjects == updated.sessionProjects)
        for (id, draft) in [(session.id, "Build draft"), (design.id, "Design draft")] {
            let text = composer.draft(id).text
            #expect(text.hasPrefix("I attached other to this session at \(other.path)."))
            #expect(text.contains("AGENTS.md or CLAUDE.md"))
            #expect(text.hasSuffix(draft))
        }
        let loaded = ProjectStore(preferences: testPreferences.store, storeURL: store.storeURL)
        #expect(loaded.session(design.id)?.sessionProjects == updated.sessionProjects)
        #expect(loaded.session(session.id)?.workspaceID == updated.workspaceID)
    }

    @Test func removesTheNewWorktreeWhenTheAttachCannotBeSaved() async throws {
        let session = try workspaceSession(branch: "feature/login")
        let third = try project(named: "third")
        let recorder = RemovalRecorder()
        let worktrees = WorktreeOperations(
            addProject: { _, _, _, _, _ in
                .failure(GitWorktree.Failure(message: "Unexpected project operation"))
            },
            addWorkspaceProject: { _, _, _, _, _, _ in
                .success(GitWorktree.Created(path: "/worktrees/third",
                                             branch: "feature/login"))
            },
            remove: { path, _, _ in
                await recorder.record(path)
                return .success(())
            })
        // The index cannot be written once its folder has become a plain file.
        try FileManager.default.removeItem(at: scratch.url)
        try Data("not a directory".utf8).write(to: scratch.url)

        let workspaceID = try #require(session.workspaceID)
        let members = store.workspace(workspaceID)?.projectIDs

        let result = await SessionLifecycle.attachProject(
            third, to: session, useWorktree: true, base: nil, carryChanges: false,
            newWorkspaceRemovalDays: nil, store: store, worktrees: worktrees)

        guard case .failure = result else {
            Issue.record("Expected saving the attach to fail")
            return
        }
        #expect(store.session(session.id)?.sessionProjects == session.sessionProjects)
        #expect(store.workspace(workspaceID)?.projectIDs == members)
        #expect(store.creatingWorktreePaths.isEmpty)
        #expect(await recorder.recordedPaths() == ["/worktrees/third"])
    }

    @Test func leavesASingleProjectSessionAloneWhenTheAttachCannotBeSaved() async throws {
        let lead = try project(named: "lead")
        let session = store.newSession(in: lead.id)
        let other = try project(named: "other")
        let recorder = RemovalRecorder()
        let worktrees = WorktreeOperations(
            addProject: { _, _, _, _, _ in
                .failure(GitWorktree.Failure(message: "Unexpected project operation"))
            },
            addWorkspaceProject: { _, _, _, _, _, _ in
                .success(GitWorktree.Created(path: "/worktrees/other", branch: "code-station/test"))
            },
            remove: { path, _, _ in
                await recorder.record(path)
                return .success(())
            })
        let workspaceCount = store.workspaces.count
        try FileManager.default.removeItem(at: scratch.url)
        try Data("not a directory".utf8).write(to: scratch.url)

        let result = await SessionLifecycle.attachProject(
            other, to: session, useWorktree: true, base: nil, carryChanges: false,
            newWorkspaceRemovalDays: nil, store: store, worktrees: worktrees)

        guard case .failure(let failure) = result else {
            Issue.record("Expected saving the attach to fail")
            return
        }
        #expect(failure.message.contains("projects.json could not be saved"))
        #expect(store.session(session.id)?.workspaceID == nil)
        #expect(store.session(session.id)?.sessionProjects == nil)
        #expect(store.workspaces.count == workspaceCount)
        #expect(await recorder.recordedPaths() == ["/worktrees/other"])
    }

    @Test func keepsDeletionPendingWhenWorktreeRemovalFails() async throws {
        let runner = SessionRunner(store: store, preferences: testPreferences.store)
        let project = try TestStore.project(in: store, named: "project")
        let session = store.newSession(in: project.id,
                                       worktreePath: "/worktrees/project",
                                       worktreeBranch: "code-station/test")
        let worktrees = operationsForRemoval {
            .failure(GitWorktree.Failure(message: "Checkout is still in use"))
        }

        let result = await SessionLifecycle.remove(
            session, from: store, runner: runner, worktrees: worktrees)

        guard case .failure(let failure) = result else {
            Issue.record("Expected removal to fail")
            return
        }
        #expect(failure.message.contains("Checkout is still in use"))
        #expect(store.session(session.id) == nil)
        #expect(store.pendingSessionRemovals.map(\.id) == [session.id])

        let recoveryFailures = await SessionLifecycle.resumePendingRemovals(
            in: store, worktrees: operationsForRemoval { .success(()) })

        #expect(recoveryFailures.isEmpty)
        #expect(store.pendingSessionRemovals.isEmpty)
        #expect(ProjectStore(preferences: testPreferences.store, storeURL: store.storeURL).session(session.id) == nil)
    }

    @Test func aSecondOpinionAtWorkKeepsTheSessionRunning() throws {
        let runner = SessionRunner(store: store, preferences: testPreferences.store, paths: [:])
        let project = try TestStore.project(in: store, named: "project")
        let session = store.newSession(in: project.id)
        #expect(SessionTone(session.id, store: store, runner: runner) == .idle)

        // The repository has no changes, so the run would end on its own; it is stopped
        // before it gets the chance.
        let request = SecondOpinionRequest(repositories: [ReviewRepository(root: scratch.url.path, name: "App")],
                                           executable: "/usr/bin/false")
        runner.reviews.startSecondOpinion(session.id, reviewer: .init(agent: .codex), request: request)

        #expect(runner.state(session.id).isBusy == false)
        #expect(runner.isBusy(session.id))
        #expect(SessionTone(session.id, store: store, runner: runner) == .running)

        runner.reviews.stopSecondOpinion(session.id)
        #expect(!runner.isBusy(session.id))
        #expect(SessionTone(session.id, store: store, runner: runner) == .idle)
    }

    @Test func blocksNewPromptsWhileRemovalIsInProgress() throws {
        let runner = SessionRunner(store: store, preferences: testPreferences.store)
        let project = try TestStore.project(in: store, named: "project")
        let session = store.newSession(in: project.id)

        #expect(runner.beginRemoval(session.id))
        runner.send("must not be queued", sessionID: session.id)

        #expect(runner.queued(session.id).isEmpty)
        runner.cancelRemoval(session.id)
    }

    @Test func waitsForAStoppedAgentToExitBeforeDeletingItsSession() async throws {
        // The watchdog bounds the fixture's lifetime when the test runner is killed
        // before Swift can run its cleanup.
        let harness = try RunnerHarness(agent: .claudeCode, script: """
        trap '' TERM
        printf '%s' "$$" > "$folder/process-group.pid"
        (
            sleep 10
            kill -KILL 0
        ) &
        descendant=$!
        printf '%s' "$descendant" > "$folder/descendant.pid"
        while :; do sleep 3600; done
        """)
        defer { harness.tearDown() }
        let processGroupPIDFile = harness.scratch.path("process-group.pid")
        let descendantPIDFile = harness.scratch.path("descendant.pid")
        let store = harness.store
        let session = harness.session
        let runner = harness.runner
        // Changing the default after creation must not move this session to Codex.
        runner.catalog.agent = .codex
        runner.send("start", sessionID: session.id)
        defer {
            if let processGroup = readPID(in: processGroupPIDFile) {
                CommandRunner.signalProcessGroup(processGroup, signal: SIGKILL)
            }
        }

        #expect(runner.state(session.id).isBusy)
        try #require(await waitUntil { readPID(in: descendantPIDFile) != nil })
        let descendantPID = try #require(readPID(in: descendantPIDFile))
        runner.stop(session.id)
        #expect(runner.state(session.id) == .stopping)

        let blocked = await SessionLifecycle.remove(
            session, from: store, runner: runner,
            worktrees: operationsForRemoval { .success(()) })
        guard case .failure(let failure) = blocked else {
            Issue.record("Expected deletion to wait for process exit")
            return
        }
        #expect(failure.message == "Stop this session before deleting it.")

        #expect(await waitUntil { !runner.state(session.id).isBusy })
        #expect(!processExists(descendantPID))

        let removed = await SessionLifecycle.remove(
            session, from: store, runner: runner,
            worktrees: operationsForRemoval { .success(()) })
        guard case .success = removed else {
            Issue.record("Expected deletion after process exit")
            return
        }
    }

    @Test func dropsSessionMetadataAfterWorktreeRemovalSucceeds() async throws {
        let runner = SessionRunner(store: store, preferences: testPreferences.store)
        let project = try TestStore.project(in: store, named: "project")
        let session = store.newSession(in: project.id,
                                       worktreePath: "/worktrees/project",
                                       worktreeBranch: "code-station/test")
        let worktrees = operationsForRemoval { .success(()) }

        let result = await SessionLifecycle.remove(
            session, from: store, runner: runner, worktrees: worktrees)

        guard case .success = result else {
            Issue.record("Expected removal to succeed")
            return
        }
        #expect(store.session(session.id) == nil)
    }

    private func workspaceSession(branch: String) throws -> ChatSession {
        let first = try project(named: "first")
        let second = try project(named: "second")
        let workspace = try #require(store.addWorkspace(name: "Workspace",
                                                        projectIDs: [first.id, second.id],
                                                        leadProjectID: first.id))
        return try store.insertSession(in: workspace.id, projects: [
            SessionProject(projectID: first.id, worktreePath: "/worktrees/first",
                           worktreeBranch: branch),
            SessionProject(projectID: second.id, worktreePath: nil, worktreeBranch: nil)
        ]).get()
    }

    // A project whose name is exactly `name`, for tests that match on it.
    private func project(named name: String) throws -> Project {
        try FileManager.default.createDirectory(at: scratch.path(name),
                                                withIntermediateDirectories: true)
        return try #require(store.addProject(at: scratch.path(name)))
    }

    private func operationsForRemoval(
        _ remove: @escaping @Sendable () async -> Result<Void, GitWorktree.Failure>
    ) -> WorktreeOperations {
        WorktreeOperations(
            addProject: { _, _, _, _, _ in
                .failure(GitWorktree.Failure(message: "Unexpected add"))
            },
            addWorkspaceProject: { _, _, _, _, _, _ in
                .failure(GitWorktree.Failure(message: "Unexpected add"))
            },
            remove: { _, _, _ in await remove() })
    }

    private func readPID(in file: URL) -> pid_t? {
        guard let data = try? Data(contentsOf: file),
              let text = String(data: data, encoding: .utf8) else { return nil }
        return pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private func processExists(_ pid: pid_t) -> Bool {
        Darwin.kill(pid, 0) == 0 || errno == EPERM
    }
}

private actor BaseRecorder {
    private var received: [String: String?] = [:]

    func record(name: String, base: String?) {
        received[name] = base
    }

    func bases() -> [String: String?] {
        received
    }
}

private actor RemovalRecorder {
    private var paths: [String] = []

    func record(_ path: String) {
        paths.append(path)
    }

    func recordedPaths() -> [String] {
        paths
    }
}
