import Foundation
import Observation
import Testing
@testable import MenuBarApp
@testable import StationCore

@MainActor
struct SessionTurnEndTests {
    private final class Flag: @unchecked Sendable {
        var raised = false
    }

    private let testPreferences = TestPreferences()
    private let store: ProjectStore
    private let scratch: ScratchDirectory

    init() {
        (store, scratch) = TestStore.make()
    }

    // A failed turn still ends, and whatever the agent left behind still needs reading.
    @Test func reportsATurnThatEndedEvenWhenItFailed() async throws {
        let project = try TestStore.project(in: store)
        let session = store.newSession(in: project.id, seed: .init(agent: .codex))
        let runner = SessionRunner(store: store, preferences: testPreferences.store, persistentAgentSessions: false,
                                   paths: [.codex: "/usr/bin/false"])
        defer { runner.stopAll() }
        var ended: [UUID] = []
        runner.onTurnEnded = { ended.append($0) }

        runner.send("Fix the bug", sessionID: session.id)

        #expect(await waitUntil { ended == [session.id] })
    }

    @Test(arguments: [TurnEnding.Outcome.stopped, .failed])
    func automaticRecapLeavesAPausedQueueAlone(_ outcome: TurnEnding.Outcome) async throws {
        let harness = try RunnerHarness(agent: .codex, script: """
        input=$(cat)
        printf '%s\\n' '{"type":"thread.started","thread_id":"thread-1"}'
        wait_for "$folder/fail"
        exit 1
        """, automaticRecapsEnabled: { true })
        defer { harness.tearDown() }
        let id = harness.session.id
        let runner = harness.runner
        harness.store.selection = .home

        runner.send("Check the changes", sessionID: id)
        try #require(await waitUntil { harness.store.session(id)?.codexSessionID == "thread-1" })
        runner.send("Run the tests", delivery: .afterTurn, sessionID: id)
        if outcome == .stopped {
            runner.stop(id)
        } else {
            try Data().write(to: harness.scratch.path("fail"))
        }

        try #require(await waitUntil { harness.store.hasFinished(id) })
        #expect(runner.lastTurnEnding(id)?.outcome == outcome)
        #expect(runner.canContinueAfterStop(id) == (outcome == .stopped))
        #expect(runner.canContinueAfterFailure(id) == (outcome == .failed))
        #expect(!runner.isRecapping(id))
        #expect(runner.queued(id).map(\.text) == ["Run the tests"])
        let prompts = harness.store.transcript(of: id).filter { $0.role == .user }
        #expect(prompts.map(\.text) == ["Check the changes"])
    }

    @Test func unseenFailureWithAnEmptyQueueStillGetsARecap() async throws {
        let harness = try RunnerHarness(agent: .codex, script: """
        input=$(cat)
        printf '%s\\n' '{"type":"thread.started","thread_id":"thread-1"}'
        if [ ! -f "$folder/failed" ]; then
            : > "$folder/failed"
            printf '%s\\n' '{"type":"turn.failed","error":{"message":"Connection failed"}}'
            exit 1
        fi
        printf '%s\\n' '{"type":"item.completed","item":{"id":"summary","item_type":"agent_message","text":"Check interrupted."}}'
        printf '%s\\n' '{"type":"turn.completed","usage":{"input_tokens":10,"output_tokens":2}}'
        """, automaticRecapsEnabled: { true })
        defer { harness.tearDown() }
        let id = harness.session.id
        harness.store.selection = .home

        harness.runner.send("Check the changes", sessionID: id)

        try #require(await waitUntil { harness.store.recap(for: id) != nil })
        #expect(harness.store.recap(for: id)?.text == "Check interrupted.")
        #expect(harness.runner.state(id) == .failed("Connection failed"))
        #expect(harness.runner.canContinueAfterFailure(id))
    }

    @Test func reportsFinishingOnlyAfterTheResultAndKeepsReadingUntilExit() async throws {
        let harness = try RunnerHarness(agent: .claudeCode, script: """
        printf '%s\\n' '{"type":"system","subtype":"init","session_id":"abc"}'
        printf '%s\\n' '{"type":"assistant","message":{"content":[{"type":"text","text":"Work complete"}]}}'
        wait_for "$folder/finish-response"
        printf '%s\\n' '{"type":"result","is_error":false,"result":"Work complete"}'
        wait_for "$folder/exit-process"
        printf '%s\\n' '{"type":"prompt_suggestion","suggestion":"Review the changes"}'
        """, promptSuggestionsEnabled: { true })
        defer { harness.tearDown() }
        let id = harness.session.id
        harness.runner.send("Fix the bug", sessionID: id)
        #expect(await waitUntil { harness.runner.state(id) == .streaming })
        #expect(harness.runner.completionActivity(id) == nil)

        let changed = Flag()
        withObservationTracking {
            _ = harness.runner.completionActivity(id)
        } onChange: {
            changed.raised = true
        }
        try Data().write(to: harness.scratch.path("finish-response"))
        #expect(await waitUntil { harness.runner.completionActivity(id) == .finishing })
        #expect(changed.raised)
        #expect(harness.runner.state(id).isBusy)
        #expect(SessionActivity.line(for: harness.session, store: harness.store,
                                     runner: harness.runner) == "Finishing up")

        try Data().write(to: harness.scratch.path("exit-process"))
        #expect(await waitUntil { harness.runner.state(id) == .idle })
        #expect(harness.runner.completionActivity(id) == nil)
        #expect(harness.runner.suggestion(id) == "Review the changes")
    }

    // A swarm coordinator's turn that ends while its team works is a pause, not a stop,
    // so there is nothing for the person to answer yet.
    @Test func offersNoSuggestionWhileTheSwarmTeamIsAtWork() async throws {
        let harness = try RunnerHarness(agent: .claudeCode, script: """
        printf '%s\\n' '{"type":"system","subtype":"init","session_id":"abc"}'
        printf '%s\\n' '{"type":"assistant","message":{"content":[{"type":"text","text":"Waiting on the team"}]}}'
        printf '%s\\n' '{"type":"result","is_error":false,"result":"Waiting on the team"}'
        printf '%s\\n' '{"type":"prompt_suggestion","suggestion":"Is the layout worker still going"}'
        """, promptSuggestionsEnabled: { true })
        defer { harness.tearDown() }
        harness.runner.isTeamAtWork = { _ in true }
        let id = harness.session.id

        harness.runner.send("Continue the work", sessionID: id)

        #expect(await waitUntil { harness.runner.store.transcript(of: id).contains { $0.text == "Waiting on the team" } })
        #expect(await waitUntil { !harness.runner.state(id).isBusy })
        #expect(harness.runner.suggestion(id) == nil)
    }
}
