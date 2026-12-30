import Foundation
import Observation

// The commands that drive sessions, and the feed that shows them, in one place for every
// client. The phone, another machine and the Mac's own chat all come through here.
// A command that comes from another device can be late: the session may have gone, or
// the question it answers may already be settled. The engine checks for that and says
// so in words, rather than letting the command land somewhere it no longer fits.
//
// It only acts through the runner and the store, so a session behaves the same whichever
// way a command reached it.
@MainActor
@Observable
package final class SessionEngine {
    package struct Failure: Error, Equatable {
        package let message: String
    }

    private let store: ProjectStore
    private let runner: SessionRunner
    private let defaultAgentAvatarName: () -> String?
    @ObservationIgnored private var handingOver: Set<UUID> = []
    package let feed: SessionFeed

    package init(store: ProjectStore, runner: SessionRunner, gitStats: GitStatsCache,
         feedInterval: Duration = .milliseconds(150),
         defaultAgentAvatarName: @escaping () -> String? = { Preferences.defaultAgentAvatarName.read() }) {
        self.store = store
        self.runner = runner
        self.defaultAgentAvatarName = defaultAgentAvatarName
        feed = SessionFeed(store: store, runner: runner, gitStats: gitStats, interval: feedInterval)
    }

    @discardableResult
    package func send(_ prompt: String, attachments: [Attachment] = [],
              customInstructions: String? = nil, dictated: Bool = false,
              delivery: SessionRunner.PromptDelivery? = nil,
              to sessionID: UUID) -> Result<Void, Failure> {
        if case .failure(let failure) = liveSession(sessionID) { return .failure(failure) }
        // Instructions alone are a prompt too, which a recalled prompt can leave behind.
        guard !prompt.isBlank || !attachments.isEmpty || customInstructions?.isBlank == false else {
            return refuse("Write a prompt first.", in: sessionID)
        }
        runner.send(prompt, attachments: attachments, customInstructions: customInstructions,
                    dictated: dictated, delivery: delivery, sessionID: sessionID)
        return .success(())
    }

    @discardableResult
    package func stop(_ sessionID: UUID, from source: StopSource = .stopButton) -> Result<Void, Failure> {
        if case .failure(let failure) = liveSession(sessionID) { return .failure(failure) }
        runner.stop(sessionID, from: source)
        return .success(())
    }

    // A refusal often comes with the reason typed beside it. That goes on as the next
    // prompt, so the agent hears why it was turned down and not only that it was.
    @discardableResult
    package func answer(_ requestID: String, with answer: PermissionAnswer, reason: String? = nil,
                in sessionID: UUID) -> Result<Void, Failure> {
        if case .failure(let failure) = liveSession(sessionID) { return .failure(failure) }
        guard let request = runner.question(sessionID), request.id == requestID else {
            return refuse("That question is no longer waiting for an answer.", in: sessionID)
        }
        guard Self.fits(answer, request) else {
            return refuse("That answer is not valid for this question.", in: sessionID)
        }
        runner.answer(request, with: answer, sessionID: sessionID)
        if answer == .deny, let reason, !reason.isBlank {
            runner.send(reason, sessionID: sessionID)
        }
        return .success(())
    }

    // Starts on the app's own defaults, since a client may have no room to offer the
    // choices the Mac's new-session sheet does. Making a worktree can take a while.
    package func createSession(in projectID: UUID, worktree: Bool, mode: SessionMode = .chat,
                       prompt: String = "") async -> Result<ChatSession, Failure> {
        guard let project = store.project(projectID) else {
            return .failure(Failure(message: "That project is no longer available."))
        }
        guard !store.isMissing(project) else {
            return .failure(Failure(message: "\(project.name) is missing from disk."))
        }
        let agent = runner.catalog.agent
        let model = runner.catalog.defaults(for: agent).model
        let avatar = defaultAgentAvatarName()

        let created: Result<ChatSession, Failure>
        if worktree && project.isGitRepository {
            created = await SessionLifecycle.createWorktreeSession(
                in: project, id: UUID(), base: nil, agent: agent, model: model,
                agentAvatarName: avatar, mode: mode, store: store)
                .mapError { Failure(message: $0.message) }
        } else {
            created = store.insertSession(
                in: project.id, seed: .init(agent: agent, model: model, agentAvatarName: avatar, mode: mode))
                .mapError { Failure(message: $0.message) }
        }
        if case .success(let session) = created, !prompt.isBlank {
            runner.send(prompt, sessionID: session.id)
        }
        return created
    }

    // A client offers one worktree choice for the whole workspace, so it applies to every
    // Git member. The lead goes first, since the first member is the one the agent works in.
    package func createSession(inWorkspace workspaceID: UUID, worktree: Bool, mode: SessionMode = .chat,
                       prompt: String = "") async -> Result<ChatSession, Failure> {
        guard let workspace = store.workspace(workspaceID) else {
            return .failure(Failure(message: "That workspace is no longer available."))
        }
        let members = workspace.projectIDs.compactMap(store.project)
        if let missing = members.first(where: store.isMissing) {
            return .failure(Failure(message: "\(missing.name) is missing from disk."))
        }
        let ordered = members.filter { $0.id == workspace.leadProjectID }
            + members.filter { $0.id != workspace.leadProjectID }
        let agent = runner.catalog.agent
        let choice = WorkspaceSessionChoice(
            sessionID: UUID(),
            projects: ordered.map {
                WorkspaceProjectChoice(projectID: $0.id, useWorktree: worktree && $0.isGitRepository)
            },
            agent: agent,
            model: runner.catalog.defaults(for: agent).model,
            agentAvatarName: defaultAgentAvatarName(),
            mode: mode)

        let created = await SessionLifecycle.createWorkspaceSession(choice, in: workspace, store: store)
            .mapError { Failure(message: $0.message) }
        if case .success(let session) = created, !prompt.isBlank {
            runner.send(prompt, sessionID: session.id)
        }
        return created
    }

    // MARK: - Building a Design

    // A chat can have a Design started beside it, the way the Mac's Design tab does. A
    // session that is a Design, has one, or builds one already has its place.
    package func canStartDesign(for sessionID: UUID) -> Bool {
        guard let session = store.session(sessionID) else { return false }
        return !session.ownsDesign && !session.isDesignSession && session.sourceDesignSessionID == nil
            && store.designSession(for: sessionID) == nil
    }

    package func startDesign(for sessionID: UUID) -> Result<Void, Failure> {
        if case .failure(let failure) = liveSession(sessionID) { return .failure(failure) }
        guard canStartDesign(for: sessionID) else {
            return refuse("This session already has a Design.", in: sessionID)
        }
        switch store.startDesign(for: sessionID) {
        case .success: return .success(())
        case .failure(let failure): return refuse(failure.message, in: sessionID)
        }
    }

    // The build step a client may offer for the Design behind a session. A client holds it
    // back while `designActivity` says the Design agent is still at work.
    package func designBuildState(for sessionID: UUID) -> DesignBuildState? {
        store.session(sessionID).flatMap(store.designBuildState)
    }

    package func designActivity(for sessionID: UUID) -> DesignActivity? {
        guard let session = store.session(sessionID),
              let owner = store.designOwner(for: session) else { return nil }
        if runner.question(owner.id) != nil { return .needsYou }
        return runner.state(owner.id).isBusy ? .working : nil
    }

    // Does what the Implement button in the Mac's Design view does, on the app's defaults,
    // since a client may have no room for the choices that dialog offers. There is no
    // canvas here to take a picture of, so a version saved this way has no preview image.
    package func implementDesign(for sessionID: UUID, notes: String? = nil) async -> Result<Void, Failure> {
        if case .failure(let failure) = liveSession(sessionID) { return .failure(failure) }
        guard (notes?.count ?? 0) <= 100_000 else { return refuse("Those notes are too long.", in: sessionID) }
        guard let session = store.session(sessionID), let owner = store.designOwner(for: session),
              let state = store.designBuildState(for: session) else {
            return refuse("There is no Design to implement yet.", in: sessionID)
        }
        guard state != .current else {
            return refuse("The build already has the latest Design.", in: sessionID)
        }
        guard !runner.state(owner.id).isBusy else {
            return refuse("Wait for the Design to finish first.", in: sessionID)
        }
        // A second tap while the first is still saving would hand over the Design twice.
        guard handingOver.insert(owner.id).inserted else {
            return refuse("The Design is already being handed over.", in: sessionID)
        }
        defer { handingOver.remove(owner.id) }

        let revision: DesignRevision
        let directory = store.designDirectory(for: owner)
        if let saved = owner.designRevisions
            .sorted(by: { $0.number > $1.number })
            .first(where: { DesignArtifacts.matchesLive($0, designDirectory: directory) }) {
            switch store.approveDesignRevision(saved.id, for: owner.id) {
            case .success(let approved): revision = approved
            case .failure(let failure): return refuse(failure.message, in: sessionID)
            }
        } else {
            let sources = await DesignHandoffLifecycle.sourceRevisions(for: owner, store: store)
            let promptID = store.messages(of: owner.id).last(where: { $0.role == .user })?.id
            switch store.approveDesign(owner.id, screenshot: nil, sourceRevisions: sources, promptID: promptID) {
            case .success(let approved): revision = approved
            case .failure(let failure): return refuse(failure.message, in: sessionID)
            }
        }

        if let implementation = store.implementationSessions(for: owner.id).last {
            switch DesignHandoffLifecycle.sendLatestDesign(to: implementation.id, store: store, runner: runner) {
            case .success:
                store.append(ChatMessage(role: .system, text: "Sent the design to Build."), to: owner.id)
                return .success(())
            case .failure(let failure):
                return refuse(failure.message, in: sessionID)
            }
        }
        switch DesignHandoffLifecycle.startImplementation(
            owner.id, revision: revision, additionalContext: notes, store: store, runner: runner) {
        case .success: return .success(())
        case .failure(let failure): return refuse(failure.message, in: sessionID)
        }
    }

    // MARK: - What a session has changed

    // The files that differ from the last commit in the folder the agent works in, the
    // same list the Changes tab opens on.
    package func changes(of sessionID: UUID) async -> Result<RemoteChanges, Failure> {
        switch await snapshot(of: sessionID) {
        case .failure(let failure):
            return .failure(failure)
        case .success(let snapshot):
            let note: String? = switch snapshot.state {
            case .ready: nil
            case .notARepo: "This session's folder is not a git repository."
            case .missingFolder: "This session's folder is no longer there."
            case .gitMissing: Git.notFoundMessage
            case .failed(let message): message
            }
            return .success(RemoteChanges(sessionID: sessionID.uuidString,
                                          branch: snapshot.branch.isEmpty ? nil : snapshot.branch,
                                          files: note == nil ? snapshot.files.map(RemoteChangedFile.init) : [],
                                          note: note))
        }
    }

    // One file's diff. Only a file the list holds can be read, so a client cannot use this
    // to read anything else in the folder.
    package func diff(of path: String, in sessionID: UUID) async -> Result<RemoteDiff, Failure> {
        switch await snapshot(of: sessionID) {
        case .failure(let failure):
            return .failure(failure)
        case .success(let snapshot):
            guard let change = snapshot.files.first(where: { $0.path == path }) else {
                return refuse("That file has no changes any more.", in: sessionID)
            }
            let diff = await GitInspector.diff(for: change, root: snapshot.root)
            return .success(RemoteDiff(
                sessionID: sessionID.uuidString, path: path,
                lines: diff.lines.map(RemoteDiffLine.init),
                truncated: diff.truncated,
                note: diff.images != nil ? "This is a picture. Open it on the machine that runs the session to see it." : diff.note))
        }
    }

    // MARK: - The session's folder

    package func folder(at path: String, in sessionID: UUID) async -> Result<RemoteFolder, Failure> {
        switch place(path, in: sessionID) {
        case .failure(let failure):
            return .failure(failure)
        case .success(let url):
            let listing = await FileTree.listing(of: url, includeHidden: true)
            return .success(RemoteFolder(sessionID: sessionID.uuidString, path: path,
                                         entries: listing.nodes.map(RemoteFileEntry.init),
                                         note: listing.error))
        }
    }

    package func file(at path: String, in sessionID: UUID) async -> Result<RemoteFile, Failure> {
        guard !path.isEmpty else { return refuse("Say which file to read.", in: sessionID) }
        switch place(path, in: sessionID) {
        case .failure(let failure):
            return .failure(failure)
        case .success(let url):
            let session = sessionID.uuidString
            let file: RemoteFile = switch await FileTree.preview(of: url) {
            case .text(let text):
                RemoteFile(sessionID: session, path: path, size: Int64(text.utf8.count),
                           text: text, image: nil, note: nil)
            case .image(let data):
                RemoteFile(sessionID: session, path: path, size: Int64(data.count),
                           text: nil, image: data.base64EncodedString(), note: nil)
            case .binary(let size):
                RemoteFile(sessionID: session, path: path, size: size, text: nil, image: nil,
                           note: "This file is not text, so it is not shown.")
            case .tooLarge(let size):
                RemoteFile(sessionID: session, path: path, size: size, text: nil, image: nil,
                           note: "This file is too large to show.")
            case .empty:
                RemoteFile(sessionID: session, path: path, size: 0, text: nil, image: nil,
                           note: "This file is empty.")
            case .unreadable(let message):
                RemoteFile(sessionID: session, path: path, size: 0, text: nil, image: nil, note: message)
            }
            return .success(file)
        }
    }

    // A client's shell opens where the agent works.
    package func shellFolder(for sessionID: UUID) -> Result<String, Failure> {
        if case .failure(let failure) = liveSession(sessionID) { return .failure(failure) }
        guard let session = store.session(sessionID), let root = store.workingDirectory(for: session) else {
            return refuse("This session has no folder to open a shell in.", in: sessionID)
        }
        return .success(root)
    }

    // A client names a place by its path inside the session's folder. Anything that leads
    // out of it, by ".." or through a link, is turned away, and so is git's own folder,
    // which can hold credentials. A client can read what the agent works on and nothing else.
    private func place(_ path: String, in sessionID: UUID) -> Result<URL, Failure> {
        if case .failure(let failure) = liveSession(sessionID) { return .failure(failure) }
        guard let session = store.session(sessionID), let root = store.workingDirectory(for: session) else {
            return refuse("This session has no folder to read.", in: sessionID)
        }
        let parts = path.split(separator: "/")
        guard !path.hasPrefix("/"), !parts.contains(".."), !parts.contains(".git") else {
            return refuse("That path is outside the session's folder.", in: sessionID)
        }
        let rootURL = URL(fileURLWithPath: root)
        let url = path.isEmpty ? rootURL : rootURL.appendingPathComponent(path)
        let resolvedRoot = rootURL.resolvingSymlinksInPath().standardizedFileURL.path
        guard url.resolvingSymlinksInPath().standardizedFileURL.path.isInside(resolvedRoot) else {
            return refuse("That link leads outside the session's folder.", in: sessionID)
        }
        return .success(url)
    }

    private func snapshot(of sessionID: UUID) async -> Result<GitSnapshot, Failure> {
        if case .failure(let failure) = liveSession(sessionID) { return .failure(failure) }
        guard let session = store.session(sessionID), let root = store.workingDirectory(for: session) else {
            return refuse("This session has no folder to read.", in: sessionID)
        }
        var snapshot = await GitInspector.snapshot(at: root, lane: .interactive, comparingToLastCommit: true)
        if snapshot.root.isEmpty { snapshot.root = root }
        return .success(snapshot)
    }

    private func liveSession(_ sessionID: UUID) -> Result<Void, Failure> {
        guard store.session(sessionID) != nil, !runner.isBeingRemoved(sessionID) else {
            return refuse("This session is no longer available.", in: sessionID)
        }
        return .success(())
    }

    // Every refusal goes in the session log, so a command turned away on its way in
    // leaves a trace even when the client shows nothing.
    private func refuse<Value>(_ message: String, in sessionID: UUID) -> Result<Value, Failure> {
        SessionLog.note("engine refused: \(message)", session: sessionID)
        return .failure(Failure(message: message))
    }

    // An answer has to be the kind the request asked for. A question needs every part
    // answered, and "always" is only there when the agent offered it. Saying no fits
    // anything, since skipping a question is said the same way.
    package static func fits(_ answer: PermissionAnswer, _ request: PermissionRequest) -> Bool {
        switch answer {
        case .answers(let given):
            request.isQuestion && request.questions.allSatisfy { given[$0.text]?.isBlank == false }
        case .allowAlways:
            !request.isQuestion && request.alwaysTitle != nil
        case .deny:
            true
        case .allowOnce, .allowAddingDirectory, .revise:
            !request.isQuestion
        }
    }
}
