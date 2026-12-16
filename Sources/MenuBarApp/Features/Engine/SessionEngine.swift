import Foundation
import Observation

// The commands that drive sessions, and the feed that shows them, in one place for every
// client. The phone always comes through here, and so does the Mac's own chat when the
// experimental engine path is on.
// A command that comes from another device can be late: the session may have gone, or
// the question it answers may already be settled. The engine checks for that and says
// so in words, rather than letting the command land somewhere it no longer fits.
//
// It only acts through the runner and the store, so a session behaves the same whichever
// way a command reached it.
@MainActor
@Observable
final class SessionEngine {
    struct Failure: Error, Equatable {
        let message: String
    }

    private let store: ProjectStore
    private let runner: SessionRunner
    private let defaultAgentAvatarName: () -> String?
    let feed: SessionFeed

    init(store: ProjectStore, runner: SessionRunner, gitStats: GitStatsCache,
         feedInterval: Duration = .milliseconds(150),
         defaultAgentAvatarName: @escaping () -> String? = { Preferences.defaultAgentAvatarName.read() }) {
        self.store = store
        self.runner = runner
        self.defaultAgentAvatarName = defaultAgentAvatarName
        feed = SessionFeed(store: store, runner: runner, gitStats: gitStats, interval: feedInterval)
    }

    @discardableResult
    func send(_ prompt: String, attachments: [Attachment] = [],
              customInstructions: String? = nil, dictated: Bool = false,
              delivery: SessionRunner.PromptDelivery? = nil,
              to sessionID: UUID) -> Result<Void, Failure> {
        if case .failure(let failure) = liveSession(sessionID) { return .failure(failure) }
        guard !prompt.isBlank || !attachments.isEmpty else {
            return refuse("Write a prompt first.", in: sessionID)
        }
        runner.send(prompt, attachments: attachments, customInstructions: customInstructions,
                    dictated: dictated, delivery: delivery, sessionID: sessionID)
        return .success(())
    }

    @discardableResult
    func stop(_ sessionID: UUID) -> Result<Void, Failure> {
        if case .failure(let failure) = liveSession(sessionID) { return .failure(failure) }
        runner.stop(sessionID)
        return .success(())
    }

    // A refusal often comes with the reason typed beside it. That goes on as the next
    // prompt, so the agent hears why it was turned down and not only that it was.
    @discardableResult
    func answer(_ requestID: String, with answer: PermissionAnswer, reason: String? = nil,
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
    func createSession(in projectID: UUID, worktree: Bool,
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
                agentAvatarName: avatar, store: store)
                .mapError { Failure(message: $0.message) }
        } else {
            created = store.insertSession(
                in: project.id, seed: .init(agent: agent, model: model, agentAvatarName: avatar))
                .mapError { Failure(message: $0.message) }
        }
        if case .success(let session) = created, !prompt.isBlank {
            runner.send(prompt, sessionID: session.id)
        }
        return created
    }

    // MARK: - What a session has changed

    // The files that differ from the last commit in the folder the agent works in, the
    // same list the Changes tab opens on.
    func changes(of sessionID: UUID) async -> Result<RemoteChanges, Failure> {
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
    func diff(of path: String, in sessionID: UUID) async -> Result<RemoteDiff, Failure> {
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
                note: diff.images != nil ? "This is a picture. Open it on the other Mac to see it." : diff.note))
        }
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
    static func fits(_ answer: PermissionAnswer, _ request: PermissionRequest) -> Bool {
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
