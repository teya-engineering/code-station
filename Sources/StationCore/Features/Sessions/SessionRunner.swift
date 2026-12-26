#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif
import Foundation
import Observation

// Owns agent connections and turn execution. Replies stream into ProjectStore;
// unsent input belongs to the composer and resolved launch settings to AgentLaunchConfiguration.
@MainActor
@Observable
package final class SessionRunner {
    package let store: ProjectStore
    package let catalog: AgentCatalog

    // The account's usage windows belong to an agent account rather than a session.
    // Claude Code sends them while a turn runs, so they are kept apart from Codex's
    // account usage instead of allowing the last reporting CLI to replace the other.
    package private(set) var rateLimits: [AgentKind: [String: RateLimit]] = [:]
    package private(set) var rateLimitsUpdatedAt: [AgentKind: Date] = [:]
    // Each event carries a snapshot of every window at the time it was sent, so only the
    // newest one speaks for the account. Older events of another kind hold older snapshots.
    package private(set) var latestRateLimit: [AgentKind: RateLimit] = [:]

    // A title the person asked for that did not land. Only asked-for titles are kept: an
    // automatic one failing is not something they are waiting on.
    package struct TitleFailure: Equatable {
        package let id = UUID()
        package let sessionTitle: String
        package let reason: String
    }
    package private(set) var titleFailure: TitleFailure?

    // Everything the runner keeps about one session, in one place so that removing the
    // session is one delete and nothing is left behind. Most of it outlives any single
    // turn: the queue, what the last turn left to pick up, which nudge was waved away. The
    // turn itself and what it is doing right now are cleared when it ends.
    //
    // Observed one session and one field at a time. A tool call starting in one session
    // then redraws only what shows that session's tools, rather than every row that reads
    // the state of any session at all.
    @Observable
    fileprivate final class SessionRecord {
        package var state: SessionState = .idle
        package var turn: Turn?
        // The result can arrive before the process closes, for example while Claude
        // Code predicts the next prompt. Keep this observed so the status changes then.
        package var hasFinishedResponse = false
        // Which avatar the next turn wears. Each turn takes the next number in order.
        package var nextAvatarSequence = 0
        // The tool calls the turn is inside, oldest first. Parallel calls can nest more
        // than one.
        package var runningTools: [ToolUse] = []
        // Everything the agent is waiting on, oldest first. Parallel tool calls can park
        // more than one at a time, and each is answered on its own.
        package var asked: [PermissionRequest] = []
        // The agents the CLI says are still running, by the id it gave them when they
        // started. An agent sent to the background answers its own call at once and keeps
        // working, so this is the only thing that says a fan-out is still going.
        package var agentsAtWork: Set<String> = []
        // What has been typed but not run yet, oldest first. Everything goes through here,
        // so a prompt typed mid-turn keeps its place behind the ones before it.
        package var queue: [QueuedPrompt] = []
        // Design and Build share one checkout. A turn for one side waits here while the
        // other side is using it, then starts as soon as that turn releases the directory.
        package var waitsForDesignWorkflowDirectory = false
        // The process groups this session's turns started and did not take with them.
        // A turn ending is no reason to stop a server somebody meant to leave running,
        // so they are carried until the session itself goes.
        package var startedGroups: [ProcessIdentity] = []
        package var isBeingRemoved = false
        // The turn that ended short and left a conversation that can be picked up again.
        // The offer stands until the next prompt is sent.
        package var continuable: ResumeReason?
        // The transcript note a running compaction is writing itself into, so its outcome
        // replaces it rather than piling a second line underneath.
        package var compactNoticeID: UUID?
        // Whether the current context-limit nudge has been dismissed.
        package var nudgeDismissed = false
        // The next prompt the agent expects, offered under the composer. It belongs to
        // the turn that has just ended, so the next one starting takes it away.
        package var suggestion: String?
        // What a held-open turn is waiting for. Kept beside the turn rather than on it: a
        // turn is a class, so a task list changing inside one is not a change any screen
        // would be told about, and the rows that name the wait would go stale.
        package var wait: Wait?
        // How the last turn the user asked for ended, for the seal under its answer. Held
        // in memory only, since nothing on disk says when a turn started.
        package var lastEnding: TurnEnding?
        // The spinner words Claude was set up with when the last turn started. Kept past
        // the turn, so the next one opens with them rather than switching a moment in.
        package var spinnerVerbs: ClaudeSpinnerVerbs?
        // The advisor this session was last told it is running without, so the note says
        // so once rather than on every turn. Picking an advisor again clears it.
        package var notedDroppedAdvisor: String?
        // The advisor and model Claude Code last said could not be paired, so the note
        // about it is said once. Picking an advisor again clears it.
        package var notedUnusedAdvisor: String?

        // A turn inside a command, parked on a question or holding for a task is quiet
        // for a reason. Only silence with none of those is a turn that has stopped moving.
        package func expectsSilence(from turn: Turn) -> Bool {
            !runningTools.isEmpty || !asked.isEmpty || !turn.pendingTasks.isEmpty
                || turn.waitingOnTasks
        }
    }

    private var records: [UUID: SessionRecord] = [:]

    // A record is a class, so `records[id, default: SessionRecord()].x = y` would set `x`
    // on a fresh record and throw it away. A write that may be the session's first goes
    // through here instead.
    private func recordAddingIfMissing(_ sessionID: UUID) -> SessionRecord {
        if let record = records[sessionID] { return record }
        let record = SessionRecord()
        records[sessionID] = record
        return record
    }

    package let composer = SessionComposerStore()
    // Comments left on each session's changes, waiting to be sent back to its agent.
    package let reviews: ReviewCommentStore
    // Second opinions on plans and answers in Chat, waiting for the person to send them.
    package let opinions = ChatOpinionStore()
    // Second opinions on each Design session's screens, with the notes they pinned.
    package let designOpinions = DesignOpinionStore()
    // Each session's /btw question and its answer, which never join the conversation.
    package let asides = SessionAsideStore()

    // How wide the canvas is showing the design, in CSS pixels. The agent writes HTML it
    // never sees rendered, so without this it designs for a window it imagined and the
    // layout overflows the pane the user actually has open. Only known while the canvas
    // is on screen, and left unset rather than guessed when it is not. Nothing on screen
    // reads it, so a resize does not have to redraw anything.
    @ObservationIgnored private var canvasWidths: [UUID: Double] = [:]

    @ObservationIgnored private let configs: ConfigStore?
    @ObservationIgnored private let codexContextReader = CodexContextReader()
    @ObservationIgnored private var codexContextRefreshes:
        [UUID: (id: UUID, task: Task<Void, Never>)] = [:]
    @ObservationIgnored private let stalledAfter: TimeInterval
    @ObservationIgnored private let stallCheckInterval: Duration
    @ObservationIgnored private let taskRefreshInterval: Duration
    // How long a held-open turn may sit with none of its tasks reporting before the wait
    // is called stuck. Longer than the stall threshold because a wait is legitimately
    // quiet: the turn has answered, and a build or a test run owes nothing until it ends.
    @ObservationIgnored private let waitingStaleAfter: TimeInterval
    // How long a CLI that reported a failed turn gets to exit on its own before its
    // process group is ended for it.
    @ObservationIgnored private let failedExitGrace: Duration
    // How long a Claude Code turn keeps its input open after a result that a steer should
    // follow. The CLI opens that next turn within milliseconds, so this only needs to
    // cover a busy machine.
    @ObservationIgnored private let followOnGrace: Duration
    // Nothing on screen shows the timer, so it is kept out of the record and unobserved,
    // the same as the Codex context refreshes.
    @ObservationIgnored private var waitWatchdogs: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private let memoryLimit: () -> UInt64
    @ObservationIgnored private let midTurnPromptDelivery: () -> PromptDelivery
    @ObservationIgnored package let automaticRecapsEnabled: () -> Bool
    @ObservationIgnored package let automaticTitlesEnabled: () -> Bool
    @ObservationIgnored package let promptSuggestionsEnabled: () -> Bool
    // The run each session's prompt suggestion is being asked in. An answer from any
    // other run is out of date and is dropped.
    @ObservationIgnored package var suggestionRequests: [UUID: UUID] = [:]
    // Called once for every turn that ends, however it ended.
    @ObservationIgnored package var onTurnEnded: (UUID) -> Void = { _ in }
    // Told how each turn ended and when the person answered a question, for Stats. Both
    // are only ever a time and a name; what was asked and said stays in the transcript.
    @ObservationIgnored package var onTurnRecorded: (UUID, TurnEnding) -> Void = { _, _ in }
    @ObservationIgnored package var onQuestionAnswered: (PermissionRequest, Bool, UUID) -> Void = { _, _, _ in }
    // What a swarm member's launch adds: its board's address and the swarm instructions.
    // Nil for every session outside a swarm, which then launches exactly as before.
    @ObservationIgnored package var swarmLaunch: (UUID) -> SwarmLaunch? = { _ in nil }
    // What a session that knows about a message board is handed: the address of the
    // board tools and how boards work. Nil for a session that knows none.
    @ObservationIgnored package var messageBoardLaunch: (UUID) -> MessageBoardLaunch? = { _ in nil }
    // Turns the session into a swarm's coordinator, returning the prompt its first turn
    // runs with. Nil when the app has no swarms to start.
    @ObservationIgnored package var beginSwarm: ((String, Swarm.TeamHints, UUID) -> Result<String, Swarm.Failure>)?
    // Whether a swarm the session owns has anyone with a turn running.
    @ObservationIgnored package var isTeamAtWork: (UUID) -> Bool = { _ in false }
    // Hands over, once, what a swarm member's next turn should be told about a stop.
    @ObservationIgnored package var takeSwarmNote: (UUID) -> String? = { _ in nil }
    // Whether a session is a swarm's worker or verifier rather than a session of its own.
    @ObservationIgnored package var isTeamMember: (UUID) -> Bool = { _ in false }
    // Who hears about a finished turn or a waiting question when nobody is looking.
    @ObservationIgnored package var notifier: any SessionNotifier = SilentNotifier()

    private let persistentAgentSessions: Bool

    package init(store: ProjectStore, preferences: UserDefaults = .standard, configs: ConfigStore? = nil,
         persistentAgentSessions: Bool = true, paths: [AgentKind: String]? = nil,
         discoveredModels: [AgentKind: [ModelChoice.Option]] = [:],
         stalledAfter: TimeInterval = 5 * 60,
         stallCheckInterval: Duration = .seconds(5),
         taskRefreshInterval: Duration = .seconds(5),
         waitingStaleAfter: TimeInterval = 10 * 60,
         failedExitGrace: Duration = .seconds(5),
         followOnGrace: Duration = .seconds(5),
         memoryLimit: (() -> UInt64)? = nil,
         automaticRecapsEnabled: (() -> Bool)? = nil,
         automaticTitlesEnabled: (() -> Bool)? = nil,
         promptSuggestionsEnabled: (() -> Bool)? = nil,
         midTurnPromptDelivery: (() -> PromptDelivery)? = nil,
         readsClaudeAdvisor: (@Sendable (AgentCatalog.ClaudeSettingsPlace) -> AdvisorChoice.Saved)? = nil) {
        self.store = store
        self.configs = configs
        self.persistentAgentSessions = persistentAgentSessions
        // A runner that keeps nothing between launches, as tests make, keeps no review either.
        reviews = ReviewCommentStore(url: persistentAgentSessions
            ? AppPaths.supportFile("review-comments.json") : nil)
        catalog = readsClaudeAdvisor.map {
            AgentCatalog(paths: paths, discoveredModels: discoveredModels, preferences: preferences,
                         readsClaudeAdvisor: $0)
        } ?? AgentCatalog(paths: paths, discoveredModels: discoveredModels, preferences: preferences)
        self.stalledAfter = stalledAfter
        self.stallCheckInterval = stallCheckInterval
        self.taskRefreshInterval = taskRefreshInterval
        self.waitingStaleAfter = waitingStaleAfter
        self.failedExitGrace = failedExitGrace
        self.followOnGrace = followOnGrace
        self.memoryLimit = memoryLimit ?? { Preferences.sessionMemoryLimit.read(in: preferences).bytes() }
        self.midTurnPromptDelivery = midTurnPromptDelivery
            ?? { Preferences.midTurnPromptDelivery.read(in: preferences) }
        self.automaticRecapsEnabled = automaticRecapsEnabled
            ?? { Preferences.sessionRecapsEnabled(in: preferences) }
        self.automaticTitlesEnabled = automaticTitlesEnabled
            ?? { Preferences.sessionTitlesEnabled.read(in: preferences) }
        self.promptSuggestionsEnabled = promptSuggestionsEnabled
            ?? { Preferences.promptSuggestionsEnabled.read(in: preferences) }
    }

    // The seat a session's own agent works in, which a second opinion's independence is
    // measured against. Read the way a launch reads it, falling back to the model the
    // agent last reported running on.
    package func author(of session: ChatSession) -> SecondOpinion.Reviewer {
        let model = catalog.validModel(session.settings?.model, for: session.agent)
            ?? session.usage?.model(for: session.agent)
        let effort = catalog.validEffort(session.settings?.effort ?? catalog.defaults(for: session.agent).effort,
                                 for: session.agent, model: model)
        return SecondOpinion.Reviewer(agent: session.agent, model: model, effort: effort)
    }

    package func state(_ sessionID: UUID) -> SessionState { records[sessionID]?.state ?? .idle }

    package func completionActivity(_ sessionID: UUID) -> SessionCompletionActivity? {
        guard let record = records[sessionID], let turn = record.turn,
              record.asked.isEmpty else { return nil }
        switch record.state {
        case .starting, .streaming:
            if let summary = turn.summary { return summary.mode.isTitle ? .title : .recap }
            return record.hasFinishedResponse ? .finishing : nil
        default:
            return nil
        }
    }

    package func runningTool(_ sessionID: UUID) -> ToolUse? { records[sessionID]?.runningTools.last }

    // The full set is used where parallel agent calls need a row of their own.
    package func runningTools(_ sessionID: UUID) -> [ToolUse] { records[sessionID]?.runningTools ?? [] }

    // Which of the agents this session started are still working, for the rows that
    // stand for them.
    package func runningAgents(_ sessionID: UUID) -> Set<String> { records[sessionID]?.agentsAtWork ?? [] }

    package func avatarSequence(_ sessionID: UUID) -> Int? { records[sessionID]?.turn?.avatarSequence }

    package func refreshContext(_ sessionID: UUID) {
        guard let session = store.session(sessionID), session.agent == .codex,
              let threadID = session.codexSessionID else { return }
        refreshCodexContext(threadID: threadID, sessionID: sessionID)
    }

    private func recordEnding(_ outcome: TurnEnding.Outcome, of turn: Turn, sessionID: UUID) {
        let ending = TurnEnding(started: turn.startedAt, ended: Date(),
                                outcome: outcome, startHeads: turn.startHeads)
        records[sessionID]?.lastEnding = ending
        onTurnRecorded(sessionID, ending)
    }

    private func setState(_ state: SessionState, for sessionID: UUID) {
        guard self.state(sessionID) != state else { return }
        recordAddingIfMissing(sessionID).state = state
    }

    // When this session last heard anything at all from the CLI. A turn that is working
    // says something every few seconds, so a long gap here is the one visible difference
    // between a slow turn and one that has stopped moving.
    package func lastActivity(_ sessionID: UUID) -> Date? { records[sessionID]?.turn?.lastActivity }

    // When the turn this session is running now began, for the strip that counts it up.
    package func turnStarted(_ sessionID: UUID) -> Date? { records[sessionID]?.turn?.startedAt }

    package func lastTurnEnding(_ sessionID: UUID) -> TurnEnding? { records[sessionID]?.lastEnding }

    // The tasks a held-open turn is waiting for, which is what the wait can be named
    // after. Empty for every other state, including a turn that started a task and is
    // still working alongside it.
    package func backgroundTasks(_ sessionID: UUID) -> [BackgroundTask] {
        records[sessionID]?.wait?.tasks ?? []
    }

    // Tasks are live as soon as the CLI reports them. The narrower backgroundTasks view
    // above remains for places that specifically describe a turn parked on those tasks.
    package func activeBackgroundTasks(_ sessionID: UUID) -> [BackgroundTask] {
        records[sessionID]?.turn?.pendingTasks ?? []
    }

    // When the wait began, so a parked session counts from the moment it stopped working
    // rather than from the start of the turn.
    package func waitingSince(_ sessionID: UUID) -> Date? { records[sessionID]?.wait?.since }

    package func spinnerVerbs(_ sessionID: UUID) -> ClaudeSpinnerVerbs? { records[sessionID]?.spinnerVerbs }

    // Whether the wait has gone on long enough that it is not going to end by itself. A
    // task that never reports leaves the turn held open for good, so the state light has
    // to stop reading as a live session and start asking for someone.
    package func waitIsStale(_ sessionID: UUID) -> Bool { records[sessionID]?.wait?.isStale ?? false }
    package func waitQuietSince(_ sessionID: UUID) -> Date? { records[sessionID]?.wait?.quietSince }

    package func waitIsOnLeftoverWakeup(_ sessionID: UUID) -> Bool {
        records[sessionID]?.wait?.onLeftoverWakeup ?? false
    }

    // The answer to a long wait that says it is fine: a test suite or a build can run well
    // past the deadline and still end. Once someone has said so, the row stops asking for
    // them and the clock starts again, so a task that still has not reported asks again.
    package func keepWaiting(_ sessionID: UUID) {
        guard let record = records[sessionID], record.wait != nil,
              let turn = record.turn else { return }
        record.wait?.quietSince = nil
        startWaitWatchdog(sessionID, token: turn.token)
    }

    // Lets go of a turn that is only being held open for its tasks. The tasks are the
    // CLI's own children, so there is no way to keep them and end the turn: closing the
    // input is an ordinary end of turn, and the CLI stops them on its way out. The wait is
    // dropped on the click rather than on the exit that follows, so nothing on screen goes
    // on offering to end something that is already ending.
    package func endWait(_ sessionID: UUID) {
        guard let record = records[sessionID], let wait = record.wait,
              let turn = record.turn else { return }
        SessionLog.note("wait ended by hand with \(wait.tasks.count) tasks running",
                        session: sessionID)
        endHold(turn, sessionID: sessionID)
        turn.endingWait = true
        if let connection = turn.connection {
            if !connection.cancelTasks() {
                requestStop(sessionID, .failed("Could not stop the agent's background tasks."))
            }
        } else {
            stopStartedGroups(sessionID, reason: "wait ended by hand")
            turn.closeInput()
        }
    }

    // The card offering this says that ending the turn stops the tasks it started, and a
    // wait nothing is going to end is the reason most people press it. Closing the input
    // only ends the CLI: a command sitting in a group of its own carries on, holding a
    // port or a lock, and the next turn meets it as something it never started.
    private func stopStartedGroups(_ sessionID: UUID, reason: String) {
        let groups = startedGroups(sessionID)
        records[sessionID]?.startedGroups = []
        guard !groups.isEmpty else { return }
        SessionLog.note("\(reason): stopping \(counted(groups.count, "process group")) "
                        + "the session started", session: sessionID)
        ShellRegistry.tasks.retire(groups)
    }

    // What the session has running outside the CLI's own group: the turn's own leaders as
    // the guard last saw them, behind the ones carried over from the turns before it.
    private func startedGroups(_ sessionID: UUID) -> [ProcessIdentity] {
        guard let record = records[sessionID] else { return [] }
        let live = record.turn?.memoryGuard?.startedGroups ?? []
        var kept: [ProcessIdentity] = []
        for group in record.startedGroups + live where group.isAlive && !kept.contains(group) {
            kept.append(group)
        }
        return kept
    }

    // What this session is waiting on the person for, if anything.
    package func question(_ sessionID: UUID) -> PermissionRequest? { records[sessionID]?.asked.first }

    // Sends the answer back down the pipe the turn is parked on. An answered question is
    // also written into the transcript: the answers travel inside the tool's own input,
    // where nothing in the conversation would ever show them.
    package func answer(_ request: PermissionRequest, with answer: PermissionAnswer,
                sessionID: UUID) {
        guard let record = records[sessionID], let turn = record.turn,
              record.asked.contains(where: { $0.id == request.id }) else { return }
        record.asked.removeAll { $0.id == request.id }
        notifier.clear(sessionID: store.userFacingSessionID(for: sessionID))
        onQuestionAnswered(request, answer.allows, sessionID)
        SessionLog.note("answered \(request.toolName) \(request.id) with \(answer.logLabel)",
                        session: sessionID)

        // Approving a plan ends plan mode in both places it lives: in the process that asked,
        // and in the session's settings, which every later turn is started from.
        var settingsAfterPlan: SessionSettings?
        var leavingPlanFor: PermissionMode?
        if request.toolName == "ExitPlanMode", answer.allows,
           let session = store.session(sessionID) {
            var settings = session.settings ?? SessionSettings()
            if settings.permissionMode == .plan {
                settings.permissionMode = nil
            }
            settingsAfterPlan = settings
            leavingPlanFor = PermissionMode.afterPlan(
                settings.permissionMode ?? catalog.defaults(for: session.agent).permissionMode)
        }

        let sent = turn.connection.map { $0.answer(request, with: answer) }
            ?? request.responseLine(answer, leavingPlanFor: leavingPlanFor).map(turn.write) ?? false
        guard sent else {
            requestStop(
                sessionID,
                .failed("Could not send the answer to \(turn.agent.title). The turn has been stopped."))
            return
        }

        if let settingsAfterPlan { store.setSettings(settingsAfterPlan, for: sessionID) }

        // The answer opened the folder for the process that asked. Keeping it on the
        // session is what carries it into every turn after this one.
        if case .allowAddingDirectory(let directory) = answer {
            store.grantDirectory(directory, to: sessionID)
        }

        // The turn goes on writing after this, and what it writes has to read as having
        // come after the answer rather than above it.
        if case .answers(let given) = answer, !given.isEmpty,
           let carriesOn = store.recordAnswer(PermissionRequest.transcript(of: given),
                                              in: sessionID, continuing: turn.messageID) {
            turn.messageID = carriesOn
        }
        // What a plan was sent back with travels as the refusal's reason, which the
        // conversation would otherwise never show.
        if case .revise(let feedback) = answer,
           let carriesOn = store.recordAnswer(feedback, in: sessionID, continuing: turn.messageID) {
            turn.messageID = carriesOn
        }
    }

    // A turn that has answered and is being held open for the tasks it started.
    fileprivate struct Wait {
        package var tasks: [BackgroundTask]
        // When the answer landed. The turn's own start says nothing about this: most of a
        // held-open turn can be work, or none of it can.
        package let since: Date
        // The last time any of the tasks showed a sign of life, set once they have been
        // silent for long enough to call the wait stuck. Stored rather than worked out on
        // demand: a row redraws when what it reads changes, and a deadline passing on its
        // own changes nothing it can see.
        package var quietSince: Date?
        package var isStale: Bool { quietSince != nil }
        // Whether the only thing left holding the turn open is a wakeup set before the
        // last background task ended. An agent often sets a wakeup as a fallback while it
        // waits on a task, then forgets to call it off once the task reports back, so the
        // turn sits open on a timer that has nothing left to check.
        package var onLeftoverWakeup = false
    }

    // The canvas reports its own width as it is resized. Sub-pixel changes would rewrite
    // the system prompt for no visible difference, so only whole pixels are kept.
    package func recordCanvasWidth(_ width: Double, for sessionID: UUID) {
        let pixels = width.rounded()
        guard pixels > 0 else { return }
        canvasWidths[sessionID] = pixels
    }

    package func forgetCanvasWidth(_ sessionID: UUID) { canvasWidths[sessionID] = nil }

    package func queued(_ sessionID: UUID) -> [QueuedPrompt] { records[sessionID]?.queue ?? [] }

    package func unqueue(_ id: UUID, sessionID: UUID) {
        records[sessionID]?.queue.removeAll { $0.id == id }
    }

    // Sends a waiting prompt into the turn that is running, instead of after it. When the
    // turn cannot take it the prompt keeps its place in the queue.
    @discardableResult
    package func steer(_ id: UUID, sessionID: UUID) -> Bool {
        guard let item = queued(sessionID).first(where: { $0.id == id }),
              steer(item, sessionID: sessionID) else { return false }
        records[sessionID]?.queue.removeAll { $0.id == id }
        return true
    }

    // Takes a waiting prompt back into the composer so it can be reworked before it runs.
    // A half-written draft is not thrown away: it takes the recalled prompt's place in
    // the queue, so nothing typed is ever lost.
    package func recall(_ id: UUID, sessionID: UUID) {
        guard let queue = records[sessionID]?.queue,
              let index = queue.firstIndex(where: { $0.id == id }) else { return }
        let item = queue[index]
        records[sessionID]?.queue.remove(at: index)
        preserveDraft(at: index, sessionID: sessionID)
        composer.restore(SessionComposerStore.Draft(text: item.text, attachments: item.attachments,
                                                     customInstructions: item.customInstructions,
                                                     dictated: item.dictated), in: sessionID)
    }

    // Moves what is in the composer into the queue at this position, so the prompt about
    // to take its place in the composer does not throw away what was typed.
    private func preserveDraft(at index: Int, sessionID: UUID) {
        let current = composer.draft(sessionID)
        guard !current.isEmpty else { return }
        recordAddingIfMissing(sessionID).queue.insert(
            QueuedPrompt(text: current.text.trimmed,
                         attachments: current.attachments,
                         customInstructions: current.customInstructions,
                         dictated: current.dictated),
            at: index)
    }

    @discardableResult
    package func recallEarlier(_ sessionID: UUID) -> Bool {
        if !composer.isWalking(sessionID), composer.draft(sessionID).text.isEmpty,
           let waiting = queued(sessionID).last {
            recall(waiting.id, sessionID: sessionID)
            return true
        }
        return composer.recallEarlier(sessionID, history: PromptHistory.entries(in: store.transcript(of: sessionID)))
    }

    @discardableResult
    package func recallLater(_ sessionID: UUID) -> Bool {
        composer.recallLater(sessionID, history: PromptHistory.entries(in: store.transcript(of: sessionID)))
    }

    // MARK: - Clearing the context

    // Why a clear did not happen, so the typed command can say so in the transcript.
    package enum ClearOutcome: Equatable { case cleared, busy, nothingToClear }

    // A turn only remembers anything because it is handed a resume id, so dropping that
    // id is the whole of clearing the context: the next turn starts a conversation from
    // nothing in the same folder, on the same branch, with the same settings. No CLI
    // has a command for this, and none needs one - it works the same for every agent.
    //
    // The transcript is left alone. It belongs to the person reading it, not to the agent.
    @discardableResult
    package func clearContext(_ sessionID: UUID) -> ClearOutcome {
        guard let session = store.session(sessionID), !isBeingRemoved(sessionID) else {
            return .nothingToClear
        }
        // The running process still holds the conversation, so clearing now would only be
        // undone the moment it reports its id back.
        guard !state(sessionID).isBusy else { return .busy }
        guard session.hasAgentConversation else { return .nothingToClear }

        for agent in AgentKind.allCases {
            store.clearAgentSessionID(agent: agent, for: sessionID)
        }
        store.markSessionSeen(sessionID)
        store.clearContextUsage(for: sessionID)
        records[sessionID]?.nudgeDismissed = false
        store.append(
            ChatMessage(role: .system,
                        text: "Context cleared. The next turn starts a fresh conversation."),
            to: sessionID)
        SessionLog.note("context cleared", session: sessionID)
        return .cleared
    }

    // Whether there is a conversation to drop and nothing running that still holds it.
    package func canClearContext(_ sessionID: UUID) -> Bool {
        guard let session = store.session(sessionID), !state(sessionID).isBusy else { return false }
        return session.hasAgentConversation
    }

    package func isBeingRemoved(_ sessionID: UUID) -> Bool {
        records[sessionID]?.isBeingRemoved ?? false
    }

    // MARK: - Picking a conversation up again

    // Why a conversation that stopped short is being picked up. A failed process is gone,
    // but its conversation can still be resumed. A turn ended by hand stopped wherever it
    // had got to, which can be half way through a job worth finishing; nothing went
    // wrong, so the work is left unfinished rather than failed and is picked up on the
    // same terms. A stalled turn is retried by the app itself rather than offered.
    fileprivate enum ResumeReason {
        case failedTurn, stoppedTurn, stalledTurn

        // A failed turn is offered from the failure it shows; a stopped one from any
        // settled state.
        package func isOffered(in state: SessionState) -> Bool {
            switch self {
            case .failedTurn:
                if case .failed = state { return true }
                return false
            case .stoppedTurn, .stalledTurn:
                return !state.isBusy
            }
        }

        // Says in the transcript why a turn nobody typed is about to run.
        package var note: String {
            let opening = switch self {
            case .failedTurn: "Continuing after the failed turn."
            case .stoppedTurn: "Continuing after the stopped turn."
            case .stalledTurn: "Retrying the stalled turn."
            }
            return "\(opening) The agent will inspect the current state before it resumes unfinished work."
        }

        package var log: String {
            switch self {
            case .failedTurn: "continuing after failed turn"
            case .stoppedTurn: "continuing after stopped turn"
            case .stalledTurn: "resuming after stalled turn"
            }
        }
    }

    package func canContinueAfterFailure(_ sessionID: UUID) -> Bool {
        canResume(sessionID, after: .failedTurn)
    }

    @discardableResult
    package func continueAfterFailure(_ sessionID: UUID) -> Bool {
        resumeIfOffered(sessionID, after: .failedTurn)
    }

    package func canContinueAfterStop(_ sessionID: UUID) -> Bool {
        canResume(sessionID, after: .stoppedTurn)
    }

    @discardableResult
    package func continueAfterStop(_ sessionID: UUID) -> Bool {
        resumeIfOffered(sessionID, after: .stoppedTurn)
    }

    private func canResume(_ sessionID: UUID, after reason: ResumeReason) -> Bool {
        guard let record = records[sessionID], record.continuable == reason,
              reason.isOffered(in: record.state), !record.isBeingRemoved,
              let session = store.session(sessionID) else { return false }
        return session.hasAgentConversation
    }

    private func resumeIfOffered(_ sessionID: UUID, after reason: ResumeReason) -> Bool {
        guard canResume(sessionID, after: reason) else { return false }
        resume(sessionID, after: reason)
        return true
    }

    // Recovery goes through the normal queue so it gets the same ownership and process
    // checks as a prompt typed by hand.
    private func resume(_ sessionID: UUID, after reason: ResumeReason) {
        recordAddingIfMissing(sessionID).continuable = nil
        store.markSessionSeen(sessionID)
        store.append(ChatMessage(role: .system, text: reason.note), to: sessionID)
        records[sessionID]?.queue.insert(
            QueuedPrompt(text: Self.recoveryPrompt, attachments: [], customInstructions: nil,
                         isAppCommand: true),
            at: 0)
        SessionLog.note(reason.log, session: sessionID)
        runQueue(sessionID)
    }

    // A retry stops the unresponsive process first, then resumes its saved conversation
    // through the normal queue. The original prompt is not replayed because it may have
    // already caused changes before the stream stopped moving.
    package func canRetryStalled(_ sessionID: UUID) -> Bool {
        guard let record = records[sessionID], case .stalled = record.state,
              !record.isBeingRemoved,
              let turn = record.turn, !turn.agent.asksPermissions, !turn.stopRequested,
              !record.expectsSilence(from: turn),
              let session = store.session(sessionID) else { return false }
        return session.hasAgentConversation
    }

    @discardableResult
    package func retryStalled(_ sessionID: UUID) -> Bool {
        guard canRetryStalled(sessionID) else { return false }
        SessionLog.note("retry requested for stalled turn", session: sessionID)
        requestStop(sessionID, .forRetry)
        return true
    }

    package func dismissFailure(_ sessionID: UUID) {
        guard case .failed = state(sessionID) else { return }
        records[sessionID]?.continuable = nil
        setState(.idle, for: sessionID)
    }

    // Only the exact word, and only on its own. The CLIs have real slash commands -
    // skills, built-ins - that belong to the agent and have to travel to it untouched.
    package nonisolated static func isClearCommand(_ text: String) -> Bool {
        text.trimmed.lowercased() == "/clear"
    }

    package nonisolated static func isCompactCommand(_ text: String) -> Bool {
        text.trimmed.lowercased() == "/compact"
    }

    // The words typed after /plan, which may be none, or nil when the text is not the
    // command. Unlike the other two it can carry a prompt, since "plan this" is the
    // natural way to say it.
    package nonisolated static func planCommandPrompt(_ text: String) -> String? {
        let line = text.trimmed
        guard line.lowercased().hasPrefix("/plan") else { return nil }
        let rest = line.dropFirst("/plan".count)
        guard rest.isEmpty || rest.first?.isWhitespace == true else { return nil }
        return String(rest).trimmed
    }

    // The words behind a typed slash command, for an agent that would not recognise one.
    // Nil for everything else, which is nearly every prompt: only a line starting with a
    // slash is ever looked up, so the folders are read on the rare turn that needs them.
    private func expansion(of text: String, sessionID: UUID) -> String? {
        guard text.hasPrefix("/"), let session = store.session(sessionID),
              !session.agent.expandsCommands else { return nil }
        let commands = AgentCommands.all(for: session.agent,
                                         workingDirectories: store.workingDirectories(for: session))
        return AgentCommands.expansion(of: text, in: commands)
    }

    // Runs a typed window command, saying in the transcript why if it could not. True
    // when the text was a command, whether or not anything came of it. Typing one is as
    // deliberate as any other prompt that costs a turn, so unlike the menu it does not
    // stop to ask first.
    private func handleWindowCommand(_ text: String, sessionID: UUID) -> Bool {
        if Self.isClearCommand(text) {
            switch clearContext(sessionID) {
            case .cleared:
                break
            case .busy:
                note("The context cannot be cleared while a turn is running. Stop it first.",
                     sessionID: sessionID)
            case .nothingToClear:
                note("There is no conversation to clear yet.", sessionID: sessionID)
            }
            return true
        }
        guard Self.isCompactCommand(text) else { return false }
        guard let agent = store.session(sessionID)?.agent, agent == .claudeCode else {
            let title = store.session(sessionID)?.agent.title ?? "This agent"
            note("\(title) compacts context automatically. Manual compaction is not available.",
                 sessionID: sessionID)
            return true
        }
        if !compact(sessionID) {
            note(state(sessionID).isBusy
                 ? "The context cannot be compacted while a turn is running. Stop it first."
                 : "There is no conversation to compact yet.",
                 sessionID: sessionID)
        }
        return true
    }

    // A side question goes straight out, whatever the session is doing: it waits for no
    // turn and no turn waits for it.
    private func askAside(_ question: String, sessionID: UUID) {
        guard !question.isEmpty else {
            note("Type a question after /btw to ask it on the side.", sessionID: sessionID)
            return
        }
        guard let session = store.session(sessionID),
              let executable = catalog.executable(for: session.agent) else {
            note("\(store.session(sessionID)?.agent.title ?? "The agent") is not installed, so the side question could not be asked.",
                 sessionID: sessionID)
            return
        }
        let conversationID = session.agent == .claudeCode
            ? session.agentSessionID(for: .claudeCode).flatMap { $0.isEmpty ? nil : $0 } : nil
        let request = SessionAside.Request(
            question: question, agent: session.agent, executable: executable,
            searchPath: ProcessManager.searchPath,
            directories: store.workingDirectories(for: session),
            conversationID: conversationID,
            recentChat: SideQuestion.recentChat(store.transcript(of: sessionID)),
            model: ModelChoice.valid(session.settings?.model, for: session.agent,
                                     discovered: catalog.discoveredModels[session.agent]))
        asides.ask(request, in: sessionID)
        SessionLog.note("asking a side question", session: sessionID)
    }

    // The mode is read when a turn starts, so this takes effect from the next one. A turn
    // already running goes on in the mode it was started in.
    private func enterPlanMode(_ sessionID: UUID) {
        guard let session = store.session(sessionID) else { return }
        var settings = session.settings ?? SessionSettings()
        settings.permissionMode = .plan
        store.setSettings(settings, for: sessionID)
        note("Plan mode is on. Claude Code will plan without changing anything, and the session goes back to its usual mode once you approve the plan.",
             sessionID: sessionID)
    }

    private func note(_ text: String, sessionID: UUID) {
        store.append(ChatMessage(role: .system, text: text), to: sessionID)
    }

    // MARK: - Rewinding the conversation

    // Whether the conversation can go back to just before this prompt. Only prompts
    // that recorded a checkpoint qualify, and only while nothing is running - a live
    // turn still owns the conversation it would rewind.
    package func canRewind(to messageID: UUID, sessionID: UUID) -> Bool {
        guard !state(sessionID).isBusy, !isBeingRemoved(sessionID),
              store.session(sessionID) != nil else { return false }
        return store.rewindableMessageIDs(in: sessionID).contains(messageID)
    }

    // Takes the conversation back to just before this prompt: everything from it onward
    // leaves the transcript, the next turn resumes the conversation as it stood then,
    // and the prompt itself returns to the composer for another go. Only the words are
    // wound back - files the discarded turns edited keep their current state.
    package func rewind(to messageID: UUID, sessionID: UUID) {
        guard canRewind(to: messageID, sessionID: sessionID) else { return }
        let transcript = store.transcript(of: sessionID)
        guard let index = transcript.firstIndex(where: { $0.id == messageID }),
              let checkpoint = transcript[index].checkpoint else { return }
        let message = transcript[index]

        // A half-written draft is not thrown away for the returning prompt: it moves to
        // the front of the queue, the way recalling a queued prompt keeps one.
        preserveDraft(at: 0, sessionID: sessionID)
        // Instructions travel as a message of their own right after the prompt they
        // belong to, so they come back to the composer with it.
        let instructions = transcript.indices.contains(index + 1)
            && transcript[index + 1].role == .instructions ? transcript[index + 1].text : nil
        composer.restore(SessionComposerStore.Draft(
            text: message.text,
            attachments: (message.attachments ?? []).map { Attachment(url: URL(fileURLWithPath: $0)) },
            customInstructions: instructions), in: sessionID)

        store.truncateTranscript(from: messageID, in: sessionID)
        store.markSessionSeen(sessionID)
        store.restoreAgentSessionIDs(claudeSessionID: checkpoint.claudeSessionID,
                                     codexSessionID: checkpoint.codexSessionID,
                                     copilotSessionID: checkpoint.copilotSessionID,
                                     kiroSessionID: checkpoint.kiroSessionID,
                                     opencodeSessionID: checkpoint.opencodeSessionID,
                                     for: sessionID)
        // How full the window was described the discarded turns; the next turn
        // measures the conversation as it stands now.
        store.clearContextUsage(for: sessionID)
        records[sessionID]?.nudgeDismissed = false
        // A failure that belonged to a discarded turn has nothing to explain any more.
        setState(.idle, for: sessionID)
        store.append(
            ChatMessage(role: .system,
                        text: "Conversation rewound. The turns from this point on were discarded, and the prompt is back in the composer. Files keep their current state."),
            to: sessionID)
        SessionLog.note("conversation rewound", session: sessionID)
    }

    // MARK: - Compacting the context

    // Unlike clearing, this is the agent's own command and it costs a turn: Claude Code
    // reads the conversation, writes a summary, and carries on from that instead. The
    // resume id survives it, so nothing here has to be put back together afterwards.
    //
    // Codex compacts automatically, but `codex exec` has no equivalent manual command,
    // which is why this action is Claude Code only.
    @discardableResult
    package func compact(_ sessionID: UUID) -> Bool {
        guard canCompactContext(sessionID) else { return false }
        store.markSessionSeen(sessionID)
        // A turn that says nothing for the best part of a minute needs to say why.
        let notice = ChatMessage(role: .system, text: "Compacting the context…")
        store.append(notice, to: sessionID)
        recordAddingIfMissing(sessionID).compactNoticeID = notice.id
        records[sessionID]?.nudgeDismissed = false
        records[sessionID]?.queue.append(
            QueuedPrompt(text: "/compact", attachments: [], customInstructions: nil,
                         isAppCommand: true))
        SessionLog.note("compacting the context", session: sessionID)
        runQueue(sessionID)
        return true
    }

    package func canCompactContext(_ sessionID: UUID) -> Bool {
        guard let session = store.session(sessionID), session.agent == .claudeCode,
              !state(sessionID).isBusy, !isBeingRemoved(sessionID) else { return false }
        return session.hasAgentConversation
    }

    // The sizes either side are the point of it, so they are what the note says.
    package nonisolated static func compactedNotice(preTokens: Int?, postTokens: Int?) -> String {
        switch (preTokens, postTokens) {
        case (let before?, let after?):
            "Context compacted, from \(formattedTokens(before)) tokens down to \(formattedTokens(after))."
        case (let before?, nil):
            "Context compacted. \(formattedTokens(before)) tokens were summarised. How full the window is now shows after the next turn."
        default:
            "Context compacted. The conversation so far was replaced by a summary."
        }
    }

    // MARK: - Suggesting the next prompt

    package func suggestion(_ sessionID: UUID) -> String? { records[sessionID]?.suggestion }

    package func dismissSuggestion(_ sessionID: UUID) {
        records[sessionID]?.suggestion = nil
    }

    // Sending the suggestion as it stands, as its own turn. The draft is left exactly as
    // it was, and a draft with words in it stops this outright: a prediction may join
    // what was typed, but it may never send over it, replace it, or throw it away.
    package func sendSuggestion(_ sessionID: UUID) {
        guard let suggestion = records[sessionID]?.suggestion,
              composer.draft(sessionID).text.isBlank else { return }
        records[sessionID]?.suggestion = nil
        send(suggestion, sessionID: sessionID)
    }

    // Taking a suggestion puts it in the composer rather than sending it, so it can be
    // read, changed or thrown away like anything else typed there.
    package func takeSuggestion(_ sessionID: UUID) {
        guard let suggestion = records[sessionID]?.suggestion else { return }
        records[sessionID]?.suggestion = nil
        composer.editDraft(sessionID) { draft in
            draft.text = draft.text.isBlank ? suggestion : draft.text + " " + suggestion
        }
    }

    // A title or recap is the app asking about a turn that has already ended and been
    // announced, so it is not the agent working. A title followed by a queued prompt is
    // different: the session goes straight back to work, so it stays in the running list.
    package func isWrappingUp(_ sessionID: UUID) -> Bool {
        isRecapping(sessionID)
            || (hasSummary(sessionID, title: true) && !queued(sessionID).contains { $0.summary == nil })
    }

    package func hasSummary(_ sessionID: UUID, title: Bool) -> Bool {
        guard let record = records[sessionID] else { return false }
        return record.turn?.summary?.mode.isTitle == title
            || record.queue.contains { $0.summary?.mode.isTitle == title }
    }

    package func enqueueSummary(_ prompt: QueuedPrompt, sessionID: UUID, atFront: Bool = false,
                        start: Bool = true) {
        if atFront { recordAddingIfMissing(sessionID).queue.insert(prompt, at: 0) }
        else { recordAddingIfMissing(sessionID).queue.append(prompt) }
        if start { runQueue(sessionID) }
    }

    package func acceptSuggestion(_ suggestion: String, for sessionID: UUID) {
        records[sessionID]?.suggestion = suggestion
    }

    // MARK: - The nearly-full nudge

    // Above this the session is close enough to the end of its window to be worth
    // interrupting for. It is the same point at which the meter turns red.
    package static let nearlyFullContext = 0.85

    package func isNudgeDismissed(_ sessionID: UUID) -> Bool {
        records[sessionID]?.nudgeDismissed ?? false
    }

    // Only until the window is dealt with. Clearing and compacting both take the nudge
    // away on their own, so a dismissal that outlived them would hide the next one too.
    package func dismissNudge(_ sessionID: UUID) {
        recordAddingIfMissing(sessionID).nudgeDismissed = true
    }

    // A prompt joins the queue and the queue is what runs, unless a turn is running and can
    // take the prompt now. Typing during a turn therefore costs nothing, and the ones
    // already waiting keep their order. Without a delivery the one chosen in settings is used.
    package func send(_ prompt: String, attachments: [Attachment] = [],
              customInstructions: String? = nil, dictated: Bool = false,
              delivery: PromptDelivery? = nil,
              sessionID: UUID) {
        guard !isBeingRemoved(sessionID), store.session(sessionID) != nil else { return }
        var text = prompt.trimmed
        let instructions = customInstructions?.trimmed
        guard !text.isEmpty || !attachments.isEmpty || instructions?.isEmpty == false else { return }
        store.markSessionSeen(sessionID)
        store.setMarkedUnread(false, for: sessionID)

        // The window commands are answered by the app rather than sent on as prompts, so
        // that typing one and picking it off the meter do the same thing. Anything hanging
        // off a command would be thrown away with it, so a prompt that carries files or
        // instructions is left to run as one.
        if attachments.isEmpty, instructions?.isEmpty != false,
           handleWindowCommand(text, sessionID: sessionID) {
            return
        }
        if attachments.isEmpty, instructions?.isEmpty != false,
           let question = SessionAside.question(in: text) {
            askAside(question, sessionID: sessionID)
            return
        }
        if attachments.isEmpty, instructions?.isEmpty != false,
           store.session(sessionID)?.agent.takesAdvisor == true,
           let argument = Self.advisorCommandArgument(text) {
            handleAdvisorCommand(argument, sessionID: sessionID)
            return
        }
        // The CLI refuses /plan in a headless run, so the app turns it into the setting it
        // stands for. The words after it, if any, are the prompt the plan is about.
        if store.session(sessionID)?.agent == .claudeCode,
           let planPrompt = Self.planCommandPrompt(text) {
            enterPlanMode(sessionID)
            guard !planPrompt.isEmpty || !attachments.isEmpty
                    || instructions?.isEmpty == false else { return }
            text = planPrompt
        }
        let queued = QueuedPrompt(
            text: text,
            attachments: attachments,
            customInstructions: instructions?.isEmpty == false ? instructions : nil,
            expansion: expansion(of: text, sessionID: sessionID),
            dictated: dictated,
            swarmNote: takeSwarmNote(sessionID))
        if (delivery ?? midTurnPromptDelivery()) == .now,
           steer(queued, sessionID: sessionID) { return }
        recordAddingIfMissing(sessionID).queue.append(queued)
        runQueue(sessionID)
    }

    // Makes the session a swarm's coordinator and sends the task as its next prompt. The
    // person's words go into the transcript as they wrote them; the agent is given the
    // coordinator's brief built around them. It waits its turn behind a turn that is
    // running, since the brief is the start of a piece of work and not a nudge to the
    // one under way. Returns why the swarm could not start, or nil when it did.
    package func startSwarm(task: String, attachments: [Attachment] = [], hints: Swarm.TeamHints,
                    sessionID: UUID) -> Swarm.Failure? {
        guard let beginSwarm, !isBeingRemoved(sessionID), store.session(sessionID) != nil else {
            return Swarm.Failure("This session cannot start a swarm.")
        }
        switch beginSwarm(task, hints, sessionID) {
        case .failure(let failure):
            return failure
        case .success(let brief):
            store.markSessionSeen(sessionID)
            store.setMarkedUnread(false, for: sessionID)
            recordAddingIfMissing(sessionID).queue.append(
                QueuedPrompt(text: task.trimmed, attachments: attachments, customInstructions: nil,
                             expansion: brief, swarmTask: true, swarmTeam: hints.summary))
            runQueue(sessionID)
            return nil
        }
    }

    // Asks the session's agent for a swarm brief written from its chat. It is a turn of the
    // conversation like any other, so the agent remembers it handed the work off when the
    // swarm's result comes back. The transcript keeps the short line, and the agent gets
    // the whole request. False when the session is gone or going.
    package func draftSwarmBrief(_ request: String, sessionID: UUID) -> Bool {
        guard !isBeingRemoved(sessionID), store.session(sessionID) != nil else { return false }
        store.markSessionSeen(sessionID)
        var prompt = QueuedPrompt(text: "Draft a brief for a swarm", attachments: [], customInstructions: nil,
                                  expansion: request, swarmNote: takeSwarmNote(sessionID))
        prompt.swarmBrief = true
        recordAddingIfMissing(sessionID).queue.append(prompt)
        runQueue(sessionID)
        return true
    }

    // Whether a prompt sent now would reach the agent inside the turn that is running.
    // Only a turn that is under way and still reading its input can take one; a turn
    // starting up, stopping, or parked on a background task cannot, and neither can a
    // summary run or a compaction.
    package func canSteer(_ sessionID: UUID) -> Bool {
        guard let record = records[sessionID], let turn = record.turn, !record.isBeingRemoved,
              turn.summary == nil, turn.agent.canSteer, !turn.stopRequested,
              record.compactNoticeID == nil else { return false }
        switch record.state {
        case .streaming, .stalled: break
        default: return false
        }
        return turn.connection?.hasActiveTurn ?? turn.acceptsInput
    }

    // Hands a prompt to the turn that is running, so the agent takes it at its next step
    // instead of after everything it had planned. Claude Code reads it off its open input
    // and Codex has a request for it. False when the turn cannot take it, and the prompt
    // then waits in the queue like any other.
    private func steer(_ prompt: QueuedPrompt, sessionID: UUID) -> Bool {
        guard canSteer(sessionID), let turn = records[sessionID]?.turn else { return false }
        let text = Self.prompt(prompt.prompt, with: prompt.attachments)
        let requestID: Int
        if let connection = turn.connection {
            guard let id = connection.steer(text) else { return false }
            requestID = id
        } else {
            guard Self.userMessageLine(text).map(turn.write) ?? false else { return false }
            turn.steeredSinceToolResult = true
            // Claude Code sends no reply to a steer, so the prompt is tracked under a
            // number of the turn's own until the agent is seen to move again.
            requestID = turn.nextLocalSteerID
            turn.nextLocalSteerID -= 1
        }
        SessionLog.note("prompt steered into the running turn", session: sessionID)
        var messageIDs: [UUID] = []
        for var message in prompt.transcriptMessages {
            if message.role == .user { message.steered = true }
            store.append(message, to: sessionID)
            messageIDs.append(message.id)
        }
        // The reply so far stays above the new prompt and what the agent says next goes
        // under it, so the transcript reads in the order things happened.
        let previousReplyID = turn.messageID
        removeReplyIfEmpty(turn, sessionID: sessionID)
        openFreshReply(turn, sessionID: sessionID)
        turn.steersInFlight[requestID] = SteerInFlight(
            prompt: prompt, messageIDs: messageIDs, replyID: turn.messageID,
            previousReplyID: previousReplyID)
        return true
    }

    // Undoes what a steer put in the transcript and queues its prompt to run as a turn of
    // its own instead.
    private func takeBack(_ steer: SteerInFlight, turn: Turn, sessionID: UUID) {
        for id in steer.messageIDs { store.removeMessage(id, from: sessionID) }
        if turn.messageID == steer.replyID,
           store.transcript(of: sessionID).first(where: { $0.id == steer.replyID })?.isEmpty ?? false {
            store.removeMessage(steer.replyID, from: sessionID)
            turn.messageID = steer.previousReplyID
        }
        records[sessionID]?.queue.insert(steer.prompt, at: 0)
    }

    // False when the session is gone or going, so the prompt was dropped.
    @discardableResult
    package func sendAppCommand(_ prompt: String, attachments: [Attachment] = [],
                        sessionID: UUID) -> Bool {
        guard !isBeingRemoved(sessionID), store.session(sessionID) != nil else { return false }
        store.markSessionSeen(sessionID)
        store.setMarkedUnread(false, for: sessionID)
        recordAddingIfMissing(sessionID).queue.append(QueuedPrompt(
            text: prompt,
            attachments: attachments,
            customInstructions: nil,
            isAppCommand: true))
        runQueue(sessionID)
        return true
    }

    // Starts the oldest waiting prompt, if the session is free to take it. A prompt that
    // cannot start yet stays at the head of the queue rather than being lost.
    package func runQueue(_ sessionID: UUID) {
        guard let record = records[sessionID], !record.isBeingRemoved else { return }
        // A turn that is only waiting on a background task has a live process with an
        // open pipe, so the next prompt goes straight down it instead of sitting behind
        // a timer that could run for a long while.
        if record.turn?.waitingOnTasks == true {
            injectQueued(sessionID)
            return
        }
        guard !record.state.isBusy,
              let next = record.queue.first,
              let session = store.session(sessionID) else { return }
        if next.summary == nil { record.continuable = nil }

        // Two agents sharing any direct project folder would edit the same files under
        // each other. Workspace sessions therefore conflict when any root overlaps.
        if let conflict = busySession(sharingDirectoryWith: session) {
            if store.sessionsShareDesignWorkflow(sessionID, conflict.session.id) {
                record.waitsForDesignWorkflowDirectory = true
                setState(.idle, for: sessionID)
                return
            }
            setState(.failed(
                "\"\(conflict.session.title)\" is already running in \(conflict.directory.abbreviatedPath). Sessions that share a folder cannot run at the same time - stop that one first, or use worktrees to run in parallel."),
                for: sessionID)
            return
        }
        record.waitsForDesignWorkflowDirectory = false

        record.queue.removeFirst()
        // The prediction belonged to the turn that has just ended, so starting another
        // one takes it away whether or not it was used. Forgetting the run it was asked
        // for is what stops a slow answer arriving afterwards and putting it back.
        if next.summary == nil {
            record.suggestion = nil
            suggestionRequests[sessionID] = nil
        }
        // Where the conversation stands right now, stamped on the prompt so it marks a
        // point that can be come back to.
        let checkpoint = ConversationCheckpoint(agent: session.agent,
                                                claudeSessionID: session.claudeSessionID,
                                                codexSessionID: session.codexSessionID,
                                                copilotSessionID: session.copilotSessionID,
                                                kiroSessionID: session.kiroSessionID,
                                                opencodeSessionID: session.opencodeSessionID)
        let titleSession = store.session(store.userFacingSessionID(for: sessionID)) ?? session
        // A note answering a window command is a message too, so whether a prompt has
        // been sent is asked of the transcript, not of `hasStarted`. Otherwise a session
        // opened with /advisor, /plan or /clear would never be given a title.
        let isFirstTurn = !next.isAppCommand && !hasHadPrompt(session) && !hasHadPrompt(titleSession)
            && titleSession.title == "New session"
        let ambition = next.isAppCommand || next.summary != nil
            ? nil : designAmbitionStep(sessionID)
        if let ambition { noteDesignAmbition(ambition, sessionID: sessionID) }
        for var message in next.transcriptMessages {
            if message.role == .user { message.checkpoint = checkpoint }
            store.append(message, to: sessionID)
        }
        let prompt = ambition?.changePrompt.map { "\($0)\n\n\(next.prompt)" } ?? next.prompt
        let avatarSequence = nextAvatarSequence(for: sessionID)
        launch(Self.prompt(prompt, with: next.attachments), attachments: next.attachments,
               sessionID: sessionID, avatarSequence: avatarSequence,
               canRetryWithoutResume: true, summary: next.summary,
               isFirstTurn: isFirstTurn)
    }

    private func hasHadPrompt(_ session: ChatSession) -> Bool {
        session.hasAgentConversation
            || store.transcript(of: session.id).contains { $0.role == .user }
    }

    // The level a Design turn is about to run with, next to the one the last Design turn
    // ran with, so a change made between turns can be marked and told to the agent.
    private struct DesignAmbitionStep {
        package let current: DesignAmbition
        package let previous: DesignAmbition?

        package var changePrompt: String? {
            guard let previous, previous != current else { return nil }
            return current.changePrompt(from: previous)
        }
    }

    private func designAmbitionStep(_ sessionID: UUID) -> DesignAmbitionStep? {
        guard let session = store.session(sessionID), session.isActivelyDesigning else { return nil }
        return DesignAmbitionStep(current: (session.settings?.designAmbition ?? catalog.designAmbition),
                                  previous: .valid(session.designAmbitionRan))
    }

    // The note goes in ahead of the prompt, so it sits above the turn it applies to.
    private func noteDesignAmbition(_ step: DesignAmbitionStep, sessionID: UUID) {
        store.setDesignAmbitionRan(step.current, for: sessionID)
        if let previous = step.previous, previous != step.current {
            store.append(ChatMessage(role: .system, text: step.current.changeNote(from: previous)),
                         to: sessionID)
        }
    }

    private func nextAvatarSequence(for sessionID: UUID) -> Int {
        let next = records[sessionID]?.nextAvatarSequence ?? 0
        recordAddingIfMissing(sessionID).nextAvatarSequence = next + 1
        return next
    }

    // The folder handed back is this session's own root as the person knows it, not the
    // symlink-resolved path the comparison ran on, so the message can name what they see.
    private func busySession(sharingDirectoryWith session: ChatSession)
        -> (session: ChatSession, directory: String)? {
        let directories = store.workingDirectories(for: session)
        guard !directories.isEmpty else { return nil }
        for other in records.filter({ $0.key != session.id && $0.value.turn != nil })
            .compactMap({ store.session($0.key) }) {
            let otherDirectories = resolvedWorkingDirectories(of: other)
            let shared = directories.first { directory in
                let resolved = Self.resolved(directory)
                return otherDirectories.contains { Self.overlaps(resolved, $0) }
            }
            if let shared { return (other, shared) }
        }
        return nil
    }

    private func resolvedWorkingDirectories(of session: ChatSession) -> [String] {
        store.workingDirectories(for: session).map(Self.resolved)
    }

    private nonisolated static func resolved(_ path: String) -> String {
        URL(fileURLWithPath: path).resolvingSymlinksInPath().path
    }

    // Leaves whatever has streamed in so far in place.
    package func stop(_ sessionID: UUID) {
        requestStop(sessionID)
    }

    // Only for the app going away. The transcripts are not given back because there is
    // nothing left to give them back to; the store writes out what is still pending as
    // part of the same shutdown.
    package func stopAll() {
        for (sessionID, record) in records where record.turn != nil { requestStop(sessionID) }
        // Over a copy of the keys: stopping a session's groups writes back to `records`,
        // which the live key view is a window onto.
        for sessionID in Array(records.keys) {
            stopStartedGroups(sessionID, reason: "app quitting")
        }
    }

    package func beginRemoval(_ sessionID: UUID) -> Bool {
        guard !state(sessionID).isBusy, !isBeingRemoved(sessionID) else { return false }
        recordAddingIfMissing(sessionID).isBeingRemoved = true
        return true
    }

    package func cancelRemoval(_ sessionID: UUID) {
        records[sessionID]?.isBeingRemoved = false
    }

    package func finishRemoval(_ sessionID: UUID) {
        stopStartedGroups(sessionID, reason: "session removed")
        codexContextRefreshes.removeValue(forKey: sessionID)?.task.cancel()
        records[sessionID] = nil
        composer.remove(sessionID)
        reviews.remove(sessionID)
        opinions.remove(sessionID)
        asides.dismiss(sessionID)
        designOpinions.dismiss(sessionID)
        canvasWidths[sessionID] = nil
    }

    // A stop kills the process wherever it had got to, so the transcript ends mid-sentence
    // or mid-command with nothing to say why. Left unmarked that reads as a crash, and the
    // session sitting idle underneath it reads as a broken one.
    private func noteStop(_ sessionID: UUID) {
        store.append(
            ChatMessage(role: .system, text: "Stopped. The turn ended before it finished."),
            to: sessionID)
        if store.session(sessionID)?.hasAgentConversation == true {
            recordAddingIfMissing(sessionID).continuable = .stoppedTurn
        }
    }

    // Marks the turn as on its way out and closes its input, which is what lets the CLI
    // end. Nothing is waiting on an answer from a turn that is stopping.
    private func beginStopping(_ turn: Turn, _ stop: Turn.Stop, sessionID: UUID) {
        turn.stop = stop
        records[sessionID]?.asked = []
        setState(.stopping, for: sessionID)
        turn.closeInput()
    }

    private func requestStop(_ sessionID: UUID, _ stop: Turn.Stop = .byHand) {
        guard let turn = records[sessionID]?.turn, !turn.stopRequested else { return }
        let reason = switch stop {
        case .forRetry: "stopping stalled turn for retry"
        case .failed: "stopping turn after runner failure"
        case .byHand: "stopped by hand"
        }
        SessionLog.note(reason, session: sessionID)
        beginStopping(turn, stop, sessionID: sessionID)
        CommandRunner.signalProcessGroup(turn.processGroup, signal: SIGTERM)
        let token = turn.token
        let processGroup = turn.processGroup
        Task {
            try? await Task.sleep(for: .milliseconds(500))
            guard self.turn(sessionID, token)?.stopRequested == true else { return }
            CommandRunner.signalProcessGroup(processGroup, signal: SIGKILL)
        }
    }

    // MARK: - Running one turn

    // Three steps: work out what the process is run with, start it and listen to it, then
    // hand it the prompt. Anything that stops the turn before its process exists is undone
    // here, so a turn that never ran leaves nothing behind.
    private func launch(_ prompt: String, attachments: [Attachment], sessionID: UUID, avatarSequence: Int,
                        canRetryWithoutResume: Bool,
                        summary: SummaryAttempt? = nil, isFirstTurn: Bool = false,
                        withoutAdvisor: Bool = false) {
        // Read the session again rather than passing it in: a retry runs after the stored
        // claudeSessionID has been cleared, and must not try to resume anything.
        guard let session = store.session(sessionID) else { return }
        guard store.project(session.projectID) != nil else {
            setState(.failed("This session's project is no longer in the app."), for: sessionID)
            return
        }
        let agent = session.agent
        guard let agentPath = catalog.executable(for: agent) else {
            setState(.failed(
                "Could not find \"\(agent.command)\" on PATH. Install the \(agent.title) CLI (\(agent.installHint)) and reopen the app."),
                for: sessionID)
            return
        }
        let workingDirectories = store.workingDirectories(for: session)
        guard let workingDirectory = workingDirectories.first else {
            setState(.failed("This session has no working directory."), for: sessionID)
            return
        }
        if let missing = workingDirectories.first(where: { path in
            var isDirectory: ObjCBool = false
            return !FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory)
                || !isDirectory.boolValue
        }) {
            setState(.failed("\(missing) no longer exists."), for: sessionID)
            return
        }

        // A turn writes into the conversation for as long as it runs, whether or not
        // anyone has it open, so the transcript is held until this turn is done with it.
        store.hold(sessionID, for: .running)

        // Where the tree stands before the turn touches it. Without this the turn's first
        // call would be credited with everything that changed since the last one ended,
        // which is whatever was edited by hand in between.
        if let git = Git.tool() {
            TreeSnapshots.shared.baseline(at: workingDirectory, using: git)
        }
        // Before the reply opens, so the note reads above the answer it explains.
        let advisorDrop = withoutAdvisor ? nil : advisorDrop(for: session)
        if let advisorDrop, summary == nil {
            noteDroppedAdvisor(advisorDrop.advisor, reason: advisorDrop.reason, sessionID: sessionID)
        }

        // Summaries belong to the session title or recap card, so their replies stay
        // private to the turn.
        let reply = ChatMessage(role: .assistant)
        if summary == nil { store.append(reply, to: sessionID) }

        // Takes back everything above: the empty reply and the hold on the transcript,
        // then says why the turn did not run.
        func fail(_ message: String) {
            if summary == nil { store.removeMessage(reply.id, from: sessionID) }
            store.release(sessionID, for: .running)
            setState(.failed(message), for: sessionID)
        }

        let plan: TurnPlan
        do {
            plan = try turnPlan(for: session, prompt: prompt, attachments: attachments,
                                workingDirectories: workingDirectories,
                                // A recap or a title is the app talking to itself, so
                                // there is no next prompt for it to predict.
                                suggestsPrompts: summary == nil && agent.predictsPrompts
                                    && promptSuggestionsEnabled(),
                                withoutAdvisor: withoutAdvisor || advisorDrop != nil)
        } catch {
            fail(error.localizedDescription)
            return
        }

        let turn: Turn
        do {
            turn = try spawn(plan, agentPath: agentPath, workingDirectory: workingDirectory,
                             messageID: reply.id, attachments: attachments,
                             avatarSequence: avatarSequence,
                             canRetryWithoutResume: canRetryWithoutResume,
                             summary: summary, sessionID: sessionID)
        } catch {
            SessionLog.note("could not start: \(error.localizedDescription)", session: sessionID)
            fail("Could not start \(agent.title): \(error.localizedDescription)")
            return
        }

        turn.isFirstTurn = isFirstTurn
        turn.promptAsWritten = prompt
        turn.withoutAdvisor = withoutAdvisor || advisorDrop != nil
        turn.advisor = plan.advisor.model
        // A launch that leaves the advisor to Claude's settings names no model, but the
        // settings may, and the row for a consultation reads better saying which.
        turn.consultedModel = plan.advisor == .claudeSetting
            ? claudeSavedAdvisor(for: session).model : plan.advisor.model
        turn.mainModel = plan.mainModel
        turn.configFolder = plan.historyDirectory
        recordAddingIfMissing(sessionID).turn = turn
        // Read as the turn starts, which is long before the agent could make a commit.
        Task { [weak turn] in
            var heads: [String: String] = [:]
            for directory in workingDirectories {
                heads[directory] = await GitInspector.head(at: directory)
            }
            turn?.startHeads = heads
        }
        // Read from the folders this turn's Claude reads, which for an imported session can
        // be a history folder the app itself was not started with. The files are read off
        // the main thread, since every turn does this.
        if agent == .claudeCode, summary == nil {
            let configDirectory = plan.historyDirectory.map { URL(fileURLWithPath: $0) }
                ?? agent.configDirectory()
            Task { [weak self] in
                let verbs = await Task.detached {
                    ClaudeSpinnerVerbs.load(configDirectory: configDirectory, lead: workingDirectory)
                }.value
                guard let record = self?.records[sessionID], record.spinnerVerbs != verbs else { return }
                record.spinnerVerbs = verbs
            }
        }
        if let presetSessionID = plan.presetSessionID {
            turn.agentSessionID = presetSessionID
            store.setAgentSessionID(presetSessionID, agent: agent, for: sessionID)
        }
        setState(.starting, for: sessionID)
        startStallWatchdog(turn, sessionID: sessionID)
        SessionLog.note("starting \(agent.command) arguments=\(plan.arguments.count)"
                        + (agent.takesAdvisor ? " advisor=\(plan.advisorLogWord)" : ""),
                        session: sessionID)
        handOver(plan.prompt, to: turn, sessionID: sessionID)
    }

    // What one turn's process is started with, worked out before anything is spawned.
    private struct TurnPlan {
        package let agent: AgentKind
        package let arguments: [String]
        // The prompt as the agent receives it, which on a first turn carries the
        // workspace's other roots as well.
        package let prompt: String
        // The conversation the turn was told to pick up, if there was one.
        package let resumeSessionID: String?
        package var resumed: Bool { resumeSessionID != nil }
        // The id a new conversation was told to use, for agents given one up front. Saved
        // as soon as the process starts: the stream only confirms it at the very end.
        package var presetSessionID: String? = nil
        // Whether the CLI was asked to predict the next prompt, which it also needs
        // saying in its environment.
        package var suggestsPrompts = false
        package var serverLaunch: AgentServerLaunch?
        package var historyDirectory: String?
        // What the launch does about the advisor, and what it changes in the environment
        // for that.
        package var advisor: AdvisorChoice.Resolved = .claudeSetting
        package var droppedAdvisor: String?
        package var environmentChanges: (set: [String: String], remove: [String]) = ([:], [])
        package var mainModel: String?

        // How the advisor reads in the log: the model, off, dropped or Claude's setting.
        package var advisorLogWord: String {
            if droppedAdvisor != nil { return "dropped" }
            switch advisor {
            case .claudeSetting: return "claude"
            case .off: return "off"
            case .model(let id): return id
            }
        }
    }

    private func turnPlan(for session: ChatSession, prompt: String, attachments: [Attachment],
                          workingDirectories: [String],
                          suggestsPrompts: Bool, withoutAdvisor: Bool = false) throws -> TurnPlan {
        let agent = session.agent
        let resume = session.agentSessionID(for: agent).flatMap { $0.isEmpty ? nil : $0 }
        let promptForAgent = resume == nil ? workspacePrompt(prompt, session: session)
                                           : prompt
        let presetSessionID = agent == .copilot && resume == nil
            ? UUID().uuidString.lowercased() : nil
        let projectDirectories = Array(workingDirectories.dropFirst())
        let attachmentDirectories = Self.directoriesOutside(workingDirectories, for: attachments)
        let designArtifact = session.isActivelyDesigning
            ? store.designArtifactURL(for: session) : nil
        let implementationReference = session.isImplementingDesign
            ? store.implementationDesignDirectory(for: session) : nil
        if let directory = designArtifact?.deletingLastPathComponent() {
            do {
                try FileManager.default.createDirectory(at: directory,
                                                        withIntermediateDirectories: true)
            } catch {
                throw Failure("Could not prepare the design canvas: \(error.localizedDescription)")
            }
        }
        let designDirectories = designArtifact.map { [$0.deletingLastPathComponent().path] } ?? []
        let referenceDirectories = implementationReference.map { [$0.path] } ?? []
        let swarm = swarmLaunch(session.id)
        let boards = messageBoardLaunch(session.id)
        let additionalDirectories = (
            projectDirectories + attachmentDirectories + designDirectories
                + referenceDirectories + (swarm?.readableDirectories ?? [])
                + (swarm?.scratchDirectory.map { [$0] } ?? []) + session.grantedDirectories
        ).uniqued()
        let writableRoots = (additionalDirectories + store.gitMetadataDirectories(for: session)).uniqued()
        var acpServers = agent.speaksACP
            ? ACPMCPServer.handedTo(session.settings ?? SessionSettings(),
                                    from: configs?.servers ?? [], agent: agent,
                                    resolve: { ProcessManager.resolve($0) })
            : []
        if agent.speaksACP, let swarm {
            acpServers.append(ACPMCPServer(name: SwarmBoardServer.serverName, url: swarm.url, transport: "http"))
        }
        if agent.speaksACP, let boards {
            acpServers.append(ACPMCPServer(name: MessageBoardTools.serverName, url: boards.url, transport: "http"))
        }
        let roleSystemPrompt = designArtifact.map {
            AgentInstructions.designSystemPrompt(artifactURL: $0,
                                    canvasWidth: canvasWidths[session.id],
                                    ambition: (session.settings?.designAmbition ?? catalog.designAmbition))
        } ?? implementationReference.map(AgentInstructions.implementationSystemPrompt)
        let systemPrompt = [roleSystemPrompt, swarm?.systemPrompt, boards?.systemPrompt].compactMap { $0 }
        let configuration = AgentLaunchConfiguration(
            agent: agent,
            settings: session.settings ?? SessionSettings(),
            defaults: catalog.defaults(for: agent),
            // A pasted screenshot or a file picked from anywhere on disk sits outside the
            // folder the agent runs in, and reading outside it needs saying so up front.
            addDirectories: additionalDirectories,
            writableRoots: writableRoots,
            resume: resume,
            newSessionID: presetSessionID,
            prompt: promptForAgent,
            additionalSystemPrompt: systemPrompt.isEmpty ? nil : systemPrompt.joined(separator: "\n\n"),
            suggestsPrompts: suggestsPrompts,
            discovered: catalog.discoveredModels[agent],
            acpMCPServers: acpServers,
            costBaseline: resume.flatMap { session.usage?.reportedCostTotals?[$0] } ?? 0,
            swarmBoardURL: swarm?.url,
            messageBoardURL: boards?.url,
            withoutAdvisor: withoutAdvisor)
        // Kiro and OpenCode have no one-shot streaming mode, so they always run as a
        // session server.
        // A member's temporary files go to its scratch folder, which the app clears when
        // the member leaves the swarm.
        var environmentChanges = configuration.environmentChanges
        if let scratch = swarm?.scratchDirectory { environmentChanges.set["TMPDIR"] = scratch }
        let serverLaunch = (persistentAgentSessions || agent.speaksACP) && agent != .claudeCode
            ? try AgentServerLaunch(configuration: configuration, directory: workingDirectories[0]) : nil
        return TurnPlan(agent: agent, arguments: serverLaunch?.arguments ?? configuration.arguments, prompt: promptForAgent,
                        resumeSessionID: resume, presetSessionID: presetSessionID,
                        suggestsPrompts: suggestsPrompts, serverLaunch: serverLaunch,
                        historyDirectory: historyDirectory(for: session),
                        advisor: configuration.advisor,
                        droppedAdvisor: configuration.droppedAdvisor,
                        environmentChanges: environmentChanges,
                        mainModel: configuration.model)
    }

    // The config folder an imported session's CLI is pointed at, when it is not the one
    // the app runs with.
    private func historyDirectory(for session: ChatSession) -> String? {
        session.importedOrigin.flatMap {
            $0.agent == session.agent ? $0.historyOverride() : nil
        }
    }

    // MARK: - Advisor

    // Where a Claude session's own settings files are read from, or nil for an agent
    // without an advisor.
    package func claudeSettingsPlace(for session: ChatSession) -> AgentCatalog.ClaudeSettingsPlace? {
        guard session.agent.takesAdvisor else { return nil }
        let configDirectory = historyDirectory(for: session) ?? session.agent.configDirectory().path
        return .init(configDirectory: configDirectory,
                     lead: store.workingDirectories(for: session).first)
    }

    // What a session's advisor resolves to once Claude Code's own setting is looked up,
    // as far as it has been read.
    package func claudeSavedAdvisor(for session: ChatSession) -> AdvisorChoice.Saved {
        claudeSettingsPlace(for: session).map { catalog.claudeSavedAdvisor(at: $0) } ?? .unknown
    }

    // Why a session's advisor will not be sent on its next launch, when it will not: the
    // installed Claude Code is too old for it, or Claude Code already refused it under
    // this login. Nil when the advisor goes out as asked, or none was asked for.
    private func advisorDrop(for session: ChatSession) -> (advisor: String, reason: String)? {
        let agent = session.agent
        let settings = session.settings ?? SessionSettings()
        guard let advisor = AdvisorChoice.resolved(session: settings.advisorModel,
                                                   appDefault: catalog.defaults(for: agent).advisorModel,
                                                   agent: agent).model else { return nil }
        if let tooOld = catalog.advisorTooOldNote(for: agent) { return (advisor, tooOld) }
        // Read now rather than trusted from the last reading: Claude applies its settings'
        // variables after the app has set up the environment, so the flag would be ignored
        // and the pill would claim an advisor that never runs.
        if let place = claudeSettingsPlace(for: session),
           catalog.readClaudeAdvisorNow(at: place) == .disabled {
            return (advisor, "\(agent.title)'s settings set \(AdvisorChoice.disablingVariable) in their env, which switches the advisor off. Take it out of those settings to use one.")
        }
        let model = ModelChoice.valid(settings.model, for: agent,
                                      discovered: catalog.discoveredModels[agent])
        guard let refusal = catalog.advisorRefusal(advisor, mainModel: model,
                                                   configFolder: historyDirectory(for: session))
        else { return nil }
        return (advisor, Self.advisorRefusalReason(refusal, advisor: advisor, agent: agent))
    }

    package nonisolated static func advisorRefusalReason(_ refusal: AdvisorChoice.Refusal, advisor: String,
                                                 agent: AgentKind) -> String {
        let name = ModelChoice.shortName(of: advisor)
        return switch refusal {
        case .advisor:
            "\(agent.title) would not use \(name) as an advisor on this account. Pick it again from the model menu to try once more."
        case .mainModel:
            "This session's model does not take an advisor. Pick another model, or pick the advisor again to try once more."
        case .unknownFlag:
            "This version of \(agent.title) has no advisor. It needs \(AgentKind.advisorMinimumVersion) or newer."
        }
    }

    // Said once for each advisor a session is left without, so a run of turns does not
    // repeat it.
    private func noteDroppedAdvisor(_ advisor: String, reason: String, sessionID: UUID) {
        let record = recordAddingIfMissing(sessionID)
        guard record.notedDroppedAdvisor != advisor else { return }
        record.notedDroppedAdvisor = advisor
        note("Running without the \(ModelChoice.shortName(of: advisor)) advisor. \(reason)",
             sessionID: sessionID)
    }

    // Said when Claude Code left the advisor out of a turn because it ranks below the
    // session's model, which the app cannot always foresee: a session on Claude's default
    // model, or an advisor named in Claude's own settings. Once for each pairing, so a run
    // of turns does not repeat it, and after the turn rather than inside its reply.
    private func noteUnusedAdvisor(in stderr: String, sessionID: UUID) {
        guard let pair = AdvisorChoice.unusedPair(in: stderr) else { return }
        let record = recordAddingIfMissing(sessionID)
        let key = "\(pair.advisor)|\(pair.model)"
        guard record.notedUnusedAdvisor != key else { return }
        record.notedUnusedAdvisor = key
        note("\(AdvisorChoice.cannotAdvise(pair.advisor, pair.model)), so this turn ran without an advisor. An advisor has to be at least as capable as the session's model.",
             sessionID: sessionID)
    }

    // How Claude Code refused this advisor for this session's login, if it did, so the
    // next launch goes without it. `.mainModel` means the session's model was refused,
    // whichever advisor is asked for.
    package func advisorRefusal(_ advisor: String, in session: ChatSession) -> AdvisorChoice.Refusal? {
        let model = ModelChoice.valid(session.settings?.model, for: session.agent,
                                      discovered: catalog.discoveredModels[session.agent])
        return catalog.advisorRefusal(advisor, mainModel: model,
                                      configFolder: historyDirectory(for: session))
    }

    // Sets the session's own advisor, nil to follow the app default. Every pick, the one
    // already set included, also tells the app to forget the advisors Claude Code refused,
    // since picking again is how to try once more after fixing the cause. A pick in a
    // session with nothing in it leaves no note: there is no turn to set the change
    // against, and the pill shows it. Returns whether the setting changed.
    @discardableResult
    package func setAdvisor(_ value: String?, sessionID: UUID, alwaysNotes: Bool = false) -> Bool {
        let retries = catalog.forgetAdvisorRefusals()
        records[sessionID]?.notedDroppedAdvisor = nil
        records[sessionID]?.notedUnusedAdvisor = nil
        guard let session = store.session(sessionID) else { return false }
        var settings = session.settings ?? SessionSettings()
        let value = AdvisorChoice.valid(value)
        guard settings.advisorModel != value else {
            // The same pick again after a refusal is a retry, which should leave a trace.
            if retries, !store.transcript(of: sessionID).isEmpty,
               let advisor = AdvisorChoice.resolved(session: value,
                                                    appDefault: catalog.defaults(for: session.agent).advisorModel,
                                                    agent: session.agent).model {
                note("\(session.agent.title) will be asked for the \(ModelChoice.shortName(of: advisor)) advisor again from your next prompt.",
                     sessionID: sessionID)
            }
            return false
        }
        settings.advisorModel = value
        store.setSettings(settings, for: sessionID)
        if alwaysNotes || !store.transcript(of: sessionID).isEmpty {
            note("Advisor changed to \(advisorDescription(of: session, choice: value)).",
                 sessionID: sessionID)
        }
        return true
    }

    // How a session's advisor reads in a sentence, the app default spelled out.
    package func advisorDescription(of session: ChatSession, choice: String?) -> String {
        let agent = session.agent
        let appDefault = catalog.defaults(for: agent).advisorModel
        let title = AdvisorChoice.title(of: AdvisorChoice.resolved(session: choice,
                                                                   appDefault: appDefault,
                                                                   agent: agent),
                                        saved: claudeSavedAdvisor(for: session))
        return AdvisorChoice.valid(choice) == nil ? "the Code Station default (\(title))" : title
    }

    // The word typed after /advisor, which may be none, or nil when the text is not the
    // command.
    package nonisolated static func advisorCommandArgument(_ text: String) -> String? {
        let line = text.trimmed
        guard line.lowercased().hasPrefix("/advisor") else { return nil }
        let rest = line.dropFirst("/advisor".count)
        guard rest.isEmpty || rest.first?.isWhitespace == true else { return nil }
        return String(rest).trimmed
    }

    // Claude Code's own /advisor saves the pick to the person's Claude settings for every
    // session they ever start, while this session's flag would still win. So the app
    // answers it for this session alone, always with a note.
    private func handleAdvisorCommand(_ argument: String, sessionID: UUID) {
        guard let session = store.session(sessionID) else { return }
        let agent = session.agent
        let words = AdvisorChoice.commandWords.joined(separator: ", ")
        let current = advisorDescription(of: session, choice: session.settings?.advisorModel)
        if argument.isEmpty {
            note("The advisor is \(current). Type /advisor followed by one of \(words) to change it for this session.",
                 sessionID: sessionID)
            return
        }
        if let tooOld = catalog.advisorTooOldNote(for: agent) {
            note(tooOld, sessionID: sessionID)
            return
        }
        if state(sessionID).isBusy {
            note("The advisor cannot be changed while a turn is running. Stop it first, or change it once the turn ends.",
                 sessionID: sessionID)
            return
        }
        let word = argument.lowercased()
        let value: String?
        if word == "default" {
            value = nil
        } else if let valid = AdvisorChoice.valid(word) {
            value = valid
        } else {
            note("\"\(argument)\" is not an advisor. Use one of \(words).", sessionID: sessionID)
            return
        }
        // The menu does not offer one that ranks below the session's model, so neither
        // does the command.
        if let value, let model = session.settings?.model,
           AdvisorChoice.isNeverAttached(advisor: value, to: model) {
            note("\(AdvisorChoice.cannotAdvise(value, model)): an advisor has to be at least as capable as the session's model. Pick a stronger advisor, or change the model first.",
                 sessionID: sessionID)
            return
        }
        if !setAdvisor(value, sessionID: sessionID, alwaysNotes: true) {
            note("The advisor is already \(current).", sessionID: sessionID)
        }
    }

    // Starts the process and wires up everything that listens to it: the two output
    // pipes, batched onto the main actor, and the watch for its exit.
    private func spawn(_ plan: TurnPlan, agentPath: String, workingDirectory: String,
                       messageID: UUID, attachments: [Attachment], avatarSequence: Int,
                       canRetryWithoutResume: Bool, summary: SummaryAttempt?,
                       sessionID: UUID) throws -> Turn {
        var env = ProcessManager.environment()
        if let directory = plan.historyDirectory {
            env[plan.agent.historyEnvironmentVariable] = directory
        }
        if plan.suggestsPrompts { env["CLAUDE_CODE_ENABLE_PROMPT_SUGGESTION"] = "1" }
        for name in plan.environmentChanges.remove { env[name] = nil }
        env.merge(plan.environmentChanges.set) { $1 }
        env.merge(plan.serverLaunch?.environment ?? [:]) { $1 }

        let out = try ProcessPipe()
        let errors = try ProcessPipe()

        // The prompt goes in as a JSON line on stdin rather than as an argument, and the
        // pipe stays open for the rest of the turn: it is the way back for the answers to
        // whatever the agent asks. Prompts are not read as flags there either, which an
        // argument starting with a dash would be.
        let input = try ProcessPipe()
        POSIX.ignoreBrokenPipe(on: input.fileHandleForWriting.fileDescriptor)
        // A turn ends when this input pipe closes, so these are the descriptors a stray
        // copy in some other process strands: the CLI would wait on a stream that still
        // has a writer and the turn would never come back.
        CommandRunner.closeOnExec(out, errors, input)

        let processGroup: pid_t
        do {
            processGroup = try CommandRunner.spawnIsolatedProcess(
                executable: agentPath,
                arguments: plan.arguments,
                currentDirectory: URL(fileURLWithPath: workingDirectory),
                environment: env,
                standardInput: input.fileHandleForReading.fileDescriptor,
                standardOutput: out.fileHandleForWriting.fileDescriptor,
                standardError: errors.fileHandleForWriting.fileDescriptor,
                descriptorsToClose: [
                    input.fileHandleForWriting.fileDescriptor,
                    out.fileHandleForReading.fileDescriptor,
                    errors.fileHandleForReading.fileDescriptor,
                ])
        } catch {
            for handle in [input.fileHandleForReading, input.fileHandleForWriting,
                           out.fileHandleForReading, out.fileHandleForWriting,
                           errors.fileHandleForReading, errors.fileHandleForWriting] {
                try? handle.close()
            }
            throw error
        }
        try? input.fileHandleForReading.close()
        try? out.fileHandleForWriting.close()
        try? errors.fileHandleForWriting.close()

        let agent = plan.agent
        let turn = Turn(processGroup: processGroup, agent: agent, messageID: messageID,
                        input: input, output: out, errorOutput: errors,
                        prompt: plan.prompt, workingDirectory: workingDirectory,
                        attachments: attachments, resumedFrom: plan.resumeSessionID,
                        avatarSequence: avatarSequence,
                        canRetryWithoutResume: canRetryWithoutResume,
                        summary: summary)
        let token = turn.token
        let runner = self
        let buffer = LineBuffer()
        let stream = StreamBatcher()

        let connection = plan.serverLaunch.map { launch in
            AgentSessionConnection(launch: launch) { data in
                do {
                    try input.fileHandleForWriting.write(contentsOf: data)
                    return true
                } catch { return false }
            }
        }
        turn.connection = connection
        let parser = AgentStreamParser(agent: agent, projectPath: workingDirectory)
        let parseLine: @Sendable (String) -> [StreamEvent] = { line in
            let events = parser.parse(line)
            let detail = events.isEmpty
                ? "stream event ignored bytes=\(line.utf8.count)"
                : events.map(\.logSummary).joined(separator: ", ")
            SessionLog.note("< \(detail)", session: sessionID)
            return events
        }

        // Stream reads arrive far faster than the UI needs them, so a read that changed
        // something asks for one flush a beat later rather than redrawing on every chunk.
        let scheduleFlush: @Sendable () -> Void = {
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(40))
                runner.flush(stream, sessionID: sessionID, token: token)
            }
        }

        out.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty else {
                handle.readabilityHandler = nil
                SessionLog.note("stdout closed", session: sessionID)
                let tail = buffer.flush().flatMap(parseLine)
                if stream.append(events: tail, stdoutClosed: true) {
                    scheduleFlush()
                }
                return
            }
            let events = connection?.receive(data) ?? buffer.lines(from: data).flatMap(parseLine)
            if connection != nil, !events.isEmpty {
                SessionLog.note("< " + events.map(\.logSummary).joined(separator: ", "), session: sessionID)
            }
            // Even a line that means nothing to the app proves the CLI is alive, so the
            // clock moves on the read rather than on the events it turned into.
            if stream.append(events: events, stdoutActivity: true) {
                scheduleFlush()
            }
        }

        errors.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty else {
                handle.readabilityHandler = nil
                SessionLog.note("stderr closed", session: sessionID)
                if stream.append(stderrClosed: true) {
                    scheduleFlush()
                }
                return
            }
            let chunk = String(decoding: data, as: UTF8.self)
            SessionLog.note("stderr bytes=\(data.count)", session: sessionID)
            if stream.append(stderr: chunk) {
                scheduleFlush()
            }
        }

        turn.memoryGuard = SessionMemoryGuard(processGroup: processGroup,
                                              limit: memoryLimit(),
                                              registry: .tasks) {
            violation in
            SessionLog.note(
                "memory limit exceeded bytes=\(violation.bytes) limit=\(violation.limit) "
                    + "largestPID=\(violation.largestPID) largestBytes=\(violation.largestBytes) "
                    + "largestName=\(violation.largestProcessName?.debugDescription ?? "unknown")",
                session: sessionID)
            Task { @MainActor in
                runner.memoryLimitExceeded(sessionID, token: token, violation: violation)
            }
        }
        if turn.memoryGuard == nil {
            SessionLog.note("memory guard could not attach to process \(processGroup)",
                            session: sessionID)
        }

        // Runs on the watch's queue, so it must not inherit this method's main-actor
        // isolation: a closure that did would trap the moment the process exits.
        turn.exitMonitor = ProcessExitWatch.start(
            pid: processGroup, queue: DispatchQueue.global(qos: .userInitiated)
        ) { @Sendable in
            let status = CommandRunner.waitForExit(of: processGroup)
            let stopped = CommandRunner.ensureProcessGroupStopped(processGroup)
            SessionLog.note(
                stopped ? "exited with status \(status)"
                        : "process group \(processGroup) survived SIGKILL",
                session: sessionID)
            Task { @MainActor in
                if stopped {
                    runner.processExited(sessionID, token: token, status: status)
                } else {
                    runner.processGroupDidNotStop(sessionID, token: token)
                }
            }
        }
        if let connection {
            turn.taskRefresh = Task { [weak self, taskRefreshInterval] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: taskRefreshInterval)
                    guard !Task.isCancelled else { return }
                    if !connection.refreshTasks() {
                        self?.requestStop(sessionID, .failed("Could not refresh the agent's background tasks."))
                        return
                    }
                }
            }
        }
        return turn
    }

    // The prompt is the first thing down the process's stdin. A prompt that cannot be
    // handed over leaves a process with nothing to do, so the turn is stopped there.
    private func handOver(_ prompt: String, to turn: Turn, sessionID: UUID) {
        let sent: Bool
        if let connection = turn.connection {
            sent = connection.start(prompt)
        } else {
            switch turn.agent {
            case .claudeCode:
                sent = Self.userMessageLine(prompt).map(turn.write) ?? false
            case .codex:
                // Codex reads the prompt off stdin until the pipe closes, and nothing
                // ever goes back down it: there are no questions to answer mid-turn.
                sent = turn.write(Data((prompt + "\n").utf8))
                if sent { turn.closeInput() }
            case .copilot:
                // Copilot was given the prompt as an argument, and it waits for stdin to
                // close before it starts, so the pipe is shut straight away.
                sent = true
                turn.closeInput()
            case .kiro, .opencode:
                // Only reached without a session server, which ACP agents always have.
                sent = false
            }
        }
        guard sent else {
            requestStop(sessionID, .failed(
                "Could not start \(turn.agent.title): the prompt could not be handed over."))
            return
        }
    }

    // Additional roots grant access but do not make their repository instructions part
    // of the lead project's discovery chain. The first turn names every root and asks
    // the agent to load local guidance before it edits an attached project.
    private func workspacePrompt(_ prompt: String, session: ChatSession) -> String {
        let rows = store.checkoutProjects(for: session).enumerated().compactMap { pair -> String? in
            let (index, checkout) = pair
            guard let project = store.project(checkout.projectID) else { return nil }
            let path = checkout.worktreePath ?? project.path
            return "- \(index == 0 ? "Lead" : "Attached") \(project.name): \(path)"
        }
        guard rows.count > 1 else { return prompt }
        // No project leads when the session works in the workspace's own folder. The
        // projects are there to be read, and are only changed when the person asks.
        let ownFolder = store.project(session.projectID)?.kind == .workspaceHome
        let context = ownFolder
            ? """
            This is a multi-project workspace with no lead project. Your working directory is
            a folder of the workspace's own. These project roots are attached for context:
            \(rows.dropFirst().joined(separator: "\n"))

            Read them freely. Change files in one only when asked to, and first read the AGENTS.md or CLAUDE.md files that apply inside it.
            """
            : """
            This is a multi-project workspace. The lead project is your working directory.
            The other project roots are available to the same session:
            \(rows.joined(separator: "\n"))

            Before editing an attached project, read the AGENTS.md or CLAUDE.md files that apply inside it.
            """
        return context + "\n\n" + prompt
    }

    private struct Failure: LocalizedError {
        package let what: String
        package init(_ what: String) { self.what = what }
        package var errorDescription: String? { what }
    }

    // What the CLI expects on stdin in streaming mode: one JSON line holding a whole user
    // message.
    private static func userMessageLine(_ text: String) -> Data? {
        let message: [String: Any] = [
            "type": "user",
            "message": ["role": "user", "content": [["type": "text", "text": text]]],
        ]
        guard var line = try? JSONSerialization.data(withJSONObject: message) else { return nil }
        line.append(0x0A)
        return line
    }

    // What an agent said, cut down to the one line its row can hold. The whole of it is
    // written back to the transcript on every update, so only what can be read is kept.
    private static let statusLimit = 200

    private static func statusLine(_ text: String) -> String? {
        let line = text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard !line.isEmpty else { return nil }
        return line.count > statusLimit ? String(line.prefix(statusLimit)) + "…" : line
    }

    // MARK: - Applying the stream
    //
    // Every callback is matched against the live turn's token. A handler already in
    // flight on a background queue when a turn is stopped would otherwise land on the
    // next turn for the same session and pollute it.

    private func turn(_ sessionID: UUID, _ token: UUID) -> Turn? {
        guard let turn = records[sessionID]?.turn, turn.token == token else { return nil }
        return turn
    }

    // What a call left on disk, for the calls that do not say. Claude Code reports the
    // strings an edit swapped and nothing whatsoever about a file written through the
    // shell, so the only witness to that is the working tree, and the only moment it can
    // be read is now: the next call will write over it.
    //
    // The answer lands a beat later, after the row is already on screen. An edit that
    // carries its own diff is measured too, and its answer thrown away - without that,
    // the next call would inherit the edit's changes as its own. Codex can report several
    // paths without diffs in one finished item. They share one snapshot, then each row
    // selects its own file from that measured patch.
    //
    // Nothing here asks whether the turn is still running. A turn's last act is very often
    // to write, and it ends the moment the writing call reports in, so a change that had to
    // wait for the turn would be the one change most worth having. What the answer belongs
    // to is a call inside a message, and both of those outlive the turn that made them.
    private func noteWhatWasWritten(by toolID: String, named name: String,
                                    describesOwnChange: Bool,
                                    fallbackEditIDs: [String] = [], turn: Turn,
                                    sessionID: UUID) {
        guard TreeSnapshots.measures(name), let git = Git.tool() else { return }
        let messageID = turn.messageID
        TreeSnapshots.shared.change(at: turn.workingDirectory, using: git) { [store] change in
            guard let change else { return }
            store.updateMessage(messageID, in: sessionID) { message in
                if !fallbackEditIDs.isEmpty {
                    // Without a patch there is no way to divide the total between rows.
                    // Keep the group total on its first row rather than repeat it on all
                    // of them as though each file made the whole change.
                    let recipients = change.patch == nil
                        ? Array(fallbackEditIDs.prefix(1)) : fallbackEditIDs
                    let ids = Set(recipients)
                    for i in message.tools.indices where ids.contains(message.tools[i].id) {
                        message.tools[i].written = change
                    }
                } else if !describesOwnChange,
                          let i = message.tools.firstIndex(where: { $0.id == toolID }) {
                    message.tools[i].written = change
                }
            }
        }
    }

    // The main loop only moves on once its advisor has answered, so a consultation still
    // open when it speaks or calls again is one whose answer came in a shape the app did
    // not read. It is closed with a sentence saying so rather than as reviewed, since the
    // answer may as well have been an error. Left open, its row would count up for the
    // rest of the turn and the turn would never read as stalled.
    private func closeOpenConsultations(_ turn: Turn, sessionID: UUID) {
        let open = Set((records[sessionID]?.runningTools ?? [])
            .filter { $0.isAdvisor && $0.parentID == nil }.map(\.id))
        guard !open.isEmpty else { return }
        records[sessionID]?.runningTools.removeAll { open.contains($0.id) }
        store.updateMessage(turn.messageID, in: sessionID) { message in
            for i in message.tools.indices
            where open.contains(message.tools[i].id) && message.tools[i].result == nil {
                message.tools[i].result = StreamEvent.advisorUnread
                message.tools[i].finishedAt = Date()
            }
        }
    }

    private func apply(_ events: [StreamEvent], sessionID: UUID, token: UUID) {
        guard let turn = turn(sessionID, token) else { return }
        let completedToolIDs = Set(events.compactMap { event -> String? in
            guard case .toolResult(let id, _, _, _) = event else { return nil }
            return id
        })
        let instantEdits = events.compactMap { event -> ToolUse? in
            guard case .toolUse(let tool) = event, completedToolIDs.contains(tool.id),
                  ToolUse.editTools.contains(tool.name)
            else { return nil }
            return tool
        }
        let instantEditIDs = Set(instantEdits.map(\.id))
        let firstInstantEditID = instantEdits.first?.id
        let fallbackEditIDs = instantEdits.filter { !$0.describesOwnChange }.map(\.id)
        turn.lastActivity = Date()
        if case .stalled = state(sessionID) {
            setState(.streaming, for: sessionID)
        }
        for event in StreamEvent.mergingChunks(events) {
            if event.isAnswering {
                turn.answered = true
                records[sessionID]?.hasFinishedResponse = false
                // The agent moving on after a steer is the only word Claude Code gives
                // that the prompt reached it.
                for key in turn.steersInFlight.keys { turn.steersInFlight[key]?.answered = true }
            }
            switch event {
            case .initialized(let claudeSessionID):
                // The turn a steer was waiting for has begun, so it runs like any other:
                // it can stall, and it owes a result of its own.
                if let wait = turn.followOnWait {
                    wait.cancel()
                    turn.followOnWait = nil
                    turn.receivedCompletion = false
                }
                // Saved right away, before the turn can fail: this id is what resuming
                // needs, so losing it would strand the conversation. A stop already on its
                // way is the exception. The process is about to be killed, so the
                // conversation it just opened will stay empty, and taking its id would
                // throw away the one that still works.
                if !turn.stopRequested {
                    turn.agentSessionID = claudeSessionID
                    store.setAgentSessionID(claudeSessionID, agent: turn.agent, for: sessionID)
                    // Claude can take prompts after initialization, even while it thinks
                    // before its first answer or tool call.
                    if turn.agent == .claudeCode, state(sessionID) == .starting {
                        setState(.streaming, for: sessionID)
                    }
                }
                // Every turn the CLI runs opens like this, the one a wakeup starts included.
                // Once that one has begun there is nothing left to hold the process for.
                if let wakeup = turn.wakeup, wakeup.due.timeIntervalSinceNow < 5 {
                    turn.wakeup = nil
                }
                turn.cronJobs.removeAll { job in
                    !job.recurring && (job.nextFireAt?.timeIntervalSinceNow ?? 0) < 5
                }

            case .wakeup(let due):
                turn.wakeup = due.map { (task: BackgroundTask.wakeup(at: $0), due: $0, setAt: Date()) }
                if turn.waitingOnTasks { syncWait(turn, sessionID: sessionID) }

            case .cronScheduled(let job):
                turn.cronJobs.removeAll { $0.id == job.id }
                turn.cronJobs.append(job)

            case .cronCancelled(let id):
                turn.cronJobs.removeAll { $0.id == id }

            case .cronJobs(let jobs):
                // A listed job keeps the time it was first seen, since its expiry counts
                // from when it was made, not from when it was last listed.
                let known = Dictionary(turn.cronJobs.map { ($0.id, $0.scheduledAt) },
                                       uniquingKeysWith: { first, _ in first })
                turn.cronJobs = jobs.map { job in
                    var job = job
                    if let scheduledAt = known[job.id] { job.scheduledAt = scheduledAt }
                    return job
                }

            case .turnStarted:
                records[sessionID]?.hasFinishedResponse = false
                freshReply(turn, sessionID: sessionID)
                setState(.streaming, for: sessionID)

            case .text(let text):
                setState(.streaming, for: sessionID)
                closeOpenConsultations(turn, sessionID: sessionID)
                refreshCodexContextAfterModelActivity(turn, sessionID: sessionID)
                if turn.summary != nil {
                    if !turn.summaryText.isEmpty { turn.summaryText += "\n\n" }
                    turn.summaryText += text
                    continue
                }
                freshReply(turn, sessionID: sessionID)
                store.updateMessage(turn.messageID, in: sessionID) { message in
                    // Each event carries a complete block, and blocks are split around
                    // tool calls, so they need a gap between them.
                    if !message.text.isEmpty { message.text += "\n\n" }
                    message.textMarks = (message.textMarks ?? [])
                        + [TextMark(offset: message.text.count, date: Date())]
                    message.text += text
                }

            case .thinking(let text):
                setState(.streaming, for: sessionID)
                refreshCodexContextAfterModelActivity(turn, sessionID: sessionID)
                freshReply(turn, sessionID: sessionID)
                store.updateMessage(turn.messageID, in: sessionID) { message in
                    // Stamped the same way a tool call is: only the message being built
                    // knows how far the turn had come when the thought arrived.
                    var thought = ThinkingSegment(text: text)
                    thought.textOffset = message.text.count
                    thought.toolOffset = message.tools.count
                    thought.date = Date()
                    message.thinking = (message.thinking ?? []) + [thought]
                }

            case .textChunk(let text, let continuing):
                setState(.streaming, for: sessionID)
                if turn.summary != nil {
                    if !continuing, !turn.summaryText.isEmpty { turn.summaryText += "\n\n" }
                    turn.summaryText += text
                    continue
                }
                freshReply(turn, sessionID: sessionID)
                store.updateMessage(turn.messageID, in: sessionID) { message in
                    // A piece that opens a block is spaced from what came before, the
                    // same as a whole block; the rest of the block runs straight on.
                    if !continuing {
                        if !message.text.isEmpty { message.text += "\n\n" }
                        message.textMarks = (message.textMarks ?? [])
                            + [TextMark(offset: message.text.count, date: Date())]
                    }
                    message.text += text
                }

            case .thinkingChunk(let text, let continuing):
                setState(.streaming, for: sessionID)
                freshReply(turn, sessionID: sessionID)
                store.updateMessage(turn.messageID, in: sessionID) { message in
                    if continuing, var thoughts = message.thinking, !thoughts.isEmpty {
                        thoughts[thoughts.count - 1].text += text
                        message.thinking = thoughts
                    } else {
                        var thought = ThinkingSegment(text: text)
                        thought.textOffset = message.text.count
                        thought.toolOffset = message.tools.count
                        thought.date = Date()
                        message.thinking = (message.thinking ?? []) + [thought]
                    }
                }

            case .agentText(let parentID, let text):
                setState(.streaming, for: sessionID)
                store.updateMessage(turn.messageID, in: sessionID) { message in
                    guard let i = message.tools.firstIndex(where: { $0.id == parentID }) else { return }
                    message.tools[i].status = Self.statusLine(text)
                }

            case .toolUse(var tool):
                setState(.streaming, for: sessionID)
                if tool.parentID == nil { closeOpenConsultations(turn, sessionID: sessionID) }
                // The stream does not say which model was consulted, but the launch does.
                if tool.isAdvisor, let advisor = turn.consultedModel,
                   let data = try? JSONSerialization.data(withJSONObject: ["model": advisor]),
                   let input = String(data: data, encoding: .utf8) {
                    tool.input = input
                }
                refreshCodexContextAfterModelActivity(turn, sessionID: sessionID)
                freshReply(turn, sessionID: sessionID)
                records[sessionID]?.runningTools.append(tool)
                store.updateMessage(turn.messageID, in: sessionID) { message in
                    // Stamped here rather than in the parser: only the message being
                    // built knows how much has been said so far, and that is what puts
                    // the call back in place when the turn is drawn.
                    var placed = tool
                    placed.textOffset = message.text.count
                    placed.startedAt = Date()
                    message.tools.append(placed)
                    if let record = turn.agentTasks.values.first(where: { $0.task.toolUseID == tool.id }) {
                        message.recordAgentTask(record)
                    }
                }

            case .toolResult(let id, let output, let isError, let exitCode):
                turn.steeredSinceToolResult = false
                records[sessionID]?.runningTools.removeAll { $0.id == id }
                var command = ""
                var toolName = ""
                var describesOwnChange = false
                var completedAgent: AgentTaskRecord?
                store.updateMessage(turn.messageID, in: sessionID) { message in
                    guard let i = message.tools.firstIndex(where: { $0.id == id }) else { return }
                    toolName = message.tools[i].name
                    describesOwnChange = message.tools[i].describesOwnChange
                    message.tools[i].result = output
                    message.tools[i].isError = isError
                    message.tools[i].exitCode = exitCode
                    message.tools[i].finishedAt = Date()
                    // An agent that has reported back is no longer partway through
                    // anything, and its last words are in the result.
                    message.tools[i].status = nil
                    command = message.tools[i].input
                    // This is the only moment the file holds what the edit wrote and
                    // nothing later, so it is the only moment the diff can be placed.
                    if !isError {
                        message.tools[i].editStartLine = EditLocation.startLine(
                            name: message.tools[i].name, input: command)
                    }
                    if let taskID = message.tools[i].backgroundAgentID,
                       var record = turn.agentTasks[taskID] {
                        let fields = (try? JSONSerialization.jsonObject(with: Data(command.utf8))) as? [String: Any]
                        let background = fields?["run_in_background"] as? Bool == true
                            || turn.pendingTasks.contains { $0.id == taskID }
                        if record.state == .running, isError || !background {
                            record.state = isError ? .failed : .completed
                            record.report = output
                            record.finishedAt = Date()
                            completedAgent = record
                        }
                        message.recordAgentTask(record)
                    }
                }
                if let completedAgent {
                    recordAgentTask(completedAgent, turn: turn, sessionID: sessionID)
                    turn.pendingTasks.removeAll { $0.id == completedAgent.task.id }
                    records[sessionID]?.agentsAtWork.remove(completedAgent.task.id)
                    if turn.waitingOnTasks { syncWait(turn, sessionID: sessionID) }
                }
                if !instantEditIDs.contains(id) || id == firstInstantEditID {
                    noteWhatWasWritten(
                        by: id, named: toolName, describesOwnChange: describesOwnChange,
                        fallbackEditIDs: instantEditIDs.contains(id) ? fallbackEditIDs : [],
                        turn: turn, sessionID: sessionID)
                }
                // The only moment a pull request announces itself is in the output of the
                // command that opened it.
                for opened in PullRequestScanner.opened(command: command, output: output) {
                    store.notePullRequest(opened, for: sessionID)
                }

            case .permissionRequest(let request):
                setState(.streaming, for: sessionID)
                records[sessionID]?.asked.append(request)
                // A question wants an answer whatever the person asked for earlier.
                store.wake(sessionID)
                if let session = store.session(sessionID) {
                    notifier.needsInput(
                        sessionID: store.userFacingSessionID(for: sessionID),
                        sessionTitle: session.title,
                        request: request)
                }

            case .permissionWithdrawn(let id):
                records[sessionID]?.asked.removeAll { $0.id == id }

            case .unanswerable(let requestID, let subtype):
                // Refusing is what keeps the turn moving. The CLI holds it on this request
                // id until a response comes back, so silence here is a turn that thinks
                // forever, which is the one failure the app cannot show or recover from.
                SessionLog.note("refusing control request \(subtype) \(requestID)", session: sessionID)
                if let line = Self.refusalLine(requestID: requestID, subtype: subtype) {
                    _ = turn.write(line)
                }

            case .rateLimit(let limit):
                rateLimits[turn.agent, default: [:]][limit.kind] = limit
                latestRateLimit[turn.agent] = limit
                rateLimitsUpdatedAt[turn.agent] = Date()

            case .usage(let totals):
                // A process reports running totals for its whole run, and a turn held
                // open for background tasks sees several of them, so only what has grown
                // since the last one is new spend.
                store.recordUsage(Self.grown(totals, since: turn.recordedUsage),
                                  from: turn.agent, for: sessionID)
                turn.recordedUsage = totals
                if let total = totals.reportedCostTotal,
                   let conversation = turn.agentSessionID
                    ?? store.session(sessionID)?.agentSessionID(for: turn.agent) {
                    store.recordReportedCost(total, conversation: conversation, for: sessionID)
                }
                if turn.agent == .codex,
                   let threadID = turn.agentSessionID
                    ?? store.session(sessionID)?.agentSessionID(for: .codex) {
                    refreshCodexContext(threadID: threadID, sessionID: sessionID)
                }

            case .context(let tokens):
                store.recordContext(tokens, contextWindow: nil, model: nil,
                                    from: turn.agent, for: sessionID)

            case .compacted(let preTokens, let postTokens):
                records[sessionID]?.nudgeDismissed = false
                if let postTokens {
                    // The summary is the whole of the conversation now, so its size is
                    // how full the window is - no need to wait for a turn to measure it.
                    store.recordContext(postTokens, contextWindow: nil, model: nil,
                                        from: turn.agent, for: sessionID)
                } else {
                    // An older CLI reports only the size before. Nothing left on the row
                    // describes the conversation any more, so it is retired at the end of
                    // the turn, after the result event has stopped reporting sizes.
                    turn.compacted = true
                }
                if let noticeID = records[sessionID]?.compactNoticeID {
                    records[sessionID]?.compactNoticeID = nil
                    store.updateMessage(noticeID, in: sessionID) { message in
                        message.text = Self.compactedNotice(preTokens: preTokens,
                                                            postTokens: postTokens)
                    }
                }

            case .agentTaskStarted(let task):
                var record = turn.agentTasks[task.id] ?? AgentTaskRecord(task: task)
                let startedAt = record.task.startedAt
                record.task = task
                record.task.startedAt = startedAt
                recordAgentTask(record, turn: turn, sessionID: sessionID)
                if let index = turn.pendingTasks.firstIndex(where: { $0.id == task.id }) {
                    turn.pendingTasks[index] = record.task
                }
                if record.state == .running { records[sessionID]?.agentsAtWork.insert(task.id) }
                if turn.waitingOnTasks { syncWait(turn, sessionID: sessionID) }

            case .agentTaskFinished(let id, let state, let report):
                guard var record = turn.agentTasks[id] else { continue }
                record.state = state
                record.report = report
                record.finishedAt = Date()
                recordAgentTask(record, turn: turn, sessionID: sessionID)
                if turn.pendingTasks.contains(where: { $0.id == id }) { turn.lastTaskEndedAt = Date() }
                turn.pendingTasks.removeAll { $0.id == id }
                records[sessionID]?.agentsAtWork.remove(id)
                if turn.waitingOnTasks { syncWait(turn, sessionID: sessionID) }

            case .backgroundTasks(let tasks):
                let started = Dictionary(turn.pendingTasks.map { ($0.id, $0.startedAt) },
                                         uniquingKeysWith: { first, _ in first })
                let named = tasks.map { task in
                    var task = task
                    let known = turn.agentTasks[task.id]?.task
                    task.agentName = known?.agentName ?? task.agentName
                    task.toolUseID = known?.toolUseID ?? task.toolUseID
                    // The CLI resends the whole list every time any of it changes, so a
                    // task keeps the moment it was first seen rather than restarting the
                    // clock beside it on every report.
                    task.startedAt = started[task.id] ?? known?.startedAt ?? task.startedAt
                    return task
                }
                let liveIDs = Set(named.map(\.id))
                for var record in Array(turn.agentTasks.values)
                    where record.state == .running && started[record.task.id] != nil
                        && !liveIDs.contains(record.task.id) {
                    // Leaving the live list says the work ended, but only its report
                    // can tell us whether it succeeded.
                    record.state = .finished
                    record.finishedAt = Date()
                    recordAgentTask(record, turn: turn, sessionID: sessionID)
                }
                for task in named where task.isAgent {
                    var record = turn.agentTasks[task.id] ?? AgentTaskRecord(task: task)
                    record.task = task
                    recordAgentTask(record, turn: turn, sessionID: sessionID)
                }
                if !Set(started.keys).isSubset(of: liveIDs) { turn.lastTaskEndedAt = Date() }
                turn.pendingTasks = named
                records[sessionID]?.agentsAtWork = Set(named.map(\.id)).union(
                    turn.agentTasks.values.filter { $0.state == .running }.map { $0.task.id })
                // A wait can outlast the task that started it: one of several ending is
                // not the end of the wait, and the row has to say what is left.
                if turn.waitingOnTasks { syncWait(turn, sessionID: sessionID) }

            case .streamError(let message):
                turn.lastStreamError = message
                setState(.reconnecting(message), for: sessionID)

            case .steerAccepted(let requestID):
                turn.steersInFlight[requestID] = nil

            case .steerRejected(let requestID, let message):
                // The turn moved on before the prompt reached it, so the prompt goes back to
                // the front of the queue and runs when this turn is over.
                guard let steer = turn.steersInFlight.removeValue(forKey: requestID) else { continue }
                SessionLog.note("steer rejected: \(message)", session: sessionID)
                takeBack(steer, turn: turn, sessionID: sessionID)

            // Sent after the result, since the turn has to be over before there is
            // anything to predict. The preference is read again here because it can be
            // turned off while the turn that asked for one is still running.
            case .promptSuggestion(let suggestion):
                guard turn.summary == nil, promptSuggestionsEnabled(),
                      !swarmTurnEndsQuietly(sessionID, failed: false) else { continue }
                records[sessionID]?.suggestion = suggestion

            case .finished(let isError, let message):
                // A resumed process hands over whatever the one before it left queued -
                // the wake-up for a background task it never got to report - and that
                // handover is a turn of its own, ending in an empty result before this
                // turn has said a word. Reading it as the answer closes the input on a
                // turn that has not started, and an input already closed cannot be held
                // open later: the CLI reaches the end of the real turn and tears down,
                // killing the very tasks the turn was to be held open for.
                // Only Claude Code hands over this way, and only it says something in
                // every result it means: Codex ends a turn with no message at all.
                if turn.agent == .claudeCode, !isError, !turn.answered,
                   message?.isEmpty ?? true {
                    SessionLog.note("ignored a result that arrived before the turn answered",
                                    session: sessionID)
                    continue
                }
                turn.receivedCompletion = true
                turn.resultMessage = message
                if isError {
                    turn.failure = message ?? "\(turn.agent.title) reported an error."
                } else {
                    turn.lastStreamError = nil
                    setState(.streaming, for: sessionID)
                }
                // A result with background tasks still running is not the end of the
                // turn: the CLI runs a follow-up turn when a task finishes, but only
                // while its process is alive, so the input pipe is held open until the
                // last task is done and the turn after it has answered.
                if !isError, turn.summary == nil, !turn.holdsFor.isEmpty {
                    SessionLog.note("holding turn open for background tasks \(turn.holdsFor.map(\.id).sorted())",
                                    session: sessionID)
                    let alreadyWaiting = turn.waitingOnTasks
                    turn.waitingOnTasks = true
                    if alreadyWaiting {
                        syncWait(turn, sessionID: sessionID)
                    } else {
                        records[sessionID]?.wait = Wait(tasks: turn.holdsFor, since: Date(),
                                                        onLeftoverWakeup: turn.onLeftoverWakeup)
                    }
                    setState(.waiting, for: sessionID)
                    if !alreadyWaiting { startWaitWatchdog(sessionID, token: turn.token) }
                    // A prompt typed while the agent was working can go down the open
                    // pipe now instead of sitting behind the task.
                    injectQueued(sessionID)
                    continue
                }
                // A steer sent while the model was only writing, with no tool result since,
                // missed this turn. Claude Code runs it as a turn of its own straight after
                // this result, and closing the input now would leave that turn unable to
                // take another steer or to be held open for its background tasks.
                if turn.agent == .claudeCode, turn.connection == nil, !isError,
                   turn.summary == nil, turn.steeredSinceToolResult, !turn.endingWait {
                    turn.steeredSinceToolResult = false
                    SessionLog.note("holding input open for the turn a steer starts", session: sessionID)
                    awaitFollowOn(turn, sessionID: sessionID)
                    continue
                }
                // Nothing more is coming, and the CLI keeps its input stream open waiting
                // for another message, so this is where the turn is let go.
                records[sessionID]?.hasFinishedResponse = !isError
                if turn.endingWait { stopStartedGroups(sessionID, reason: "wait ended by hand") }
                endHold(turn, sessionID: sessionID)
                turn.closeInput()
                if isError { endIfStillRunning(sessionID, token: turn.token) }
            }
        }
        if turn.stopRequested {
            records[sessionID]?.asked = []
            setState(.stopping, for: sessionID)
        }
    }

    // When no turn follows in time, the steer was taken into the one that just ended after
    // all, and the turn is let go the way any other ends.
    private func awaitFollowOn(_ turn: Turn, sessionID: UUID) {
        let token = turn.token
        let grace = followOnGrace
        turn.followOnWait = Task { [weak self] in
            try? await Task.sleep(for: grace)
            guard !Task.isCancelled, let self, let turn = self.turn(sessionID, token),
                  turn.followOnWait != nil, !turn.stopRequested else { return }
            turn.followOnWait = nil
            SessionLog.note("no turn followed the steer", session: sessionID)
            self.records[sessionID]?.hasFinishedResponse = true
            self.endHold(turn, sessionID: sessionID)
            turn.closeInput()
        }
    }

    // Claude Code does not exit while a background shell it started is still running,
    // even after its input closes. A failed turn will run no follow-up for that shell,
    // and a long-lived one, such as an emulator or a dev server, would keep the session
    // showing as running with no word that it failed. Ending the process group lets the
    // turn finish as the failure it is. No stop is recorded, so the CLI's own error is
    // what the session shows and what the notification says.
    private func endIfStillRunning(_ sessionID: UUID, token: UUID) {
        let grace = failedExitGrace
        Task { [weak self] in
            try? await Task.sleep(for: grace)
            guard let self, let turn = self.turn(sessionID, token),
                  !turn.stopRequested, turn.exitStatus == nil else { return }
            SessionLog.note("ending a failed turn whose process did not exit", session: sessionID)
            let processGroup = turn.processGroup
            CommandRunner.signalProcessGroup(processGroup, signal: SIGTERM)
            try? await Task.sleep(for: .milliseconds(500))
            guard self.turn(sessionID, token)?.exitStatus == nil else { return }
            CommandRunner.signalProcessGroup(processGroup, signal: SIGKILL)
        }
    }

    private func startStallWatchdog(_ turn: Turn, sessionID: UUID) {
        guard !turn.agent.asksPermissions else { return }
        let token = turn.token
        let interval = stallCheckInterval
        turn.stallWatchdog = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: interval)
                } catch {
                    return
                }
                guard let self else { return }
                self.markStalledIfNeeded(sessionID, token: token)
            }
        }
    }

    private func recordAgentTask(_ record: AgentTaskRecord, turn: Turn,
                                 sessionID: UUID) {
        guard turn.summary == nil else { return }
        let messageID = turn.agentTaskMessages[record.task.id] ?? turn.messageID
        turn.agentTasks[record.task.id] = record
        turn.agentTaskMessages[record.task.id] = messageID
        store.updateMessage(messageID, in: sessionID) { $0.recordAgentTask(record) }
    }

    private func markStalledIfNeeded(_ sessionID: UUID, token: UUID) {
        guard let record = records[sessionID], let turn = turn(sessionID, token),
              !turn.stopRequested, !turn.receivedCompletion,
              !record.expectsSilence(from: turn),
              Date().timeIntervalSince(turn.lastActivity) >= stalledAfter else { return }
        if case .stalled = record.state { return }
        let silence = Int(Date().timeIntervalSince(turn.lastActivity))
        let category = turn.lastStreamError.map(StreamEvent.streamErrorCategory) ?? "none"
        SessionLog.note("turn stalled silentSeconds=\(silence) streamError=\(category)",
                        session: sessionID)
        setState(.stalled, for: sessionID)
    }

    private func flush(_ stream: StreamBatcher, sessionID: UUID, token: UUID) {
        let batch = stream.drain()
        if batch.stdoutActivity || !batch.events.isEmpty {
            apply(batch.events, sessionID: sessionID, token: token)
        }
        if !batch.stderr.isEmpty {
            appendStderr(sessionID, token: token, batch.stderr)
        }
        if batch.stdoutClosed {
            pipeClosed(sessionID, token: token, stdout: true)
        }
        if batch.stderrClosed {
            pipeClosed(sessionID, token: token, stdout: false)
        }
    }

    private func refreshCodexContextAfterModelActivity(_ turn: Turn, sessionID: UUID) {
        guard turn.agent == .codex,
              let threadID = turn.agentSessionID
                ?? store.session(sessionID)?.agentSessionID(for: .codex) else { return }
        refreshCodexContext(threadID: threadID, sessionID: sessionID,
                            after: .milliseconds(200))
    }

    private func refreshCodexContext(threadID: String, sessionID: UUID,
                                     after delay: Duration? = nil) {
        codexContextRefreshes.removeValue(forKey: sessionID)?.task.cancel()
        let refreshID = UUID()
        let task = Task { [weak self, codexContextReader, store] in
            if let delay {
                do {
                    try await Task.sleep(for: delay)
                } catch {
                    return
                }
            }
            guard !Task.isCancelled,
                  let reading = await codexContextReader.read(threadID: threadID),
                  !Task.isCancelled,
                  let self,
                  self.codexContextRefreshes[sessionID]?.id == refreshID,
                  store.session(sessionID)?.codexSessionID == threadID else { return }
            self.codexContextRefreshes[sessionID] = nil
            switch reading {
            case .measured(let snapshot):
                store.recordContext(snapshot.contextTokens,
                                    contextWindow: snapshot.contextWindow,
                                    model: snapshot.model,
                                    from: .codex, for: sessionID)
            case .compacted:
                store.recordCompaction(for: sessionID)
            }
        }
        codexContextRefreshes[sessionID] = (refreshID, task)
    }

    // MARK: - Holding a turn open

    // Lets go of the hold that kept a turn's process alive for its background tasks,
    // whether because the CLI moved again, a prompt went down the open pipe, or the wait
    // was ended by hand.
    private func syncWait(_ turn: Turn, sessionID: UUID) {
        records[sessionID]?.wait?.tasks = turn.holdsFor
        records[sessionID]?.wait?.onLeftoverWakeup = turn.onLeftoverWakeup
    }

    private func endHold(_ turn: Turn, sessionID: UUID) {
        turn.waitingOnTasks = false
        records[sessionID]?.wait = nil
        waitWatchdogs.removeValue(forKey: sessionID)?.cancel()
    }

    // A wait that ends on its own always ends through `endHold`, so anything still armed
    // once the tasks have been silent past the deadline is a wait nothing is going to come
    // back to. The turn is left running: its tasks are the CLI's children and may yet
    // finish, and throwing away work nobody asked to stop would be worse than a row that
    // says it needs someone.
    private func startWaitWatchdog(_ sessionID: UUID, token: UUID) {
        waitWatchdogs.removeValue(forKey: sessionID)?.cancel()
        // A build or a test run can go on far past the deadline, so the clock counts from
        // the last thing a task wrote rather than from the start of the wait. It is kept
        // here rather than in the record, so a task printing steadily does not redraw
        // every row that shows the session.
        let checkEvery = min(30, waitingStaleAfter / 4)
        waitWatchdogs[sessionID] = Task { [weak self] in
            var heardAt = Date()
            var outputFiles: [String: URL?] = [:]
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(checkEvery))
                guard !Task.isCancelled, let self,
                      self.checkWait(sessionID, token: token, heardAt: &heardAt, outputFiles: &outputFiles)
                else { return }
            }
        }
    }

    // Returns false once there is no longer a wait for this turn to watch.
    private func checkWait(_ sessionID: UUID, token: UUID, heardAt: inout Date,
                           outputFiles: inout [String: URL?]) -> Bool {
        // The turn is checked by token because a session can be on its next turn by now,
        // and that one's wait is its own.
        guard let record = records[sessionID], let wait = record.wait,
              let turn = record.turn, turn.token == token else { return false }
        let missing = wait.tasks.filter { outputFiles[$0.id] == nil }
        if !missing.isEmpty {
            let transcript = store.transcript(of: sessionID)
            for task in missing { outputFiles[task.id] = .some(transcript.outputFile(for: task)) }
        }
        let lastWrite = wait.tasks.compactMap { outputFiles[$0.id] ?? nil }
            .compactMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }
            .max()
        if let lastWrite, lastWrite > heardAt { heardAt = lastWrite }
        // A wakeup or a scheduled job is known to stay quiet until it is due, so the wait
        // is only judged from that moment on. A recurring job is quiet between runs for as
        // long as it lives, and nothing says when its next run is.
        let quietUntil = ([turn.wakeup?.due] + turn.cronJobs.map(\.quietUntil)).compactMap { $0 }.max()
        let silent = Date().timeIntervalSince(max(heardAt, quietUntil ?? .distantPast)) >= waitingStaleAfter
        if silent, !wait.isStale {
            markWaitStale(sessionID, quietSince: heardAt)
        } else if !silent, wait.isStale {
            // A task that writes again after the alarm is not stuck after all.
            record.wait?.quietSince = nil
        }
        return true
    }

    private func markWaitStale(_ sessionID: UUID, quietSince: Date) {
        guard let record = records[sessionID], let wait = record.wait else { return }
        record.wait?.quietSince = quietSince
        SessionLog.note("wait went stale after \(Int(Date().timeIntervalSince(quietSince)))s of quiet "
                        + "with \(wait.tasks.count) tasks still running", session: sessionID)
        // Named after the session the person can actually open: a Design companion has no
        // row of its own, so its own title would point at nothing.
        let userFacing = store.userFacingSessionID(for: sessionID)
        guard let session = store.session(userFacing) else { return }
        notifier.waitWentStale(sessionID: userFacing,
                                         sessionTitle: session.title,
                                         tasks: wait.tasks)
    }

    // A reply bubble is normally full by the time it is left behind, but a turn that said
    // nothing would leave an empty one sitting in the transcript for good.
    private func removeReplyIfEmpty(_ turn: Turn, sessionID: UUID) {
        if store.transcript(of: sessionID).first(where: { $0.id == turn.messageID })?.isEmpty ?? false {
            store.removeMessage(turn.messageID, from: sessionID)
        }
    }

    // The bubble everything the turn streams from here on is written into.
    private func openFreshReply(_ turn: Turn, sessionID: UUID) {
        let reply = ChatMessage(role: .assistant)
        store.append(reply, to: sessionID)
        turn.messageID = reply.id
    }

    // Opens a new reply bubble for a turn the CLI started on its own - the one it runs
    // when a background task finishes. Without this the follow-up would keep writing
    // into the bubble of the turn that already answered.
    private func freshReply(_ turn: Turn, sessionID: UUID) {
        guard turn.summary == nil, turn.waitingOnTasks else { return }
        endHold(turn, sessionID: sessionID)
        removeReplyIfEmpty(turn, sessionID: sessionID)
        openFreshReply(turn, sessionID: sessionID)
    }

    // Hands the next queued prompt to the process a waiting turn is holding open. The
    // CLI accepts further user messages for as long as the pipe is open, so the person
    // is not stuck behind a task that could run for many minutes. One prompt at a time:
    // the ones behind it go when this one's result comes back.
    private func injectQueued(_ sessionID: UUID) {
        guard let record = records[sessionID], let turn = record.turn, turn.waitingOnTasks,
              let next = record.queue.first, turn.summary == nil, next.summary == nil else { return }
        // The process was started with the old level in its system prompt, so a change
        // made while it waited can only reach the agent through the prompt.
        let ambition = next.isAppCommand ? nil : designAmbitionStep(sessionID)
        let text = ambition?.changePrompt.map { "\($0)\n\n\(next.prompt)" } ?? next.prompt
        let prompt = Self.prompt(text, with: next.attachments)
        // A failed write means the pipe is gone; the prompt stays queued and starts a
        // fresh process once this turn winds down.
        let sent = turn.connection.map { $0.send(prompt) }
            ?? Self.userMessageLine(prompt).map(turn.write) ?? false
        guard sent else { return }
        record.queue.removeFirst()
        SessionLog.note("prompt sent into waiting turn", session: sessionID)

        if let ambition { noteDesignAmbition(ambition, sessionID: sessionID) }
        for message in next.transcriptMessages {
            store.append(message, to: sessionID)
        }
        openFreshReply(turn, sessionID: sessionID)
        turn.avatarSequence = nextAvatarSequence(for: sessionID)
        endHold(turn, sessionID: sessionID)
        setState(.streaming, for: sessionID)
    }

    // MARK: - Ending a turn

    private func appendStderr(_ sessionID: UUID, token: UUID, _ chunk: String) {
        guard let turn = turn(sessionID, token) else { return }
        turn.stderr += chunk
        if turn.stderr.count > 4000 { turn.stderr = String(turn.stderr.suffix(4000)) }
    }

    private func pipeClosed(_ sessionID: UUID, token: UUID, stdout: Bool) {
        guard let turn = turn(sessionID, token) else { return }
        if stdout { turn.stdoutOpen = false } else { turn.stderrOpen = false }
        finishIfDone(sessionID)
    }

    private func processExited(_ sessionID: UUID, token: UUID, status: Int32) {
        guard let turn = turn(sessionID, token) else { return }
        if let violation = turn.memoryGuard?.violation {
            memoryLimitExceeded(sessionID, token: token, violation: violation)
        }
        turn.exitStatus = status
        if turn.stopRequested {
            // A stopped turn does not need to wait for delayed pipe EOF callbacks once
            // the agent process itself has exited.
            turn.stdoutOpen = false
            turn.stderrOpen = false
        }
        finishIfDone(sessionID)
    }

    private func memoryLimitExceeded(_ sessionID: UUID, token: UUID,
                                     violation: SessionMemoryGuard.Violation) {
        guard let turn = turn(sessionID, token) else { return }
        beginStopping(turn, .failed(violation.message), sessionID: sessionID)
    }

    private func processGroupDidNotStop(_ sessionID: UUID, token: UUID) {
        guard let turn = turn(sessionID, token) else { return }
        // A failure the turn is already stopping for says more about why it ended.
        var stop = Turn.Stop.failed("The agent process group could not be stopped.")
        if case .failed(let earlier) = turn.stop { stop = .failed(earlier) }
        beginStopping(turn, stop, sessionID: sessionID)
    }

    // Puts back the conversation a turn was resuming when the fork it opened instead was
    // left empty. Claude Code answers every resume by starting a new conversation and
    // copying the old one into it, and that copy is only written once the turn speaks. A
    // turn stopped or broken before its first word therefore leaves an id that nothing can
    // be resumed from, while the id it replaced is still whole. Keeping the new one costs
    // the session its entire history on the next prompt.
    private func restorePreviousConversation(_ turn: Turn, status: Int32, sessionID: UUID) {
        guard let previous = turn.resumedFrom, !turn.answered,
              let opened = turn.agentSessionID, opened != previous,
              turn.stopRequested || turn.failure != nil || status != 0
        else { return }
        turn.agentSessionID = previous
        store.setAgentSessionID(previous, agent: turn.agent, for: sessionID)
        SessionLog.note("kept the conversation the turn resumed, its own was never written",
                        session: sessionID)
    }

    // Exit and output arrive on different queues. Wait for both pipes or we can lose
    // the end of the reply or the error that explains why the process failed.
    private func finishIfDone(_ sessionID: UUID) {
        guard let record = records[sessionID], let turn = record.turn,
              !turn.stdoutOpen, !turn.stderrOpen, let status = turn.exitStatus else { return }

        cleanUp(turn, record: record, sessionID: sessionID)
        if turn.summary == nil, turn.agent.takesAdvisor {
            noteUnusedAdvisor(in: turn.stderr, sessionID: sessionID)
        }
        restorePreviousConversation(turn, status: status, sessionID: sessionID)
        onTurnEnded(sessionID)
        if turn.summary == nil {
            let prompt = turn.prompt
            let reply = ReviewAnswers.reply(to: prompt, in: store.transcript(of: sessionID))
            Task { await reviews.turnEnded(sessionID, prompt: prompt, reply: reply) }
        }

        // A broken stream can exit with status zero. Only Claude Code can finish
        // without sending a completion event.
        let missingCompletion = turn.agent != .claudeCode && !turn.receivedCompletion
        let violation = turn.memoryGuard?.violation
        let completedNormally = violation == nil && !turn.stopRequested && turn.failure == nil
            && status == 0 && !missingCompletion

        // A fallback summary after a memory stop could repeat the same spike.
        if let summary = turn.summary, violation == nil {
            finishSummary(turn, attempt: summary, status: status,
                          completedNormally: completedNormally, sessionID: sessionID)
            return
        }

        removeReplyIfEmpty(turn, sessionID: sessionID)
        // An unfinished compaction would leave "Compacting…" in the transcript.
        if let noticeID = record.compactNoticeID {
            record.compactNoticeID = nil
            store.removeMessage(noticeID, from: sessionID)
        }
        if turn.compacted { store.recordCompaction(for: sessionID) }

        var reportedFailure: String?
        if let violation {
            store.append(ChatMessage(role: .system, text: violation.message), to: sessionID)
            setState(.failed(violation.message), for: sessionID)
            if store.session(sessionID)?.hasAgentConversation == true {
                record.continuable = .failedTurn
            }
            reportedFailure = violation.message
        } else if let stop = turn.stop {
            switch stop {
            case .forRetry:
                setState(.idle, for: sessionID)
                store.release(sessionID, for: .running)
                resume(sessionID, after: .stalledTurn)
                return
            case .byHand:
                recordEnding(.stopped, of: turn, sessionID: sessionID)
                setState(.idle, for: sessionID)
                noteStop(sessionID)
            case .failed(let reason):
                recordEnding(.failed, of: turn, sessionID: sessionID)
                setState(.failed(reason), for: sessionID)
            }
        } else if completedNormally {
            SessionLog.note("turn finished", session: sessionID)
            recordEnding(.finished, of: turn, sessionID: sessionID)
            setState(.idle, for: sessionID)
        } else {
            SessionLog.note(
                "turn failed status=\(status) failure=\(turn.failure != nil) stderrBytes=\(turn.stderr.utf8.count)",
                session: sessionID)
            let (message, refusal) = failureDetails(turn, status: status, missingCompletion: missingCompletion)
            if retryIfPossible(turn, message: message, advisorRefusal: refusal, sessionID: sessionID) {
                return
            }
            if store.session(sessionID)?.hasAgentConversation == true {
                record.continuable = .failedTurn
            }
            recordEnding(.failed, of: turn, sessionID: sessionID)
            setState(.failed(message), for: sessionID)
            reportedFailure = message
        }

        let titleQueued = completedNormally && queueAutomaticTitle(isFirstTurn: turn.isFirstTurn,
                                                                    sessionID: sessionID)
        // The next turn takes its own hold on the transcript. Releasing ours after
        // starting it would clear that hold too.
        store.release(sessionID, for: .running)
        if completedNormally { runQueue(sessionID) }
        resumeDesignWorkflowQueues(after: sessionID)

        // A title already announced the end, and a new prompt is still work in progress.
        if completedNormally, titleQueued || record.state.isBusy { return }
        if swarmTurnEndsQuietly(sessionID, failed: reportedFailure != nil) { return }
        let unseen = store.noteTurnEnded(for: sessionID)
        if completedNormally || reportedFailure != nil, let session = store.session(sessionID) {
            notifier.turnEnded(sessionID: store.userFacingSessionID(for: sessionID),
                               sessionTitle: session.title, failure: reportedFailure)
        }
        // A recap makes the session busy, so ask for the suggestion first.
        if completedNormally { requestPromptSuggestion(sessionID) }
        // A recap starts the queue. It must never send a prompt paused by a stop or failure.
        if violation == nil, completedNormally || record.queue.isEmpty {
            requestAutomaticRecap(sessionID, unseen: unseen)
        }
    }

    private func failureDetails(_ turn: Turn, status: Int32, missingCompletion: Bool)
        -> (message: String, advisorRefusal: AdvisorChoice.Refusal?) {
        var parts: [String] = []
        if let failure = turn.failure { parts.append(failure) }
        if turn.failure == nil, missingCompletion, let streamError = turn.lastStreamError {
            parts.append(streamError)
        }
        let stderr = turn.stderr.trimmed
        if !stderr.isEmpty { parts.append(stderr) }
        if parts.isEmpty {
            parts.append(missingCompletion
                ? "\(turn.agent.title) ended before completing the turn."
                : "\(turn.agent.title) exited with code \(status).")
        }
        let details = parts.joined(separator: "\n")
        let advisorRefusal = turn.advisor == nil ? nil : AdvisorChoice.Refusal(in: details)
        if advisorRefusal != nil {
            parts.append("\(turn.agent.title) did not accept the advisor. The advisor needs version \(AgentKind.advisorMinimumVersion) or newer, and a model it can use, so updating the CLI or picking another advisor may fix this.")
        } else if Self.rejectedArguments(details) {
            parts.append("\(turn.agent.title) did not accept what the app passed to it. The app needs version \(turn.agent.minimumVersion) or newer, so updating the CLI may fix this.")
        }
        return (parts.joined(separator: "\n\n"), advisorRefusal)
    }

    private func retryIfPossible(_ turn: Turn, message: String, advisorRefusal: AdvisorChoice.Refusal?,
                                 sessionID: UUID) -> Bool {
        let prompt: String
        let withoutAdvisor: Bool
        let canRetryWithoutResume: Bool

        // Retrying after the agent has done any work could do it twice.
        if let refusal = advisorRefusal, let advisor = turn.advisor, !turn.answered {
            catalog.noteAdvisorRefused(refusal, advisor: advisor, mainModel: turn.mainModel,
                                       configFolder: turn.configFolder, agent: turn.agent)
            // A new conversation the refused process opened was never written.
            if !turn.resumed, turn.agentSessionID != nil {
                store.clearAgentSessionID(agent: turn.agent, for: sessionID)
            }
            noteDroppedAdvisor(advisor, reason: Self.advisorRefusalReason(refusal, advisor: advisor,
                                                                          agent: turn.agent),
                               sessionID: sessionID)
            SessionLog.note("advisor refused, running the turn again without it", session: sessionID)
            prompt = turn.promptAsWritten ?? turn.prompt
            withoutAdvisor = true
            canRetryWithoutResume = turn.canRetryWithoutResume
        } else if turn.canRetryWithoutResume, turn.resumed,
                  let lost = Self.lostConversation(turn.agent), message.contains(lost) {
            store.clearAgentSessionID(agent: turn.agent, for: sessionID)
            store.append(
                ChatMessage(role: .system,
                            text: "The earlier conversation could not be resumed, so this reply starts a fresh one without the previous context."),
                to: sessionID)
            prompt = turn.prompt
            withoutAdvisor = turn.withoutAdvisor
            canRetryWithoutResume = false
        } else {
            return false
        }

        store.release(sessionID, for: .running)
        launch(prompt, attachments: turn.attachments, sessionID: sessionID,
               avatarSequence: turn.avatarSequence, canRetryWithoutResume: canRetryWithoutResume,
               isFirstTurn: turn.isFirstTurn, withoutAdvisor: withoutAdvisor)
        if records[sessionID]?.turn == nil {
            resumeDesignWorkflowQueues(after: sessionID)
        }
        return true
    }

    private func finishSummary(_ turn: Turn, attempt: SummaryAttempt, status: Int32,
                               completedNormally: Bool, sessionID: UUID) {
        // A title or recap runs with the session's advisor, so it can be the first launch
        // to be refused one. It is not run again, but the next turn knows to go without.
        if let advisor = turn.advisor, !turn.answered, status != 0,
           let refusal = AdvisorChoice.Refusal(in: [turn.failure, turn.stderr]
                .compactMap { $0 }.joined(separator: "\n")) {
            catalog.noteAdvisorRefused(refusal, advisor: advisor, mainModel: turn.mainModel,
                                       configFolder: turn.configFolder, agent: turn.agent)
        }
        let streamed = turn.summaryText
        store.release(sessionID, for: .running)

        let text: String? = if completedNormally {
            switch attempt.mode {
            case .claudeRecap:
                SessionRecap.nativeText(from: streamed)
                    ?? SessionRecap.nativeText(from: turn.resultMessage)
            case .promptRecap:
                SessionRecap.cleaned(streamed) ?? SessionRecap.cleaned(turn.resultMessage)
            case .title:
                SessionTitle.cleaned(streamed) ?? SessionTitle.cleaned(turn.resultMessage)
            }
        } else {
            nil
        }

        let outcome: String
        if case .title(let request) = attempt.mode {
            if text == nil, completedNormally {
                let raw = (streamed.isBlank ? turn.resultMessage ?? "" : streamed).trimmed
                SessionLog.note("session title rejected words=\(raw.split(whereSeparator: \.isWhitespace).count) chars=\(raw.count)",
                                session: sessionID)
                if attempt.askedFor {
                    let reason = if raw.isEmpty {
                        "\(turn.agent.title) did not send a title back."
                    } else if raw.count > SessionTitle.maximumLength {
                        "\(turn.agent.title)'s answer was too long to use as a title."
                    } else {
                        "\(turn.agent.title) did not send back a usable title."
                    }
                    titleFailure = TitleFailure(sessionTitle: request.originalTitle, reason: reason)
                }
            } else if text == nil, attempt.askedFor, !turn.stopRequested {
                let stderr = turn.stderr.trimmed
                let reason = turn.failure ?? turn.lastStreamError
                    ?? (stderr.isEmpty ? "\(turn.agent.title) exited with code \(status)." : stderr)
                titleFailure = TitleFailure(sessionTitle: request.originalTitle,
                                            reason: Self.dialogExcerpt(reason))
            }
            if let text { store.setGeneratedTitle(text, for: request) }
            outcome = text != nil ? "session title finished" : "session title unchanged"
        } else if let text {
            let source: SessionRecap.Source = attempt.mode == .claudeRecap
                ? .claudeCode : .prompt
            store.setRecap(SessionRecap(text: text, generatedAt: Date(), source: source),
                           for: sessionID)
            outcome = "session recap finished"
        } else if attempt.mode == .claudeRecap, !turn.stopRequested {
            enqueueSummary(QueuedPrompt(
                text: Self.recapPrompt,
                attachments: [],
                customInstructions: nil,
                isAppCommand: true,
                summary: SummaryAttempt(mode: .promptRecap, restingState: attempt.restingState)),
                sessionID: sessionID, atFront: true, start: false)
            outcome = "native recap unavailable, using summary prompt"
        } else {
            outcome = turn.stopRequested ? "session recap stopped" : "session recap failed"
        }

        setState(attempt.restingState.sessionState, for: sessionID)
        SessionLog.note(outcome, session: sessionID)
        let stoppedTitle = attempt.mode.isTitle && turn.stopRequested
        if !stoppedTitle { runQueue(sessionID) }
        resumeDesignWorkflowQueues(after: sessionID)
        if case .title(let request) = attempt.mode, attempt.recapAfterTitle,
           !turn.stopRequested, store.hasFinished(request.sessionID) {
            requestAutomaticRecap(sessionID, unseen: true)
        }
        // A title can run before the turn that earned a suggestion has settled.
        requestPromptSuggestion(sessionID)
    }

    private func resumeDesignWorkflowQueues(after sessionID: UUID) {
        let waiting = records.filter {
            $0.value.waitsForDesignWorkflowDirectory
                && store.sessionsShareDesignWorkflow(sessionID, $0.key)
        }
        for waitingSessionID in waiting.keys {
            runQueue(waitingSessionID)
        }
    }

    private func cleanUp(_ turn: Turn, record: SessionRecord, sessionID: UUID) {
        for var task in Array(turn.agentTasks.values) where task.state == .running {
            task.state = .interrupted
            task.finishedAt = Date()
            recordAgentTask(task, turn: turn, sessionID: sessionID)
        }
        // A steer the agent never got to has nowhere to go once the turn is over, so its
        // prompt waits as the next turn instead of being lost with the one that died.
        for steer in turn.steersInFlight.values where !steer.answered {
            takeBack(steer, turn: turn, sessionID: sessionID)
        }
        turn.steersInFlight = [:]

        // Read the groups while the turn still owns its guard. The local record
        // avoids taking exclusive access to records while startedGroups reads it.
        record.startedGroups = startedGroups(sessionID)
        record.turn = nil
        record.hasFinishedResponse = false
        record.runningTools = []
        record.agentsAtWork = []
        record.asked = []
        endHold(turn, sessionID: sessionID)

        turn.memoryGuard?.stop()
        turn.followOnWait?.cancel()
        turn.followOnWait = nil
        turn.taskRefresh?.cancel()
        turn.taskRefresh = nil
        turn.stallWatchdog?.cancel()
        turn.stallWatchdog = nil
        turn.output.fileHandleForReading.readabilityHandler = nil
        turn.errorOutput.fileHandleForReading.readabilityHandler = nil
        turn.exitMonitor?.cancel()
        turn.exitMonitor = nil
        turn.closeInput()
    }

    // What a steer added to the transcript, kept until the agent says the turn took it so
    // a refused one can be taken back out.
    fileprivate struct SteerInFlight {
        package let prompt: QueuedPrompt
        package let messageIDs: [UUID]
        package let replyID: UUID
        package let previousReplyID: UUID
        // Whether the agent has done anything since, which is taken as it having read the
        // prompt. A turn that dies before that gives the prompt back to the queue.
        package var answered = false
    }

    // One live turn. Only ever touched on the main actor.
    fileprivate final class Turn {
        package let token = UUID()
        package let processGroup: pid_t
        // The agent this turn started on. The app-wide choice can move mid-turn, and
        // the stream already in flight still has to be read in its own dialect.
        package let agent: AgentKind
        // Where the reply is being written. A question answered mid-turn closes the
        // message the turn opened with and moves this on to the one after the answer.
        package var messageID: UUID
        package let input: ProcessPipe
        package let output: ProcessPipe
        package let errorOutput: ProcessPipe
        package var exitMonitor: ProcessExitWatch?
        package var memoryGuard: SessionMemoryGuard?
        package var connection: AgentSessionConnection?
        package var taskRefresh: Task<Void, Never>?
        private var inputOpen = true
        package let prompt: String
        // The folder the agent was started in, which is the checkout a call's writes land
        // in and so the one the snapshots behind those writes are taken of.
        package let workingDirectory: String
        package let attachments: [Attachment]
        package var avatarSequence: Int
        // The conversation this turn was told to pick up. Claude Code answers a resume by
        // forking a new conversation, and it only writes the copied history once the turn
        // says something, so a turn killed before that leaves an id behind that nothing
        // can be resumed from. Kept so the working one can be put back.
        package let resumedFrom: String?
        package var resumed: Bool { resumedFrom != nil }
        package let canRetryWithoutResume: Bool
        package let summary: SummaryAttempt?
        package var isFirstTurn = false
        // The prompt as it was handed to the launch, before a first turn wraps it with the
        // workspace's other roots. A retry starts from this, so the roots are not listed
        // twice.
        package var promptAsWritten: String?
        // Whether this turn was launched without the advisor its session asked for. A turn
        // run again for the advisor carries this, so it cannot be retried for it twice.
        package var withoutAdvisor = false
        // The advisor the launch named, the model it ran on and the config folder it read,
        // which together say what a refusal is remembered against.
        package var advisor: String?
        package var mainModel: String?
        package var configFolder: String?
        // The model a consultation is shown under: the one the launch named, or the one
        // Claude's own settings named when the launch left it to them.
        package var consultedModel: String?
        package var agentSessionID: String?
        package var stderr = ""
        package var failure: String?
        package var lastStreamError: String?
        package var resultMessage: String?
        // A summary never becomes a transcript message.
        package var summaryText = ""
        package var receivedCompletion = false
        // Whether anything the turn said has come through yet. A result before that
        // belongs to a turn the app never asked for, so it is not this turn ending.
        package var answered = false
        // Why the turn is being stopped, once it is. A stalled turn stopped for a retry
        // is picked up again when its process has gone; a failed stop shows its reason.
        package enum Stop { case byHand, forRetry, failed(String) }
        package var stop: Stop?
        package var stopRequested: Bool { stop != nil }
        package var stallWatchdog: Task<Void, Never>?
        package var stdoutOpen = true
        package var stderrOpen = true
        package var exitStatus: Int32?
        // The background tasks the CLI says are still running, in the order it sent them.
        package var pendingTasks: [BackgroundTask] = []
        // The wakeup the agent has scheduled, kept until the turn it starts begins.
        package var wakeup: (task: BackgroundTask, due: Date, setAt: Date)?
        // When a background task last left the running list, which is what tells a wakeup
        // set as a fallback for that task apart from one set for its own sake.
        package var lastTaskEndedAt: Date?
        package var onLeftoverWakeup: Bool {
            guard let wakeup, pendingTasks.isEmpty, cronJobs.isEmpty,
                  let lastTaskEndedAt else { return false }
            return lastTaskEndedAt > wakeup.setAt
        }
        // The jobs the agent has put on a schedule, kept until they are called off or, for
        // a one-off, until the turn it starts begins.
        package var cronJobs: [CronJob] = []
        // What a turn that has answered stays open for: the CLI's own tasks, any wakeup
        // and any scheduled job.
        package var holdsFor: [BackgroundTask] {
            pendingTasks + (wakeup.map { [$0.task] } ?? []) + cronJobs.map(BackgroundTask.cron)
        }
        package var agentTasks: [String: AgentTaskRecord] = [:]
        package var agentTaskMessages: [String: UUID] = [:]
        // True from a result that left tasks running until the CLI moves again or a
        // prompt is sent into the open pipe. This is what holds the input open.
        package var waitingOnTasks = false
        // Prompts steered into the turn that the agent has not yet been seen to take, by
        // the request that carried them. Codex answers a steer with a reply; Claude Code's
        // are numbered below zero here and judged by whether the agent moved afterwards.
        package var steersInFlight: [Int: SteerInFlight] = [:]
        package var nextLocalSteerID = -1
        // Whether a prompt was steered in after the CLI last handed a tool result to the
        // model. Claude Code only takes a steer into the running turn at that point.
        package var steeredSinceToolResult = false
        // Runs from a result that a steer's own turn should follow until that turn opens.
        package var followOnWait: Task<Void, Never>?
        package var endingWait = false
        // Whether this turn replaced the conversation with a summary, which is what makes
        // the last reading of the window no longer describe anything.
        package var compacted = false
        // The totals from the last usage report, so the next one is recorded as a delta.
        package var recordedUsage: TurnUsage?
        // Moved on every read off the CLI's stdout, so it measures silence rather than
        // progress: a turn deep in a long build still counts as alive.
        package var lastActivity = Date()
        // Fixed at the moment the turn began, which is what the status strip counts from
        // while it runs. `lastActivity` cannot answer that: it moves all turn.
        package let startedAt = Date()
        package var startHeads: [String: String] = [:]

        // Whether the CLI is still reading this turn's input.
        package var acceptsInput: Bool { inputOpen }

        // One line down the pipe the CLI is reading. False when it could not be sent: the
        // process is gone, or its end of the pipe is shut.
        package func write(_ line: Data) -> Bool {
            guard inputOpen else { return false }
            do {
                try input.fileHandleForWriting.write(contentsOf: line)
                return true
            } catch {
                inputOpen = false
                return false
            }
        }

        // Closing is what tells the CLI no more messages are coming, so it is the end of
        // the turn rather than something to do early.
        package func closeInput() {
            guard inputOpen else { return }
            inputOpen = false
            connection?.close()
            try? input.fileHandleForWriting.close()
        }

        package init(processGroup: pid_t, agent: AgentKind, messageID: UUID, input: ProcessPipe,
             output: ProcessPipe, errorOutput: ProcessPipe, prompt: String, workingDirectory: String,
             attachments: [Attachment], resumedFrom: String?, avatarSequence: Int,
             canRetryWithoutResume: Bool, summary: SummaryAttempt?) {
            self.processGroup = processGroup
            self.agent = agent
            self.messageID = messageID
            self.input = input
            self.output = output
            self.errorOutput = errorOutput
            self.prompt = prompt
            self.workingDirectory = workingDirectory
            self.attachments = attachments
            self.avatarSequence = avatarSequence
            self.resumedFrom = resumedFrom
            self.canRetryWithoutResume = canRetryWithoutResume
            self.summary = summary
        }
    }
}
