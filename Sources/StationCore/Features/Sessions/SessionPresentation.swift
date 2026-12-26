import Foundation

// Work a running session is doing that is not the agent's own turn, named in place of
// RUNNING so the row says what is actually happening.
package enum SessionCompletionActivity: Equatable {
    case title, recap, finishing, secondOpinion, swarm

    package var label: String {
        switch self {
        case .title: "Generating title"
        case .recap: "Writing recap"
        case .finishing: "Finishing up"
        case .secondOpinion: "Second opinion"
        case .swarm: "Swarm working"
        }
    }

    package var detail: String {
        switch self {
        case .title: "Naming the session from its conversation."
        case .recap: "Summarising the completed turn."
        case .finishing: "The agent has reported completion. Waiting for its process to close."
        case .secondOpinion: "Another agent is reviewing the work. This session's own agent is idle."
        case .swarm: "The swarm's members are working. The coordinator wakes when they report."
        }
    }
}

// Which of a session's two conversations a screen is talking about. A Design companion
// lives behind the tab of the session that opened it and has no row anywhere, so that
// session's row is the only place its work can show.
package enum LiveConversation {
    // The companion, when it is the side to describe, and nil when the session speaks for
    // itself. Callers that only need an id use `id(of:store:runner:)`.
    @MainActor
    package static func of(_ sessionID: UUID, store: ProjectStore,
                   runner: SessionRunner) -> ChatSession? {
        guard let companion = store.designCompanions[sessionID] else { return nil }
        // A turn in the visible conversation is the one being read, so it keeps the row
        // even if the companion is running too.
        if runner.state(sessionID).isBusy || runner.question(sessionID) != nil { return nil }
        if runner.state(companion.id).isBusy || runner.question(companion.id) != nil {
            return companion
        }
        // Neither is running, so the row belongs to whichever spoke last. The card already
        // carries the newer of the two times, which is what makes this a comparison rather
        // than another lookup.
        guard let card = store.sidebarSession(sessionID) else { return companion }
        return companion.lastActivity >= card.lastActivity ? companion : nil
    }

    @MainActor
    package static func id(of sessionID: UUID, store: ProjectStore, runner: SessionRunner) -> UUID {
        of(sessionID, store: store, runner: runner)?.id ?? sessionID
    }
}

extension SessionRunner {
    // Whether anything is running for a session, its own turn or the one its Design
    // companion is taking. Counts, sweeps and anything that treats a session as free to
    // clear away have to ask this rather than the session's own state.
    @MainActor
    package func isBusy(_ sessionID: UUID) -> Bool {
        if state(sessionID).isBusy || isWorkingBeside(sessionID) { return true }
        guard let companion = store.designCompanions[sessionID] else { return false }
        return state(companion.id).isBusy
    }

    // The sessions with work under way. A Design companion is left out, since its work
    // already counts toward the session it belongs to.
    @MainActor
    package func runningSessions() -> [ChatSession] {
        store.sessions.filter { $0.designSourceSessionID == nil && isBusy($0.id) }
    }

    // A second opinion runs beside the agent rather than as one of its turns, so the
    // session's own state stays idle while a reviewer works. Rows still have to show it
    // as running, or a review that takes minutes looks like nothing is happening.
    @MainActor
    package func isAskingSecondOpinion(_ sessionID: UUID) -> Bool {
        reviews.isReviewing(sessionID)
            || opinions.opinions(sessionID).contains(where: \.isRunning)
            || designOpinions.opinion(sessionID)?.isRunning == true
    }

    // Work that runs beside the session's own agent and keeps the session running while
    // the agent is idle: a second opinion, or the team of a swarm the session leads.
    @MainActor
    package func isWorkingBeside(_ sessionID: UUID) -> Bool {
        isAskingSecondOpinion(sessionID) || isTeamAtWork(sessionID)
    }

    // What a running row says in place of RUNNING. The work beside the agent is only
    // named when the agent is idle, since a turn in flight is the bigger news.
    @MainActor
    package func rowActivity(_ sessionID: UUID, live: UUID) -> SessionCompletionActivity? {
        if let activity = completionActivity(live) { return activity }
        guard !state(live).isBusy else { return nil }
        if isAskingSecondOpinion(sessionID) { return .secondOpinion }
        return isTeamAtWork(sessionID) ? .swarm : nil
    }

    // A swarm reports to the person through the session that owns it, once the whole
    // team has stopped. A turn ending inside the team is a step along the way, so it
    // plays no sound and leaves nothing to come back to. A member that fails still says
    // so, since nobody else will.
    @MainActor
    package func swarmTurnEndsQuietly(_ sessionID: UUID, failed: Bool) -> Bool {
        isTeamMember(sessionID) && !failed
    }

    // Called when the last member of a swarm stops while its coordinator is idle. That is
    // the end of the swarm's work for now, told the way a finished turn is.
    @MainActor
    package func swarmSettled(_ sessionID: UUID) {
        guard !state(sessionID).isBusy, let session = store.session(sessionID) else { return }
        store.noteTurnEnded(for: sessionID)
        notifier.turnEnded(sessionID: sessionID, sessionTitle: session.title, failure: nil)
    }

    // Called when the last reviewer working for a session ends. It leaves the person
    // something to read just like a finished turn does, so it is told the same way. A
    // turn still running will say so itself when it ends.
    @MainActor
    package func secondOpinionSettled(_ sessionID: UUID) {
        guard !isAskingSecondOpinion(sessionID), !state(sessionID).isBusy,
              let session = store.session(sessionID) else { return }
        store.noteSecondOpinionReady(for: sessionID)
        notifier.secondOpinionReady(sessionID: store.userFacingSessionID(for: sessionID),
                                              sessionTitle: session.title)
    }
}

// How a session reads on a screen. Home, a project and a workspace all describe the same
// session, so the state light and the line under the title are worked out here once rather
// than restated on each screen with slightly different wording.
package enum SessionActivity {
    // What the line says for a session nobody has written in yet.
    package static let notStarted = "not started"

    // The state is passed in because screens that describe many sessions at once already
    // look it up for their own grouping, and the rail passes a tool it resolved its own way.
    // `replied` says the agent answered the last prompt. `finished` only marks a turn that
    // ended while nobody was looking and clears once the session is opened, so on its own
    // it would call a conversation that never used a tool "not started".
    package static func line(permission: PermissionRequest?, runningTool: ToolUse?,
                     root: String, lastTool: String?, finished: Bool, busy: Bool = false,
                     failed: Bool = false, replied: Bool = false,
                     backgroundTasks: [BackgroundTask] = [], compact: Bool = false) -> String {
        if let permission {
            return permission.isQuestion
                ? "waiting on an answer · \(permission.title)"
                : "waiting on \(permission.toolName) permission"
        }
        // Before the running tool: a held-open turn can still have the call that started
        // the task on the row, and the wait is the truer thing to say about it.
        if !backgroundTasks.isEmpty {
            return "waiting for \(BackgroundTaskPhrase.of(backgroundTasks))"
        }
        if let runningTool {
            let tool = ToolPresentationCache.presentation(for: runningTool, projectPath: root)
            return compact && tool.command != nil ? tool.argument : tool.label
        }
        guard let lastTool else {
            // A turn that is only writing text has no call to name, but it has started.
            if busy { return "working" }
            if failed { return "failed" }
            return finished || replied ? "finished" : notStarted
        }
        if compact {
            let prefix = "Bash · "
            return lastTool.hasPrefix(prefix) ? String(lastTool.dropFirst(prefix.count)) : lastTool
        }
        return (finished ? "ended after " : "last: ") + lastTool
    }

    // The store owns where a session runs, so the root comes from it rather than from each
    // screen's own idea of the session's folder.
    @MainActor
    package static func line(for session: ChatSession, store: ProjectStore,
                     runner: SessionRunner, compact: Bool = false) -> String {
        let live = LiveConversation.of(session.id, store: store, runner: runner) ?? session
        let busy = runner.state(live.id).isBusy
        if let activity = runner.completionActivity(live.id) { return activity.label }
        return line(permission: runner.question(live.id),
                    runningTool: busy ? runner.runningTool(live.id) : nil,
                    root: store.workingDirectory(for: session) ?? "",
                    lastTool: live.summary.lastTool,
                    finished: store.hasFinished(session.id),
                    busy: busy,
                    failed: runner.state(live.id).isFailed,
                    replied: live.summary.hasReply,
                    backgroundTasks: runner.backgroundTasks(live.id), compact: compact)
    }
}

extension SessionTone {
    package func word(completionActivity: SessionCompletionActivity?) -> String {
        self == .running ? completionActivity?.label.uppercased() ?? word : word
    }

    // Every screen reads the tone from the same two places, so the lookup lives here
    // instead of being written out again on each one.
    @MainActor
    package init(_ sessionID: UUID, store: ProjectStore, runner: SessionRunner) {
        let live = LiveConversation.id(of: sessionID, store: store, runner: runner)
        self.init(busy: runner.state(live).isBusy || runner.isWorkingBeside(sessionID),
                  needsInput: runner.question(live) != nil,
                  finished: store.isUnread(sessionID),
                  waiting: runner.state(live) == .waiting,
                  waitIsStale: runner.waitIsStale(live))
    }
}

// How the tasks holding a turn open read on a row. One of them is named, because its own
// description is what says whether the wait has an end: a build finishes, a dev server
// does not. Past one, the count is all a single line can carry.
package enum BackgroundTaskPhrase {
    package static func of(_ tasks: [BackgroundTask]) -> String {
        guard let first = tasks.first else { return "a background task" }
        guard tasks.count == 1 else { return "\(tasks.count) background tasks" }
        return trimmingWait(first.label)
    }

    // Every caller already says "waiting for", and agents often describe a task as a wait
    // in their own words, which would read "waiting for Wait for CI".
    private static func trimmingWait(_ label: String) -> String {
        for lead in ["waiting for ", "wait for "]
        where label.lowercased().hasPrefix(lead) && label.count > lead.count {
            return String(label.dropFirst(lead.count))
        }
        return label
    }
}

// The one-line count of what a set of sessions is doing:
// "2 RUNNING · 1 WAITING · 1 NEEDS YOU · 3 IDLE".
extension Sequence where Element == SessionTone {
    package var tally: String {
        var running = 0, waiting = 0, needsYou = 0, idle = 0
        for tone in self {
            switch tone {
            case .running: running += 1
            case .waiting: waiting += 1
            case .needsYou: needsYou += 1
            case .idle: idle += 1
            }
        }
        var parts: [String] = []
        if running > 0 { parts.append("\(running) RUNNING") }
        if waiting > 0 { parts.append("\(waiting) WAITING") }
        if needsYou > 0 { parts.append("\(needsYou) NEEDS YOU") }
        if idle > 0 { parts.append("\(idle) IDLE") }
        return parts.joined(separator: " · ")
    }
}
