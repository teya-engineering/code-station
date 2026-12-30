import Foundation
import Synchronization
import Testing
@testable import MenuBarApp
@testable import StationCore

struct SessionTitleTests {
    @Test func cleansPlainTextTitles() {
        #expect(SessionTitle.cleaned("  ## Title: \"Fix the login retry\"  ") == "Fix the login retry")
        #expect(SessionTitle.cleaned("Fix\n the login\t retry") == "Fix the login retry")
        #expect(SessionTitle.cleaned("Login \u{2014} fix retries") == "Login - fix retries")
    }

    @Test func rejectsEmptyOrVerboseAnswers() {
        #expect(SessionTitle.cleaned(nil) == nil)
        #expect(SessionTitle.cleaned(" \n ") == nil)
        #expect(SessionTitle.cleaned("Here is a title for this session and an explanation of the changes") == nil)
        #expect(SessionTitle.cleaned(String(repeating: "x", count: 61)) == nil)
    }

    @Test func acceptsAShortTitleOneWordOverThePromptLimit() {
        #expect(SessionTitle.cleaned("Fix the retry button on the settings page again")
            == "Fix the retry button on the settings page again")
    }

    @Test func namesASessionAfterWhatItsFirstPromptCarries() {
        #expect(retitled(ChatMessage(role: .user, text: "Fix the login retry"))
            == "Fix the login retry")
        #expect(retitled(message(text: "", attachments: ["/tmp/pasted-3dea7157.png"]))
            == "Pasted image")
        #expect(retitled(message(text: "", attachments: ["/tmp/pasted-text-3dea7157.txt"]))
            == "Pasted text")
        #expect(retitled(message(text: "", attachments: ["/tmp/crash-report.txt"]))
            == "crash-report.txt")
        #expect(retitled(message(text: "", attachments: ["/tmp/one.png", "/tmp/two.png"]))
            == "2 attachments")
        #expect(retitled(ChatMessage(role: .user, text: " \n ")) == "New session")
    }

    @Test func aChosenTitleOutlastsTheFirstPrompt() {
        var session = ChatSession(projectID: UUID())
        session.rename(to: "  Payments cleanup ")
        session.retitleIfNeeded(from: ChatMessage(role: .user, text: "Fix the login retry"))
        #expect(session.title == "Payments cleanup")
        #expect(session.titleRevision != nil)
    }

    @Test(arguments: [nil, "", " \n "] as [String?])
    @MainActor func aSessionMadeWithoutATitleIsNamedByItsFirstPrompt(title: String?) throws {
        let (store, scratch) = TestStore.make()
        defer { withExtendedLifetime(scratch) {} }
        let project = try TestStore.project(in: store)
        var session = try store.insertSession(in: project.id, seed: .init(title: title)).get()
        #expect(session.title == "New session")
        #expect(session.titleRevision == nil)
        session.retitleIfNeeded(from: ChatMessage(role: .user, text: "Fix the login retry"))
        #expect(session.title == "Fix the login retry")
    }

    private func message(text: String, attachments: [String]) -> ChatMessage {
        var message = ChatMessage(role: .user, text: text)
        message.attachments = attachments
        return message
    }

    @Test func claudeWritesTheTitleFromACopyThatIsNeverSaved() {
        let arguments = SessionTitle.claudeArguments(prompt: "Name it", resume: "claude-1", model: "opus")
        #expect(arguments.starts(with: ["-p", "Name it"]))
        #expect(arguments.contains("--fork-session"))
        #expect(arguments.contains("--no-session-persistence"))
        #expect(arguments.firstIndex(of: "--resume").map { arguments[$0 + 1] } == "claude-1")
        #expect(arguments.firstIndex(of: "--tools").map { arguments[$0 + 1] } == "")
        #expect(arguments.firstIndex(of: "--model").map { arguments[$0 + 1] } == "opus")
    }

    @Test func onlyAgentsWithoutACopyAreHandedTheChat() {
        var request = SessionTitle.Request(agent: .codex, executable: "/bin/codex", searchPath: "",
                                           directories: ["/tmp"], conversationID: nil,
                                           chat: "User: Fix the login retry", model: nil)
        #expect(SessionTitle.prompt(for: request).hasPrefix(SessionTitle.prompt))
        #expect(SessionTitle.prompt(for: request).hasSuffix("User: Fix the login retry"))
        request.agent = .claudeCode
        request.conversationID = "claude-1"
        #expect(SessionTitle.prompt(for: request) == SessionTitle.prompt)
    }

    @Test func aLongChatKeepsItsFirstRequestAndItsEnd() {
        let messages = [ChatMessage(role: .user, text: "Fix the login retry")]
            + (1...20).map { ChatMessage(role: $0.isMultiple(of: 2) ? .user : .assistant,
                                         text: "Step \($0) " + String(repeating: "x", count: 200)) }
        let chat = SessionTitle.chat(messages, budget: 1_000)
        #expect(chat.hasPrefix("User: Fix the login retry\n\n…\n\n"))
        #expect(chat.contains("Step 20"))
        #expect(!chat.contains("Step 1 "))

        let short = SessionTitle.chat(Array(messages.prefix(2)))
        #expect(short.hasPrefix("User: Fix the login retry\n\nAgent: Step 1"))
        #expect(!short.contains("…"))
    }

    private func retitled(_ message: ChatMessage) -> String {
        var session = ChatSession(projectID: UUID())
        session.retitleIfNeeded(from: message)
        return session.title
    }
}

// Stands in for the title run, so these tests are about when a title is asked for and
// what becomes of the answer, not about any one CLI.
private final class TitleStub: Sendable {
    private struct State {
        var requests: [SessionTitle.Request] = []
        var outcome: Result<String, SecondOpinion.Failure> = .success("Fix login retries")
        var held = false
    }
    private let state = Mutex(State())

    init(_ outcome: Result<String, SecondOpinion.Failure> = .success("Fix login retries"),
         held: Bool = false) {
        state.withLock {
            $0.outcome = outcome
            $0.held = held
        }
    }

    var requests: [SessionTitle.Request] { state.withLock { $0.requests } }
    func release() { state.withLock { $0.held = false } }

    @MainActor func install(in runner: SessionRunner) {
        runner.generateTitle = { request in await self.generate(request) }
    }

    private func generate(_ request: SessionTitle.Request) async -> Result<String, SecondOpinion.Failure> {
        state.withLock { $0.requests.append(request) }
        while state.withLock({ $0.held }) { try? await Task.sleep(for: .milliseconds(10)) }
        return state.withLock { $0.outcome }
    }
}

@MainActor
struct SessionTitleRunnerTests {
    private let testPreferences = TestPreferences()

    @Test(arguments: AgentKind.allCases)
    func automaticallyTitlesOnlyTheFirstTurn(agent: AgentKind) async throws {
        let harness = try RunnerHarness(agent: agent, script: script(agent),
                                        automaticTitlesEnabled: { true })
        defer { harness.tearDown() }
        let titles = TitleStub()
        titles.install(in: harness.runner)
        harness.store.selection = .session(harness.session.id)
        harness.runner.send("Please fix the login retry logic", sessionID: harness.session.id)
        #expect(await waitUntil { harness.store.session(harness.session.id)?.title == "Fix login retries" })
        #expect(harness.store.transcript(of: harness.session.id).map(\.text)
            == ["Please fix the login retry logic", "Work complete"])
        #expect(harness.store.sidebarSession(harness.session.id)?.title == "Fix login retries")
        #expect(harness.store.save())
        #expect(ProjectStore(preferences: testPreferences.store, storeURL: harness.store.storeURL).session(harness.session.id)?.title
            == "Fix login retries")

        let request = try #require(titles.requests.first)
        #expect(request.agent == agent)
        #expect(request.model == PromptSuggestion.quickModel(for: agent))
        if agent == .claudeCode {
            #expect(request.conversationID == "claude-1")
        } else {
            #expect(request.conversationID == nil)
        }
        #expect(SessionTitle.prompt(for: request).contains(SessionTitle.prompt))
        #expect(request.chat.hasPrefix("User: Please fix the login retry logic"))

        harness.runner.send("Add a regression test", sessionID: harness.session.id)
        #expect(await waitUntil { harness.runner.state(harness.session.id) == .idle
            && harness.store.transcript(of: harness.session.id).last?.text == "Work complete"
            && harness.store.transcript(of: harness.session.id).count == 4 })
        #expect(titles.requests.count == 1)
        #expect(try starts(harness) == "work\nwork\n")
    }

    @Test(arguments: AgentKind.allCases)
    func manualGenerationWorksWithAutomaticTitlesOff(agent: AgentKind) async throws {
        let harness = try RunnerHarness(agent: agent, script: script(agent))
        defer { harness.tearDown() }
        let titles = TitleStub()
        titles.install(in: harness.runner)
        #expect(!harness.runner.canRegenerateTitle(harness.session.id))
        harness.runner.send("Please fix the login retry logic", sessionID: harness.session.id)
        #expect(await waitUntil { harness.runner.state(harness.session.id) == .idle })
        #expect(harness.store.session(harness.session.id)?.title == "Please fix the login retry logic")
        #expect(titles.requests.isEmpty)
        harness.store.renameSession(harness.session.id, to: "My old title")
        #expect(harness.runner.regenerateTitle(harness.session.id))
        #expect(harness.runner.isGeneratingTitle(harness.session.id))
        #expect(!harness.runner.regenerateTitle(harness.session.id))
        #expect(await waitUntil { harness.store.session(harness.session.id)?.title == "Fix login retries" })
        #expect(!harness.runner.isGeneratingTitle(harness.session.id))
        #expect(harness.store.transcript(of: harness.session.id).map(\.text)
            == ["Please fix the login retry logic", "Work complete"])
        #expect(try starts(harness) == "work\n")
    }

    // The title is not a turn, so the session is done the moment its turn is, and the
    // person can carry on while the title is written.
    @Test func aFirstTurnIsFinishedWhileItsTitleIsWritten() async throws {
        let harness = try RunnerHarness(agent: .codex, script: script(.codex),
                                        automaticTitlesEnabled: { true })
        defer { harness.tearDown() }
        let titles = TitleStub(held: true)
        titles.install(in: harness.runner)
        harness.store.selection = .home
        harness.runner.send("Fix the login retry", sessionID: harness.session.id)
        #expect(await waitUntil { harness.runner.isGeneratingTitle(harness.session.id) })
        #expect(harness.runner.state(harness.session.id) == .idle)
        #expect(!harness.runner.isWrappingUp(harness.session.id))
        #expect(harness.runner.completionActivity(harness.session.id) == nil)
        let notice = SidebarNotices.all(store: harness.store, runner: harness.runner)
            .first { $0.session.id == harness.session.id }?.notice
        #expect(notice == .finished)

        harness.runner.send("Add a regression test", sessionID: harness.session.id)
        #expect(await waitUntil { harness.runner.state(harness.session.id) == .idle
            && harness.store.transcript(of: harness.session.id).last?.text == "Work complete"
            && harness.store.transcript(of: harness.session.id).count == 4 })
        #expect(harness.runner.isGeneratingTitle(harness.session.id))

        titles.release()
        #expect(await waitUntil { harness.store.session(harness.session.id)?.title == "Fix login retries" })
        #expect(harness.store.transcript(of: harness.session.id).map(\.text)
            == ["Fix the login retry", "Work complete", "Add a regression test", "Work complete"])
    }

    @Test func aTitleCanBeAskedForWhileATurnRuns() async throws {
        let harness = try RunnerHarness(agent: .codex, script: script(.codex, holdsWork: true))
        defer { harness.tearDown() }
        let titles = TitleStub()
        titles.install(in: harness.runner)
        try Data().write(to: harness.scratch.path("release-work"))
        harness.runner.send("Fix the login retry", sessionID: harness.session.id)
        #expect(await waitUntil { harness.runner.state(harness.session.id) == .idle })
        try FileManager.default.removeItem(at: harness.scratch.path("release-work"))

        harness.runner.send("Add a regression test", sessionID: harness.session.id)
        #expect(await waitUntil {
            FileManager.default.fileExists(atPath: harness.scratch.path("work-streamed").path)
        })
        #expect(harness.runner.state(harness.session.id).isBusy)
        #expect(harness.runner.regenerateTitle(harness.session.id))
        #expect(await waitUntil { harness.store.session(harness.session.id)?.title == "Fix login retries" })
        #expect(harness.runner.state(harness.session.id).isBusy)

        try Data().write(to: harness.scratch.path("release-work"))
        #expect(await waitUntil { harness.runner.state(harness.session.id) == .idle })
    }

    @Test func automaticallyGeneratesBothATitleAndAnUnseenRecap() async throws {
        let harness = try RunnerHarness(agent: .codex, script: script(.codex),
                                        automaticRecapsEnabled: { true },
                                        automaticTitlesEnabled: { true })
        defer { harness.tearDown() }
        TitleStub().install(in: harness.runner)
        harness.store.selection = .session(harness.store.newSession(in: harness.session.projectID).id)
        harness.runner.send("Fix the login retry", sessionID: harness.session.id)
        #expect(await waitUntil { harness.store.recap(for: harness.session.id) != nil })
        #expect(await waitUntil { harness.store.session(harness.session.id)?.title == "Fix login retries" })
        #expect(harness.store.hasFinished(harness.session.id))
        #expect(try starts(harness) == "work\nrecap\n")
        #expect(harness.store.transcript(of: harness.session.id).map(\.text)
            == ["Fix the login retry", "Work complete"])
    }

    @Test func leavesAManuallyNamedSessionAlone() async throws {
        let harness = try RunnerHarness(agent: .codex, script: script(.codex),
                                        automaticTitlesEnabled: { true })
        defer { harness.tearDown() }
        let titles = TitleStub()
        titles.install(in: harness.runner)
        harness.store.renameSession(harness.session.id, to: "My title")
        harness.runner.send("Fix the login retry", sessionID: harness.session.id)
        #expect(await waitUntil { harness.runner.state(harness.session.id) == .idle })
        #expect(harness.store.session(harness.session.id)?.title == "My title")
        #expect(titles.requests.isEmpty)
    }

    @Test func aRenameDuringGenerationWinsEvenWhenTheNameIsReused() async throws {
        let harness = try RunnerHarness(agent: .codex, script: script(.codex))
        defer { harness.tearDown() }
        let titles = TitleStub(held: true)
        titles.install(in: harness.runner)
        harness.runner.send("Fix the login retry", sessionID: harness.session.id)
        #expect(await waitUntil { harness.runner.state(harness.session.id) == .idle })
        #expect(harness.runner.regenerateTitle(harness.session.id))
        #expect(await waitUntil { titles.requests.count == 1 })
        harness.store.renameSession(harness.session.id, to: "Another name")
        harness.store.renameSession(harness.session.id, to: "Fix the login retry")
        titles.release()
        #expect(await waitUntil { !harness.runner.isGeneratingTitle(harness.session.id) })
        #expect(harness.store.session(harness.session.id)?.title == "Fix the login retry")
    }

    @Test(arguments: [Result<String, SecondOpinion.Failure>.failure(.init(message: "The codex command stopped with status 1.")),
                      .success(""),
                      .success("Here is a title and an explanation of all of the changes made in this session")])
    func anUnusableTitleKeepsTheExistingName(outcome: Result<String, SecondOpinion.Failure>) async throws {
        let harness = try RunnerHarness(agent: .codex, script: script(.codex),
                                        automaticTitlesEnabled: { true })
        defer { harness.tearDown() }
        let titles = TitleStub(outcome)
        titles.install(in: harness.runner)
        harness.runner.send("Fix the login retry", sessionID: harness.session.id)
        #expect(await waitUntil { titles.requests.count == 1 && !harness.runner.isGeneratingTitle(harness.session.id) })
        #expect(harness.store.session(harness.session.id)?.title == "Fix the login retry")
        #expect(harness.runner.titleFailure == nil)
    }

    @Test(arguments: [(Result<String, SecondOpinion.Failure>.failure(.init(message: "The codex command stopped with status 1.")),
                       "stopped with status 1"),
                      (.success(""), "did not send a title back"),
                      (.success("Here is a title and an explanation of all of the changes made in this session"),
                       "too long to use as a title"),
                      (.success("Title:"), "did not send back a usable title")])
    func anAskedForTitleThatFailsSaysWhy(outcome: Result<String, SecondOpinion.Failure>, reason: String) async throws {
        let harness = try RunnerHarness(agent: .codex, script: script(.codex))
        defer { harness.tearDown() }
        TitleStub(outcome).install(in: harness.runner)
        harness.runner.send("Fix the login retry", sessionID: harness.session.id)
        #expect(await waitUntil { harness.runner.state(harness.session.id) == .idle })
        #expect(harness.runner.regenerateTitle(harness.session.id))
        #expect(await waitUntil { harness.runner.titleFailure != nil })
        #expect(harness.runner.titleFailure?.reason.contains(reason) == true)
        #expect(harness.runner.titleFailure?.sessionTitle == "Fix the login retry")
        #expect(harness.store.session(harness.session.id)?.title == "Fix the login retry")
    }

    @Test func aLongErrorIsCutToItsOpeningLines() {
        let trace = (1...50).map { "frame \($0)" }.joined(separator: "\n")
        #expect(SessionRunner.dialogExcerpt("error: bad flag\n" + trace)
            == "error: bad flag\nframe 1\nframe 2\nframe 3…")
        #expect(SessionRunner.dialogExcerpt(String(repeating: "x", count: 500)).count == 401)
        #expect(SessionRunner.dialogExcerpt("error: bad flag") == "error: bad flag")
    }

    @Test func enablingTitlesDoesNotRenameAnExistingConversation() async throws {
        var enabled = false
        let harness = try RunnerHarness(agent: .codex, script: script(.codex),
                                        automaticTitlesEnabled: { enabled })
        defer { harness.tearDown() }
        let titles = TitleStub()
        titles.install(in: harness.runner)
        harness.runner.send("Fix the login retry", sessionID: harness.session.id)
        #expect(await waitUntil { harness.runner.state(harness.session.id) == .idle })
        enabled = true
        harness.runner.send("Add a regression test", sessionID: harness.session.id)
        #expect(await waitUntil { harness.runner.state(harness.session.id) == .idle
            && harness.store.transcript(of: harness.session.id).last?.text == "Work complete"
            && harness.store.transcript(of: harness.session.id).count == 4 })
        #expect(harness.store.session(harness.session.id)?.title == "Fix the login retry")
        #expect(titles.requests.isEmpty)
    }

    @Test func aFailedFirstTurnDoesNotGenerateATitle() async throws {
        let harness = try RunnerHarness(agent: .codex, script: """
        input=$(cat)
        printf '%s\\n' '{"type":"thread.started","thread_id":"thread-1"}'
        exit 1
        """, automaticTitlesEnabled: { true })
        defer { harness.tearDown() }
        let titles = TitleStub()
        titles.install(in: harness.runner)
        harness.runner.send("Fix the login retry", sessionID: harness.session.id)
        #expect(await waitUntil {
            if case .failed = harness.runner.state(harness.session.id) { return true }
            return false
        })
        #expect(!harness.runner.isGeneratingTitle(harness.session.id))
        #expect(titles.requests.isEmpty)
        #expect(harness.store.session(harness.session.id)?.title == "Fix the login retry")
    }

    @Test func aDesignConversationUpdatesItsVisibleSessionTitle() async throws {
        let harness = try RunnerHarness(agent: .codex, script: script(.codex),
                                        automaticTitlesEnabled: { true })
        defer { harness.tearDown() }
        let titles = TitleStub()
        titles.install(in: harness.runner)
        let design = try harness.store.startDesign(for: harness.session.id).get()
        harness.runner.send("Design a login form", sessionID: design.id)
        #expect(await waitUntil { harness.store.session(harness.session.id)?.title == "Fix login retries" })
        #expect(harness.store.session(design.id)?.title == "Design")
        #expect(titles.requests.first?.chat.hasPrefix("User: Design a login form") == true)
        #expect(harness.runner.regenerateTitle(harness.session.id))
        #expect(await waitUntil { titles.requests.count == 2 && !harness.runner.isGeneratingTitle(harness.session.id) })
        #expect(try starts(harness) == "work\n")
        #expect(harness.store.transcript(of: design.id).map(\.text)
            == ["Design a login form", "Work complete"])
    }

    private func starts(_ harness: RunnerHarness) throws -> String {
        try String(contentsOf: harness.scratch.path("starts"), encoding: .utf8)
    }

    private func script(_ agent: AgentKind, holdsWork: Bool = false) -> String {
        // Kiro and OpenCode speak the same ACP, so one scripted server stands in for both.
        if agent.speaksACP { return kiroScript() }
        let read = switch agent {
        case .claudeCode: "IFS= read -r input"
        case .codex: "input=$(cat)"
        case .copilot: "input=\"$*\""
        case .kiro, .opencode: fatalError("ACP agents are scripted by kiroScript")
        }
        let output = switch agent {
        case .claudeCode:
            """
            printf '%s\\n' '{"type":"system","subtype":"init","session_id":"claude-1"}'
            printf '%s\\n' '{"type":"assistant","message":{"content":[{"type":"text","text":"'"$answer"'"}]}}'
            """
        case .codex:
            """
            printf '%s\\n' '{"type":"thread.started","thread_id":"thread-1"}'
            printf '%s\\n' '{"type":"item.completed","item":{"id":"answer","item_type":"agent_message","text":"'"$answer"'"}}'
            """
        case .copilot:
            """
            printf '%s\\n' '{"type":"assistant.message","data":{"messageId":"answer","content":"'"$answer"'"}}'
            """
        case .kiro, .opencode: fatalError("ACP agents are scripted by kiroScript")
        }
        let completion = switch agent {
        case .claudeCode:
            """
            printf '%s\\n' '{"type":"result","is_error":false,"result":"'"$answer"'"}'
            """
        case .codex:
            """
            printf '%s\\n' '{"type":"turn.completed","usage":{"input_tokens":10,"output_tokens":2}}'
            """
        case .copilot:
            """
            printf '%s\\n' '{"type":"result","sessionId":"copilot-1","exitCode":0}'
            """
        case .kiro, .opencode: fatalError("ACP agents are scripted by kiroScript")
        }
        return """
        \(read)
        kind=work
        answer='Work complete'
        case "$input" in
            *'Return only the recap.'*) kind=recap; answer='The retry fix is complete. Review it next.' ;;
        esac
        printf '%s\\n' "$kind" >> "$folder/starts"
        \(output)
        if [ "$kind" = work ] && [ '\(holdsWork)' = true ]; then
            : > "$folder/work-streamed"
            wait_for "$folder/release-work"
        fi
        \(completion)
        """
    }

    // Kiro is a session server speaking ACP, so the turn's choices are made per prompt.
    private func kiroScript() -> String {
        FixtureCLI.kiroServer(onPrompt: """
            kind=work
            answer='Work complete'
            case "$line" in
                *'Return only the recap.'*) kind=recap; answer='The retry fix is complete. Review it next.' ;;
            esac
            printf '%s\\n' "$kind" >> "$folder/starts"
            kiro_say "$answer"
            kiro_end
            """)
    }
}
