import Foundation
import Testing
@testable import MenuBarApp
@testable import StationCore

@MainActor
struct SessionEngineTests {
    private static let asksAQuestion = #"""
    printf '%s\n' '{"type":"assistant","message":{"content":[{"type":"text","text":"Working."}]}}'
    printf '%s\n' '{"type":"control_request","request_id":"question","request":{"subtype":"can_use_tool","tool_name":"AskUserQuestion","input":{"questions":[{"question":"Which option?","header":"Choice","options":[{"label":"One","description":"First"},{"label":"Two","description":"Second"}]}]},"requires_user_interaction":true}}'
    wait_for "$folder/finish"
    """#

    private func toolRequest(offersAlways: Bool) -> PermissionRequest {
        PermissionRequest(id: "tool", toolName: "Bash", title: "Run", subject: "ls", detail: "",
                          input: Data("{}".utf8), suggestions: nil,
                          alwaysTitle: offersAlways ? "Always allow ls" : nil, questions: [])
    }

    private var question: PermissionRequest {
        .question(id: "question", [
            ["question": "Which option?", "header": "Choice",
             "options": [["label": "One", "description": "First"]]],
            ["question": "Why?", "header": "Reason", "options": []],
        ])
    }

    @Test func aQuestionTakesOnlyAFullSetOfAnswersOrASkip() {
        #expect(SessionEngine.fits(.answers(["Which option?": "One", "Why?": "Faster"]), question))
        #expect(!SessionEngine.fits(.answers(["Which option?": "One"]), question))
        #expect(!SessionEngine.fits(.answers(["Which option?": "One", "Why?": "  "]), question))
        #expect(SessionEngine.fits(.deny, question))
        #expect(!SessionEngine.fits(.allowOnce, question))
        #expect(!SessionEngine.fits(.allowAlways, question))
        #expect(!SessionEngine.fits(.revise("Change it"), question))
    }

    @Test func alwaysIsOnlyTakenWhenTheAgentOfferedIt() {
        #expect(SessionEngine.fits(.allowAlways, toolRequest(offersAlways: true)))
        #expect(!SessionEngine.fits(.allowAlways, toolRequest(offersAlways: false)))
        #expect(SessionEngine.fits(.allowOnce, toolRequest(offersAlways: false)))
        #expect(SessionEngine.fits(.allowAddingDirectory("/tmp/elsewhere"), toolRequest(offersAlways: false)))
        #expect(!SessionEngine.fits(.answers(["Which option?": "One"]), toolRequest(offersAlways: true)))
    }

    @Test func commandsForASessionThatHasGoneAreTurnedAwayInWords() throws {
        let fixture = try RunnerHarness(agent: .claudeCode, script: Self.asksAQuestion)
        defer { fixture.tearDown() }
        let engine = SessionEngine(store: fixture.store, runner: fixture.runner, gitStats: GitStatsCache())
        let gone = "This session is no longer available."

        #expect(engine.send("Hello", to: UUID()).refusal == gone)
        #expect(engine.stop(UUID()).refusal == gone)
        #expect(engine.answer("question", with: .deny, in: UUID()).refusal == gone)
        #expect(fixture.store.transcript(of: fixture.session.id).isEmpty)
    }

    @Test func anEmptyPromptIsNotSent() throws {
        let fixture = try RunnerHarness(agent: .claudeCode, script: Self.asksAQuestion)
        defer { fixture.tearDown() }
        let engine = SessionEngine(store: fixture.store, runner: fixture.runner, gitStats: GitStatsCache())

        #expect(engine.send("  \n", to: fixture.session.id).refusal == "Write a prompt first.")
        #expect(!fixture.runner.state(fixture.session.id).isBusy)
    }

    @Test func instructionsWithNoTextAreStillSent() async throws {
        let fixture = try RunnerHarness(agent: .claudeCode, script: Self.asksAQuestion)
        defer { fixture.tearDown() }
        let engine = SessionEngine(store: fixture.store, runner: fixture.runner, gitStats: GitStatsCache())
        let id = fixture.session.id

        #expect(engine.send("", customInstructions: "Keep it short", to: id).refusal == nil)
        #expect(await waitUntil {
            fixture.store.transcript(of: id).contains { $0.text.contains("Keep it short") }
        })
    }

    @Test func anAnswerMustMeetTheQuestionThatIsWaiting() async throws {
        let fixture = try RunnerHarness(agent: .claudeCode, script: Self.asksAQuestion)
        defer { fixture.tearDown() }
        let engine = SessionEngine(store: fixture.store, runner: fixture.runner, gitStats: GitStatsCache())
        let id = fixture.session.id

        #expect(engine.send("Work", to: id).refusal == nil)
        #expect(await waitUntil { fixture.runner.question(id) != nil })

        #expect(engine.answer("an-old-question", with: .deny, in: id).refusal == "That question is no longer waiting for an answer.")
        #expect(engine.answer("question", with: .allowOnce, in: id).refusal == "That answer is not valid for this question.")
        #expect(fixture.runner.question(id) != nil)

        #expect(engine.answer("question", with: .answers(["Which option?": "Two"]), in: id).refusal == nil)
        #expect(fixture.runner.question(id) == nil)
    }

    @Test func aRefusalCarriesItsReasonOnAsTheNextPrompt() async throws {
        let fixture = try RunnerHarness(agent: .claudeCode, script: Self.asksAQuestion)
        defer { fixture.tearDown() }
        let engine = SessionEngine(store: fixture.store, runner: fixture.runner, gitStats: GitStatsCache())
        let id = fixture.session.id

        engine.send("Work", to: id)
        #expect(await waitUntil { fixture.runner.question(id) != nil })
        #expect(engine.answer("question", with: .deny, reason: "Neither, use the old one", in: id).refusal == nil)

        #expect(fixture.runner.question(id) == nil)
        #expect(await waitUntil {
            fixture.runner.queued(id).contains { $0.text.contains("Neither, use the old one") }
                || fixture.store.transcript(of: id).contains { $0.text.contains("Neither, use the old one") }
        })
    }

    @Test func aNewSessionStartsOnTheAppDefaultsAndTakesItsFirstPrompt() async throws {
        let fixture = try RunnerHarness(agent: .claudeCode, script: Self.asksAQuestion)
        defer { fixture.tearDown() }
        let engine = SessionEngine(store: fixture.store, runner: fixture.runner, gitStats: GitStatsCache(),
                            defaultAgentAvatarName: { "fox.png" })

        let created = try await engine.createSession(
            in: fixture.session.projectID, worktree: true, prompt: "Start here").get()

        #expect(fixture.store.session(created.id) != nil)
        #expect(created.worktreePath == nil, "a folder that is not a repository has no worktree to make")
        #expect(created.agentAvatarName == "fox.png")
        #expect(await waitUntil {
            fixture.store.transcript(of: created.id).contains { $0.text.contains("Start here") }
        })
    }

    @Test func aClientCanStartADesignAsANewSessionOrBesideAChat() async throws {
        let fixture = try RunnerHarness(agent: .claudeCode, script: Self.asksAQuestion)
        defer { fixture.tearDown() }
        let engine = SessionEngine(store: fixture.store, runner: fixture.runner, gitStats: GitStatsCache())

        let design = try await engine.createSession(
            in: fixture.session.projectID, worktree: false, mode: .design).get()
        #expect(fixture.store.session(design.id)?.ownsDesign == true)
        #expect(!engine.canStartDesign(for: design.id))

        let chat = fixture.session.id
        #expect(engine.canStartDesign(for: chat))
        #expect(engine.startDesign(for: chat).refusal == nil)
        let companion = try #require(fixture.store.designSession(for: chat))
        #expect(companion.ownsDesign)
        #expect(!engine.canStartDesign(for: chat))
        #expect(engine.startDesign(for: chat).refusal == "This session already has a Design.")
    }

    @Test func aNewSessionNeedsAProjectThatIsStillThere() async throws {
        let fixture = try RunnerHarness(agent: .claudeCode, script: Self.asksAQuestion)
        defer { fixture.tearDown() }
        let engine = SessionEngine(store: fixture.store, runner: fixture.runner, gitStats: GitStatsCache())

        let result = await engine.createSession(in: UUID(), worktree: false)

        #expect(result.refusal == "That project is no longer available.")
    }

    @Test func aNewSessionCanStartInAWorkspaceWithOrWithoutMembers() async throws {
        let fixture = try RunnerHarness(agent: .claudeCode, script: Self.asksAQuestion)
        defer { fixture.tearDown() }
        let engine = SessionEngine(store: fixture.store, runner: fixture.runner, gitStats: GitStatsCache())
        let project = fixture.session.projectID
        let grouped = try #require(fixture.store.addWorkspace(name: "Group", projectIDs: [project],
                                                               leadProjectID: project))
        let empty = try #require(fixture.store.addWorkspace(name: "Scratch", projectIDs: [], leadProjectID: nil))

        let led = try await engine.createSession(inWorkspace: grouped.id, worktree: true, prompt: "Go").get()
        #expect(led.workspaceID == grouped.id)
        #expect(led.projectID == project)
        #expect(led.worktreePath == nil, "a folder that is not a repository has no worktree to make")
        #expect(await waitUntil { fixture.store.transcript(of: led.id).contains { $0.text.contains("Go") } })

        let scratch = try await engine.createSession(inWorkspace: empty.id, worktree: true).get()
        #expect(scratch.workspaceID == empty.id)
        #expect(scratch.projectID != project, "a workspace with no member works in a folder of its own")

        let gone = await engine.createSession(inWorkspace: UUID(), worktree: false)
        #expect(gone.refusal == "That workspace is no longer available.")
    }
}

extension Result where Failure == SessionEngine.Failure {
    var refusal: String? {
        guard case .failure(let failure) = self else { return nil }
        return failure.message
    }
}
