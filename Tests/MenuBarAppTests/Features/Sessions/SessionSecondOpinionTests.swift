import Foundation
import Testing
@testable import MenuBarApp
@testable import StationCore

// What a second opinion asked from a session is about, and where its request goes.
@MainActor
struct SessionSecondOpinionTests {
    private let testPreferences = TestPreferences()
    private let store: ProjectStore
    private let scratch: ScratchDirectory
    private let runner: SessionRunner
    private let gitStats = GitStatsCache()
    private let session: ChatSession

    private let asked = ChatMessage(role: .user, text: "Retry timed-out calls.")
    private let answer = ChatMessage(role: .assistant, text: "Retries are in.")
    private let followUp = ChatMessage(role: .user, text: "And back off?")
    private let latest = ChatMessage(role: .assistant, text: "Backing off now.")

    init() throws {
        (store, scratch) = TestStore.make()
        runner = SessionRunner(store: store, preferences: testPreferences.store, paths: [:])
        session = store.newSession(in: try TestStore.project(in: store).id)
        for message in messages { store.append(message, to: session.id) }
    }

    private var messages: [ChatMessage] { [asked, answer, followUp, latest] }

    @Test func anAnswerIsJudgedAgainstThePromptBeforeIt() {
        let subject = SessionSecondOpinion.answerSubject(answer, in: messages)
        #expect(subject.kind == .answer)
        #expect(subject.id == "answer:" + answer.id.uuidString)
        #expect(subject.text == "Retries are in.")
        #expect(subject.request == "Retry timed-out calls.")
    }

    @Test func supportingConversationExcludesTheSubjectItsRequestAndLaterTurns() {
        let picked = SessionSecondOpinion.answerSubject(answer, in: messages)
        #expect(SessionSecondOpinion.earlierConversation(for: picked, in: messages).isEmpty)
        let last = SessionSecondOpinion.answerSubject(latest, in: messages)
        #expect(SessionSecondOpinion.earlierConversation(for: last, in: messages)
                == "User: Retry timed-out calls.\n\nAgent: Retries are in.")
    }

    @Test func theAnswerStillBeingWrittenCannotBeJudged() {
        #expect(SessionSecondOpinion.canJudge(latest, in: messages, state: .idle))
        #expect(!SessionSecondOpinion.canJudge(latest, in: messages, state: .streaming))
        #expect(SessionSecondOpinion.canJudge(answer, in: messages, state: .streaming))
        #expect(!SessionSecondOpinion.canJudge(asked, in: messages, state: .idle))
        #expect(SessionSecondOpinion.latestAnswer(in: messages, state: .idle)?.id == latest.id)
        #expect(SessionSecondOpinion.latestAnswer(in: messages, state: .streaming)?.id == answer.id)
    }

    @Test func theWholeConversationIsJudgedAgainstEverythingAsked() throws {
        let subject = try #require(SessionSecondOpinion.conversationSubject(messages, state: .idle))
        #expect(subject.kind == .conversation)
        #expect(subject.id == "conversation:" + latest.id.uuidString)
        #expect(subject.request == "Retry timed-out calls.\n\nAnd back off?")

        #expect(SessionSecondOpinion.conversationSubject([asked], state: .idle) == nil)
    }

    @Test func wholeChatKeepsEveryTurnEvenBeyondTheSideQuestionBudget() throws {
        var messages = messages
        messages.insert(ChatMessage(role: .assistant, text: String(repeating: "Context. ", count: 6000)), at: 2)
        let subject = try #require(SessionSecondOpinion.conversationSubject(messages, state: .idle))
        #expect(subject.text.hasPrefix("User: Retry timed-out calls."))
        #expect(subject.text.contains(String(repeating: "Context. ", count: 5999)))
        #expect(subject.text.hasSuffix("Agent: Backing off now."))
    }

    @Test func theHeaderOpensOnTheLatestAnswerAndMarksIt() {
        let opinion = SessionSecondOpinion()
        opinion.lanesOpen = true
        opinion.anchor = CGRect(x: 1, y: 2, width: 3, height: 4)
        #expect(opinion.open(session, on: nil, anchor: nil,
                             screen: .init(), runner: runner, gitStats: gitStats))

        #expect(opinion.ask?.stop == .answer)
        #expect(opinion.ask?.facts.origin == .header)
        #expect(opinion.ask?.chatSubject?.id == "answer:" + latest.id.uuidString)
        #expect(opinion.ask?.chatAnchor == latest.id)
        // The header keeps its own place, so a press recorded elsewhere is dropped.
        #expect(opinion.ask?.anchor == nil)
        #expect(opinion.anchor == nil)
        #expect(!opinion.lanesOpen)
        #expect(opinion.railShows(latest))
        #expect(!opinion.railShows(answer))

        opinion.close()
        #expect(opinion.ask == nil)
        #expect(!opinion.railShows(latest))
    }

    @Test func onlyAPlanTakesThePlaceOfTheLastAnswerInTheHeader() async throws {
        let fixture = try RunnerHarness(agent: .claudeCode, script: #"""
        printf '%s\n' '{"type":"control_request","request_id":"tool","request":{"subtype":"can_use_tool","tool_name":"Bash","input":{"command":"npm test"}}}'
        printf '%s\n' '{"type":"control_request","request_id":"choice","request":{"subtype":"can_use_tool","tool_name":"AskUserQuestion","input":{"questions":[{"question":"Retry?","options":[{"label":"Yes"}]}]}}}'
        printf '%s\n' '{"type":"control_request","request_id":"plan","request":{"subtype":"can_use_tool","tool_name":"ExitPlanMode","input":{"plan":"# Retry once"}}}'
        wait_for "$folder/finish"
        """#)
        defer { fixture.tearDown() }
        let id = fixture.session.id
        let runner = fixture.runner
        fixture.store.append(asked, to: id)
        fixture.store.append(answer, to: id)
        runner.send(followUp.text, sessionID: id)

        func headerSubject() -> ChatSecondOpinion.Subject? {
            SessionSecondOpinion.facts(fixture.session, picked: nil, origin: .header,
                                       screen: .init(), runner: runner, gitStats: gitStats).chatSubject
        }

        for tool in ["Bash", "AskUserQuestion"] {
            try #require(await waitUntil { runner.question(id) != nil })
            let request = try #require(runner.question(id))
            #expect(request.toolName == tool)
            #expect(headerSubject() == SessionSecondOpinion.answerSubject(answer, in: messages))
            #expect(SessionSecondOpinion.planID(request) == nil)
            runner.answer(request, with: .deny, sessionID: id)
        }

        try #require(await waitUntil { runner.question(id) != nil })
        let plan = try #require(headerSubject())
        #expect(plan.kind == .plan)
        #expect(plan.text == "# Retry once")
        #expect(plan.request == followUp.text)
        #expect(SessionSecondOpinion.pendingPlan(for: plan, request: runner.question(id)) != nil)
    }

    @Test func aReviewCanOnlyApproveTheExactRequestItJudged() throws {
        let input: [String: Any] = ["tool_name": "ExitPlanMode", "input": ["plan": "Retry once"]]
        let plan = try #require(PermissionRequest.parse(id: "1", request: input, projectPath: ""))
        let subject = try #require(SessionSecondOpinion.planSubject(plan, in: messages))
        let repeated = try #require(PermissionRequest.parse(id: "1", request: input, projectPath: ""))
        let command = try #require(PermissionRequest.parse(id: "1", request: [
            "tool_name": "Bash", "input": ["command": "Retry once"]
        ], projectPath: ""))
        var question = PermissionRequest.question(id: "1", [["question": "Retry?"]])
        question.subjectIsMarkdown = true

        #expect(SessionSecondOpinion.pendingPlan(for: subject, request: plan) == plan)
        #expect(SessionSecondOpinion.pendingPlan(for: subject, request: nil) == nil)
        #expect(SessionSecondOpinion.pendingPlan(for: subject, request: repeated) == nil)
        #expect(SessionSecondOpinion.pendingPlan(for: subject, request: command) == nil)
        #expect(SessionSecondOpinion.pendingPlan(for: subject, request: question) == nil)
        #expect(SessionSecondOpinion.planSubject(question, in: messages) == nil)
    }

    @Test func aPickedAnswerOpensWhereItWasPressed() {
        let opinion = SessionSecondOpinion()
        let pressed = CGRect(x: 10, y: 20, width: 30, height: 40)
        opinion.anchor = pressed
        #expect(opinion.open(session, on: SessionSecondOpinion.answerSubject(answer, in: messages),
                             anchor: answer.id,
                             screen: .init(), runner: runner, gitStats: gitStats))

        #expect(opinion.ask?.facts.origin == .answer)
        #expect(opinion.ask?.facts.answer?.picked == true)
        #expect(opinion.ask?.anchor == pressed)
        #expect(opinion.ask?.chatAnchor == answer.id)
        #expect(opinion.railShows(answer))
    }

    @Test func aSessionWithNothingToJudgeOpensNoCard() {
        // In no project, so there is no working tree to offer in place of an answer.
        let empty = ChatSession(projectID: UUID())
        let opinion = SessionSecondOpinion()
        #expect(!opinion.open(empty, on: nil, anchor: nil,
                              screen: .init(), runner: runner, gitStats: gitStats))
        #expect(opinion.ask == nil)
    }

    @Test func aReviewOfTheChangesIsLeftForTheChangesScreenToStart() throws {
        let opinion = SessionSecondOpinion()
        #expect(opinion.open(session, on: nil, anchor: nil,
                             screen: .init(), runner: runner, gitStats: gitStats))
        let ask = try #require(opinion.ask)
        let lineup = [SecondOpinion.Reviewer(agent: .codex)]
        let choice = SecondOpinionAskChoice(stop: .sinceReview, lineup: lineup, chatFocus: [],
                                            chatReading: .init(), changesFocus: [.bugs],
                                            designFocus: [], designReading: .init(), note: "Mind the retries",
                                            scope: .sinceReview(trees: ["/repo": "review-tree"]))
        let navigation = ChangesNavigationMemory()

        #expect(SessionSecondOpinion.start(choice, ask: ask, session: session, design: nil,
                                           installed: [], navigation: navigation, runner: runner))

        #expect(navigation.secondOpinionRequest == .ask(lineup))
        #expect(navigation.secondOpinionScope == .sinceReview)
        #expect(navigation.secondOpinionFocus == [.bugs])
        #expect(navigation.secondOpinionNote == "Mind the retries")
        #expect(navigation.secondOpinionServers == nil)
        #expect(navigation.secondOpinionChoice?.scope == .sinceReview(trees: ["/repo": "review-tree"]))
        #expect(navigation.compareRefs.isEmpty)
        #expect(navigation.lastCommitCompares.isEmpty)
    }

    @Test func aDesignReviewWithoutADesignStartsNothing() throws {
        let opinion = SessionSecondOpinion()
        #expect(opinion.open(session, on: nil, anchor: nil,
                             screen: .init(), runner: runner, gitStats: gitStats))
        let choice = SecondOpinionAskChoice(stop: .design, lineup: [], chatFocus: [], chatReading: .init(),
                                            changesFocus: [], designFocus: [], designReading: .init(), note: "")
        #expect(!SessionSecondOpinion.start(choice, ask: try #require(opinion.ask), session: session,
                                            design: nil, installed: [],
                                            navigation: ChangesNavigationMemory(), runner: runner))
    }
}
