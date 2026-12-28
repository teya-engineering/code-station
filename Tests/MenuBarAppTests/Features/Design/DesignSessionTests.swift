import Foundation
import Testing
@testable import MenuBarApp
@testable import StationCore

@MainActor
struct DesignSessionTests {
    private let testPreferences = TestPreferences()
    private let scratch: ScratchDirectory
    private let store: ProjectStore
    private let project: Project

    init() throws {
        (store, scratch) = TestStore.make()
        project = try TestStore.project(in: store)
    }

    @Test func designModeUsesTheSessionConversationAndCheckout() throws {
        let design = store.newSession(
            in: project.id,
            worktreePath: "/tmp/code-station-shared-worktree",
            worktreeBranch: "code-station/design-test",
            seed: .init(agent: .codex, model: "gpt-5.6-terra", mode: .design))

        #expect(design.mode == .design)
        #expect(store.designConversation(for: design.id)?.id == design.id)
        #expect(store.isDesignMode(design))
        #expect(store.workingDirectories(for: design)
            == ["/tmp/code-station-shared-worktree"])
        #expect(store.sessions.map(\.id) == [design.id])
        #expect(store.userSessions.map(\.id) == [design.id])
        #expect(store.sidebarSessions.map(\.id) == [design.id])
        #expect(store.standaloneSessions(for: project.id).map(\.id) == [design.id])

        let restored = ProjectStore(preferences: testPreferences.store, storeURL: store.storeURL)
        #expect(restored.session(design.id)?.mode == .design)
        #expect(restored.designConversation(for: design.id)?.id == design.id)
    }

    @Test func chatCanStartASeparateDesignInItsCheckout() throws {
        let chat = store.newSession(
            in: project.id,
            worktreePath: "/tmp/code-station-chat-worktree",
            worktreeBranch: "code-station/chat-test",
            seed: .init(agent: .codex, model: "gpt-5.6-terra",
                        agentAvatarName: "agent-avatar-2.png"))
        store.grantDirectory("/tmp/shared-reference", to: chat.id)
        store.append(ChatMessage(role: .user, text: "Build a checkout flow"), to: chat.id)
        store.setAgentSessionID("chat-context", agent: .codex, for: chat.id)

        let design = try store.startDesign(for: chat.id).get()
        let unchangedChat = try #require(store.session(chat.id))

        #expect(!unchangedChat.isImplementingDesign)
        #expect(unchangedChat.codexSessionID == "chat-context")
        #expect(store.transcript(of: unchangedChat.id).last?.text == "Build a checkout flow")
        #expect(design.mode == .design)
        #expect(design.designPhase == .designing)
        #expect(design.designSourceSessionID == chat.id)
        #expect(design.agent == chat.agent)
        #expect(design.settings == chat.settings)
        #expect(design.agentAvatarName == chat.agentAvatarName)
        #expect(design.worktreePath == chat.worktreePath)
        #expect(design.worktreeBranch == chat.worktreeBranch)
        #expect(design.grantedDirectories == ["/tmp/shared-reference"])
        #expect(design.codexSessionID == nil)
        #expect(store.transcript(of: design.id).isEmpty)
        #expect(store.designSession(for: chat.id)?.id == design.id)
        #expect(store.userSessions.map(\.id) == [chat.id])
        #expect(store.sessionsShareDesignWorkflow(chat.id, design.id))
        #expect(try store.startDesign(for: chat.id).get().id == design.id)
        #expect(store.sessions.count == 2)

        let restored = ProjectStore(preferences: testPreferences.store, storeURL: store.storeURL)
        #expect(restored.designSession(for: chat.id)?.id == design.id)
        #expect(restored.workingDirectories(for: try #require(restored.session(design.id)))
            == ["/tmp/code-station-chat-worktree"])
    }

    @Test func workspaceDesignKeepsEveryCheckout() throws {
        let attached = try TestStore.project(in: store, named: "attached")
        let workspace = try #require(store.addWorkspace(
            name: "Product",
            projectIDs: [project.id, attached.id],
            leadProjectID: project.id))
        let projects = [
            SessionProject(projectID: project.id,
                           worktreePath: "/tmp/design-lead", worktreeBranch: "lead"),
            SessionProject(projectID: attached.id,
                           worktreePath: "/tmp/design-attached", worktreeBranch: "attached"),
        ]
        let design = try #require(store.newSession(in: workspace.id, projects: projects,
                                                   seed: .init(agent: .claudeCode,
                                                               mode: .design)))

        #expect(design.mode == .design)
        #expect(design.workspaceID == workspace.id)
        #expect(design.sessionProjects == projects)
        #expect(store.workingDirectories(for: design)
            == ["/tmp/design-lead", "/tmp/design-attached"])
        #expect(store.sessions(in: workspace.id).map(\.id) == [design.id])
    }

    @Test func designArtifactIsPrivateToTheSessionAndRemovedWithIt() throws {
        let design = store.newSession(in: project.id, seed: .init(mode: .design))
        let artifact = try #require(store.designArtifactURL(for: design))
        #expect(store.designFilesURL(for: design) == artifact.deletingLastPathComponent())
        #expect(!store.hasDesignArtifacts(for: design))
        try FileManager.default.createDirectory(
            at: artifact.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("<html>design</html>".utf8).write(to: artifact)
        #expect(store.hasDesignArtifacts(for: design))

        let pending = try store.prepareSessionRemoval(design.id).get()

        #expect(pending.worktrees.isEmpty)
        if case .failure(let failure) = store.finishSessionRemoval(design.id) {
            Issue.record("Expected Design removal to succeed: \(failure.message)")
        }
        #expect(store.session(design.id) == nil)
        #expect(!FileManager.default.fileExists(atPath: artifact.path))
    }

    @Test func designPresenceTracksCompanionArtifactsBeingCreatedAndRemoved() throws {
        let source = store.newSession(in: project.id)
        let design = try store.startDesign(for: source.id).get()
        let directory = try #require(store.designFilesURL(for: design))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        #expect(!store.hasDesignArtifacts(for: source))

        let handoff = directory.appendingPathComponent("handoff.md")
        try Data("Design notes".utf8).write(to: handoff)
        #expect(store.hasDesignArtifacts(for: source))
        #expect(store.hasDesignArtifacts(for: design))

        try FileManager.default.removeItem(at: handoff)
        #expect(!store.hasDesignArtifacts(for: source))
        #expect(!store.hasDesignArtifacts(for: design))
        try FileManager.default.removeItem(at: directory)
        #expect(!store.hasDesignArtifacts(for: source))
    }

    @Test func approvedRevisionPreservesScreensHandoffAndSourceRevision() throws {
        let design = store.newSession(in: project.id, seed: .init(mode: .design))
        let directory = try writeDesign(for: design, in: store,
                                        html: "<html>First</html>")
        try Data("""
            {"screens":[
              {"id":"home","title":"Home","path":"index.html","width":1440,"height":900},
              {"id":"details","title":"Details","path":"details.html"}
            ]}
            """.utf8).write(to: directory.appendingPathComponent("design.json"))
        try Data("<html>Details</html>".utf8)
            .write(to: directory.appendingPathComponent("details.html"))
        try Data("# Exact handoff".utf8)
            .write(to: directory.appendingPathComponent("handoff.md"))

        let revision = try store.approveDesign(
            design.id,
            screenshot: Data("preview".utf8),
            sourceRevisions: [project.id.uuidString: "abc123"])
            .get()
        let materials = DesignArtifacts.materialsDirectory(
            revision, designDirectory: store.designDirectory(for: design))

        #expect(revision.number == 1)
        #expect(revision.sourceRevisions[project.id.uuidString] == "abc123")
        #expect(revision.screens.map(\.title) == ["Home", "Details"])
        #expect(try String(contentsOf: materials.appendingPathComponent("index.html"),
                           encoding: .utf8) == "<html>First</html>")
        #expect(try String(contentsOf: materials.appendingPathComponent("handoff.md"),
                           encoding: .utf8) == "# Exact handoff")
        #expect(try Data(contentsOf: DesignArtifacts.previewURL(
            revision, designDirectory: store.designDirectory(for: design)))
            == Data("preview".utf8))

        let restored = ProjectStore(preferences: testPreferences.store, storeURL: store.storeURL)
        #expect(restored.session(design.id)?.approvedDesignRevisionID == revision.id)
        #expect(restored.session(design.id)?.designRevisions.map(\.id) == [revision.id])
        #expect(restored.session(design.id)?.designRevisions.first?.screens == revision.screens)
    }

    @Test func implementationKeepsAnEditableDesignBehindTheBuildSession() throws {
        let design = store.newSession(in: project.id, seed: .init(mode: .design))
        _ = try writeDesign(for: design, in: store, html: "<html>Approved</html>")
        store.append(ChatMessage(role: .user, text: "Design a checkout screen"),
                     to: design.id)
        store.setAgentSessionID(
            "design-context", agent: design.agent, for: design.id)
        let revision = try store.approveDesign(
            design.id, screenshot: nil, sourceRevisions: [:]).get()

        _ = try store.beginImplementation(design.id, revisionID: revision.id).get()
        let implementing = try #require(store.session(design.id))
        let editableDesign = try #require(store.designSession(for: implementing.id))

        #expect(implementing.mode == .chat)
        #expect(implementing.designPhase == .implementing)
        #expect(implementing.isImplementingDesign)
        #expect(implementing.sourceDesignSessionID == editableDesign.id)
        #expect(implementing.handedOffDesignRevisionID == revision.id)
        #expect(implementing.claudeSessionID == nil)
        #expect(store.transcript(of: implementing.id).isEmpty)
        #expect(editableDesign.mode == .design)
        #expect(editableDesign.designPhase == .designing)
        #expect(editableDesign.designSourceSessionID == implementing.id)
        #expect(editableDesign.approvedDesignRevisionID == revision.id)
        #expect(editableDesign.claudeSessionID == "design-context")
        #expect(store.transcript(of: editableDesign.id).first?.text == "Design a checkout screen")
        #expect(store.designConversation(for: design.id)?.id == editableDesign.id)
        #expect(store.userSessions.map(\.id) == [implementing.id])
        #expect(store.sidebarSessions.map(\.id) == [implementing.id])
        #expect(store.sessionsShareDesignWorkflow(implementing.id, editableDesign.id))
        #expect(store.isDesignMode(implementing))
        #expect(store.designFilesURL(for: implementing) != nil)
        let handoff = try #require(store
            .implementationReferenceAttachments(for: implementing)
            .first { $0.name == "handoff.md" })
        let handoffText = try String(contentsOf: handoff.url, encoding: .utf8)
        #expect(handoffText.contains("scoped change to the existing product"))
        #expect(handoffText.contains("Anything omitted from the Design remains unchanged"))

        let restored = ProjectStore(preferences: testPreferences.store, storeURL: store.storeURL)
        let restoredImplementation = try #require(restored.session(design.id))
        let restoredDesign = try #require(restored.designSession(for: design.id))
        #expect(restoredImplementation.designPhase == .implementing)
        #expect(restoredImplementation.sourceDesignSessionID == restoredDesign.id)
        #expect(restoredDesign.designSourceSessionID == restoredImplementation.id)
        #expect(restored.designFilesURL(for: restoredImplementation) != nil)
    }

    @Test func attachedDesignHandsOffIntoTheExistingChat() throws {
        let chat = store.newSession(in: project.id, seed: .init(agent: .codex))
        store.append(ChatMessage(role: .user, text: "Keep this coding context"), to: chat.id)
        store.setAgentSessionID("chat-context", agent: .codex, for: chat.id)
        let design = try store.startDesign(for: chat.id).get()
        _ = try writeDesign(for: design, in: store, html: "<html>Approved</html>")
        store.append(ChatMessage(role: .user, text: "Design the next state"), to: design.id)
        store.setAgentSessionID("design-context", agent: .codex, for: design.id)
        let revision = try store.approveDesign(
            design.id, screenshot: nil, sourceRevisions: [:]).get()

        let implementationID = try store.beginImplementation(
            design.id, revisionID: revision.id).get()
        let implementation = try #require(store.session(chat.id))
        let editableDesign = try #require(store.designSession(for: chat.id))

        #expect(implementationID == chat.id)
        #expect(implementation.isImplementingDesign)
        #expect(implementation.sourceDesignSessionID == design.id)
        #expect(implementation.handedOffDesignRevisionID == revision.id)
        #expect(implementation.codexSessionID == "chat-context")
        #expect(store.transcript(of: implementation.id).last?.text == "Keep this coding context")
        #expect(editableDesign.id == design.id)
        #expect(editableDesign.designSourceSessionID == chat.id)
        #expect(editableDesign.codexSessionID == "design-context")
        #expect(store.transcript(of: editableDesign.id).last?.text == "Design the next state")
        #expect(store.userSessions.map(\.id) == [chat.id])
        #expect(store.implementationSessions(for: design.id).map(\.id) == [chat.id])

        let reference = try #require(store.implementationDesignDirectory(for: implementation))
        #expect(try String(contentsOf: reference.appendingPathComponent("index.html"),
                           encoding: .utf8) == "<html>Approved</html>")

        let restored = ProjectStore(preferences: testPreferences.store, storeURL: store.storeURL)
        #expect(restored.session(chat.id)?.sourceDesignSessionID == design.id)
        #expect(restored.designSession(for: chat.id)?.id == design.id)
        #expect(restored.userSessions.map(\.id) == [chat.id])
    }

    @Test func attachedDesignLifecycleSendsImplementationToTheExistingChat() throws {
        let chat = store.newSession(in: project.id, seed: .init(agent: .codex))
        let design = try store.startDesign(for: chat.id).get()
        _ = try writeDesign(for: design, in: store, html: "<html>Approved</html>")
        let revision = try store.approveDesign(
            design.id, screenshot: nil, sourceRevisions: [:]).get()
        let runner = SessionRunner(store: store, preferences: testPreferences.store, paths: [:])

        let result = DesignHandoffLifecycle.startImplementation(
            design.id, revision: revision, additionalContext: "Keep the current header.",
            store: store, runner: runner)

        if case .failure(let failure) = result {
            Issue.record("Expected the handoff to succeed: \(failure.message)")
        }
        #expect(store.session(chat.id)?.sourceDesignSessionID == design.id)
        #expect(store.transcript(of: chat.id).last?.text.contains(
            "Additional context:\nKeep the current header.") == true)
        #expect(store.transcript(of: design.id).isEmpty)
        #expect(store.selection == .session(chat.id))
    }

    @Test func aClientCanImplementADesignAndThenSendItUpdates() async throws {
        let design = store.newSession(in: project.id, seed: .init(agent: .codex, mode: .design))
        let runner = SessionRunner(store: store, preferences: testPreferences.store, paths: [:])
        let engine = SessionEngine(store: store, runner: runner, gitStats: GitStatsCache())
        #expect(engine.designBuildState(for: design.id) == nil)

        _ = try writeDesign(for: design, in: store, html: "<html>Version one</html>")
        #expect(engine.designBuildState(for: design.id) == .implement)

        #expect(RemoteSessionKind(try #require(store.session(design.id))) == .design)
        #expect(await engine.implementDesign(for: design.id, notes: "Keep the header.").refusal == nil)
        let build = try #require(store.session(design.id))
        #expect(RemoteSessionKind(build) == .build)
        #expect(store.transcript(of: build.id).first?.text.contains("Additional context:\nKeep the header.") == true)
        #expect(engine.designActivity(for: build.id) == nil)
        let editable = try #require(store.designSession(for: build.id))
        #expect(build.isImplementingDesign)
        #expect(build.handedOffDesignRevisionID == editable.approvedDesignRevisionID)
        #expect(store.transcript(of: build.id).first?.text.hasPrefix("Implementation started") == true)
        #expect(engine.designBuildState(for: build.id) == .current)
        #expect(await engine.implementDesign(for: build.id).refusal
            == "The build already has the latest Design.")

        _ = try writeDesign(for: editable, in: store, html: "<html>Version two, longer</html>")
        #expect(engine.designBuildState(for: build.id) == .update)
        #expect(await engine.implementDesign(for: build.id).refusal == nil)
        #expect(store.transcript(of: editable.id).last?.text == "Sent the design to Build.")
        #expect(engine.designBuildState(for: build.id) == .current)
        #expect(store.session(editable.id)?.designRevisions.count == 2)
    }

    @Test func implementationPromptIncludesOptionalUserContext() {
        let revision = DesignRevision(
            id: UUID(), number: 3, createdAt: Date(), sourceRevisions: [:], screens: [])

        let guided = DesignHandoffLifecycle.implementationPrompt(
            revision, additionalContext: "  Use the second option.\nKeep the existing header.  ")
        let unguided = DesignHandoffLifecycle.implementationPrompt(
            revision, additionalContext: " \n ")

        #expect(guided.contains("approved Design v3"))
        #expect(unguided.contains("Do not simplify the Design or leave parts of it out"))
        #expect(unguided.contains("compare it side by side with the Design"))
        #expect(guided.contains("Additional implementation context from the user:"))
        #expect(guided.hasSuffix("Use the second option.\nKeep the existing header."))
        #expect(!unguided.contains("Additional implementation context from the user:"))
    }

    @Test func savingAVersionDoesNotSendItToBuild() throws {
        let design = store.newSession(in: project.id, seed: .init(mode: .design))
        _ = try writeDesign(for: design, in: store, html: "<html>Draft</html>")

        let saved = try store.saveDesignRevision(
            design.id, screenshot: nil, sourceRevisions: [:]).get()

        let session = try #require(store.session(design.id))
        #expect(session.designRevisions.map(\.id) == [saved.id])
        #expect(session.approvedDesignRevisionID == nil)
    }

    @Test func aSavedVersionMatchesTheLiveCanvasUntilItChanges() throws {
        let design = store.newSession(in: project.id, seed: .init(mode: .design))
        let directory = try writeDesign(for: design, in: store, html: "<html>One</html>")
        let prompt = UUID()

        let saved = try store.saveDesignRevision(
            design.id, screenshot: nil, sourceRevisions: [:], promptID: prompt).get()

        #expect(saved.promptID == prompt)
        #expect(DesignArtifacts.matchesLive(saved, designDirectory: directory))
        try Data("<html>Two</html>".utf8)
            .write(to: directory.appendingPathComponent("index.html"), options: .atomic)
        #expect(!DesignArtifacts.matchesLive(saved, designDirectory: directory))
    }

    @Test func versionsKeepTheirPromptAcrossARestart() throws {
        let design = store.newSession(in: project.id, seed: .init(mode: .design))
        _ = try writeDesign(for: design, in: store, html: "<html>One</html>")
        let prompt = UUID()
        let saved = try store.saveDesignRevision(
            design.id, screenshot: nil, sourceRevisions: [:], promptID: prompt).get()

        let restored = ProjectStore(preferences: testPreferences.store, storeURL: store.storeURL)

        #expect(restored.session(design.id)?.designRevisions.first { $0.id == saved.id }?.promptID
                == prompt)
    }

    @Test func approvingASavedVersionDoesNotSaveItAgain() throws {
        let design = store.newSession(in: project.id, seed: .init(mode: .design))
        _ = try writeDesign(for: design, in: store, html: "<html>One</html>")
        let saved = try store.saveDesignRevision(
            design.id, screenshot: nil, sourceRevisions: [:]).get()

        let approved = try store.approveDesignRevision(saved.id, for: design.id).get()

        let session = try #require(store.session(design.id))
        #expect(approved.id == saved.id)
        #expect(session.designRevisions.map(\.id) == [saved.id])
        #expect(session.approvedDesignRevisionID == saved.id)
    }

    @Test func approvingAMissingVersionFails() {
        let design = store.newSession(in: project.id, seed: .init(mode: .design))
        if case .success = store.approveDesignRevision(UUID(), for: design.id) {
            Issue.record("Expected an unknown version to be refused")
        }
        #expect(store.session(design.id)?.approvedDesignRevisionID == nil)
    }

    @Test func buildReceivesLaterRevisionsFromItsEditableDesign() throws {
        let original = store.newSession(in: project.id, seed: .init(mode: .design))
        _ = try writeDesign(for: original, in: store,
                            html: "<html>Version one</html>")
        let first = try store.approveDesign(
            original.id, screenshot: nil, sourceRevisions: [:]).get()
        _ = try store.beginImplementation(original.id, revisionID: first.id).get()
        let build = try #require(store.session(original.id))
        let design = try #require(store.designSession(for: build.id))
        let live = try #require(store.designArtifactURL(for: design))

        try Data("<html>Version two</html>".utf8).write(to: live, options: .atomic)
        let second = try store.approveDesign(
            design.id, screenshot: nil, sourceRevisions: [:]).get()

        #expect(store.designHasUpdated(for: build))
        #expect(try store.syncDesignReference(for: build.id).get().id == second.id)
        let updatedBuild = try #require(store.session(build.id))
        let reference = try #require(store.implementationDesignDirectory(for: updatedBuild))
        #expect(try String(contentsOf: reference.appendingPathComponent("index.html"),
                           encoding: .utf8) == "<html>Version two</html>")
        #expect(!store.designHasUpdated(for: updatedBuild))
    }

    @Test func removingABuildAlsoRemovesItsHiddenDesign() throws {
        let original = store.newSession(in: project.id, seed: .init(mode: .design))
        _ = try writeDesign(for: original, in: store, html: "<html>Design</html>")
        let revision = try store.approveDesign(
            original.id, screenshot: nil, sourceRevisions: [:]).get()
        _ = try store.beginImplementation(original.id, revisionID: revision.id).get()
        let build = try #require(store.session(original.id))
        let design = try #require(store.designSession(for: build.id))
        let buildFiles = store.designDirectory(for: build)
        let designFiles = store.designDirectory(for: design)

        try store.removeSession(build.id).get()

        #expect(store.session(build.id) == nil)
        #expect(store.session(design.id) == nil)
        #expect(!FileManager.default.fileExists(atPath: buildFiles.path))
        #expect(!FileManager.default.fileExists(atPath: designFiles.path))
    }

    @Test func designTweaksWaitForABuildUsingTheSharedCheckout() async throws {
        let executable = scratch.path("codex-fixture")
        try FixtureCLI.write("""
            input=$(cat)
            if [ ! -f "$folder/first-started" ]; then
                touch "$folder/first-started"
                wait_for "$folder/release"
            else
                touch "$folder/second-started"
            fi
            printf '%s\n' '{"type":"thread.started","thread_id":"thread-1"}'
            printf '%s\n' '{"type":"item.completed","item":{"id":"answer","item_type":"agent_message","text":"Done"}}'
            printf '%s\n' '{"type":"turn.completed","usage":{"input_tokens":10,"output_tokens":2}}'
            """, to: executable)
        let original = store.newSession(in: project.id,
                                                seed: .init(agent: .codex, mode: .design))
        _ = try writeDesign(for: original, in: store, html: "<html>Design</html>")
        let revision = try store.approveDesign(
            original.id, screenshot: nil, sourceRevisions: [:]).get()
        _ = try store.beginImplementation(original.id, revisionID: revision.id).get()
        let build = try #require(store.session(original.id))
        let design = try #require(store.designSession(for: build.id))
        let runner = SessionRunner(store: store, preferences: testPreferences.store, persistentAgentSessions: false, paths: [.codex: executable.path])
        defer { runner.stopAll() }

        runner.send("Build the screen", sessionID: build.id)
        #expect(await waitUntil {
            FileManager.default.fileExists(
                atPath: scratch.path("first-started").path)
        })
        runner.send("Make the button larger", sessionID: design.id)

        #expect(runner.queued(design.id).map(\.text) == ["Make the button larger"])
        #expect(runner.state(design.id) == .idle)

        try Data().write(to: scratch.path("release"))
        #expect(await waitUntil {
            FileManager.default.fileExists(
                atPath: scratch.path("second-started").path)
        })
        #expect(await waitUntil {
            runner.state(build.id) == .idle && runner.state(design.id) == .idle
        })
        #expect(runner.queued(design.id).isEmpty)
        #expect(store.transcript(of: design.id)
            .last(where: { $0.role == .user })?.text == "Make the button larger")
    }

    @Test func linkedCodingSessionKeepsAnImmutableReferenceAndReceivesUpdates() throws {
        let design = store.newSession(in: project.id, seed: .init(mode: .design))
        let directory = try writeDesign(for: design, in: store,
                                        html: "<html>Version one</html>")
        let first = try store.approveDesign(
            design.id, screenshot: Data("one".utf8), sourceRevisions: [:]).get()
        let coding = store.newSession(in: project.id, seed: .init(mode: .chat))

        try store.linkImplementation(
            coding.id, to: design.id, revisionID: first.id).get()
        var linked = try #require(store.session(coding.id))
        let reference = try #require(store.designReferenceDirectory(for: linked))
        #expect(try String(contentsOf: reference.appendingPathComponent("index.html"),
                           encoding: .utf8) == "<html>Version one</html>")
        #expect(!store.designHasUpdated(for: linked))

        try Data("<html>Version two</html>".utf8)
            .write(to: directory.appendingPathComponent("index.html"), options: .atomic)
        let second = try store.approveDesign(
            design.id, screenshot: Data("two".utf8), sourceRevisions: [:]).get()
        linked = try #require(store.session(coding.id))
        #expect(store.designHasUpdated(for: linked))
        #expect(try String(contentsOf: reference.appendingPathComponent("index.html"),
                           encoding: .utf8) == "<html>Version one</html>")

        let synced = try store.syncDesignReference(for: coding.id).get()
        linked = try #require(store.session(coding.id))
        #expect(synced.id == second.id)
        #expect(!store.designHasUpdated(for: linked))
        #expect(try String(contentsOf: reference.appendingPathComponent("index.html"),
                           encoding: .utf8) == "<html>Version two</html>")

        try store.removeSession(design.id).get()
        linked = try #require(store.session(coding.id))
        #expect(store.isDesignMode(linked))
        #expect(store.implementationDesignDirectory(for: linked) == reference)
        #expect(FileManager.default.fileExists(atPath: reference.path))

        let codingArtifacts = store.designDirectory(for: linked)
        try store.removeSession(coding.id).get()
        #expect(!FileManager.default.fileExists(atPath: codingArtifacts.path))
    }

    @Test func savedRevisionCanBecomeTheNextLiveDirection() throws {
        let design = store.newSession(in: project.id, seed: .init(mode: .design))
        let directory = try writeDesign(for: design, in: store,
                                        html: "<html>Keep me</html>")
        let first = try store.approveDesign(
            design.id, screenshot: nil, sourceRevisions: [:]).get()
        try Data("<html>Discard me</html>".utf8)
            .write(to: directory.appendingPathComponent("index.html"), options: .atomic)

        try store.restoreDesignRevision(first.id, for: design.id).get()

        #expect(try String(contentsOf: directory.appendingPathComponent("index.html"),
                           encoding: .utf8) == "<html>Keep me</html>")
        #expect(store.session(design.id)?.designPhase == .designing)
    }

    @Test func manifestRejectsMissingAndEscapingScreens() throws {
        let root = ScratchDirectory(prefix: "design-manifest")
        try Data("<html>Canvas</html>".utf8)
            .write(to: root.path("index.html"))
        try Data("""
            {"screens":[
              {"id":"safe","title":"Safe","path":"index.html"},
              {"id":"missing","title":"Missing","path":"missing.html"},
              {"id":"escape","title":"Escape","path":"../outside.html"}
            ]}
            """.utf8).write(to: root.path("design.json"))

        let manifest = DesignManifest.read(from: root.url)

        #expect(manifest.screens == [DesignScreen(
            id: "safe", title: "Safe", path: "index.html")])
    }

    @Test func artifactRevisionTracksSupportingFileChanges() throws {
        let root = ScratchDirectory(prefix: "design-revision")
        try Data("<html></html>".utf8).write(to: root.path("index.html"))
        let asset = root.path("hero.png")
        try Data("one".utf8).write(to: asset)
        let first = DesignArtifactRevision.read(root.url)

        try Data("longer image".utf8).write(to: asset, options: .atomic)
        let second = DesignArtifactRevision.read(root.url)

        #expect(first != second)
    }

    @Test func designMaterialsExportAtTheRootOfAZipArchive() async throws {
        let root = ScratchDirectory(prefix: "design-export")
        let materials = root.path("materials")
        let assets = materials.appendingPathComponent("assets", isDirectory: true)
        try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
        try Data("<html>Design</html>".utf8)
            .write(to: materials.appendingPathComponent("index.html"))
        try Data("image".utf8).write(to: assets.appendingPathComponent("hero.png"))

        let archive = root.path("materials.zip")
        try await DesignMaterialExporter.export(materialsAt: materials, to: archive)

        let extracted = root.path("extracted")
        try FileManager.default.createDirectory(at: extracted, withIntermediateDirectories: true)
        let output = try await CommandRunner.run(
            executable: "/usr/bin/ditto",
            arguments: ["-x", "-k", archive.path, extracted.path],
            timeout: .seconds(10))
        #expect(output.succeeded)
        #expect(try String(contentsOf: extracted.appendingPathComponent("index.html"),
                           encoding: .utf8) == "<html>Design</html>")
        #expect(try String(contentsOf: extracted.appendingPathComponent("assets/hero.png"),
                           encoding: .utf8) == "image")
        #expect(!FileManager.default.fileExists(
            atPath: extracted.appendingPathComponent("materials/index.html").path))
        #expect(!FileManager.default.fileExists(
            atPath: extracted.appendingPathComponent("__MACOSX").path))
    }

    @Test func designArchiveCannotBeWrittenIntoItsSourceThroughALink() async throws {
        let root = ScratchDirectory(prefix: "design-export-destination")
        let materials = root.path("materials")
        try FileManager.default.createDirectory(at: materials, withIntermediateDirectories: true)
        try Data("<html>Design</html>".utf8)
            .write(to: materials.appendingPathComponent("index.html"))
        let alias = root.path("alias")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: materials)

        for destination in [materials, materials.appendingPathComponent("export.zip"),
                            alias.appendingPathComponent("export.zip")] {
            await #expect(throws: DesignMaterialExporter.ExportError.destinationInsideMaterials) {
                try await DesignMaterialExporter.export(materialsAt: materials, to: destination)
            }
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: materials.path) == ["index.html"])
    }

    @Test func designMaterialArchiveNameIsPortable() {
        let name = DesignMaterialExporter.suggestedFileName(
            projectName: "Checkout/API", sessionTitle: "Landing:\nFirst pass")

        #expect(name == "Checkout API - Landing First pass - Design materials.zip")
    }

    @Test func emptyDesignMaterialDirectoryCannotBeExported() async throws {
        let root = ScratchDirectory(prefix: "empty-design")

        do {
            try await DesignMaterialExporter.export(
                materialsAt: root.url, to: root.path("materials.zip"))
            Issue.record("Expected an empty Design folder not to be exported")
        } catch let error as DesignMaterialExporter.ExportError {
            #expect(error == .noMaterials)
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }

    @Test func sessionsWithoutAModeDecodeAsChat() throws {
        let id = UUID()
        let projectID = UUID()
        let data = Data("""
            {
              "id": "\(id.uuidString)",
              "projectID": "\(projectID.uuidString)"
            }
            """.utf8)

        let session = try JSONDecoder().decode(ChatSession.self, from: data)

        #expect(session.mode == .chat)
    }

    @Test func bothAgentsReceiveDesignAsAPrivilegedInstruction() throws {
        let artifact = URL(fileURLWithPath: "/tmp/code-station design/index.html")
        let prompt = AgentInstructions.designSystemPrompt(artifactURL: artifact)

        #expect(prompt.contains("scoped change from the existing product"))
        // The build agent starts from the handoff, so a look that is not written down
        // there is the first thing a build loses.
        #expect(prompt.contains("the details that are easiest to lose in a build"))
        #expect(prompt.contains("every piece of motion"))
        #expect(prompt.contains("has to be brought up to it"))
        // Nothing else steers the look, so the aesthetic guidance travels with every
        // design turn rather than waiting on a skill the user may not have installed.
        #expect(prompt.contains("Generated design clusters around a few looks"))
        #expect(prompt.contains("image generation tool"))

        let claude = AgentLaunchConfiguration(
            agent: .claudeCode,
            settings: SessionSettings(),
            defaults: SessionSettings(),
            additionalSystemPrompt: prompt).arguments
        let claudePrompt = try #require(value(after: "--append-system-prompt", in: claude))
        #expect(claudePrompt.contains("You are working in Design mode"))
        #expect(claudePrompt.contains(artifact.path))

        let codex = AgentLaunchConfiguration(
            agent: .codex,
            settings: SessionSettings(),
            defaults: SessionSettings(),
            additionalSystemPrompt: prompt).arguments
        let instruction = try #require(codex.first {
            $0.hasPrefix("developer_instructions=")
        })
        #expect(instruction.contains("Design mode"))
        #expect(instruction.contains("\\n"))
        #expect(!instruction.contains("\n"))
    }

    @Test func theCanvasWidthReachesTheAgentWhenItIsKnown() {
        let artifact = URL(fileURLWithPath: "/tmp/code-station design/index.html")

        let measured = AgentInstructions.designSystemPrompt(artifactURL: artifact,
                                                        canvasWidth: 1067.4)
        #expect(measured.contains("1067px wide"))
        #expect(measured.contains("min-width"))

        // A guessed width would send the design off to the wrong layout just as surely as
        // no width at all, so an unmeasured canvas says nothing rather than picking a number.
        let unmeasured = AgentInstructions.designSystemPrompt(artifactURL: artifact)
        #expect(!unmeasured.contains("viewport"))
        #expect(unmeasured.contains("You are working in Design mode"))
        #expect(unmeasured.contains(artifact.path))
    }

    @Test func eachAmbitionChangesOnlyTheTasteTheAgentIsAskedFor() {
        let artifact = URL(fileURLWithPath: "/tmp/code-station design/index.html")
        let prompts = Dictionary(uniqueKeysWithValues: DesignAmbition.allCases.map {
            ($0, AgentInstructions.designSystemPrompt(artifactURL: artifact, ambition: $0))
        })

        // The canvas, files and stock looks are the same deal at every level.
        for prompt in prompts.values {
            #expect(prompt.contains(artifact.path))
            #expect(prompt.contains("handoff.md"))
            #expect(prompt.contains("Generated design clusters around a few looks"))
            #expect(prompt.contains("Words are design content"))
        }

        let restrained = prompts[.restrained] ?? ""
        #expect(restrained.contains("Add no component, colour, or visual idea"))
        #expect(restrained.contains("no entrance or reveal animations"))
        #expect(!restrained.contains("Go all out"))

        let balanced = prompts[.balanced] ?? ""
        #expect(balanced.contains("standard of finished product work"))
        #expect(balanced.contains("at most one deliberate reveal"))
        #expect(!balanced.contains("Go all out"))
        #expect(AgentInstructions.designSystemPrompt(artifactURL: artifact) == balanced)

        let allOut = prompts[.allOut] ?? ""
        #expect(allOut.contains("showcase piece"))
        #expect(allOut.contains("Go all out"))
        // Going big still means the same product, so the result can be built.
        #expect(allOut.contains("raise the polish within that language rather than replacing it"))
        #expect(!allOut.contains("keep the rest quiet"))
    }

    @Test func aSessionWithNoAmbitionFollowsTheAppDefault() throws {
        let preferences = scratchDefaults()
        #expect(Preferences.designAmbition.read(in: preferences) == .balanced)

        Preferences.designAmbition.write(.allOut, in: preferences)
        #expect(Preferences.designAmbition.read(in: preferences) == .allOut)

        let older = try JSONDecoder().decode(SessionSettings.self, from: Data(#"{"model":"opus"}"#.utf8))
        #expect(older.designAmbition == nil)
        #expect(DesignAmbition.valid("unknown") == nil)
    }

    @Test func anAmbitionChangeIsMarkedAndToldToTheAgentOnce() async throws {
        let executable = scratch.path("codex-fixture")
        try FixtureCLI.write("""
            count=$(ls "$folder" | grep -c '^input-')
            cat > "$folder/input-$((count + 1))"
            printf '%s\n' '{"type":"thread.started","thread_id":"thread-1"}'
            printf '%s\n' '{"type":"item.completed","item":{"id":"answer","item_type":"agent_message","text":"Done"}}'
            printf '%s\n' '{"type":"turn.completed","usage":{"input_tokens":10,"output_tokens":2}}'
            """, to: executable)
        let design = store.newSession(in: project.id, seed: .init(agent: .codex, mode: .design))
        let runner = SessionRunner(store: store, preferences: testPreferences.store, persistentAgentSessions: false, paths: [.codex: executable.path])
        defer { runner.stopAll() }

        func setAmbition(_ ambition: DesignAmbition) {
            var settings = store.session(design.id)?.settings ?? SessionSettings()
            settings.designAmbition = ambition
            store.setSettings(settings, for: design.id)
        }
        func run(_ prompt: String, turn: Int) async throws -> String {
            runner.send(prompt, sessionID: design.id)
            #expect(await waitUntil {
                FileManager.default.fileExists(atPath: scratch.path("input-\(turn)").path)
                    && runner.state(design.id) == .idle
            })
            return try String(contentsOf: scratch.path("input-\(turn)"), encoding: .utf8)
        }
        let change = DesignAmbition.allOut.changePrompt(from: .balanced)

        setAmbition(.balanced)
        #expect(try await !run("Draw the screen", turn: 1).contains(change))

        setAmbition(.allOut)
        #expect(try await run("Add a header", turn: 2).contains(change))

        #expect(try await !run("Tighten the spacing", turn: 3).contains(change))

        let notes = store.transcript(of: design.id).filter { $0.role != .assistant }.map(\.text)
        #expect(notes == ["Draw the screen",
                          DesignAmbition.allOut.changeNote(from: .balanced),
                          "Add a header",
                          "Tighten the spacing"])
        #expect(store.save())
        let restored = ProjectStore(preferences: testPreferences.store, storeURL: store.storeURL)
        #expect(restored.session(design.id)?.designAmbitionRan == DesignAmbition.allOut.rawValue)
    }

    @Test func implementationReceivesItsReferenceAsAPrivilegedInstruction() throws {
        let reference = URL(fileURLWithPath: "/tmp/approved design")
        let prompt = AgentInstructions.implementationSystemPrompt(referenceURL: reference)

        #expect(prompt.contains("implementing an approved Design"))
        #expect(prompt.contains(reference.path))
        #expect(prompt.contains("scoped change to the existing product"))
        #expect(prompt.contains("Anything omitted from the Design remains unchanged"))
        #expect(prompt.contains("Keep the reference files unchanged"))
        // A small change is about how much of the product is touched. Said without the
        // other half, it is read as leave to build a plainer version of the Design.
        #expect(prompt.contains("never a reason to simplify what the Design shows"))
        #expect(prompt.contains("Do not put a plainer existing part in its place"))
        #expect(prompt.contains("open the HTML of each screen the change touches in a browser"))
        // Told to compare until nothing differs, an agent never stops on detailed artwork,
        // since some small difference always remains.
        #expect(prompt.contains("one comparison pass and one round of fixes, then stop"))
        #expect(prompt.contains("an offscreen render or a test snapshot of the same view is enough"))
        #expect(prompt.contains("compare them with the Design side by side"))
        #expect(prompt.contains("Nothing in the Design is dropped quietly"))
        #expect(!prompt.contains("smallest"))
    }

    @Test func theCardOfADesignCompanionSaysWhatTheCompanionIsDoing() throws {
        let chat = store.newSession(in: project.id)
        let design = try store.startDesign(for: chat.id).get()
        let runner = SessionRunner(store: store, preferences: testPreferences.store, paths: [:])

        store.append(ChatMessage(role: .user, text: "Draw a landing page"), to: design.id)

        // The companion has no row, so the first thing asked of it names the session it
        // sits behind and the card takes its time.
        let card = try #require(store.sidebarSession(chat.id))
        #expect(card.title == "Draw a landing page")
        #expect(store.session(design.id)?.title == "Design")
        #expect(card.lastActivity == store.session(design.id)?.lastActivity)
        #expect(store.designCompanions[chat.id]?.id == design.id)
        #expect(LiveConversation.id(of: chat.id, store: store, runner: runner) == design.id)

        store.append(ChatMessage(role: .user, text: "Now build it"), to: chat.id)

        // Once the visible conversation speaks, the card is its own again.
        #expect(LiveConversation.id(of: chat.id, store: store, runner: runner) == chat.id)
        #expect(store.sidebarSession(chat.id)?.lastActivity
            == store.session(chat.id)?.lastActivity)
    }

    @Test func aSessionWithoutADesignCompanionSpeaksForItself() throws {
        let chat = store.newSession(in: project.id)
        let runner = SessionRunner(store: store, preferences: testPreferences.store, paths: [:])

        store.append(ChatMessage(role: .user, text: "Add a login page"), to: chat.id)

        #expect(store.designCompanions.isEmpty)
        #expect(LiveConversation.of(chat.id, store: store, runner: runner) == nil)
        #expect(store.sidebarSession(chat.id)?.title == "Add a login page")
    }

    @Test func customImplementationSettingsPreserveDesignAndCheckout() throws {
        let original = store.newSession(in: project.id, worktreePath: "/tmp/design-worktree",
                                        worktreeBranch: "design-branch", seed: .init(agent: .codex, mode: .design))
        let originalSettings = SessionSettings(model: "gpt-5.6-sol", effort: "high", codexSandboxMode: .workspaceWrite,
                                               mcpServersEnabled: false)
        store.setSettings(originalSettings, for: original.id)
        store.setAgentSessionID("design-thread", agent: .codex, for: original.id)
        store.append(ChatMessage(role: .user, text: "Design context"), to: original.id)
        _ = try writeDesign(for: original, in: store, html: "<html>Approved</html>")
        let revision = try store.approveDesign(original.id, screenshot: nil, sourceRevisions: [:]).get()
        let selection = DesignImplementationSettings(agent: .claudeCode,
            settings: SessionSettings(model: "opus", effort: "max", permissionMode: .manual))

        let id = try store.beginImplementation(original.id, revisionID: revision.id, settings: selection).get()
        let build = try #require(store.session(id))
        let design = try #require(store.designSession(for: id))
        #expect(build.agent == .claudeCode)
        #expect(build.settings?.model == "opus")
        #expect(build.settings?.effort == "max")
        #expect(build.settings?.permissionMode == .manual)
        #expect(build.settings?.codexSandboxMode == nil)
        #expect(build.settings?.mcpServersEnabled == false)
        #expect(build.worktreePath == original.worktreePath)
        #expect(build.worktreeBranch == original.worktreeBranch)
        #expect(!build.hasAgentConversation)
        #expect(design.agent == .codex)
        #expect(design.codexSessionID == "design-thread")
        #expect(design.settings == originalSettings)
        #expect(store.transcript(of: design.id).last?.text == "Design context")
        #expect(build.handedOffDesignRevisionID == revision.id)
        let restored = ProjectStore(preferences: testPreferences.store, storeURL: store.storeURL)
        #expect(restored.session(id)?.agent == .claudeCode)
        #expect(restored.session(id)?.settings == build.settings)
    }

    @Test func customHandoffLaunchesTheChosenProviderWithGuidanceAndReference() async throws {
        let executable = scratch.path("implementation-agent")
        try FixtureCLI.write("""
            printf '%s\n' "$@" > "$folder/implementation-arguments"
            cat > "$folder/implementation-input"
            printf '%s\n' '{"type":"thread.started","thread_id":"build-thread"}'
            printf '%s\n' '{"type":"item.completed","item":{"id":"answer","item_type":"agent_message","text":"Done"}}'
            printf '%s\n' '{"type":"turn.completed","usage":{"input_tokens":10,"output_tokens":2}}'
            """, to: executable)
        let design = store.newSession(in: project.id, seed: .init(agent: .claudeCode, mode: .design))
        store.setAgentSessionID("design-context", agent: .claudeCode, for: design.id)
        _ = try writeDesign(for: design, in: store, html: "<html>Approved</html>")
        let revision = try store.approveDesign(design.id, screenshot: nil, sourceRevisions: [:]).get()
        let runner = SessionRunner(store: store, preferences: testPreferences.store, persistentAgentSessions: false,
                                   paths: [.codex: executable.path])
        defer { runner.stopAll() }
        let settings = DesignImplementationSettings(agent: .codex,
            settings: SessionSettings(model: "gpt-5.6-terra", effort: "high", codexSandboxMode: .approveForMe))
        try DesignHandoffLifecycle.startImplementation(design.id, revision: revision,
            additionalContext: "Keep the current navigation.", settings: settings, store: store, runner: runner).get()
        #expect(await waitUntil {
            FileManager.default.fileExists(atPath: scratch.path("implementation-input").path)
                && runner.state(design.id) == .idle
        })
        let arguments = try String(contentsOf: scratch.path("implementation-arguments"), encoding: .utf8)
        let input = try String(contentsOf: scratch.path("implementation-input"), encoding: .utf8)
        #expect(arguments.contains("gpt-5.6-terra"))
        #expect(arguments.contains("model_reasoning_effort=\"high\""))
        #expect(arguments.contains("--approve-for-me"))
        #expect(!arguments.contains("design-context"))
        #expect(input.contains("Keep the current navigation."))
        #expect(input.contains("handoff.md"))
        #expect(input.contains("index.html"))
        #expect(store.session(design.id)?.agent == .codex)
        #expect(store.designSession(for: design.id)?.claudeSessionID == "design-context")
    }

    @Test func attachedConversationRejectsAnotherProviderWithoutChangingItsReference() throws {
        let chat = store.newSession(in: project.id, seed: .init(agent: .codex))
        store.setAgentSessionID("coding-context", agent: .codex, for: chat.id)
        let design = try store.startDesign(for: chat.id).get()
        _ = try writeDesign(for: design, in: store, html: "<html>Design</html>")
        let revision = try store.approveDesign(design.id, screenshot: nil, sourceRevisions: [:]).get()
        let selection = DesignImplementationSettings(agent: .copilot,
            settings: SessionSettings(model: "auto", copilotAccessMode: .workspace))
        if case .success = store.beginImplementation(design.id, revisionID: revision.id, settings: selection) {
            Issue.record("An existing conversation must keep its provider")
        }
        #expect(store.session(chat.id)?.agent == .codex)
        #expect(store.session(chat.id)?.codexSessionID == "coding-context")
        #expect(store.session(chat.id)?.sourceDesignSessionID == nil)
        #expect(store.session(chat.id)?.settings == chat.settings)
    }

    @Test func attachedConversationAcceptsSettingsForItsOwnProvider() throws {
        let chat = store.newSession(in: project.id, seed: .init(agent: .codex))
        store.setAgentSessionID("coding-context", agent: .codex, for: chat.id)
        let design = try store.startDesign(for: chat.id).get()
        _ = try writeDesign(for: design, in: store, html: "<html>Design</html>")
        let revision = try store.approveDesign(design.id, screenshot: nil, sourceRevisions: [:]).get()
        let selection = DesignImplementationSettings(agent: .codex,
            settings: SessionSettings(model: "gpt-5.6-terra", effort: "low", codexSandboxMode: .approveForMe))
        let id = try store.beginImplementation(design.id, revisionID: revision.id, settings: selection).get()
        #expect(id == chat.id)
        #expect(store.session(id)?.settings?.codexSandboxMode == .approveForMe)
        #expect(store.session(id)?.settings?.model == "gpt-5.6-terra")
        #expect(store.session(id)?.codexSessionID == "coding-context")
        #expect(store.session(design.id)?.settings == design.settings)
    }

    @Test func failedCustomHandoffRestoresTheDesignAndItsSettings() throws {
        let design = store.newSession(in: project.id, seed: .init(agent: .codex, mode: .design))
        store.setAgentSessionID("design-context", agent: .codex, for: design.id)
        let directory = try writeDesign(for: design, in: store, html: "<html>Keep this design</html>")
        let revision = try store.approveDesign(design.id, screenshot: nil, sourceRevisions: [:]).get()
        #expect(store.save())
        let files = PersistentFileClient(readIfPresent: { try PersistentFile.readIfPresent($0) },
                                        write: { _, _ in throw CocoaError(.fileWriteNoPermission) },
                                        removeIfPresent: { try PersistentFile.removeIfPresent($0) })
        let failing = ProjectStore(preferences: testPreferences.store, storeURL: store.storeURL, files: files)
        let original = try #require(failing.session(design.id))
        let selection = DesignImplementationSettings(agent: .claudeCode,
            settings: SessionSettings(model: "opus", permissionMode: .manual))
        if case .success = failing.beginImplementation(design.id, revisionID: revision.id, settings: selection) {
            Issue.record("The handoff must fail when it cannot save")
        }
        #expect(failing.session(design.id)?.agent == .codex)
        #expect(failing.session(design.id)?.settings == original.settings)
        #expect(failing.session(design.id)?.codexSessionID == "design-context")
        #expect(failing.session(design.id)?.ownsDesign == true)
        #expect(failing.sessions.count == 1)
        #expect(try String(contentsOf: directory.appendingPathComponent("index.html"), encoding: .utf8)
            == "<html>Keep this design</html>")
    }

    private func writeDesign(for session: ChatSession, in store: ProjectStore,
                             html: String) throws -> URL {
        let artifact = try #require(store.designArtifactURL(for: session))
        let directory = artifact.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(html.utf8).write(to: artifact)
        return directory
    }

    private func value(after flag: String, in arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else {
            return nil
        }
        return arguments[index + 1]
    }
}
