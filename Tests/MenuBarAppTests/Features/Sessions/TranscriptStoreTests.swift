import Foundation
import Testing
@testable import MenuBarApp
@testable import StationCore

// Where a conversation lives and when it is in memory. A session the app is not showing
// has to cost nothing but its record, and still be able to say what it did - so what the
// sidebar reads is checked after the conversation has gone, not just before.
@MainActor
struct TranscriptStoreTests {
    private let testPreferences = TestPreferences()
    private let store: ProjectStore
    private let scratch: ScratchDirectory

    init() {
        (store, scratch) = TestStore.make()
    }

    private func project() throws -> Project {
        try TestStore.project(in: store)
    }

    // An edit of one line into another, which is the +1 -1 the sidebar counts.
    private func edit(id: String = UUID().uuidString, result: String? = "ok") -> ToolUse {
        ToolUse(id: id,
                name: "Edit",
                input: #"{"file_path":"/tmp/x.swift","old_string":"one\ntwo","new_string":"one\nthree"}"#,
                result: result)
    }

    @Test func sessionsPersistTheirAgentAndInitialModel() throws {
        let session = store.newSession(in: try project().id,
                                       seed: .init(agent: .codex, model: "gpt-5.6-terra"))

        #expect(session.agent == .codex)
        #expect(session.settings?.model == "gpt-5.6-terra")
        #expect(store.save())

        let loaded = try #require(ProjectStore(preferences: testPreferences.store, storeURL: store.storeURL).session(session.id))
        #expect(loaded.agent == .codex)
        #expect(loaded.settings?.model == "gpt-5.6-terra")
    }

    @Test func aStartedSessionCanChangeItsModelWithoutChangingAgent() throws {
        let session = store.newSession(in: try project().id,
                                       seed: .init(agent: .codex, model: "gpt-5.6-terra"))
        store.setSettings(SessionSettings(model: "gpt-5.6-sol"), for: session.id)
        #expect(store.session(session.id)?.settings?.model == "gpt-5.6-sol")

        store.append(ChatMessage(role: .user, text: "Start working"), to: session.id)
        store.setSettings(SessionSettings(model: "gpt-5.6-terra", effort: "high"),
                          for: session.id)

        let started = try #require(store.session(session.id))
        #expect(started.hasStarted)
        #expect(started.agent == .codex)
        #expect(started.settings?.model == "gpt-5.6-terra")
        #expect(started.settings?.effort == "high")
    }

    @Test func sessionsWrittenBeforeAgentPinningRecoverCodexFromTheirResumeID() throws {
        let projectID = UUID()
        let sessionID = UUID()
        let data = Data("""
        {
          "id": "\(sessionID.uuidString)",
          "projectID": "\(projectID.uuidString)",
          "codexSessionID": "thread-1"
        }
        """.utf8)

        let session = try JSONDecoder().decode(ChatSession.self, from: data)

        #expect(session.agent == .codex)
        #expect(session.hasStarted)
    }

    private func indexJSON() -> String {
        (try? String(contentsOf: store.storeURL, encoding: .utf8)) ?? ""
    }

    private func transcriptFile(_ sessionID: UUID) -> URL {
        store.transcriptsURL.appendingPathComponent("\(sessionID.uuidString).json")
    }

    @Test func writesTheConversationBesideTheIndexRatherThanInIt() throws {
        let session = store.newSession(in: try project().id)
        store.append(ChatMessage(role: .assistant, text: "the body of the reply"), to: session.id)
        store.save()

        let index = indexJSON()
        #expect(!index.contains("the body of the reply"))
        #expect(!index.contains("\"messages\""))
        let written = try? String(contentsOf: transcriptFile(session.id), encoding: .utf8)
        #expect(written?.contains("the body of the reply") == true)
    }

    @Test func letsGoOfAConversationOnceNothingIsLookingAtIt() throws {
        let project = try project()
        let first = store.newSession(in: project.id)
        store.append(ChatMessage(role: .user, text: "hello there"), to: first.id)

        let second = store.newSession(in: project.id)
        store.selection = .session(second.id)
        // Closing a session does not stop to write it, so the messages go once the write
        // they owe has landed rather than inside the click that closed them.
        #expect(store.save())

        #expect(!store.isTranscriptLoaded(first.id))
        #expect(store.messages(of: first.id).isEmpty)
        // Gone from memory, not lost: asking for it reads it back.
        #expect(store.transcript(of: first.id).first?.text == "hello there")
    }

    @Test func selectingAProjectClosesTheOpenSession() throws {
        let project = try project()
        let session = store.newSession(in: project.id)

        store.selectProject(project.id)

        #expect(store.selection == nil)
        #expect(store.selectedProjectID == project.id)
        #expect(store.sessions.count == 1)
        #expect(!store.isTranscriptLoaded(session.id))
    }

    @Test func selectingHomeClosesTheOpenSessionWithoutForgettingItsProject() throws {
        let project = try project()
        let session = store.newSession(in: project.id)

        store.selectHome()

        #expect(store.selection == .home)
        #expect(store.selectedProjectID == project.id)
        #expect(!store.isTranscriptLoaded(session.id))
    }

    // Whatever streamed in last has to reach the disk before the messages are dropped,
    // debounce or no debounce. Encoding a conversation is too much to put inside the
    // click that closed it, so the messages wait in memory for the write instead.
    @Test func keepsWhatIsPendingUntilItHasBeenWritten() throws {
        let session = store.newSession(in: try project().id)
        store.append(ChatMessage(role: .assistant, text: "half a reply"), to: session.id)

        store.selectHome()
        #expect(store.isTranscriptLoaded(session.id))

        #expect(store.save())

        let written = try? String(contentsOf: transcriptFile(session.id), encoding: .utf8)
        #expect(written?.contains("half a reply") == true)
        #expect(!store.isTranscriptLoaded(session.id))
    }

    @Test func swarmViewsShareAReadAndReleaseItIndependently() async throws {
        let project = try project()
        let member = store.newSession(in: project.id)
        store.append(ChatMessage(role: .assistant, tools: [edit()]), to: member.id)
        let lead = store.newSession(in: project.id)
        #expect(store.save())
        let first = ProjectStore.TranscriptHold.swarm(UUID())
        let second = ProjectStore.TranscriptHold.swarm(UUID())
        store.hold(member.id, for: first)
        store.hold(member.id, for: second)
        #expect(store.isTranscriptLoading(member.id))
        await store.transcriptReady(member.id)
        store.release(member.id, for: first)
        #expect(store.selection == .session(lead.id))
        #expect(store.messages(of: member.id).first?.tools.first?.name == "Edit")
        store.release(member.id, for: second)
        #expect(!store.isTranscriptLoaded(member.id))
    }

    // Opening a session reads its conversation off the main actor, so the click that
    // opened it returns before the messages are there.
    @Test func readsAnOpenedConversationWithoutBlockingTheClick() async throws {
        let project = try project()
        let session = store.newSession(in: project.id)
        store.append(ChatMessage(role: .user, text: "hello there"), to: session.id)
        store.selection = .session(store.newSession(in: project.id).id)
        #expect(store.save())
        #expect(!store.isTranscriptLoaded(session.id))

        store.selection = .session(session.id)

        #expect(store.isTranscriptLoading(session.id))
        #expect(store.messages(of: session.id).isEmpty)

        await store.transcriptReady(session.id)

        #expect(!store.isTranscriptLoading(session.id))
        #expect(store.messages(of: session.id).first?.text == "hello there")
    }

    // The sidebar draws every session, including the ones whose conversation is not in
    // memory, so everything it reads has to outlive the transcript.
    @Test func keepsWhatTheSidebarShowsAfterTheConversationGoes() throws {
        let project = try project()
        let session = store.newSession(in: project.id)
        let sent = Date(timeIntervalSince1970: 1_800_000_000)
        store.append(ChatMessage(role: .assistant, text: "", tools: [edit()], date: sent),
                     to: session.id)

        store.selection = .session(store.newSession(in: project.id).id)
        #expect(store.save())

        let summary = store.session(session.id)?.summary
        #expect(summary?.added == 1)
        #expect(summary?.removed == 1)
        #expect(summary?.lastTool == "Edit · /tmp/x.swift")
        #expect(store.session(session.id)?.lastActivity == sent)
    }

    // Codex starts its short call ids over in later turns. A cached presentation outlives
    // the closed transcript that made it, so the id alone must not make it appear in a
    // different conversation.
    @Test func doesNotReuseAnEvictedConversationsPresentationByCallID() throws {
        let project = try project()
        let session = store.newSession(in: project.id)
        let callID = "kept-\(UUID().uuidString)"
        store.append(ChatMessage(role: .assistant, tools: [edit(id: callID)]), to: session.id)

        store.selection = .session(store.newSession(in: project.id).id)
        #expect(store.save())
        #expect(!store.isTranscriptLoaded(session.id))

        let reused = ToolPresentationCache.presentation(
            for: ToolUse(id: callID, name: "Bash", input: "swift test", result: "ok"),
            projectPath: project.path)
        #expect(reused.argument == "swift test")
        #expect(reused.added == nil)
        #expect(reused.removed == nil)
    }

    @Test func sidebarCopyTracksMetadataWithoutCarryingTheTranscript() throws {
        let session = store.newSession(in: try project().id)
        store.append(ChatMessage(role: .user, text: "Investigate CPU usage"), to: session.id)
        store.append(ChatMessage(role: .assistant, tools: [edit()]), to: session.id)
        #expect(store.save())

        let sidebarSession = try #require(store.sidebarSession(session.id))
        #expect(sidebarSession.title == "Investigate CPU usage")
        #expect(sidebarSession.summary.added == 1)
    }

    @Test func askingInAnOlderSessionMovesItAheadOfNewerSessions() throws {
        let project = try project()
        let older = store.newSession(in: project.id)
        let newer = store.newSession(in: project.id)
        let sent = Date().addingTimeInterval(60)

        store.append(ChatMessage(role: .user, text: "Make another change", date: sent),
                     to: older.id)

        #expect(store.standaloneSessions(for: project.id).map(\.id) == [older.id, newer.id])
        #expect(try #require(store.sidebarSession(older.id)).lastActivity == sent)
    }

    @Test func derivesSidebarSummaryAwayFromTheMainActor() async {
        let sent = Date(timeIntervalSince1970: 1_800_000_000)
        let messages = [ChatMessage(role: .assistant, text: "", tools: [edit()], date: sent)]

        let summary = await Task.detached {
            SessionSummary.of(messages, projectPath: "/tmp")
        }.value

        #expect(summary.added == 1)
        #expect(summary.removed == 1)
        #expect(summary.lastTool == "Edit · x.swift")
        #expect(summary.lastMessageAt == sent)
    }

    @Test func transcriptWindowAddsEarlierMessagesInBoundedPages() {
        let messages = (0..<8).map { ChatMessage(role: .user, text: "\($0)") }
        var window = TranscriptWindow(openingPage: 3, step: 3)

        #expect(window.visibleMessages(in: messages).map(\.text) == ["5", "6", "7"])
        #expect(window.hiddenCount(in: messages) == 5)

        window.loadEarlier(in: messages)
        #expect(window.visibleMessages(in: messages).map(\.text) == ["2", "3", "4", "5", "6", "7"])
        #expect(window.hiddenCount(in: messages) == 2)

        window.loadEarlier(in: messages)
        #expect(window.visibleMessages(in: messages).map(\.text)
            == ["0", "1", "2", "3", "4", "5", "6", "7"])
        #expect(window.hiddenCount(in: messages) == 0)
    }

    // Opening is paid before anything is on screen, reading back is asked for, so the
    // second page is not held to the size of the first.
    @Test func transcriptWindowReadsBackInLargerPagesThanItOpensWith() {
        let messages = (0..<20).map { ChatMessage(role: .user, text: "\($0)") }
        var window = TranscriptWindow(openingPage: 2, step: 6)

        #expect(window.visibleCount == 2)

        window.loadEarlier(in: messages)

        #expect(window.visibleCount == 8)
    }

    @Test func transcriptWindowResetsWhenAViewChangesSessions() {
        let messages = (0..<5).map { ChatMessage(role: .user, text: "\($0)") }
        var window = TranscriptWindow(openingPage: 2, step: 2)
        window.loadEarlier(in: messages)
        #expect(window.visibleCount == 4)

        window.reset()

        #expect(window.visibleCount == 2)
        #expect(window.visibleMessages(in: messages).map(\.text) == ["3", "4"])
    }

    // A long answer costs as much to open as many short ones, so the opening page stops
    // when its budget is spent, but never before the last prompt and its answer.
    @Test func transcriptWindowOpensWithWhatFitsItsBudget() {
        let short = (0..<10).map { ChatMessage(role: .assistant, text: "line \($0)") }
        let table = Array(repeating: "| a | b |", count: 40).joined(separator: "\n")
        let messages = short + [ChatMessage(role: .user, text: "Compare them"),
                                ChatMessage(role: .assistant, text: table)]

        let window = TranscriptWindow(openingPage: 20, openingWeight: 45)
        #expect(window.visibleMessages(in: messages).map(\.text)
            == ["line 6", "line 7", "line 8", "line 9", "Compare them", table])

        let tight = TranscriptWindow(openingPage: 20, openingWeight: 5)
        #expect(tight.visibleMessages(in: messages).map(\.text) == ["Compare them", table])
    }

    @Test func transcriptWindowCountsToolCallsOnOpeningAndLoadsWholeMessagesWhenPagingBack() {
        let history = (0..<30).map { ChatMessage(role: .user, text: "Message \($0)") }
        let messages = history + [
            ChatMessage(role: .assistant, text: "Done", tools: (0..<148).map { _ in edit() }),
            ChatMessage(role: .user, text: "Commit"),
            ChatMessage(role: .assistant, text: "Committed")
        ]
        var window = TranscriptWindow()
        window.settle(in: messages)
        #expect(window.visibleMessages(in: messages) == messages.suffix(2))

        window.loadEarlier(in: messages)
        #expect(window.visibleMessages(in: messages) == messages.suffix(27))
        window.loadEarlier(in: messages)
        #expect(window.visibleMessages(in: messages) == messages[...])
    }

    // Once the conversation is on screen, a reply growing as it streams must not push
    // rows out from under someone reading, and new messages add to the window until it
    // is as large as the opening page may be.
    @Test func transcriptWindowKeepsItsRowsOnceSettled() {
        var messages = (0..<10).map { ChatMessage(role: .assistant, text: "line \($0)") }
        var window = TranscriptWindow(openingPage: 6, openingWeight: 3)
        window.settle(in: messages)
        #expect(window.visibleMessages(in: messages).map(\.text) == ["line 7", "line 8", "line 9"])

        messages[9].text += Array(repeating: "\nmore", count: 50).joined()
        #expect(window.visibleMessages(in: messages).count == 3)

        messages += (10..<14).map { ChatMessage(role: .assistant, text: "line \($0)") }
        #expect(window.visibleMessages(in: messages).map(\.id) == messages[8...].map(\.id))
    }

    // A turn runs in a session nobody has open, and the reply has to land somewhere.
    @Test func holdsAConversationThatIsStillBeingWrittenTo() throws {
        let project = try project()
        let running = store.newSession(in: project.id)
        store.hold(running.id, for: .running)

        store.selection = .session(store.newSession(in: project.id).id)
        #expect(store.isTranscriptLoaded(running.id))

        store.release(running.id, for: .running)
        #expect(!store.isTranscriptLoaded(running.id))
    }

    // The same reason twice is one hold: a queued prompt starting while the session is
    // already running must not leave a hold behind that nothing gives back.
    @Test func countsAReasonOnceHoweverOftenItIsGiven() throws {
        let session = store.newSession(in: try project().id)
        store.hold(session.id, for: .running)
        store.hold(session.id, for: .running)
        store.selection = nil

        store.release(session.id, for: .running)
        #expect(!store.isTranscriptLoaded(session.id))
    }

    @Test func deletingASessionTakesItsConversationWithIt() throws {
        let session = store.newSession(in: try project().id)
        store.append(ChatMessage(role: .user, text: "hello there"), to: session.id)
        store.save()
        let file = transcriptFile(session.id)
        #expect(FileManager.default.fileExists(atPath: file.path))

        store.removeSession(session.id)
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test func removingAProjectTakesTheConversationsOfEverySessionInIt() throws {
        let project = try project()
        let session = store.newSession(in: project.id)
        store.append(ChatMessage(role: .user, text: "hello there"), to: session.id)
        store.save()

        store.removeProject(project.id)
        #expect(!FileManager.default.fileExists(atPath: transcriptFile(session.id).path))
    }

    @Test func workspaceSessionsKeepAnOrderedSnapshotOfTheirDirectories() throws {
        let api = try project()
        let web = try project()
        let workspace = try #require(store.addWorkspace(name: "Checkout",
                                                        projectIDs: [web.id, api.id],
                                                        leadProjectID: api.id))
        let session = try #require(store.newSession(in: workspace.id, projects: [
                SessionProject(projectID: api.id, worktreePath: "/work/api", worktreeBranch: "code-station/1"),
                SessionProject(projectID: web.id, worktreePath: nil, worktreeBranch: nil),
            ], seed: .init(agentAvatarName: AgentAvatarSelection.defaultName)))

        #expect(session.projectID == api.id)
        #expect(session.agentAvatarName == AgentAvatarSelection.defaultName)
        #expect(store.workingDirectories(for: session) == ["/work/api", web.path])
        #expect(store.gitMetadataDirectories(for: session) == [api.path + "/.git"])
        #expect(store.standaloneSessions(for: api.id).isEmpty)
        #expect(store.sessions(in: workspace.id).map(\.id) == [session.id])
    }

    @Test func attachingRefusesAProjectAlreadyAttached() throws {
        let api = try project()
        let web = try project()
        let workspace = try #require(store.addWorkspace(name: "Checkout",
                                                        projectIDs: [api.id, web.id],
                                                        leadProjectID: api.id))
        let checkouts = [SessionProject(projectID: api.id, worktreePath: nil, worktreeBranch: nil),
                         SessionProject(projectID: web.id, worktreePath: nil, worktreeBranch: nil)]
        let workspaceSession = try #require(store.newSession(in: workspace.id, projects: checkouts))
        let extra = SessionProject(projectID: web.id, worktreePath: "/work/web", worktreeBranch: nil)

        #expect(throws: PersistenceFailure.self) {
            try store.attachProject(extra, toSession: workspaceSession.id,
                                    newWorkspaceRemovalDays: nil).get()
        }
        #expect(store.session(workspaceSession.id)?.sessionProjects == checkouts)
    }

    // The removal days are for a workspace the attach makes. One the session is already
    // in keeps its own rule.
    @Test func attachingIntoAWorkspaceLeavesItsRemovalRuleAlone() throws {
        let api = try project()
        let web = try project()
        let extra = try project()
        let workspace = try #require(store.addWorkspace(name: "Checkout",
                                                        projectIDs: [api.id, web.id],
                                                        leadProjectID: api.id))
        let checkouts = [SessionProject(projectID: api.id, worktreePath: nil, worktreeBranch: nil),
                         SessionProject(projectID: web.id, worktreePath: nil, worktreeBranch: nil)]
        let session = try #require(store.newSession(in: workspace.id, projects: checkouts))

        _ = try store.attachProject(SessionProject(projectID: extra.id, worktreePath: nil,
                                                   worktreeBranch: nil),
                                    toSession: session.id, newWorkspaceRemovalDays: 3).get()

        #expect(store.workspace(workspace.id)?.removeWhenEmptyAfterDays == nil)
    }

    @Test func attachingToASingleProjectSessionMovesItIntoAWorkspaceOfBoth() throws {
        let api = try project()
        let web = try project()
        let single = store.newSession(in: api.id, worktreePath: "/work/api",
                                      worktreeBranch: "code-station/1")
        let extra = SessionProject(projectID: web.id, worktreePath: nil, worktreeBranch: nil)

        let updated = try store.attachProject(extra, toSession: single.id,
                                              newWorkspaceRemovalDays: 3).get()

        let workspace = try #require(updated.workspaceID.flatMap(store.workspace))
        #expect(workspace.name == "\(api.name) + \(web.name)")
        #expect(workspace.removeWhenEmptyAfterDays == 3)
        #expect(workspace.projectIDs == [api.id, web.id])
        #expect(workspace.leadProjectID == api.id)
        #expect(workspace.worktreeProjectIDs == [api.id])
        #expect(updated.sessionProjects == [
            SessionProject(projectID: api.id, worktreePath: "/work/api",
                           worktreeBranch: "code-station/1"),
            extra,
        ])
        #expect(store.sessions(in: workspace.id).map(\.id) == [single.id])
    }

    @Test func workspacesSurviveAnIndexRoundTrip() throws {
        let first = try project()
        let second = try project()
        let workspace = try #require(store.addWorkspace(name: "Payments",
                                                        projectIDs: [first.id, second.id],
                                                        leadProjectID: second.id))
        store.save()

        let loaded = ProjectStore(preferences: testPreferences.store, storeURL: store.storeURL)

        #expect(loaded.workspace(workspace.id)?.name == "Payments")
        #expect(loaded.workspace(workspace.id)?.projectIDs == [second.id, first.id])
        #expect(loaded.workspace(workspace.id)?.leadProjectID == second.id)
    }

    @Test func removingAnAttachedProjectRemovesSessionsThatUseIt() throws {
        let first = try project()
        let second = try project()
        let workspace = try #require(store.addWorkspace(name: "Checkout",
                                                        projectIDs: [first.id, second.id],
                                                        leadProjectID: first.id))
        let session = try #require(store.newSession(
            in: workspace.id,
            projects: [SessionProject(projectID: first.id, worktreePath: nil,
                                      worktreeBranch: nil),
                       SessionProject(projectID: second.id, worktreePath: nil,
                                      worktreeBranch: nil)]))

        store.removeProject(second.id)

        #expect(store.session(session.id) == nil)
        #expect(store.workspace(workspace.id)?.projectIDs == [first.id])
    }

    // MARK: - Answering mid-turn

    // A turn writes everything it says into the message it opened with, so an answer
    // appended while it runs would sit under every call the answer led to. The reply is
    // split around it instead: what came before stays put, what comes after goes into a
    // message of its own that is genuinely later in the conversation.
    @Test func splitsTheReplyAroundAnAnswerGivenWhileItRuns() throws {
        let session = store.newSession(in: try project().id)
        store.append(ChatMessage(role: .user, text: "do the thing"), to: session.id)
        var reply = ChatMessage(role: .assistant, text: "Looking into it")
        reply.tools = [edit()]
        store.append(reply, to: session.id)

        let carriesOn = store.recordAnswer("Full split", in: session.id, continuing: reply.id)

        let messages = store.transcript(of: session.id)
        #expect(messages.map(\.role) == [.user, .assistant, .user, .assistant])
        #expect(messages[1].id == reply.id)
        #expect(messages[2].text == "Full split")
        #expect(messages[3].id == carriesOn)

        // Whatever the turn does next lands after the answer rather than above it.
        store.updateMessage(carriesOn!, in: session.id) { $0.text = "carrying on" }
        #expect(store.transcript(of: session.id).last?.text == "carrying on")
    }

    // The question can arrive before the turn has said anything, and an empty half of a
    // reply above the answer is just a gap.
    @Test func dropsAnEmptyReplyRatherThanLeavingItAboveTheAnswer() throws {
        let session = store.newSession(in: try project().id)
        let opened = ChatMessage(role: .assistant)
        store.append(opened, to: session.id)

        _ = store.recordAnswer("Full split", in: session.id, continuing: opened.id)

        let messages = store.transcript(of: session.id)
        #expect(messages.map(\.role) == [.user, .assistant])
        #expect(!messages.contains { $0.id == opened.id })
    }

    // MARK: - Who is told when a reply streams

    private final class Flag: @unchecked Sendable { var raised = false }

    // Whether anything read inside `reads` changes while `change` runs.
    private func invalidates(_ reads: () -> Void, when change: () -> Void) -> Bool {
        let flag = Flag()
        withObservationTracking(reads) { flag.raised = true }
        change()
        return flag.raised
    }

    // A reply grows many times a second. Only what shows that conversation may be told,
    // or every pane that lists or looks up a session is redrawn with each chunk.
    @Test func aStreamingReplyTellsOnlyReadersOfThatConversation() throws {
        let project = try project()
        let streaming = store.newSession(in: project.id)
        let other = store.newSession(in: project.id)
        let reply = ChatMessage(role: .assistant, text: "one")
        store.append(reply, to: streaming.id)
        let grow = { self.store.updateMessage(reply.id, in: streaming.id) { $0.text += " two" } }

        #expect(invalidates({ _ = store.messages(of: streaming.id) }, when: grow))
        #expect(store.messages(of: streaming.id).last?.text == "one two")

        #expect(!invalidates({ _ = store.session(streaming.id) }, when: grow))
        #expect(!invalidates({ _ = store.sessions }, when: grow))
        #expect(!invalidates({ _ = store.sidebarSessions }, when: grow))
        #expect(!invalidates({ _ = store.messages(of: other.id) }, when: grow))
    }

    // A pane can be on screen before its conversation has been read in, so it has to be
    // told when the messages arrive.
    @Test func readingAConversationInTellsWhoeverIsWatchingIt() async throws {
        let project = try project()
        let session = store.newSession(in: project.id)
        store.append(ChatMessage(role: .user, text: "hello there"), to: session.id)
        store.selection = .session(store.newSession(in: project.id).id)
        #expect(store.save())
        #expect(!store.isTranscriptLoaded(session.id))
        #expect(store.messages(of: session.id).isEmpty)

        let flag = Flag()
        withObservationTracking({ _ = store.messages(of: session.id) }) { flag.raised = true }
        store.selection = .session(session.id)
        await store.transcriptReady(session.id)

        #expect(flag.raised)
        #expect(store.messages(of: session.id).first?.text == "hello there")
    }

    // MARK: - Legacy inline transcripts

    // Legacy stores can hold conversations inline without summaries. Loading one splits
    // the conversations into their own files and derives the missing summaries.
    @Test func movesConversationsOutOfAFileThatKeptThemInline() throws {
        let legacyScratch = ScratchDirectory(prefix: "code-station-legacy")
        let path = legacyScratch.path("projects.json")

        let projectID = UUID(), sessionID = UUID()
        let legacy = """
        {
          "projects": [{"id": "\(projectID.uuidString)", "name": "app", "path": "/tmp/app"}],
          "sessions": [{
            "id": "\(sessionID.uuidString)",
            "projectID": "\(projectID.uuidString)",
            "title": "an older conversation",
            "createdAt": "2024-01-01T00:00:00Z",
            "messages": [{
              "id": "\(UUID().uuidString)",
              "role": "assistant",
              "text": "said something",
              "date": "2024-01-02T00:00:00Z",
              "tools": [{
                "id": "call-1",
                "name": "Edit",
                "isError": false,
                "input": "{\\"file_path\\":\\"/tmp/app/x.swift\\",\\"old_string\\":\\"one\\\\ntwo\\",\\"new_string\\":\\"one\\\\nthree\\"}",
                "result": "ok"
              }]
            }]
          }]
        }
        """
        try legacy.write(to: path, atomically: true, encoding: .utf8)

        let store = ProjectStore(preferences: testPreferences.store, storeURL: path)

        // Read once, then out of memory like any other conversation nobody is holding.
        #expect(!store.isTranscriptLoaded(sessionID))
        #expect(store.transcript(of: sessionID).first?.text == "said something")

        // The index it rewrites no longer carries any of it, and says what the sidebar
        // would otherwise have had to open the conversation to find out.
        let index = (try? String(contentsOf: path, encoding: .utf8)) ?? ""
        #expect(!index.contains("said something"))
        let summary = store.session(sessionID)?.summary
        #expect(summary?.added == 1)
        #expect(summary?.removed == 1)
        #expect(summary?.lastTool == "Edit · x.swift")
        #expect(store.session(sessionID)?.lastActivity
            == ISO8601DateFormatter().date(from: "2024-01-02T00:00:00Z"))
    }
}
