import Foundation

// What a client sees of a session while it watches one: the whole conversation once, then
// only what moved. Each watcher keeps digests of what it was last sent rather than a copy
// of the transcript, so a watcher costs the same however long the session grows.
@MainActor
package final class SessionFeed {
    package struct Watch: Hashable, Sendable {
        fileprivate let id = UUID()
    }

    package struct Snapshot {
        package let header: RemoteHeader
        package let messages: [RemoteMessage]
        package let queued: [RemoteQueuedPrompt]
        package let permission: RemotePermission?

        package init(header: RemoteHeader, messages: [RemoteMessage], queued: [RemoteQueuedPrompt], permission: RemotePermission?) {
            self.header = header
            self.messages = messages
            self.queued = queued
            self.permission = permission
        }
    }

    package enum Event {
        case snapshot(Snapshot)
        case update(RemoteUpdate)
        // The conversation was deleted. The watch is over by the time this arrives.
        case ended
    }

    // Everything that can change what a watcher sees. Comparing it first means an idle
    // session never costs a walk of its transcript just to learn that nothing moved.
    private struct Marker: Equatable {
        package let transcript: Int
        package let session: String
        package let project: String
        package let agent: String
        package let branch: String
        package let state: String
        package let failure: String
        package let added: Int
        package let removed: Int
        package let context: Double
        package let question: String?
        package let queued: [UUID]
    }

    private struct State {
        package let header: RemoteHeader
        package let order: [String]
        package let messages: [RemoteMessage]
        package let digests: [String: RemoteMessageDigest]
        package let queued: [RemoteQueuedPrompt]
        package let permission: RemotePermission?
    }

    // What one watcher was last sent.
    private struct Sent {
        package var marker: Marker
        package var header: RemoteHeader
        package var order: [String]
        package var messages: [String: RemoteMessageDigest]
        package var queued: [RemoteQueuedPrompt]
        package var permissionID: String?
    }

    private struct Watcher {
        package let sessionID: UUID
        package let deliver: (Event) -> Void
        package var sent: Sent?
    }

    // The branch and the lines the working tree has gained and lost.
    private struct WorkingTree {
        package let branch: String?
        package let added: Int
        package let removed: Int
    }

    private let store: ProjectStore
    private let runner: SessionRunner
    private let gitStats: GitStatsCache
    private let interval: Duration
    private var watchers: [Watch: Watcher] = [:]
    private var ticking: Task<Void, Never>?

    package init(store: ProjectStore, runner: SessionRunner, gitStats: GitStatsCache,
         interval: Duration = .milliseconds(150)) {
        self.store = store
        self.runner = runner
        self.gitStats = gitStats
        self.interval = interval
    }

    // The snapshot is delivered before this returns, so it always arrives ahead of any
    // update. Nil when there is no such conversation.
    package func watch(_ sessionID: UUID, deliver: @escaping (Event) -> Void) -> Watch? {
        guard store.session(sessionID) != nil else { return nil }
        // A watched transcript stays in memory. The store keeps one hold per reason, not a
        // count, so the first watcher takes it and the last one gives it back.
        if !isWatched(sessionID) { store.hold(sessionID, for: .remote) }
        let watch = Watch()
        watchers[watch] = Watcher(sessionID: sessionID, deliver: deliver)
        sendSnapshot(watch)
        startTicking()
        return watch
    }

    package func stopWatching(_ watch: Watch) {
        guard let watcher = watchers.removeValue(forKey: watch) else { return }
        if !isWatched(watcher.sessionID) { store.release(watcher.sessionID, for: .remote) }
        if watchers.isEmpty {
            ticking?.cancel()
            ticking = nil
        }
    }

    // For a client that lost track of what it has, such as one coming back to the page.
    package func resync(_ watch: Watch) {
        sendSnapshot(watch)
    }

    // Sends every watcher whatever moved since it was last sent anything. Runs on a timer
    // while anything is watched.
    package func refresh() {
        for watch in Array(watchers.keys) {
            // A delivery can stop any watch, this one included, so each is looked up again.
            guard let watcher = watchers[watch] else { continue }
            guard store.session(watcher.sessionID) != nil else {
                stopWatching(watch)
                watcher.deliver(.ended)
                continue
            }
            guard watcher.sent?.marker != marker(for: watcher.sessionID) else { continue }
            sendUpdate(watch)
        }
    }

    private func isWatched(_ sessionID: UUID) -> Bool {
        watchers.values.contains { $0.sessionID == sessionID }
    }

    private func startTicking() {
        guard ticking == nil else { return }
        let interval = interval
        ticking = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: interval)
                } catch {
                    return
                }
                self?.refresh()
            }
        }
    }

    private func sendSnapshot(_ watch: Watch) {
        guard let watcher = watchers[watch], let state = state(of: watcher.sessionID) else { return }
        remember(state, for: watch)
        watcher.deliver(.snapshot(Snapshot(header: state.header, messages: state.messages,
                                           queued: state.queued, permission: state.permission)))
    }

    private func sendUpdate(_ watch: Watch) {
        guard let watcher = watchers[watch] else { return }
        guard let sent = watcher.sent else {
            sendSnapshot(watch)
            return
        }
        guard let state = state(of: watcher.sessionID) else { return }

        var changed: [RemoteChange] = []
        for message in state.messages {
            guard let current = state.digests[message.id] else { continue }
            guard let previous = sent.messages[message.id] else {
                changed.append(.full(message))
                continue
            }
            guard previous != current else { continue }
            changed.append(RemoteTranscriptDiff.change(from: previous, to: current, message: message))
        }

        let update = RemoteUpdate(
            header: sent.header == state.header ? nil : state.header,
            order: sent.order == state.order ? nil : state.order,
            changed: changed.isEmpty ? nil : changed,
            queued: sent.queued == state.queued ? nil : state.queued,
            permission: sent.permissionID == state.permission?.id ? nil : state.permission,
            permissionCleared: sent.permissionID != nil && state.permission == nil ? true : nil)

        // A revision can move for something no watcher sees, such as a saved token count.
        // Keeping the new marker stops that from being looked at again.
        guard !update.isEmpty else {
            watchers[watch]?.sent?.marker = marker(for: watcher.sessionID)
            return
        }
        remember(state, for: watch)
        watcher.deliver(.update(update))
    }

    private func remember(_ state: State, for watch: Watch) {
        guard let sessionID = watchers[watch]?.sessionID else { return }
        watchers[watch]?.sent = Sent(marker: marker(for: sessionID), header: state.header,
                                     order: state.order, messages: state.digests,
                                     queued: state.queued, permissionID: state.permission?.id)
    }

    private func marker(for sessionID: UUID) -> Marker {
        let session = store.session(sessionID)
        let tree = session.map(workingTree) ?? WorkingTree(branch: nil, added: 0, removed: 0)
        return Marker(transcript: store.transcriptRevision(sessionID),
                      session: session?.title ?? "",
                      project: session.flatMap { store.project($0.projectID)?.name } ?? "",
                      agent: session?.agent.title ?? "",
                      branch: tree.branch ?? "",
                      state: tone(sessionID).word,
                      failure: Self.failure(runner.state(sessionID)) ?? "",
                      added: tree.added,
                      removed: tree.removed,
                      context: session.flatMap { $0.usage?.contextFraction(for: $0.agent) } ?? -1,
                      question: runner.question(sessionID)?.id,
                      queued: runner.queued(sessionID).map(\.id))
    }

    // Mirrors the desktop strip: git's own count of the tree once it has answered, and the
    // transcript's running total until then, so a client shows a number from the first
    // frame rather than growing one a few seconds in.
    private func workingTree(_ session: ChatSession) -> WorkingTree {
        let snapshots = store.workingDirectories(for: session).compactMap { gitStats.snapshot(at: $0) }
        let branch = snapshots.first?.branch
            ?? session.worktreeBranch
            ?? session.sessionProjects?.compactMap(\.worktreeBranch).first
        guard !snapshots.isEmpty else {
            return WorkingTree(branch: branch, added: session.summary.added,
                               removed: session.summary.removed)
        }
        return WorkingTree(branch: branch,
                           added: snapshots.reduce(0) { $0 + $1.totalAdded },
                           removed: snapshots.reduce(0) { $0 + $1.totalRemoved })
    }

    private func tone(_ sessionID: UUID) -> SessionTone {
        let state = runner.state(sessionID)
        return SessionTone(busy: state.isBusy, needsInput: runner.question(sessionID) != nil,
                           finished: store.isUnread(sessionID), waiting: state == .waiting,
                           waitIsStale: runner.waitIsStale(sessionID))
    }

    private func state(of sessionID: UUID) -> State? {
        guard let session = store.session(sessionID),
              let project = store.project(session.projectID) else { return nil }
        let allMessages = store.transcript(of: sessionID)
        let projectPath = store.workingDirectories(for: session).first ?? project.path
        let visibleMessages = allMessages.suffix(200)
            .map { RemoteMessage($0, projectPath: projectPath) }
        let queued = runner.queued(sessionID)
        let runState = runner.state(sessionID)
        let tone = tone(sessionID)
        let tree = workingTree(session)
        return State(
            header: RemoteHeader(
                title: session.title,
                project: project.name,
                agent: session.agent.title,
                branch: tree.branch,
                state: tone.word,
                // The client counts the elapsed time itself, so a running session does not
                // need a fresh header every minute just to age its own label.
                since: tone == .running
                    ? (allMessages.last { $0.role == .user }?.date ?? session.lastActivity)
                    : session.lastActivity,
                failure: Self.failure(runState),
                isBusy: runState.isBusy,
                added: tree.added,
                removed: tree.removed,
                context: session.usage?.contextFraction(for: session.agent),
                queuedPrompts: queued.count,
                hasEarlierMessages: allMessages.count > visibleMessages.count),
            order: visibleMessages.map(\.id),
            messages: visibleMessages,
            digests: Dictionary(visibleMessages.map { ($0.id, RemoteTranscriptDiff.digest(of: $0)) },
                                uniquingKeysWith: { first, _ in first }),
            queued: queued.map(RemoteQueuedPrompt.init),
            permission: runner.question(sessionID).map {
                RemotePermission($0, runsIn: [project.name, tree.branch].compactMap { $0 }.joined(separator: " / "))
            })
    }

    // The state word is the tone the desktop shows, which has no room for why a turn
    // stopped. A failure travels beside it so a client can still say what went wrong.
    private static func failure(_ state: SessionState) -> String? {
        if case .failed(let message) = state { return message }
        return nil
    }
}
