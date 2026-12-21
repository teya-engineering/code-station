import Foundation
import Testing
@testable import MenuBarApp
@testable import StationCore

// A session can own several swarms. Each has a hidden coordinator of its own, so the
// session's chat stays the person's talk with its agent.
@MainActor
struct SwarmHostingTests {
    private func host(in fixture: SwarmFixture) throws -> (GitRepo, ChatSession) {
        let (repo, project) = try fixture.repository(named: "app")
        return (repo, try fixture.store.insertSession(in: project.id, seed: .init(agent: .claudeCode)).get())
    }

    @discardableResult
    private func start(task: String = "Move payment retries onto the outbox",
                       for host: UUID, in fixture: SwarmFixture) async throws -> Swarm {
        fixture.swarms.openSetup(for: host)
        fixture.swarms.editDraft(host) { $0.task = task }
        let started = await fixture.swarms.startHosted(host)
        try #require(started, "\(fixture.swarms.drafts[host]?.refusal ?? "no reason given")")
        return try #require(fixture.swarms.hosted(by: host).last)
    }

    private func lines(of sessionID: UUID, in fixture: SwarmFixture) -> [SwarmLine] {
        fixture.store.transcript(of: sessionID).compactMap(\.swarmLine)
    }

    @Test func aSwarmGetsAHiddenCoordinatorAndOneLineInTheChat() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, host) = try host(in: fixture)
        fixture.store.selection = .session(host.id)

        let swarm = try await start(for: host.id, in: fixture)

        #expect(swarm.host == host.id && swarm.id != host.id)
        #expect(swarm.label == "Swarm 1")
        let lead = try #require(fixture.store.session(swarm.id))
        #expect(lead.title == "Coordinator · Swarm 1")
        #expect(lead.worktreePath != nil)
        // The host leads nothing itself: it only owns the swarm.
        #expect(fixture.swarms.membership(of: host.id) == nil)
        #expect(fixture.swarms.owner(of: lead.id) == host.id)
        #expect(lines(of: host.id, in: fixture) == [SwarmLine(swarm: swarm.id, name: "Swarm 1", kind: .started)])
        #expect(fixture.swarms.openRoom(of: host.id)?.id == swarm.id)
        // The person stays on the session they started from.
        #expect(fixture.store.selection == .session(host.id))
        #expect(fixture.swarms.drafts[host.id] == nil)
    }

    // The coordinator forks from the last commit, so anything not committed would stay
    // behind without a word.
    @Test func aSwarmDoesNotStartFromACheckoutWithUncommittedChanges() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (repo, host) = try host(in: fixture)
        try repo.write("README.md", "changed")
        try repo.write("notes.txt", "new")
        fixture.swarms.openSetup(for: host.id)
        fixture.swarms.editDraft(host.id) { $0.task = "Move payment retries onto the outbox" }

        #expect(await fixture.swarms.uncommittedWork(in: host.id)?.message.hasPrefix("app has 2 uncommitted changes.") == true)
        #expect(!(await fixture.swarms.startHosted(host.id)))
        #expect(fixture.swarms.drafts[host.id]?.refusal?.contains("commit or stash them first") == true)
        #expect(fixture.swarms.hosted(by: host.id).isEmpty)
        #expect(fixture.swarms.drafts[host.id]?.task == "Move payment retries onto the outbox")

        try repo.commit("Keep the edits")
        #expect(await fixture.swarms.uncommittedWork(in: host.id) == nil)
        #expect(await fixture.swarms.startHosted(host.id))
    }

    @Test func aWorkspaceSessionNamesItsDirtyProject() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, web) = try fixture.repository(named: "web")
        let (apiRepo, api) = try fixture.repository(named: "api")
        let workspace = try #require(fixture.store.addWorkspace(name: "shop", projectIDs: [web.id, api.id],
                                                                leadProjectID: web.id))
        let host = try fixture.store.insertSession(in: workspace.id, projects: [web, api].map {
            SessionProject(projectID: $0.id, worktreePath: nil, worktreeBranch: nil)
        }).get()
        #expect(await fixture.swarms.uncommittedWork(in: host.id) == nil)

        try apiRepo.write("README.md", "changed")

        let message = try #require(await fixture.swarms.uncommittedWork(in: host.id)?.message)
        #expect(message.hasPrefix("api has 1 uncommitted change."))
    }

    // The agent's turn writing the brief is a turn of the chat: the request and the reply
    // go in as they would for any prompt, here by hand since no agent runs.
    private func reply(_ brief: String, in sessionID: UUID, fixture: SwarmFixture) {
        var request = ChatMessage(role: .user, text: "Draft a brief for a swarm")
        request.swarmBrief = true
        fixture.store.append(request, to: sessionID)
        fixture.store.append(ChatMessage(role: .assistant, text: brief), to: sessionID)
    }

    @Test func theSessionsAgentDraftsTheBriefFromTheChat() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, host) = try host(in: fixture)
        fixture.swarms.openSetup(for: host.id)
        #expect(!fixture.swarms.canDraftBrief(for: host.id))
        #expect(fixture.swarms.draftBrief(for: host.id) != nil)
        #expect(fixture.delivered.isEmpty)

        fixture.store.append(ChatMessage(role: .user, text: "Let's move retries onto the outbox"), to: host.id)
        #expect(fixture.swarms.canDraftBrief(for: host.id))
        #expect(fixture.swarms.draftBrief(for: host.id) == nil)

        #expect(fixture.delivered.map(\.sessionID) == [host.id])
        #expect(fixture.delivered.first?.prompt == SwarmInstructions.briefRequest)
        #expect(fixture.swarms.drafts[host.id]?.drafting == true)

        reply("  Goal: move retries onto the outbox.  ", in: host.id, fixture: fixture)
        fixture.swarms.turnEnded(host.id)
        try await Task.sleep(for: .milliseconds(50))

        let draft = try #require(fixture.swarms.drafts[host.id])
        #expect(!draft.drafting)
        #expect(draft.task == "Goal: move retries onto the outbox.")
        #expect(draft.draftsLanded == 1)
        #expect(draft.offeredBrief == nil)
    }

    @Test func aDraftNeverWritesOverWhatThePersonTyped() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, host) = try host(in: fixture)
        fixture.store.append(ChatMessage(role: .user, text: "Let's move retries onto the outbox"), to: host.id)
        fixture.swarms.openSetup(for: host.id)
        fixture.swarms.draftBrief(for: host.id)

        fixture.swarms.editDraft(host.id) { $0.task = "My own words" }
        reply("The agent's brief", in: host.id, fixture: fixture)
        fixture.swarms.turnEnded(host.id)
        try await Task.sleep(for: .milliseconds(50))

        var draft = try #require(fixture.swarms.drafts[host.id])
        #expect(draft.task == "My own words")
        #expect(draft.offeredBrief == "The agent's brief")
        draft.takeOfferedBrief()
        #expect(draft.task == "The agent's brief" && draft.offeredBrief == nil)
    }

    @Test func aDraftWaitsForTheSessionsTurnAndSaysWhenNoBriefCameBack() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, host) = try host(in: fixture)
        fixture.store.append(ChatMessage(role: .user, text: "Let's move retries onto the outbox"), to: host.id)
        fixture.swarms.openSetup(for: host.id)

        fixture.busy = [host.id]
        #expect(fixture.swarms.draftBrief(for: host.id)?.message.contains("turn to end") == true)
        #expect(fixture.delivered.isEmpty)
        #expect(fixture.swarms.drafts[host.id]?.drafting == false)

        fixture.busy = []
        fixture.swarms.draftBrief(for: host.id)
        var request = ChatMessage(role: .user, text: "Draft a brief for a swarm")
        request.swarmBrief = true
        fixture.store.append(request, to: host.id)
        fixture.swarms.turnEnded(host.id)
        try await Task.sleep(for: .milliseconds(50))

        let draft = try #require(fixture.swarms.drafts[host.id])
        #expect(!draft.drafting && draft.task.isEmpty)
        #expect(draft.refusal?.contains("no brief") == true)
    }

    @Test func theChatFoldsEachBriefRequestWithItsReply() {
        var request = ChatMessage(role: .user, text: "Draft a brief for a swarm")
        request.swarmBrief = true
        let before = ChatMessage(role: .assistant, text: "Earlier answer")
        let tools = ChatMessage(role: .assistant, text: "")
        let reply = ChatMessage(role: .assistant, text: "The brief")
        let next = ChatMessage(role: .user, text: "Thanks")
        let after = ChatMessage(role: .assistant, text: "Later answer")
        let messages = [before, request, tools, reply, next, after]

        let folds = SwarmStore.briefFolds(in: messages)

        #expect(folds.lines.count == 1)
        #expect(folds.lines[request.id] == .some("The brief"))
        #expect(folds.hidden == [tools.id, reply.id])
        #expect(SwarmStore.draftedBrief(in: messages) == "The brief")
        #expect(SwarmStore.briefFolds(in: [request]).lines[request.id] == .some(nil))
    }

    @Test func theChatShowsTheShortLineAndTheAgentGetsTheWholeRequest() {
        var prompt = SessionRunner.QueuedPrompt(text: "Draft a brief for a swarm", attachments: [],
                                                customInstructions: nil, expansion: SwarmInstructions.briefRequest)
        prompt.swarmBrief = true
        #expect(prompt.prompt == SwarmInstructions.briefRequest)
        #expect(prompt.transcriptMessages.map(\.text) == ["Draft a brief for a swarm"])
        #expect(prompt.transcriptMessages.first?.swarmBrief == true)
    }

    @Test func theBriefRequestCoversWhatTheCoordinatorCannotSee() {
        let request = SwarmInstructions.briefRequest
        for part in ["goal", "agreed", "Constraints", "out of scope", "done", "no preamble"] {
            #expect(request.contains(part), "\(part)")
        }
    }

    // Opening a new coordinator or member, even for a moment, lets go of the session on
    // show. Its messages drop and reload, and the whole window flashes.
    @Test func startingASwarmAndAddingAMemberKeepTheOpenChatLoaded() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, host) = try host(in: fixture)
        fixture.store.selection = .session(host.id)

        let swarm = try await start(for: host.id, in: fixture)
        #expect(fixture.store.isTranscriptLoaded(host.id))

        let member = try await fixture.add("relay", to: swarm.id)

        #expect(fixture.store.isTranscriptLoaded(host.id))
        #expect(fixture.store.selection == .session(host.id))
        #expect(fixture.store.selectedProjectID == host.projectID)
        let visited = fixture.store.history.back + [fixture.store.history.current].compactMap { $0 }
        #expect(!visited.contains(.session(member.id)) && !visited.contains(.session(swarm.id)))
    }

    @Test func aSecondSwarmAddsNoSidebarCard() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, host) = try host(in: fixture)
        let first = try await start(for: host.id, in: fixture)
        let second = try await start(for: host.id, in: fixture)
        _ = try await fixture.add("relay", to: first.id)

        #expect(fixture.swarms.hosted(by: host.id).map(\.id) == [first.id, second.id])
        let sessions = fixture.store.sessions
        #expect(sessions.count == 4)
        let cards = AppSidebar.sessionCards(sessions, selectedID: second.id, swarms: fixture.swarms, filtering: false)
        #expect(cards.cards.map(\.id) == [host.id])
        // A hidden session that is open reads as its owner being open.
        #expect(cards.selectedCardID == host.id)
    }

    @Test func swarmsAreNumberedAndANumberIsNeverGivenTwice() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, host) = try host(in: fixture)
        let first = try await start(for: host.id, in: fixture)
        let second = try await start(for: host.id, in: fixture)
        #expect([first.label, second.label] == ["Swarm 1", "Swarm 2"])

        // Swarm 1 still has its line in the chat, so the next swarm does not take its number.
        try await fixture.swarms.end(first.id).get()
        let third = try await start(for: host.id, in: fixture)

        #expect(third.label == "Swarm 3")
        #expect(fixture.store.session(third.id)?.title == "Coordinator · Swarm 3")
        #expect(lines(of: host.id, in: fixture).map(\.name) == ["Swarm 1", "Swarm 2", "Swarm 3"])
    }

    @Test func numberingSkipsANameAnOlderSwarmAlreadyHas() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, host) = try host(in: fixture)
        fixture.store.append(ChatMessage(role: .system, text: "Started the swarm Swarm 2",
                                         swarmLine: SwarmLine(swarm: UUID(), name: "Swarm 2", kind: .started)),
                             to: host.id)

        let swarm = try await start(for: host.id, in: fixture)

        #expect(swarm.label == "Swarm 3")
    }

    @Test func aSessionOwnsFiveSwarmsAtMost() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, host) = try host(in: fixture)
        for number in 1...Swarm.sessionLimit {
            #expect(fixture.swarms.startBlocker(for: host.id) == nil)
            try await start(for: host.id, in: fixture)
        }
        #expect(fixture.swarms.startBlocker(for: host.id)?.message
                == "A session leads up to 5 swarms. End one to start another.")
        fixture.swarms.openSetup(for: host.id)
        fixture.swarms.editDraft(host.id) { $0.task = "Anything" }
        let started = await fixture.swarms.startHosted(host.id)
        #expect(!started)
        #expect(fixture.swarms.hosted(by: host.id).count == Swarm.sessionLimit)
    }

    @Test func nothingASwarmPostsEntersTheChat() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, host) = try host(in: fixture)
        let swarm = try await start(for: host.id, in: fixture)
        _ = try await fixture.add("relay", to: swarm.id)
        let before = fixture.store.transcript(of: host.id)

        try fixture.swarms.post(from: "coordinator", in: swarm.id, text: "@relay start with the schema").get()
        try fixture.swarms.post(from: "relay", in: swarm.id, text: "@coordinator done, ready to merge").get()

        #expect(fixture.store.transcript(of: host.id) == before)
        #expect(!fixture.delivered.contains { $0.sessionID == host.id })
        #expect(fixture.swarms.takeStopNote(for: host.id) == nil)
    }

    @Test func endingOneSwarmLeavesTheOthersRunning() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, host) = try host(in: fixture)
        let first = try await start(for: host.id, in: fixture)
        let second = try await start(for: host.id, in: fixture)
        let worker = try await fixture.add("relay", to: second.id)
        fixture.swarms.setOpenRoom(first.id, for: host.id)

        try await fixture.swarms.end(first.id).get()

        #expect(fixture.swarms.hosted(by: host.id).map(\.id) == [second.id])
        // The hidden coordinator goes with its swarm, and the page falls back to the chat.
        #expect(fixture.store.session(first.id) == nil)
        #expect(fixture.swarms.openRoom(of: host.id) == nil)
        #expect(fixture.store.session(host.id) != nil)
        #expect(fixture.store.session(second.id) != nil && fixture.store.session(worker.id) != nil)
        // The line where it was started stays in the chat.
        let kept = lines(of: host.id, in: fixture)
        #expect(kept.map(\.swarm) == [first.id, second.id], "\(kept) \(fixture.store.transcript(of: host.id).map(\.text))")
    }

    private func report(_ summary: String = "Moved retries onto the outbox", open: String? = "Backoff is not tuned",
                        in swarm: Swarm, fixture: SwarmFixture) async throws {
        var arguments: [String: Any] = ["summary": summary, "decisions": "Kept the old table for reads"]
        if let open { arguments["open"] = open }
        _ = try await fixture.swarms.call("swarm_report", arguments: SwarmJSON(arguments),
                                          from: Swarm.coordinatorName, in: swarm.id).get()
    }

    private func commit(_ file: String, in session: ChatSession) throws {
        let checkout = URL(fileURLWithPath: try #require(session.worktreePath))
        try "\(file)\n".write(to: checkout.appendingPathComponent(file), atomically: true, encoding: .utf8)
        try GitRepo.run(["add", "-A"], in: checkout)
        try GitRepo.run(["commit", "-qm", "Add \(file)"], in: checkout)
    }

    @Test func handingBackMergesTheWorkAndGivesTheAgentTheReportOnce() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (repo, host) = try host(in: fixture)
        let swarm = try await start(for: host.id, in: fixture)
        let lead = try #require(fixture.store.session(swarm.id))
        try commit("relay.txt", in: lead)
        try await report(in: swarm, fixture: fixture)
        #expect(repo.read("relay.txt") == nil)
        #expect(await fixture.swarms.notHandedBack(swarm.id))

        // A merge would change files under a running turn.
        fixture.busy = [host.id]
        await #expect(throws: Swarm.Failure.self) { try await fixture.swarms.handBack(swarm.id).get() }
        fixture.busy = [lead.id]
        await #expect(throws: Swarm.Failure.self) { try await fixture.swarms.handBack(swarm.id).get() }
        #expect(repo.read("relay.txt") == nil)
        fixture.busy = []

        let summary = try await fixture.swarms.handBack(swarm.id).get()

        #expect(repo.read("relay.txt") == "relay.txt\n")
        #expect(summary == "Handed back Swarm 1: 1 commit, +1 -0")
        let line = try #require(lines(of: host.id, in: fixture).last)
        #expect(line.kind == .handedBack)
        #expect(!(await fixture.swarms.notHandedBack(swarm.id)))
        let note = try #require(fixture.swarms.takeStopNote(for: host.id))
        #expect(note.contains("Swarm 1") && note.contains("merged into your checkout") && note.contains("1 commit, +1 -0"))
        #expect(note.contains("Moved retries onto the outbox") && note.contains("Kept the old table for reads")
                && note.contains("Backoff is not tuned"))
        // The person reads what the agent was told.
        #expect(line.report == note)
        #expect(fixture.swarms.takeStopNote(for: host.id) == nil)
    }

    @Test func aFailedMergeKeepsTheReportPendingAndRetryDeliversOnce() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (repo, host) = try host(in: fixture)
        let swarm = try await start(for: host.id, in: fixture)
        let lead = try #require(fixture.store.session(swarm.id))
        try commit("relay.txt", in: lead)
        try await report(in: swarm, fixture: fixture)
        let pair = try #require(fixture.swarms.pairs(worker: lead, coordinator: host).first)
        let expected = try #require(try await SwarmGit.reviewRange(pair))
        #expect(expected.destination == "main")
        try repo.git("switch", "-c", "other")
        await #expect(throws: Swarm.Failure.self) {
            try await fixture.swarms.handBack(swarm.id, reviewed: [expected]).get()
        }
        #expect(try repo.git("rev-parse", "HEAD") == expected.base)
        try repo.git("switch", "main")
        try repo.write("README.md", "still editing")

        await #expect(throws: Swarm.Failure.self) { try await fixture.swarms.handBack(swarm.id).get() }
        let pending = try #require(fixture.swarms.swarm(swarm.id))
        #expect(pending.report != nil && pending.handedBackAt == nil && pending.handBackNote == nil)
        #expect(fixture.swarms.handingBack.isEmpty)
        #expect(lines(of: host.id, in: fixture).allSatisfy { $0.kind != .handedBack })
        #expect(fixture.swarms.takeStopNote(for: host.id) == nil)

        try repo.write("README.md", "hello")
        // A fast merge can finish between polls, so try both actions inside the merge.
        var merges: [SwarmGit.Pair] = []
        let delivery = await fixture.swarms.handBack(swarm.id, reviewed: [expected]) { target in
            merges.append(target)
            #expect(fixture.swarms.handingBack.contains(swarm.id))
            await #expect(throws: Swarm.Failure.self) { try await fixture.swarms.handBack(swarm.id).get() }
            await #expect(throws: Swarm.Failure.self) { try await fixture.swarms.end(swarm.id).get() }
            return await SwarmGit.merge(target)
        }
        _ = try delivery.get()
        #expect(merges == [pair])
        #expect(fixture.swarms.handingBack.isEmpty)
        await #expect(throws: Swarm.Failure.self) { try await fixture.swarms.handBack(swarm.id).get() }
        #expect(lines(of: host.id, in: fixture).count { $0.kind == .handedBack } == 1)
        #expect(fixture.swarms.swarm(swarm.id)?.handBackRanges == [expected])
        #expect(try await SwarmGit.reviewRange(pair) == nil)
        try repo.write("later.txt", "later")
        try repo.commit("Continue in the session")
        let legacy = try #require(try await SwarmGit.reviewRange(pair, delivered: true))
        #expect(legacy.tip == expected.tip && legacy.base == expected.base)
    }

    @Test func aReviewDistinguishesAnEmptyResultFromAReportAndABusySession() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (host, swarm) = try await fixture.hosted()
        _ = try await fixture.add("research", to: swarm.id)
        _ = try await fixture.swarms.removeMember("research", from: swarm.id, force: false).get()
        let empty = try #require(fixture.swarms.swarm(swarm.id))
        let review = SwarmReview()
        let lead = try #require(fixture.store.session(swarm.id))
        await review.load(.init(pairs: fixture.swarms.pairs(worker: lead, coordinator: host),
                                saved: nil, delivered: false, busy: false, refresh: 0))
        #expect(review.blocker(for: empty, in: fixture.swarms) != nil)
        try await report(in: swarm, fixture: fixture)
        let ready = try #require(fixture.swarms.swarm(swarm.id))
        #expect(review.blocker(for: ready, in: fixture.swarms) == nil)
        #expect(review.projects.isEmpty)
        #expect(SwarmRunSummary(ready, state: fixture.swarms.state, question: { _ in nil }).standing().tone == .needsYou)
        for session in [host.id, swarm.id] {
            fixture.busy = [session]
            #expect(review.blocker(for: ready, in: fixture.swarms) != nil)
        }
        fixture.busy = []
        let dialogs = DialogPresenter()
        SwarmActions.confirmEnd(ready, sessionID: host.id, store: fixture.store, swarms: fixture.swarms, dialogs: dialogs)
        try #require(await waitUntil { dialogs.current?.impact != nil })
        let rows = try #require(dialogs.current?.impact?.rows)
        #expect(rows.contains { $0.title.contains("report") && !$0.kept })
        #expect(rows.contains { $0.title.contains("conversation") && $0.kept })
        dialogs.dismiss()
        #expect(fixture.swarms.swarm(swarm.id)?.report == ready.report)
        let turns = fixture.delivered.count
        _ = try await fixture.swarms.handBack(swarm.id).get()
        #expect(fixture.delivered.count == turns)
        let delivered = try #require(fixture.swarms.swarm(swarm.id))
        #expect(delivered.handBackRanges == [])
        #expect(SwarmRunSummary(delivered, state: fixture.swarms.state, question: { _ in nil }).standing().tone == .finished)
        #expect(review.blocker(for: delivered, in: fixture.swarms) != nil)
    }

    // A swarm that looked into something hands back what it found, and the session's own
    // uncommitted edits are no reason to refuse, since nothing is merged.
    @Test func aReportAloneCanBeHandedBack() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (repo, host) = try host(in: fixture)
        let swarm = try await start(for: host.id, in: fixture)
        await #expect(throws: Swarm.Failure.self) { try await fixture.swarms.handBack(swarm.id).get() }
        try await report("The retries already back off", open: nil, in: swarm, fixture: fixture)
        try repo.write("README.md", "edited meanwhile")

        let summary = try await fixture.swarms.handBack(swarm.id).get()

        #expect(summary == "Handed back Swarm 1: report, no code changed")
        let note = try #require(fixture.swarms.takeStopNote(for: host.id))
        #expect(note.contains("It changed no code.") && note.contains("The retries already back off"))
    }

    @Test func codeWithoutAReportSaysTheChangesAreAllThereIs() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, host) = try host(in: fixture)
        let swarm = try await start(for: host.id, in: fixture)
        try commit("relay.txt", in: try #require(fixture.store.session(swarm.id)))

        _ = try await fixture.swarms.handBack(swarm.id).get()

        let note = try #require(fixture.swarms.takeStopNote(for: host.id))
        #expect(note.contains("wrote no report"))
    }

    @Test func aLongReportKeepsItsSummaryAndOpenItems() {
        var swarm = Swarm(id: UUID(), task: "Move retries", coordinator: Swarm.Member(
            name: Swarm.coordinatorName, role: .coordinator, sessionID: UUID(), agent: .claudeCode, token: "t"))
        swarm.name = "Swarm 2"
        swarm.report = Swarm.Report(summary: "Did the work", decisions: String(repeating: "why ", count: 2000),
                                    open: "Tune the backoff")

        let note = SwarmStore.handBackNote(for: swarm, brought: SwarmGit.Progress())

        #expect(note.contains("Did the work") && note.contains("Tune the backoff"))
        #expect(!note.contains("why why"))
        #expect(note.contains("The rest of the report is in the swarm's room."))
        #expect(note.count < SwarmStore.handBackReportLimit + 500)
    }

    @Test func theSessionStillHearsOfAResultHandedBackBeforeTheSwarmEnded() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, host) = try host(in: fixture)
        let swarm = try await start(for: host.id, in: fixture)
        try await report(in: swarm, fixture: fixture)
        _ = try await fixture.swarms.handBack(swarm.id).get()
        try await fixture.swarms.end(swarm.id).get()

        let receipt = try #require(lines(of: host.id, in: fixture).last)
        #expect(receipt.kind == .handedBack && receipt.report?.contains("Moved retries onto the outbox") == true)
        #expect(fixture.swarms.takeStopNote(for: host.id)?.contains("Moved retries onto the outbox") == true)
        #expect(fixture.swarms.takeStopNote(for: host.id) == nil)
    }

    // Only the coordinator speaks for the swarm, and a second report replaces the first.
    @Test func theCoordinatorAloneWritesTheReport() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, host) = try host(in: fixture)
        let swarm = try await start(for: host.id, in: fixture)
        _ = try await fixture.add("relay", to: swarm.id)

        await #expect(throws: Swarm.Failure.self) {
            try await fixture.swarms.call("swarm_report", arguments: SwarmJSON(["summary": "Mine"]),
                                          from: "relay", in: swarm.id).get()
        }
        await #expect(throws: Swarm.Failure.self) {
            try await fixture.swarms.call("swarm_report", arguments: SwarmJSON(["summary": "  "]),
                                          from: Swarm.coordinatorName, in: swarm.id).get()
        }
        #expect(fixture.swarms.swarm(swarm.id)?.report == nil)

        try await report("First", in: swarm, fixture: fixture)
        try await report("Second", open: nil, in: swarm, fixture: fixture)

        let kept = try #require(fixture.swarms.swarm(swarm.id)?.report)
        #expect(kept.summary == "Second" && kept.open == nil)
        #expect(fixture.swarms.swarm(swarm.id)?.feed.filter {
            if case .event(let event) = $0 { event.kind == .reported } else { false }
        }.count == 1)
    }

    @Test func theReportOutlivesARelaunch() async throws {
        let index = ScratchDirectory(prefix: "swarm-index")
        let url = index.path("swarms.json")
        let fixture = SwarmFixture(url: url)
        defer { fixture.tearDown() }
        let (_, host) = try host(in: fixture)
        let swarm = try await start(for: host.id, in: fixture)
        try await report(in: swarm, fixture: fixture)

        let reopened = SwarmStore(store: fixture.store, hands: fixture.hands(), url: url, scratchRoot: fixture.scratchRoot)
        defer { reopened.stopServer() }

        #expect(reopened.swarm(swarm.id)?.report?.summary == "Moved retries onto the outbox")
    }

    @Test func aBoardSavedBeforeHandbacksStillLoads() throws {
        let id = UUID()
        let json = """
        [{"id":"\(id)","task":"Move retries","createdAt":0,"members":[],"posts":[],"sharedAt":10,"shareTold":true}]
        """
        let swarms = try JSONDecoder().decode([Swarm].self, from: Data(json.utf8))
        #expect(swarms.first?.handedBackAt == Date(timeIntervalSinceReferenceDate: 10))
        #expect(swarms.first?.handBackTold == true)
        #expect(swarms.first?.report == nil)

        let line = try JSONDecoder().decode(SwarmLine.self, from: Data(#"{"swarm":"\#(id)","name":"Swarm 1","kind":"shared"}"#.utf8))
        #expect(line.kind == .handedBack && line.report == nil)
    }

    @Test func theCoordinatorIsToldToWriteItsReport() {
        let lead = Swarm.Member(name: Swarm.coordinatorName, role: .coordinator, sessionID: UUID(), agent: .claudeCode, token: "t")
        let worker = Swarm.Member(name: "relay", role: .worker, sessionID: UUID(), agent: .claudeCode, token: "w")
        let swarm = Swarm(id: UUID(), task: "Move retries", coordinator: lead)
        #expect(SwarmInstructions.systemPrompt(for: lead, in: swarm).contains("swarm_report"))
        #expect(!SwarmInstructions.systemPrompt(for: worker, in: swarm).contains("swarm_report"))
        #expect(SwarmInstructions.coordinatorBrief(task: "Move retries", agents: [.claudeCode]).contains("swarm_report"))
        #expect(SwarmTools.definitions(for: .coordinator).contains { $0["name"] as? String == "swarm_report" })
        #expect(!SwarmTools.definitions(for: .worker).contains { $0["name"] as? String == "swarm_report" })
    }

    @Test func theSessionHearsWhenOneOfItsSwarmsSettles() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, host) = try host(in: fixture)
        let swarm = try await start(for: host.id, in: fixture)
        let worker = try await fixture.add("relay", to: swarm.id)

        fixture.busy = [swarm.id]
        fixture.swarms.turnEnded(worker.id)
        await Task.yield()
        try await Task.sleep(for: .milliseconds(50))
        #expect(fixture.settled.isEmpty)

        fixture.busy = []
        fixture.swarms.turnEnded(swarm.id)
        #expect(await waitUntil { fixture.settled == [host.id] })
        #expect(!fixture.swarms.isTeamAtWork(host.id))
    }

    // Anyone in the swarm with a turn running puts the session at work, and every turn
    // inside the team ends without a sound. The session's own turns are told as usual.
    @Test func theSessionIsAtWorkWhileItsTeamIsAndOnlyItsOwnTurnsAreTold() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, host) = try host(in: fixture)
        let swarm = try await start(for: host.id, in: fixture)
        let worker = try await fixture.add("relay", to: swarm.id)
        fixture.runner.isTeamAtWork = { [swarms = fixture.swarms!] in swarms.isTeamAtWork($0) }
        fixture.runner.isTeamMember = { [swarms = fixture.swarms!] in swarms.owner(of: $0) != nil }
        #expect(!fixture.swarms.isTeamAtWork(host.id))

        fixture.busy = [worker.id]
        #expect(fixture.swarms.isTeamAtWork(host.id))
        #expect(!fixture.swarms.isTeamAtWork(swarm.id))
        #expect(fixture.runner.isWorkingBeside(host.id))
        #expect(fixture.runner.rowActivity(host.id, live: host.id) == .swarm)
        fixture.busy = [swarm.id]
        #expect(fixture.swarms.isTeamAtWork(host.id))

        #expect(fixture.runner.swarmTurnEndsQuietly(worker.id, failed: false))
        #expect(!fixture.runner.swarmTurnEndsQuietly(worker.id, failed: true))
        #expect(fixture.runner.swarmTurnEndsQuietly(swarm.id, failed: false))
        #expect(!fixture.runner.swarmTurnEndsQuietly(host.id, failed: false))

        fixture.busy = []
        #expect(fixture.runner.rowActivity(host.id, live: host.id) == nil)
    }

    @Test func theKeysStepThroughTheChatAndEachSwarm() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, host) = try host(in: fixture)
        let first = try await start(for: host.id, in: fixture)
        let second = try await start(for: host.id, in: fixture)
        #expect(fixture.swarms.openRoom(of: host.id)?.id == second.id)

        fixture.swarms.stepRoom(of: host.id, by: 1)
        #expect(fixture.swarms.openRoom(of: host.id) == nil)
        fixture.swarms.stepRoom(of: host.id, by: 1)
        #expect(fixture.swarms.openRoom(of: host.id)?.id == first.id)
        fixture.swarms.stepRoom(of: host.id, by: -1)
        fixture.swarms.stepRoom(of: host.id, by: -1)
        #expect(fixture.swarms.openRoom(of: host.id)?.id == second.id)

        // A tucked rail shows no swarm, and opening one brings the rail back.
        fixture.swarms.setBandTucked(true, for: host.id)
        #expect(fixture.swarms.isBandTucked(host.id) && fixture.swarms.openRoom(of: host.id) == nil)
        fixture.swarms.setOpenRoom(first.id, for: host.id)
        #expect(!fixture.swarms.isBandTucked(host.id))
    }

    @Test func deletingTheSessionEndsTheSwarmsItOwns() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, host) = try host(in: fixture)
        let swarm = try await start(for: host.id, in: fixture)
        _ = fixture.store.removeSession(host.id)
        // Any call into the board notices the sessions that have gone.
        fixture.swarms.post(from: "coordinator", in: swarm.id, text: "anyone there?")
        #expect(await waitUntil { fixture.swarms.swarm(swarm.id) == nil })
        #expect(fixture.swarms.hosted(by: host.id).isEmpty)
        #expect(fixture.store.session(swarm.id) == nil)
    }

    // A card shows three lines, then one row that stands for the rest.
    @Test func aCardFoldsItsSwarmsPastTheThird() {
        let lines = (1...5).map {
            SidebarSwarmLines.Line(id: UUID(), name: "Swarm \($0)", rows: [],
                                   standing: SwarmStanding(words: "Standing by", tone: .quiet))
        }
        let folded = SidebarSwarmLines.shown(lines, all: false)
        #expect(folded.lines.map(\.name) == ["Swarm 1", "Swarm 2", "Swarm 3"])
        #expect(folded.rest.map(\.name) == ["Swarm 4", "Swarm 5"])
        #expect(SidebarSwarmLines.shown(lines, all: true).rest.isEmpty)
        #expect(SidebarSwarmLines.shown(Array(lines.prefix(3)), all: false).rest.isEmpty)
    }

    // A named line gives its start to the name, so it holds fewer and smaller tiles.
    @Test func aNamedLineFitsItsTilesBesideTheName() {
        let width: CGFloat = 266
        let plain = SidebarCrew.plan(count: 8, width: width)
        let named = SidebarCrew.plan(count: 8, width: width, named: true)
        #expect(named.tiles + (named.rest > 0 ? 1 : 0) <= plain.tiles + (plain.rest > 0 ? 1 : 0))
        #expect(named.step <= SwarmMetrics.lineStep)
        #expect(named.tiles + named.rest == 8)
        #expect(SidebarCrew.plan(count: 2, width: width, named: true)
                == SidebarCrew.Plan(tiles: 2, rest: 0, step: SwarmMetrics.lineStep))
    }
}
