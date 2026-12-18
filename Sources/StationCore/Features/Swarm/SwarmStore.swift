import Foundation
import Observation

// What a member's launch is handed on top of its session's own settings: the address of
// its board tools, the instructions that say how the swarm works, and the folders outside
// its worktree it may read, and the scratch folder it keeps its own temporary files in.
package struct SwarmLaunch: Equatable, Sendable {
    package var url: String
    package var systemPrompt: String
    package var readableDirectories: [String] = []
    package var scratchDirectory: String?
}

// Every swarm the app runs, and what makes them work: each member's session, the board
// they share, and the wake that starts a waiting member's turn when a post names it.
//
// A member is an ordinary session in a worktree of its own, so it is run, shown and
// stopped like any other. What the board adds is a way for one session to reach
// another. A member that waits has no turn running and costs nothing; a post that
// mentions it is delivered as its next turn, at once if it is free and as soon as its
// turn ends if it is not.
@MainActor
@Observable
package final class SwarmStore {
    // What the store asks of the runner, kept apart so the board can be tested without
    // running agents.
    package struct Hands {
        package var isBusy: @MainActor (UUID) -> Bool
        // Starts a turn in the session with this prompt. False when the session could
        // not take it, such as one being deleted.
        package var deliver: @MainActor (UUID, String) -> Bool
        package var removeSession: @MainActor (ChatSession) async -> Result<Void, Swarm.Failure>
        package var availableAgents: @MainActor () -> [AgentKind]
        // The app's default settings for an agent, which a member follows where neither
        // it nor its coordinator has chosen.
        package var defaults: @MainActor (AgentKind) -> SessionSettings
        // Calls off the turn a session is running, if it has one.
        package var stop: @MainActor (UUID) -> Void = { _ in }
        // The coordinator is idle and the last of its team has just stopped, so the swarm
        // has come to rest and the person can be told.
        package var teamSettled: @MainActor (UUID) -> Void = { _ in }
        // The person's bots, by file name, in the order they keep them.
        package var bots: @MainActor () -> [String] = { [] }
        // Starts a swarm led by this session, with the brief as its next prompt. Nil when
        // it started, or why it was refused.
        package var begin: @MainActor (UUID, String, [Attachment], Swarm.TeamHints) -> Swarm.Failure? = { _, _, _, _ in
            Swarm.Failure("This session cannot start a swarm.")
        }

        // `begin` is optional here so its refusal is written once, on the property.
        package init(isBusy: @escaping @MainActor (UUID) -> Bool,
                     deliver: @escaping @MainActor (UUID, String) -> Bool,
                     removeSession: @escaping @MainActor (ChatSession) async -> Result<Void, Swarm.Failure>,
                     availableAgents: @escaping @MainActor () -> [AgentKind],
                     defaults: @escaping @MainActor (AgentKind) -> SessionSettings,
                     stop: @escaping @MainActor (UUID) -> Void = { _ in },
                     teamSettled: @escaping @MainActor (UUID) -> Void = { _ in },
                     bots: @escaping @MainActor () -> [String] = { [] },
                     begin: (@MainActor (UUID, String, [Attachment], Swarm.TeamHints) -> Swarm.Failure?)? = nil) {
            self.isBusy = isBusy
            self.deliver = deliver
            self.removeSession = removeSession
            self.availableAgents = availableAgents
            self.defaults = defaults
            self.stop = stop
            self.teamSettled = teamSettled
            self.bots = bots
            if let begin { self.begin = begin }
        }
    }

    package struct NewMember: Equatable, Sendable {
        package var name: String
        package var role: Swarm.Role
        package var agent: AgentKind
        package var model: String?
        package var brief: String

        package init(name: String, role: Swarm.Role, agent: AgentKind, model: String? = nil, brief: String) {
            self.name = name
            self.role = role
            self.agent = agent
            self.model = model
            self.brief = brief
        }
    }

    package struct PendingMember: Equatable, Sendable {
        package var swarm: UUID
        package var name: String

        package init(swarm: UUID, name: String) {
            self.swarm = swarm
            self.name = name
        }
    }

    package private(set) var swarms: [Swarm] = []
    // Sessions whose swarm band the person tucked away. The band is whole by default, so
    // the team is in view from the moment a swarm starts.
    package private(set) var tuckedBands: Set<UUID> = []
    // The swarm each session is setting up. A draft is kept while its New swarm dialog is
    // closed, so the brief is still there when the dialog opens again.
    package private(set) var drafts: [UUID: SwarmDraft] = [:]
    // Sessions whose New swarm dialog is open on its draft.
    package private(set) var settingUp: Set<UUID> = []
    package var pendingBoard: UUID?
    // The swarm whose room each owning session has open. No entry means its chat.
    package private(set) var openRooms: [UUID: UUID] = [:]
    // A member picked from outside its swarm's room, for the room to show once it opens.
    package var pendingMember: PendingMember?
    // Owning sessions whose swarm is having its coordinator made.
    package private(set) var preparing: Set<UUID> = []
    package private(set) var loadError: String?
    package private(set) var saveError: String?

    @ObservationIgnored package let store: ProjectStore
    @ObservationIgnored package var hands: Hands
    @ObservationIgnored private let worktrees: WorktreeOperations
    @ObservationIgnored private let url: URL?
    // One folder per member, named by its session. A member that checks work outside its
    // own worktree, such as a verifier building a worker's change, needs somewhere to put
    // copies, logs and caches. Left to choose, an agent picks a folder the app never hears
    // of, and a copied build cache there can run to many gigabytes that outlive the swarm.
    @ObservationIgnored private let scratchRoot: URL
    @ObservationIgnored private var server: SwarmBoardServer?
    // Swarms being ended. A stopped turn ending hands its member any posts it was owed,
    // which would start a fresh turn the session cannot then be deleted in.
    @ObservationIgnored private var ending: Set<UUID> = []
    // Names being added right now, so two calls racing for the same name cannot both win
    // while the first one's worktrees are still being cut.
    @ObservationIgnored private var adding: Set<String> = []
    // Shared results of swarms that ended before the owning session's agent was told.
    @ObservationIgnored private var owedShareNotes: [UUID: [String]] = [:]

    package init(store: ProjectStore, hands: Hands, worktrees: WorktreeOperations = .live, url: URL? = nil,
         scratchRoot: URL = AppPaths.scratch.appendingPathComponent("swarm")) {
        self.store = store
        self.hands = hands
        self.worktrees = worktrees
        self.url = url
        self.scratchRoot = scratchRoot
        load()
        clearScratch()
    }

    // MARK: - Reading

    package func swarm(_ id: UUID) -> Swarm? { swarms.first { $0.id == id } }

    // The swarm a session is a live member of, and which member it is.
    package func membership(of sessionID: UUID) -> (swarm: Swarm, member: Swarm.Member)? {
        for swarm in swarms {
            if let member = swarm.member(session: sessionID), !member.removed { return (swarm, member) }
        }
        return nil
    }

    package func state(of member: Swarm.Member) -> Swarm.MemberState {
        guard store.session(member.sessionID) != nil else { return .killed }
        return member.state(busy: hands.isBusy(member.sessionID))
    }

    package func isBandTucked(_ sessionID: UUID) -> Bool {
        (membership(of: sessionID) != nil || !hosted(by: sessionID).isEmpty) && tuckedBands.contains(sessionID)
    }

    // The swarms a session owns, each led by a hidden coordinator of its own, oldest first.
    package func hosted(by sessionID: UUID) -> [Swarm] {
        swarms.filter { $0.host == sessionID && $0.coordinator?.removed == false }
            .sorted { $0.createdAt < $1.createdAt }
    }

    // Every swarm shown on a session's page and card: the ones it owns, or the one it
    // leads itself.
    package func shown(for sessionID: UUID) -> [Swarm] {
        let hosted = hosted(by: sessionID)
        return hosted.isEmpty ? [led(by: sessionID)].compactMap { $0 }.filter { $0.host == nil } : hosted
    }

    // The session whose card stands for this one in a list: the owner of the swarm a
    // hidden coordinator leads, or of the swarm a worker or verifier is in. Nil for a
    // session that has a card of its own.
    package func owner(of sessionID: UUID) -> UUID? {
        guard let (swarm, member) = membership(of: sessionID) else { return nil }
        if member.role == .coordinator { return swarm.host }
        return swarm.owner
    }

    // The room the session's page shows, or nil while it shows the chat.
    package func openRoom(of sessionID: UUID) -> Swarm? {
        guard let id = openRooms[sessionID] else { return nil }
        return hosted(by: sessionID).first { $0.id == id }
    }

    // Opens a swarm's room on its owner's page, or the chat for nil. The rail comes back
    // if it was tucked, since a room with no rail has no way out.
    package func setOpenRoom(_ swarmID: UUID?, for sessionID: UUID) {
        guard let swarmID, hosted(by: sessionID).contains(where: { $0.id == swarmID }) else {
            openRooms[sessionID] = nil
            return
        }
        openRooms[sessionID] = swarmID
        tuckedBands.remove(sessionID)
    }

    // Steps along the rail: the chat, then each swarm, and round again.
    package func stepRoom(of sessionID: UUID, by step: Int) {
        let stops: [UUID?] = [nil] + hosted(by: sessionID).map { Optional($0.id) }
        guard stops.count > 1 else { return }
        let current = stops.firstIndex(of: openRoom(of: sessionID)?.id) ?? 0
        let next = ((current + step) % stops.count + stops.count) % stops.count
        setOpenRoom(stops[next], for: sessionID)
    }

    package func setBandTucked(_ tucked: Bool, for sessionID: UUID) {
        if tucked {
            // A tucked rail shows no swarm at all, so the page goes back to the chat.
            openRooms[sessionID] = nil
            tuckedBands.insert(sessionID)
        } else {
            tuckedBands.remove(sessionID)
        }
    }

    // The swarm a session leads, whether or not its team is still there.
    package func led(by sessionID: UUID) -> Swarm? {
        swarms.first { $0.id == sessionID && $0.coordinator?.removed == false }
    }

    // The live members of the swarm a session leads, as sessions, for a list that shows
    // them under their coordinator.
    package func crew(of sessionID: UUID) -> [Swarm.Member] {
        led(by: sessionID)?.team.filter { !$0.removed && store.session($0.sessionID) != nil } ?? []
    }

    // Whether any worker or verifier of the swarm this session leads has a turn running.
    // The coordinator's own turn often ends while it waits for reports, but the swarm is
    // still at work and has to read that way.
    package func isTeamAtWork(_ sessionID: UUID) -> Bool {
        crew(of: sessionID).contains { hands.isBusy($0.sessionID) }
            || hosted(by: sessionID).contains { isAtWork($0) }
    }

    // Whether anyone in the swarm has a turn running, its coordinator among them.
    package func isAtWork(_ swarm: Swarm) -> Bool {
        swarm.live.contains { store.session($0.sessionID) != nil && hands.isBusy($0.sessionID) }
    }

    // The coordinator's session, for a session that is a worker or a verifier.
    package func coordinator(of sessionID: UUID) -> UUID? {
        guard let (swarm, member) = membership(of: sessionID), member.role != .coordinator else { return nil }
        return swarm.coordinator?.sessionID
    }

    // Why this session cannot start a swarm now, or nil when it can. The launch panel
    // says it before the person types a task.
    package func startBlocker(for sessionID: UUID) -> Swarm.Failure? {
        guard let session = store.session(sessionID) else {
            return Swarm.Failure("This session is no longer in the app.")
        }
        if let (_, member) = membership(of: sessionID) {
            return Swarm.Failure(member.role == .coordinator
                ? "This session already leads a swarm. Tell it what to change, or end the swarm first."
                : "This session is @\(member.name) in a swarm, so it cannot start one of its own.")
        }
        if hosted(by: sessionID).count >= Swarm.sessionLimit {
            return Swarm.Failure("A session leads up to \(Swarm.sessionLimit) swarms. End one to start another.")
        }
        return nonGitProject(in: session)
    }

    // The project that keeps this session from leading a swarm because it is not a Git
    // repository, if there is one.
    package func nonGitProjectName(for sessionID: UUID) -> String? {
        store.session(sessionID).flatMap { nonGitProjectName(in: $0) }
    }

    // The branch each worker's worktree is forked from: the coordinator's own.
    package func baseBranch(of sessionID: UUID) -> String? {
        guard let session = store.session(sessionID) else { return nil }
        return store.checkoutProjects(for: session).compactMap(\.worktreeBranch).first
    }

    // What the runner adds to a member's launch. Nil for a session outside any swarm, and
    // for one whose board could not be opened, which then runs as a plain session.
    package func launch(for sessionID: UUID) -> SwarmLaunch? {
        guard let (swarm, member) = membership(of: sessionID),
              let url = try? boardServer().url(for: member.token) else { return nil }
        // A screenshot pasted for the coordinator is passed on to workers by its path, so
        // every member can read the folder pasted files are kept in.
        let scratch = scratchDirectory(for: sessionID)
        let hasScratch = (try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)) != nil
        return SwarmLaunch(url: url,
                           systemPrompt: SwarmInstructions.systemPrompt(for: member, in: swarm,
                                                                        scratch: hasScratch ? scratch.path : nil),
                           readableDirectories: [Attachments.folder.path],
                           scratchDirectory: hasScratch ? scratch.path : nil)
    }

    package func scratchDirectory(for sessionID: UUID) -> URL {
        scratchRoot.appendingPathComponent(sessionID.uuidString)
    }

    // MARK: - Setting up

    // The draft the session's New swarm dialog shows now, if the dialog is open.
    package func openDraft(for sessionID: UUID) -> SwarmDraft? {
        settingUp.contains(sessionID) ? drafts[sessionID] : nil
    }

    // Whether a brief the person wrote waits behind a New swarm dialog that was closed.
    package func keepsBrief(for sessionID: UUID) -> Bool {
        guard !settingUp.contains(sessionID), let draft = drafts[sessionID], draft.briefedAt == nil else {
            return false
        }
        return !draft.task.isBlank
    }

    // Whether a turn is running in the session, so a swarm started now has to wait for it.
    package func startsLater(_ sessionID: UUID) -> Bool {
        hands.isBusy(sessionID)
    }

    // Opens the session's New swarm dialog on its draft, and starts a draft if it has none.
    package func openSetup(for sessionID: UUID) {
        guard membership(of: sessionID) == nil, let session = store.session(sessionID) else { return }
        // A draft that already started a swarm has done its work.
        if drafts[sessionID]?.briefedAt != nil { drafts[sessionID] = nil }
        if drafts[sessionID] == nil {
            drafts[sessionID] = SwarmDraft(lead: session.agent, installed: hands.availableAgents())
        }
        settingUp.insert(sessionID)
    }

    // Closes the dialog and keeps the draft. A start that was waiting for the turn to
    // end is called off, since nothing would show that it is still to come.
    package func closeSetup(for sessionID: UUID) {
        settingUp.remove(sessionID)
        drafts[sessionID]?.queued = false
        drafts[sessionID]?.refusal = nil
    }

    package func editDraft(_ sessionID: UUID, _ change: (inout SwarmDraft) -> Void) {
        guard var draft = drafts[sessionID] else { return }
        change(&draft)
        drafts[sessionID] = draft
    }

    // Starts the swarm the session has set up. While a turn is running the start waits
    // for it to end. False when the swarm did not start now, and a refusal is left in
    // the draft.
    @discardableResult
    package func startDraft(_ sessionID: UUID) -> Bool {
        guard var draft = drafts[sessionID], draft.briefedAt == nil else { return false }
        draft.refusal = nil
        defer { drafts[sessionID] = draft }
        if draft.task.isBlank {
            draft.queued = false
            draft.refusal = "Say what the team should do."
            return false
        }
        if let blocker = startBlocker(for: sessionID) {
            draft.queued = false
            draft.refusal = blocker.message
            return false
        }
        if hands.isBusy(sessionID) {
            draft.queued = true
            return false
        }
        draft.queued = false
        if let failure = hands.begin(sessionID, draft.task, draft.attachments, draft.hints) {
            draft.refusal = failure.message
            return false
        }
        draft.briefedAt = Date()
        return true
    }

    // Starts the swarm the session has set up, led by a coordinator made for it. The
    // coordinator is a hidden session with a worktree of its own, so the session's
    // checkout and its agent stay free while the swarm works. False when the swarm did
    // not start, and a refusal is left in the draft.
    @discardableResult
    package func startHosted(_ hostID: UUID) async -> Bool {
        guard let draft = drafts[hostID], draft.briefedAt == nil, !preparing.contains(hostID) else { return false }
        func refuse(_ message: String) -> Bool {
            drafts[hostID]?.refusal = message
            return false
        }
        drafts[hostID]?.refusal = nil
        if draft.task.isBlank { return refuse("Say what the team should do.") }
        if let failure = Swarm.validate(label: draft.name, taken: hosted(by: hostID).map(\.label)) {
            return refuse(failure.message)
        }
        if let blocker = startBlocker(for: hostID) { return refuse(blocker.message) }
        guard let host = store.session(hostID) else { return refuse("This session is no longer in the app.") }

        preparing.insert(hostID)
        defer { preparing.remove(hostID) }
        // Creating a session opens it, but the person stays on the one they started from.
        let selection = store.selection
        let selectedProject = store.selectedProjectID
        let lead: ChatSession
        switch await createCoordinator(from: host) {
        case .failure(let failure): return refuse(failure.message)
        case .success(let made): lead = made
        }
        if store.selection == .session(lead.id) {
            store.selection = selection
            store.selectedProjectID = selectedProject
        }
        store.renameSession(lead.id, to: "Coordinator · \(draft.name.trimmed)")
        if var settings = host.settings {
            settings.model = store.session(lead.id)?.settings?.model
            store.setSettings(settings, for: lead.id)
        }

        var handed = drafts[hostID] ?? draft
        handed.host = hostID
        handed.queued = false
        drafts[lead.id] = handed
        let started = startDraft(lead.id)
        let refusal = drafts[lead.id]?.refusal
        drafts[lead.id] = nil
        guard started else {
            _ = await hands.removeSession(lead)
            return refuse(refusal ?? "The swarm could not start.")
        }
        drafts[hostID] = nil
        settingUp.remove(hostID)
        openRooms[hostID] = lead.id
        return true
    }

    // A session with its own worktree of every repository the owning session works in,
    // forked from that session's branch.
    private func createCoordinator(from host: ChatSession) async -> Result<ChatSession, Swarm.Failure> {
        if let problem = nonGitProject(in: host) { return .failure(problem) }
        let id = UUID()
        let result: Result<ChatSession, SessionLifecycle.Failure>
        if let workspaceID = host.workspaceID, let workspace = store.workspace(workspaceID) {
            let projects = store.checkoutProjects(for: host).map {
                WorkspaceProjectChoice(projectID: $0.projectID, useWorktree: true, base: $0.worktreeBranch)
            }
            let choice = WorkspaceSessionChoice(sessionID: id, projects: projects, agent: host.agent,
                                                model: host.settings?.model, agentAvatarName: host.agentAvatarName,
                                                copyingLayout: true)
            result = await SessionLifecycle.createWorkspaceSession(choice, in: workspace, store: store,
                                                                   worktrees: worktrees)
        } else if let project = store.project(host.projectID), host.workspaceID == nil {
            result = await SessionLifecycle.createWorktreeSession(
                in: project, id: id, base: host.worktreeBranch, agent: host.agent, model: host.settings?.model,
                agentAvatarName: host.agentAvatarName, store: store, worktrees: worktrees)
        } else {
            return .failure(Swarm.Failure("The project or workspace is no longer available."))
        }
        return result.mapError { Swarm.Failure("\($0.title): \($0.message)") }
    }

    // The swarm has started from the draft, so the draft has done its work.
    package func finishSetup(for sessionID: UUID) {
        guard drafts[sessionID]?.briefedAt != nil else { return }
        drafts[sessionID] = nil
        settingUp.remove(sessionID)
    }

    // MARK: - Starting

    // Makes the session the coordinator of a new swarm and returns the prompt its first
    // turn runs with.
    package func start(task: String, coordinator sessionID: UUID,
               hints: Swarm.TeamHints? = nil) -> Result<String, Swarm.Failure> {
        let task = task.trimmed
        guard !task.isEmpty else {
            return .failure(Swarm.Failure("Say what the team should do."))
        }
        if let problem = startBlocker(for: sessionID) { return .failure(problem) }
        guard let session = store.session(sessionID) else {
            return .failure(Swarm.Failure("This session is no longer in the app."))
        }
        let installed = hands.availableAgents()
        if let hints, let missing = [hints.workerAgent, hints.verifierAgent].compactMap({ $0 })
            .first(where: { !installed.contains($0) }) {
            return .failure(Swarm.Failure("\(missing.title) is not installed here. Pick another agent."))
        }
        do {
            _ = try boardServer()
        } catch {
            return .failure(Swarm.Failure("Could not open the swarm board: \(error.localizedDescription)"))
        }
        let coordinator = Swarm.Member(name: Swarm.coordinatorName, role: .coordinator, sessionID: sessionID,
                                       agent: session.agent, model: session.settings?.model, token: Self.token())
        swarms.removeAll { $0.id == sessionID }
        var swarm = Swarm(id: sessionID, task: task, coordinator: coordinator)
        swarm.wish = hints?.wish
        // A coordinator made for the swarm is hidden, and the session it was made from
        // owns the swarm.
        if let host = drafts[sessionID]?.host, store.session(host) != nil {
            swarm.host = host
            swarm.name = drafts[sessionID]?.name.trimmed
            store.append(ChatMessage(role: .system, text: "Started the swarm \(swarm.label)",
                                     swarmLine: SwarmLine(swarm: sessionID, name: swarm.label, kind: .started)),
                         to: host)
            tuckedBands.remove(host)
        }
        swarms.append(swarm)
        tuckedBands.remove(sessionID)
        save()
        return .success(SwarmInstructions.coordinatorBrief(task: task, agents: installed, hints: hints))
    }

    // A refusal in the member's own chat has the same effect as one on the board.
    package func recordDecision(_ request: PermissionRequest, allowed: Bool, in sessionID: UUID) {
        guard !request.isQuestion, !request.isPlanApproval,
              let (swarm, member) = membership(of: sessionID),
              swarm.decisions?.contains(where: { $0.id == request.instanceID }) != true else { return }
        let decision = Swarm.Decision(id: request.instanceID, member: member.name, allowed: allowed, date: Date())
        update(swarm.id) {
            $0.decisions = ($0.decisions ?? []) + [decision]
            if !allowed { $0.mergesHeld = true }
        }
        save()
    }

    // Resume starts a coordinator turn. It never sends an answer to a permission request.
    package func resume(_ swarmID: UUID) -> Bool {
        guard let swarm = swarm(swarmID), !swarm.isFinished, let lead = swarm.coordinator,
              !lead.removed, store.session(lead.sessionID) != nil,
              swarm.mergesHeld == true || lead.stoppedAt != nil else { return false }
        var prompt = "Resume this swarm. Check where the team stopped and coordinate the remaining work."
        if let note = swarm.stopNote(for: lead.name) { prompt += "\n\n" + note }
        if swarm.mergesHeld == true {
            prompt += "\nAccess was denied. Ask the member to request access again if needed. Verify the work before merging."
        }
        guard hands.deliver(lead.sessionID, prompt) else { return false }
        update(swarmID) {
            $0.clearStop(of: lead.name)
            $0.mergesHeld = nil
        }
        save()
        return true
    }

    // MARK: - Ending

    // Calls off every turn the swarm is running, the coordinator's among them. Returns
    // how many it stopped. The board keeps the stop, so whoever is woken next is told
    // their work was cut off rather than picking up as if nothing had happened.
    @discardableResult
    package func stopAll(_ swarmID: UUID) -> Int {
        guard let swarm = swarm(swarmID) else { return 0 }
        let running = swarm.live.filter { store.session($0.sessionID) != nil && hands.isBusy($0.sessionID) }
        guard !running.isEmpty else { return 0 }
        // Kept before the turns stop, since a stopped turn ending is what sends a member
        // its waiting posts.
        update(swarmID) { $0.recordStop(of: running.map(\.name)) }
        save()
        running.forEach { hands.stop($0.sessionID) }
        return running.count
    }

    // What a member's next turn is told about a stop it has not heard of. Taken once:
    // the note is cleared as it is handed over.
    package func takeStopNote(for sessionID: UUID) -> String? {
        if let shared = takeShareNote(for: sessionID) { return shared }
        guard let (swarm, member) = membership(of: sessionID),
              let note = swarm.stopNote(for: member.name) else { return nil }
        update(swarm.id) { $0.clearStop(of: member.name) }
        save()
        return note
    }

    // What the owning session's agent is told at the start of its next turn about results
    // the person shared since its last one. A swarm says nothing to that agent on its own.
    private func takeShareNote(for sessionID: UUID) -> String? {
        var notes = owedShareNotes.removeValue(forKey: sessionID) ?? []
        for swarm in hosted(by: sessionID) where swarm.sharedAt != nil && swarm.shareTold != true {
            notes.append(shareNote(for: swarm))
            update(swarm.id) { $0.shareTold = true }
        }
        guard !notes.isEmpty else { return nil }
        save()
        return notes.joined(separator: "\n\n")
    }

    private func shareNote(for swarm: Swarm) -> String {
        let merged = swarm.team.filter { $0.merged != nil }.map { "@\($0.name)" }.joined(separator: ", ")
        return "The person shared the result of the swarm \"\(swarm.label)\" with you. Its task was: \(swarm.task.trimmed)\n"
            + "Its work is now merged into your checkout"
            + (merged.isEmpty ? "." : ", from the branches of \(merged).")
            + " Read the changes before you build on them."
    }

    private func shareSummary(of swarm: Swarm) -> String {
        guard let total = swarm.mergedTotal else { return "Shared the result of \(swarm.label)" }
        let branches = swarm.team.count { $0.merged != nil }
        return "Shared the result of \(swarm.label): \(counted(branches, "branch", plural: "branches")) merged, "
            + "\(counted(total.commits, "commit")), +\(total.added) -\(total.removed)"
    }

    // Whether the swarm holds merged work the session that owns it does not have yet.
    package func unshared(_ swarmID: UUID) async -> Bool {
        guard let swarm = swarm(swarmID), let hostID = swarm.host, let host = store.session(hostID),
              let lead = swarm.coordinator.flatMap({ store.session($0.sessionID) }) else { return false }
        for pair in pairs(worker: lead, coordinator: host) {
            if await SwarmGit.unlanded(pair) != nil { return true }
        }
        return false
    }

    // Brings the swarm's merged work into the checkout of the session that owns it, and
    // leaves one line in that session's chat. Its agent hears of it on its next turn.
    // Refused while either side has a turn running, since a merge changes files under it.
    package func shareResult(_ swarmID: UUID) async -> Result<String, Swarm.Failure> {
        guard let swarm = swarm(swarmID), let hostID = swarm.host, let host = store.session(hostID),
              let lead = swarm.coordinator.flatMap({ store.session($0.sessionID) }) else {
            return .failure(Swarm.Failure("That swarm is no longer in the app."))
        }
        guard !isAtWork(swarm) else {
            return .failure(Swarm.Failure("The swarm is still working. Share its result once it has stopped."))
        }
        guard !hands.isBusy(hostID) else {
            return .failure(Swarm.Failure("Wait for this session's turn to end, so the merge does not change files under it."))
        }
        let pairs = pairs(worker: lead, coordinator: host)
        guard !pairs.isEmpty else {
            return .failure(Swarm.Failure("The swarm has no worktree to share from."))
        }
        var problems: [String] = []
        for pair in pairs {
            if case .failure(let failure) = await SwarmGit.merge(pair) { problems.append(failure.message) }
        }
        guard problems.isEmpty else { return .failure(Swarm.Failure(problems.joined(separator: "\n"))) }
        update(swarmID) {
            $0.sharedAt = Date()
            $0.shareTold = false
        }
        save()
        let summary = shareSummary(of: swarm)
        store.append(ChatMessage(role: .system, text: summary,
                                 swarmLine: SwarmLine(swarm: swarmID, name: swarm.label, kind: .shared)),
                     to: hostID)
        return .success(summary)
    }

    // The members whose work would be lost if the swarm ended now: uncommitted changes,
    // or commits the coordinator never merged.
    package func unmerged(in swarmID: UUID) async -> [String] {
        guard let swarm = swarm(swarmID),
              let coordinator = swarm.coordinator.flatMap({ store.session($0.sessionID) }) else { return [] }
        var names: [String] = []
        for member in swarm.team where !member.removed {
            guard let session = store.session(member.sessionID) else { continue }
            for pair in pairs(worker: session, coordinator: coordinator) {
                guard await SwarmGit.unlanded(pair) != nil else { continue }
                names.append(member.name)
                break
            }
        }
        return names
    }

    // Only the worker with its card open needs a Git read.
    package func progress(of name: String, in swarmID: UUID) async -> SwarmGit.Progress? {
        guard let swarm = swarm(swarmID),
              let member = swarm.member(named: name), !member.removed, member.role == .worker,
              let session = store.session(member.sessionID),
              let coordinator = swarm.coordinator.flatMap({ store.session($0.sessionID) }) else { return nil }
        var total: SwarmGit.Progress?
        for pair in pairs(worker: session, coordinator: coordinator) {
            guard let progress = await SwarmGit.progress(pair) else { continue }
            total = (total ?? SwarmGit.Progress()) + progress
        }
        return total
    }

    // The branch a member works on, for the member's card.
    package func branch(of member: Swarm.Member) -> String? {
        store.session(member.sessionID).flatMap { session in
            store.checkoutProjects(for: session).compactMap(\.worktreeBranch).first
        }
    }

    // Ends the swarm: every member's session and worktrees go, and so does the board.
    // The coordinator's session stays and goes back to being an ordinary session. A
    // member that cannot be removed keeps the swarm, so nothing is left without a board.
    //
    // The coordinator's turn is stopped too. Its agent was started with the board as a
    // tool, so a turn left running would keep calling a board that is gone and carry on
    // as if the swarm were still there.
    package func end(_ swarmID: UUID) async -> Result<Void, Swarm.Failure> {
        guard let swarm = swarm(swarmID), ending.insert(swarmID).inserted else { return .success(()) }
        defer { ending.remove(swarmID) }
        let team = swarm.team.filter { !$0.removed }
        swarm.live.forEach { hands.stop($0.sessionID) }
        var problems: [String] = []
        for member in team {
            if let session = store.session(member.sessionID) {
                // A session is not deleted mid-turn, and a turn takes a moment to stop.
                for _ in 0..<Self.stopChecks where hands.isBusy(session.id) {
                    try? await Task.sleep(for: Self.stopCheckGap)
                }
                if case .failure(let failure) = await hands.removeSession(session) {
                    problems.append("@\(member.name): \(failure.message)")
                    continue
                }
            }
            update(swarmID) { $0.remove(member.name) }
        }
        // A coordinator made for the swarm goes with it. It stays while a member could
        // not be removed, so nothing is left without a board.
        if problems.isEmpty, swarm.host != nil, let lead = swarm.coordinator,
           let session = store.session(lead.sessionID) {
            for _ in 0..<Self.stopChecks where hands.isBusy(session.id) {
                try? await Task.sleep(for: Self.stopCheckGap)
            }
            if case .failure(let failure) = await hands.removeSession(session) {
                problems.append("@\(lead.name): \(failure.message)")
            }
        }
        clearScratch()
        guard problems.isEmpty else {
            save()
            return .failure(Swarm.Failure(problems.joined(separator: "\n")))
        }
        if let host = swarm.host, let current = self.swarm(swarmID) {
            if current.sharedAt != nil, current.shareTold != true {
                owedShareNotes[host, default: []].append(shareNote(for: current))
            }
            if openRooms[host] == swarmID { openRooms[host] = nil }
            if hosted(by: host).count <= 1 { tuckedBands.remove(host) }
        }
        swarms.removeAll { $0.id == swarmID }
        tuckedBands.remove(swarmID)
        save()
        return .success(())
    }

    private static let stopChecks = 50
    private static let stopCheckGap = Duration.milliseconds(100)

    // MARK: - The board

    @discardableResult
    package func post(from name: String, in swarmID: UUID, text: String, to names: [String] = [],
              kind: Swarm.Post.Kind? = nil) -> Result<Swarm.Post, Swarm.Failure> {
        forgetDeletedSessions()
        guard let index = swarms.firstIndex(where: { $0.id == swarmID }) else {
            return .failure(Swarm.Failure("That swarm is no longer in the app."))
        }
        let result = swarms[index].post(from: name, text: text, to: names, kind: kind)
        if case .success(let post) = result {
            save()
            for recipient in post.to { deliverUnread(to: recipient, in: swarmID) }
        }
        return result
    }

    // The person takes a notice down from the board, as the coordinator could. It wakes
    // nobody, the same as a member taking one down.
    package func takeDownNotice(_ number: Int, in swarmID: UUID) {
        var taken = false
        update(swarmID) { taken = (try? $0.unpin(number, by: Swarm.coordinatorName).get()) != nil }
        if taken { save() }
    }

    // A member's turn has ended, so anything posted to it meanwhile can go to it now. The
    // runner reports the end before it lets the session go, so the delivery waits a beat.
    //
    // A member's report wakes the coordinator before the member's turn ends, so a
    // coordinator still idle after the delivery means the whole swarm has stopped.
    package func turnEnded(_ sessionID: UUID) {
        if drafts[sessionID]?.queued == true {
            Task { @MainActor [weak self] in
                guard let self, drafts[sessionID]?.queued == true else { return }
                startDraft(sessionID)
            }
            return
        }
        guard let (swarm, member) = membership(of: sessionID) else { return }
        var cleared = false
        update(swarm.id) { cleared = $0.clearNotices(of: member.name, onlyTurnClaims: true) }
        if cleared { save() }
        Task { @MainActor [weak self] in
            guard let self else { return }
            deliverUnread(to: member.name, in: swarm.id)
            guard let current = self.swarm(swarm.id), let lead = current.coordinator?.sessionID,
                  store.session(lead) != nil else { return }
            // A swarm with a coordinator of its own reports through the session that owns
            // it, and its coordinator's last turn ending is the end of its work too.
            if let host = current.host {
                guard store.session(host) != nil, !isAtWork(current) else { return }
                hands.teamSettled(host)
                return
            }
            guard member.role != .coordinator, !hands.isBusy(lead), !isTeamAtWork(lead) else { return }
            hands.teamSettled(lead)
        }
    }

    private func deliverUnread(to name: String, in swarmID: UUID) {
        guard !ending.contains(swarmID), let swarm = swarm(swarmID), let member = swarm.member(named: name), !member.removed,
              store.session(member.sessionID) != nil, !hands.isBusy(member.sessionID) else { return }
        let posts = swarm.unread(for: name)
        guard let last = posts.last else { return }
        // A member the person stopped is not set going again by posts it was already
        // owed. Only something posted after the stop wakes it.
        if let stopped = member.stoppedAt, !posts.contains(where: { $0.date > stopped }) { return }
        // The prompt itself goes to the agent unseen, so the transcript says what woke it.
        store.append(ChatMessage(role: .system, text: "Swarm board\n\n" + Swarm.transcript(of: posts)),
                     to: member.sessionID)
        // Posts count as read only once they are on their way, so a dropped delivery
        // leaves them for the member's next wake.
        let note = swarm.stopNote(for: name)
        let wake = SwarmInstructions.wake(member, posts: posts, notices: noticeboard(of: swarm), stopNote: note)
        guard hands.deliver(member.sessionID, wake) else { return }
        update(swarmID) {
            $0.markRead(name, through: last.number)
            $0.clearStop(of: name)
        }
        save()
    }

    // MARK: - Members

    package func addMember(_ new: NewMember, to swarmID: UUID) async -> Result<String, Swarm.Failure> {
        guard let swarm = swarm(swarmID), let lead = swarm.coordinator,
              let coordinator = store.session(lead.sessionID) else {
            return .failure(Swarm.Failure("The coordinator's session is no longer in the app."))
        }
        guard new.role != .coordinator else {
            return .failure(Swarm.Failure("A swarm has one coordinator. Add a worker or a verifier."))
        }
        if let problem = swarm.validate(newName: new.name) { return .failure(problem) }
        let installed = hands.availableAgents()
        guard installed.contains(new.agent) else {
            let names = installed.map(\.rawValue).joined(separator: ", ")
            return .failure(Swarm.Failure("\(new.agent.title) is not installed here. The installed agents are \(names)."))
        }
        guard !new.brief.isBlank else {
            return .failure(Swarm.Failure("Give @\(new.name) a brief: what it owns, what it must not touch, and what done means."))
        }
        let key = "\(swarmID)/\(new.name)"
        guard adding.insert(key).inserted else {
            return .failure(Swarm.Failure("@\(new.name) is already being added."))
        }
        defer { adding.remove(key) }

        // Creating a session opens it, but the person is watching something else. Cutting
        // the worktrees takes a while, so where they were is only put back if the new
        // session is what they now see; if they moved meanwhile, they stay where they went.
        let selection = store.selection
        let selectedProject = store.selectedProjectID
        let bot = SwarmBots.deal(to: swarm.team.count, coordinator: coordinator.agentAvatarName,
                                 bots: hands.bots())
        let created = await createSession(for: new, coordinator: coordinator, swarmID: swarmID, bot: bot)
        let session: ChatSession
        switch created {
        case .failure(let failure): return .failure(failure)
        case .success(let made): session = made
        }
        if store.selection == .session(session.id) {
            store.selection = selection
            store.selectedProjectID = selectedProject
        }

        store.renameSession(session.id, to: "@\(new.name) · \(swarm.title)")
        var settings = Self.memberSettings(copying: coordinator.settings ?? SessionSettings(),
                                           defaults: hands.defaults(new.agent), agent: new.agent)
        settings.model = store.session(session.id)?.settings?.model
        if new.agent != coordinator.agent { settings.effort = nil }
        store.setSettings(settings, for: session.id)
        var member = Swarm.Member(name: new.name, role: new.role, sessionID: session.id, agent: new.agent,
                                  model: settings.model, token: Self.token())
        member.bot = bot
        update(swarmID) { $0.add(member) }
        save()

        let briefed = post(from: Swarm.coordinatorName, in: swarmID, text: new.brief, to: [new.name], kind: .brief)
        let places = store.checkoutProjects(for: session).compactMap { checkout -> String? in
            guard let root = store.root(of: checkout) else { return nil }
            return checkout.worktreeBranch.map { "\(root) (branch \($0))" } ?? root
        }.joined(separator: ", ")
        let model = settings.model.map { ", \($0)" } ?? ""
        switch briefed {
        case .success(let post):
            return .success("Added @\(new.name) as a \(new.role.rawValue) on \(new.agent.title)\(model), working in \(places). Its brief is post #\(post.number), and it has started on it.")
        case .failure(let failure):
            return .success("Added @\(new.name) in \(places), but its brief could not be posted: \(failure.message)")
        }
    }

    package func removeMember(_ name: String, from swarmID: UUID, force: Bool = false) async -> Result<String, Swarm.Failure> {
        guard let swarm = swarm(swarmID), let member = swarm.member(named: name), !member.removed else {
            return .failure(Swarm.Failure("Nobody on the board is called @\(name)."))
        }
        guard member.role != .coordinator else {
            return .failure(Swarm.Failure("The coordinator cannot be removed from its own swarm."))
        }
        if let session = store.session(member.sessionID) {
            guard !hands.isBusy(session.id) else {
                return .failure(Swarm.Failure("@\(name) is in the middle of a turn. Wait until it has stopped, then remove it."))
            }
            if !force, let coordinator = swarm.coordinator.flatMap({ store.session($0.sessionID) }) {
                var unlanded: [String] = []
                for pair in pairs(worker: session, coordinator: coordinator) {
                    if let problem = await SwarmGit.unlanded(pair) { unlanded.append(problem) }
                }
                guard unlanded.isEmpty else {
                    return .failure(Swarm.Failure("@\(name) still has work your checkout does not: \(unlanded.joined(separator: "; ")). "
                        + "Merge it with swarm_merge first, or remove it with force set to true to throw that work away."))
                }
            }
            if case .failure(let failure) = await hands.removeSession(session) { return .failure(failure) }
        }
        update(swarmID) { $0.remove(name) }
        save()
        clearScratch()
        return .success("Removed @\(name). Its session and worktrees are gone, and its posts stay on the board.")
    }

    // Brings the member's committed work into the coordinator's checkouts, one repository
    // at a time.
    package func merge(_ name: String, in swarmID: UUID) async -> Result<String, Swarm.Failure> {
        guard let swarm = swarm(swarmID), let member = swarm.member(named: name), !member.removed,
              let session = store.session(member.sessionID),
              let coordinator = swarm.coordinator.flatMap({ store.session($0.sessionID) }) else {
            return .failure(Swarm.Failure("Nobody on the board is called @\(name)."))
        }
        guard member.role != .coordinator else {
            return .failure(Swarm.Failure("Merge a worker into your checkout, not yourself."))
        }
        guard swarm.mergesHeld != true else {
            return .failure(Swarm.Failure("Merges are on hold. Wait for the person to resume the swarm."))
        }
        let pairs = pairs(worker: session, coordinator: coordinator)
        guard !pairs.isEmpty else {
            return .failure(Swarm.Failure("@\(name) has no worktree to merge."))
        }
        var lines: [String] = []
        var failed = false
        var brought = SwarmGit.Progress()
        for pair in pairs {
            // Measured before the merge, since afterwards the branch is no longer ahead.
            let ahead = await SwarmGit.progress(pair)
            // A member can be refused access while Git is measuring another branch.
            guard let current = self.swarm(swarmID), current.createdAt == swarm.createdAt,
                  current.mergesHeld != true else {
                lines.append("Merges are on hold. Wait for the person to resume the swarm.")
                failed = true
                break
            }
            switch await SwarmGit.merge(pair) {
            case .success(let line):
                lines.append(line)
                brought = brought + (ahead ?? SwarmGit.Progress())
            case .failure(let failure):
                lines.append(failure.message)
                failed = true
            }
        }
        if brought.commits > 0 {
            update(swarmID) {
                $0.recordMerge(of: name, commits: brought.commits, added: brought.added, removed: brought.removed)
            }
            save()
        }
        let report = lines.joined(separator: "\n")
        return failed ? .failure(Swarm.Failure(report)) : .success(report)
    }

    // Each of the worker's worktrees, beside the coordinator's checkout of the same
    // repository.
    package func pairs(worker: ChatSession, coordinator: ChatSession) -> [SwarmGit.Pair] {
        var roots: [UUID: String] = [:]
        for checkout in store.checkoutProjects(for: coordinator) {
            if let root = store.root(of: checkout), roots[checkout.projectID] == nil { roots[checkout.projectID] = root }
        }
        return store.checkoutProjects(for: worker).compactMap { checkout in
            guard let worktree = checkout.worktreePath, let branch = checkout.worktreeBranch,
                  let into = roots[checkout.projectID] else { return nil }
            return SwarmGit.Pair(projectName: store.project(checkout.projectID)?.name ?? "project",
                                 worktree: worktree, branch: branch, into: into)
        }
    }

    // A member works with the coordinator's access, except where that access would stop
    // it at every command. Nobody watches a member's session, and a worker cannot finish
    // without running commands, if only to commit. So an agent that can judge risk itself
    // does, in place of asking about every command: Claude Code asks only about risky
    // steps and Codex has its reviewer approve inside the sandbox. A stricter choice, such
    // as asking about every step, is kept as it is. Plan mode is never handed on: it is
    // for the coordinator's own piece of work, and a worker that cannot change anything
    // can never finish its brief.
    package static func memberSettings(copying coordinator: SessionSettings, defaults: SessionSettings,
                               agent: AgentKind) -> SessionSettings {
        var settings = coordinator
        if settings.permissionMode == .plan {
            settings.permissionMode = PermissionMode.afterPlan(defaults.permissionMode)
        }
        if (settings.permissionMode ?? defaults.permissionMode ?? .fallback) == .acceptEdits,
           PermissionMode.choices(for: agent).contains(.auto) {
            settings.permissionMode = .auto
        }
        if (settings.codexSandboxMode ?? defaults.codexSandboxMode ?? .workspaceWrite) == .workspaceWrite {
            settings.codexSandboxMode = .approveForMe
        }
        return settings
    }

    // One worktree of every repository the coordinator works in, forked from the
    // coordinator's own branch where it has one, on a branch named after the member.
    private func createSession(for new: NewMember, coordinator: ChatSession,
                               swarmID: UUID, bot: String?) async -> Result<ChatSession, Swarm.Failure> {
        if let problem = nonGitProject(in: coordinator) { return .failure(problem) }
        let checkouts = store.checkoutProjects(for: coordinator)
        let sessionID = UUID()
        let branch = "code-station/swarm-\(String(swarmID.uuidString.prefix(8)).lowercased())-\(new.name)"
        let model = new.model ?? (new.agent == coordinator.agent ? coordinator.settings?.model : nil)
        let result: Result<ChatSession, SessionLifecycle.Failure>
        if checkouts.count > 1, let workspaceID = coordinator.workspaceID,
           let workspace = store.workspace(workspaceID) {
            let choice = WorkspaceSessionChoice(
                sessionID: sessionID,
                projects: checkouts.map {
                    WorkspaceProjectChoice(projectID: $0.projectID, useWorktree: true, base: $0.worktreeBranch)
                },
                agent: new.agent, model: model, agentAvatarName: bot, branch: branch,
                copyingLayout: true)
            result = await SessionLifecycle.createWorkspaceSession(choice, in: workspace, store: store,
                                                                   worktrees: worktrees)
        } else if let lead = checkouts.first, let project = store.project(lead.projectID) {
            result = await SessionLifecycle.createWorktreeSession(
                in: project, id: sessionID, base: lead.worktreeBranch, branch: branch, agent: new.agent,
                model: model, agentAvatarName: bot, store: store, worktrees: worktrees)
        } else {
            return .failure(Swarm.Failure("The coordinator's project is no longer in the app."))
        }
        return result.mapError { Swarm.Failure("\($0.title): \($0.message)") }
    }

    // Members each work in a worktree, which only a Git repository can have.
    private func nonGitProject(in session: ChatSession) -> Swarm.Failure? {
        nonGitProjectName(in: session).map {
            Swarm.Failure("Swarm members each work in a Git worktree, so every project in the session must be a Git repository, and \($0) is not.")
        }
    }

    private func nonGitProjectName(in session: ChatSession) -> String? {
        for checkout in store.checkoutProjects(for: session) {
            guard let root = store.root(of: checkout),
                  !FileManager.default.fileExists(atPath: root + "/.git") else { continue }
            return store.project(checkout.projectID)?.name ?? root
        }
        return nil
    }

    // MARK: - The members' tools

    // Answers one JSON-RPC request from a member's agent. Nil for a notification.
    package func answer(token: String, request: SwarmJSON) async -> SwarmJSON? {
        let message = request.value
        guard let id = message["id"] else { return nil }
        let method = message["method"] as? String ?? ""
        guard let swarm = swarms.first(where: { $0.member(token: token).map { !$0.removed } ?? false }),
              let member = swarm.member(token: token) else {
            return SwarmJSON(SwarmBoardServer.error(id: id, code: -32001, message: "This board address is no longer in use."))
        }
        let params = message["params"] as? [String: Any] ?? [:]
        switch method {
        case "initialize":
            let version = params["protocolVersion"] as? String ?? SwarmBoardServer.protocolVersion
            return SwarmJSON(SwarmBoardServer.result(id: id, [
                "protocolVersion": version,
                "capabilities": ["tools": [String: Any]()],
                "serverInfo": ["name": SwarmBoardServer.serverName, "version": "1"],
                "instructions": "The shared board of a Code Station swarm. You are @\(member.name).",
            ]))
        case "ping":
            return SwarmJSON(SwarmBoardServer.result(id: id, [:]))
        case "tools/list":
            return SwarmJSON(SwarmBoardServer.result(id: id, ["tools": SwarmTools.definitions(for: member.role)]))
        case "tools/call":
            let name = params["name"] as? String ?? ""
            let arguments = params["arguments"] as? [String: Any] ?? [:]
            let outcome = await call(name, arguments: SwarmJSON(arguments), from: member.name, in: swarm.id)
            let text: String
            let isError: Bool
            switch outcome {
            case .success(let said): (text, isError) = (said, false)
            case .failure(let failure): (text, isError) = (failure.message, true)
            }
            return SwarmJSON(SwarmBoardServer.result(id: id, [
                "content": [["type": "text", "text": text]], "isError": isError,
            ]))
        default:
            return SwarmJSON(SwarmBoardServer.error(id: id, code: -32601, message: "The board does not handle \(method)."))
        }
    }

    package func call(_ tool: String, arguments: SwarmJSON, from name: String, in swarmID: UUID) async -> Result<String, Swarm.Failure> {
        forgetDeletedSessions()
        let input = arguments.value
        guard let action = SwarmToolCall.Action(rawValue: tool) else {
            return .failure(Swarm.Failure("The board has no tool called \(tool)."))
        }
        guard let member = swarm(swarmID)?.member(named: name) else {
            return .failure(Swarm.Failure("@\(name) is not on this board."))
        }
        if [.add, .remove, .merge].contains(action), member.role != .coordinator {
            return .failure(Swarm.Failure("Only @\(Swarm.coordinatorName) can use \(tool). Post to it instead."))
        }
        switch action {
        case .post:
            let to = (input["to"] as? [String]) ?? (input["to"] as? String).map { [$0] } ?? []
            let kind = (input["kind"] as? String).flatMap(Swarm.Post.Kind.init(rawValue:))
            return post(from: name, in: swarmID, text: input["text"] as? String ?? "", to: to,
                        kind: kind == .brief ? nil : kind)
                .map { "Posted #\($0.number) to \($0.to.map { "@" + $0 }.joined(separator: ", "))." }
        case .read:
            guard let swarm = swarm(swarmID) else { return .failure(Swarm.Failure("The swarm is gone.")) }
            // The notices come first on every read, so a member about to start something
            // heavy sees who holds the machine without asking separately.
            let notices = noticeboard(of: swarm).map { $0 + "\n\n" } ?? ""
            if input["all"] as? Bool == true {
                return .success(notices + (swarm.posts.isEmpty ? "No posts yet." : Swarm.transcript(of: swarm.posts)))
            }
            let unread = swarm.unread(for: name)
            guard let last = unread.last else { return .success(notices + "No new posts for you.") }
            update(swarmID) { $0.markRead(name, through: last.number) }
            save()
            return .success(notices + Swarm.transcript(of: unread))
        case .pin:
            var result: Result<Swarm.Notice, Swarm.Failure> = .failure(Swarm.Failure("The swarm is gone."))
            update(swarmID) {
                result = $0.pin(from: name, text: input["text"] as? String ?? "",
                                untilTurnEnds: input["until_turn_ends"] as? Bool ?? false)
            }
            guard case .success(let notice) = result else { return result.map { _ in "" } }
            save()
            let lasts = notice.untilTurnEnds
                ? "It comes down by itself when your turn ends."
                : "It stays up until you take it down with board_unpin."
            return .success("Pinned notice #\(notice.number). Nobody was woken. \(lasts)")
        case .unpin:
            guard let number = (input["number"] as? Int) ?? (input["number"] as? String).flatMap({ Int($0.trimmingCharacters(in: CharacterSet(charactersIn: "# "))) }) else {
                return .failure(Swarm.Failure("Say which notice to take down by its number."))
            }
            var result: Result<Swarm.Notice, Swarm.Failure> = .failure(Swarm.Failure("The swarm is gone."))
            update(swarmID) { result = $0.unpin(number, by: name) }
            guard case .success = result else { return result.map { _ in "" } }
            save()
            return .success("Took down notice #\(number).")
        case .members:
            return .success(membersText(swarmID))
        case .add:
            let agent: AgentKind
            if let named = input["agent"] as? String, !named.isBlank {
                guard let kind = AgentKind(rawValue: named) else {
                    let names = hands.availableAgents().map(\.rawValue).joined(separator: ", ")
                    return .failure(Swarm.Failure("There is no agent called \"\(named)\". The installed agents are \(names)."))
                }
                agent = kind
            } else {
                agent = member.agent
            }
            guard let role = (input["role"] as? String).flatMap(Swarm.Role.init(rawValue:)) else {
                return .failure(Swarm.Failure("Say whether the member is a worker or a verifier."))
            }
            let model = (input["model"] as? String).flatMap { $0.isBlank ? nil : $0 }
            return await addMember(NewMember(name: (input["name"] as? String ?? "").lowercased(), role: role,
                                             agent: agent, model: model, brief: input["brief"] as? String ?? ""),
                                   to: swarmID)
        case .remove:
            return await removeMember((input["name"] as? String ?? "").lowercased(), from: swarmID,
                                      force: input["force"] as? Bool ?? false)
        case .merge:
            return await merge((input["name"] as? String ?? "").lowercased(), in: swarmID)
        }
    }

    private func noticeboard(of swarm: Swarm) -> String? {
        swarm.noticeboard(isWorking: { name in
            swarm.member(named: name).map { store.session($0.sessionID) != nil && hands.isBusy($0.sessionID) } ?? false
        })
    }

    private func membersText(_ swarmID: UUID) -> String {
        guard let swarm = swarm(swarmID) else { return "The swarm is gone." }
        return swarm.members.map { member in
            var parts = ["@\(member.name)", member.role.rawValue, member.agent.title + (member.model.map { " (\($0))" } ?? "")]
            let state = state(of: member)
            parts.append(state == .killed ? "removed" : state.rawValue)
            if state != .killed, let session = store.session(member.sessionID) {
                let places = store.checkoutProjects(for: session).compactMap { checkout -> String? in
                    guard let root = store.root(of: checkout) else { return nil }
                    return checkout.worktreeBranch.map { "\(root) on \($0)" } ?? root
                }
                parts.append(places.joined(separator: ", "))
            }
            return parts.joined(separator: " · ")
        }.joined(separator: "\n")
    }

    // MARK: - Keeping

    // A member's session can be deleted from the sidebar, or with its project, without
    // the board hearing of it. Such a member is removed, so a post to it fails instead of
    // waiting for a session that will never take it.
    private func forgetDeletedSessions() {
        for sessionID in drafts.keys where store.session(sessionID) == nil {
            drafts[sessionID] = nil
            settingUp.remove(sessionID)
        }
        var changed = false
        for swarm in swarms {
            for member in swarm.live where store.session(member.sessionID) == nil {
                update(swarm.id) { $0.remove(member.name) }
                changed = true
            }
        }
        // A swarm outlives nothing it could be reached from: with its owning session
        // deleted, its hidden coordinator and team would run on unseen.
        for swarm in swarms where swarm.host.map({ store.session($0) == nil }) == true && !ending.contains(swarm.id) {
            let id = swarm.id
            Task { @MainActor [weak self] in _ = await self?.end(id) }
        }
        for host in openRooms.keys where store.session(host) == nil { openRooms[host] = nil }
        guard changed else { return }
        save()
        clearScratch()
    }

    // A member's scratch folder goes when the member does. Any folder no live member owns
    // was left by one that has gone, perhaps while the app was not running. The delete
    // runs off the main thread, since a folder can hold gigabytes.
    private func clearScratch() {
        // With the board unread there is no telling which folders are still in use.
        guard loadError == nil else { return }
        let owners = Set(swarms.flatMap(\.live).map(\.sessionID.uuidString))
        let root = scratchRoot
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: root.path) else { return }
        let leftovers = names.filter { !owners.contains($0) }.map { root.appendingPathComponent($0) }
        guard !leftovers.isEmpty else { return }
        Task.detached(priority: .utility) {
            for folder in leftovers { try? FileManager.default.removeItem(at: folder) }
        }
    }

    // A board saved before bots were dealt has every member wearing the coordinator's
    // bot. Deal them now, in the order they joined, and dress each member's session to
    // match, so the team can be told apart by face like a newer board.
    package func dealMissingBots() {
        let bots = hands.bots()
        guard !bots.isEmpty else { return }
        var changed = false
        for index in swarms.indices {
            let lead = swarms[index].coordinator.flatMap { store.session($0.sessionID)?.agentAvatarName }
            var position = 0
            for slot in swarms[index].members.indices where swarms[index].members[slot].role != .coordinator {
                defer { position += 1 }
                guard swarms[index].members[slot].bot == nil,
                      let bot = SwarmBots.deal(to: position, coordinator: lead, bots: bots) else { continue }
                swarms[index].members[slot].bot = bot
                let sessionID = swarms[index].members[slot].sessionID
                if store.session(sessionID) != nil { store.setAgentAvatarName(bot, for: sessionID) }
                changed = true
            }
        }
        if changed { save() }
    }

    private func update(_ swarmID: UUID, _ change: (inout Swarm) -> Void) {
        guard let index = swarms.firstIndex(where: { $0.id == swarmID }) else { return }
        change(&swarms[index])
    }

    private func boardServer() throws -> SwarmBoardServer {
        if let server { return server }
        let made = SwarmBoardServer { [weak self] token, request in
            await self?.answer(token: token, request: request)
        }
        try made.start()
        server = made
        return made
    }

    package func stopServer() {
        server?.stop()
        server = nil
    }

    private static func token() -> String {
        (UUID().uuidString + UUID().uuidString).replacingOccurrences(of: "-", with: "").lowercased()
    }

    private func load() {
        guard let url else { return }
        do {
            swarms = try PersistentFile.loadJSON([Swarm].self, from: url) ?? []
        } catch is DecodingError {
            loadError = "The swarm file at \(url.path) could not be parsed. Fix or remove it before starting a swarm."
        } catch {
            loadError = PersistentFile.loadMessage(for: url, error: error)
        }
    }

    // A board that could not be read is never written over, since the file may still
    // hold swarms that a fix would bring back.
    private func save() {
        guard let url else { return }
        guard loadError == nil else {
            saveError = "Swarm changes were not saved because the existing swarm file could not be loaded."
            return
        }
        do {
            try PersistentFile.saveJSON(swarms, to: url)
            saveError = nil
        } catch {
            saveError = PersistentFile.saveMessage(for: url, error: error)
        }
    }
}

// The tools each member's agent is offered. Only the coordinator can add, remove and
// merge members; everyone can post, read and see who is on the board.
package enum SwarmTools {
    package static func definitions(for role: Swarm.Role) -> [[String: Any]] {
        func tool(_ action: SwarmToolCall.Action, _ description: String,
                  _ properties: [String: Any] = [:], required: [String] = []) -> [String: Any] {
            ["name": action.rawValue, "description": description,
             "inputSchema": ["type": "object", "properties": properties, "required": required]]
        }
        let string: [String: Any] = ["type": "string"]
        var tools = [
            tool(.post, "Post to the swarm's shared board. Address members with @name in the text or in to; @all reaches everyone and @group reaches a numbered group such as fix-1, fix-2. Every member it reaches is woken for a full turn, so address only those who must act on it.",
                 ["text": string,
                  "to": ["type": "array", "items": string,
                         "description": "Member names to address, without the @."],
                  "kind": ["type": "string", "enum": [Swarm.Post.Kind.problem.rawValue, Swarm.Post.Kind.signOff.rawValue],
                           "description": "Set problem when the post reports something that blocks merging someone's work, or sign_off when it signs work off. Leave it out for anything else."]],
                 required: ["text"]),
            tool(.read, "Read the posts addressed to you that you have not seen, or the whole board with all set to true.",
                 ["all": ["type": "boolean"]]),
            tool(.members, "List the swarm's members with their role, agent, state and where they work."),
            tool(.pin, "Pin a notice for the whole team. Unlike a post it wakes nobody; every member sees it each time it reads the board or is woken. Use it to claim something everyone shares, such as a heavy test run, or for a fact the team should keep in mind.",
                 ["text": string,
                  "until_turn_ends": ["type": "boolean",
                                      "description": "Take the notice down by itself when your current turn ends. Set it for a claim that only holds while you work, such as a test run."]],
                 required: ["text"]),
            tool(.unpin, "Take down a notice by its number, once it no longer holds. You can take down your own notices; the coordinator can take down anyone's.",
                 ["number": ["type": "integer"]], required: ["number"]),
        ]
        if role == .coordinator {
            tools += [
                tool(.add, "Add a worker or verifier. It gets its own session and its own Git worktree of every project, and its brief is posted to it on the board.",
                     ["name": ["type": "string", "description": "Lower-case letters, digits and dashes, such as parser or fix-2."],
                      "role": ["type": "string", "enum": ["worker", "verifier"]],
                      "agent": ["type": "string", "enum": AgentKind.allCases.map(\.rawValue)],
                      "model": string,
                      "brief": ["type": "string", "description": "What it owns, what it must not touch, what done means, and who to report to."]],
                     required: ["name", "role", "brief"]),
                tool(.remove, "Remove a member, deleting its session and worktrees. Refused while it has work you have not merged, unless force is true.",
                     ["name": string, "force": ["type": "boolean"]], required: ["name"]),
                tool(.merge, "Merge a member's committed branch into your own checkout of each project.",
                     ["name": string], required: ["name"]),
            ]
        }
        return tools
    }
}
