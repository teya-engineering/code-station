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
        // Asks the session's agent, in a turn of its chat, for a swarm brief. False when
        // the session could not take it.
        package var draftBrief: @MainActor (UUID, String) -> Bool = { _, _ in false }

        // `begin` is optional here so its refusal is written once, on the property.
        package init(isBusy: @escaping @MainActor (UUID) -> Bool,
                     deliver: @escaping @MainActor (UUID, String) -> Bool,
                     removeSession: @escaping @MainActor (ChatSession) async -> Result<Void, Swarm.Failure>,
                     availableAgents: @escaping @MainActor () -> [AgentKind],
                     defaults: @escaping @MainActor (AgentKind) -> SessionSettings,
                     stop: @escaping @MainActor (UUID) -> Void = { _ in },
                     teamSettled: @escaping @MainActor (UUID) -> Void = { _ in },
                     bots: @escaping @MainActor () -> [String] = { [] },
                     begin: (@MainActor (UUID, String, [Attachment], Swarm.TeamHints) -> Swarm.Failure?)? = nil,
                     draftBrief: @escaping @MainActor (UUID, String) -> Bool = { _, _ in false }) {
            self.isBusy = isBusy
            self.deliver = deliver
            self.removeSession = removeSession
            self.availableAgents = availableAgents
            self.defaults = defaults
            self.stop = stop
            self.teamSettled = teamSettled
            self.bots = bots
            if let begin { self.begin = begin }
            self.draftBrief = draftBrief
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
    package private(set) var handingBack: Set<UUID> = []
    // Names being added right now, so two calls racing for the same name cannot both win
    // while the first one's worktrees are still being cut.
    @ObservationIgnored private var adding: Set<String> = []
    // Results handed back from swarms that ended before the owning session's agent was told.
    @ObservationIgnored private var owedHandBackNotes: [UUID: [String]] = [:]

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

    // The session whose card stands for this one in a list: the owner of the swarm its
    // coordinator, worker or verifier is in. Nil for a session that has a card of its
    // own, which includes everyone in a swarm a session leads itself.
    package func owner(of sessionID: UUID) -> UUID? {
        membership(of: sessionID)?.swarm.host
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

    // Whether anyone in a swarm the session owns has a turn running. The session's own
    // agent may be idle, but its swarms are still at work and it has to read that way.
    package func isTeamAtWork(_ sessionID: UUID) -> Bool {
        hosted(by: sessionID).contains { isAtWork($0) }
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
        // A coordinator here is a session that leads a swarm itself, kept from a board saved
        // before every swarm had a coordinator of its own. It can still be read and ended.
        if let (_, member) = membership(of: sessionID) {
            return Swarm.Failure(member.role == .coordinator
                ? "This session leads a swarm of its own from an older version. End that swarm to start a new one."
                : "This session is @\(member.name) in a swarm, so it cannot start one of its own.")
        }
        if hosted(by: sessionID).count >= Swarm.sessionLimit {
            return Swarm.Failure("A session leads up to \(Swarm.sessionLimit) swarms. End one to start another.")
        }
        return nonGitProject(in: session)
    }

    // Why the session's checkout keeps a swarm from starting, or nil when every project is
    // clean. The coordinator's worktree forks from the last commit, so changes not yet
    // committed would stay behind without a word. A check that fails refuses too, since
    // it cannot say that nothing would be left behind.
    package func uncommittedWork(in sessionID: UUID) async -> Swarm.Failure? {
        guard let session = store.session(sessionID) else { return nil }
        for checkout in store.checkoutProjects(for: session) {
            guard let root = store.root(of: checkout) else { continue }
            let name = store.project(checkout.projectID)?.name ?? root
            switch await SwarmGit.uncommitted(in: root) {
            case .success(0):
                continue
            case .success(let count):
                return Swarm.Failure("\(name) has \(counted(count, "uncommitted change")). "
                    + "The swarm starts from the last commit, so commit or stash them first.")
            case .failure(let failure):
                return Swarm.Failure("Could not check \(name) for uncommitted changes (\(failure.message)).")
            }
        }
        return nil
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
        guard !settingUp.contains(sessionID), let draft = drafts[sessionID] else { return false }
        return !draft.task.isBlank
    }

    // Opens the session's New swarm dialog on its draft, and starts a draft if it has none.
    package func openSetup(for sessionID: UUID) {
        guard membership(of: sessionID) == nil, let session = store.session(sessionID) else { return }
        if drafts[sessionID] == nil {
            drafts[sessionID] = SwarmDraft(lead: session.agent, installed: hands.availableAgents())
        }
        settingUp.insert(sessionID)
    }

    // Closes the dialog and keeps the draft.
    package func closeSetup(for sessionID: UUID) {
        settingUp.remove(sessionID)
        drafts[sessionID]?.refusal = nil
    }

    package func editDraft(_ sessionID: UUID, _ change: (inout SwarmDraft) -> Void) {
        guard var draft = drafts[sessionID] else { return }
        change(&draft)
        drafts[sessionID] = draft
    }

    // Whether the chat has anything a brief could be drafted from.
    package func canDraftBrief(for sessionID: UUID) -> Bool {
        store.transcript(of: sessionID).contains { $0.role == .user && $0.swarmBrief != true }
    }

    // Asks the session's agent to write the brief from its chat. The reply lands in the
    // draft when the turn ends. Refused while a turn is running, since the brief has to
    // say where the chat ended up.
    @discardableResult
    package func draftBrief(for sessionID: UUID) -> Swarm.Failure? {
        guard let draft = drafts[sessionID], !draft.drafting else { return nil }
        let failure: Swarm.Failure?
        if hands.isBusy(sessionID) {
            failure = Swarm.Failure("Wait for this session's turn to end, so the brief covers all of it.")
        } else if !canDraftBrief(for: sessionID) {
            failure = Swarm.Failure("This chat has nothing to draft a brief from yet.")
        } else if !hands.draftBrief(sessionID, SwarmInstructions.briefRequest) {
            failure = Swarm.Failure("This session could not take the request.")
        } else {
            failure = nil
        }
        editDraft(sessionID) {
            $0.refusal = failure?.message
            guard failure == nil else { return }
            $0.drafting = true
            $0.taskAtDraft = $0.task
            $0.offeredBrief = nil
        }
        return failure
    }

    // The agent's brief, read from the chat once the turn that wrote it has ended: what it
    // said after the last request for one.
    package static func draftedBrief(in transcript: [ChatMessage]) -> String? {
        guard let request = transcript.last(where: { $0.role == .user && $0.swarmBrief == true }) else { return nil }
        return briefFolds(in: transcript).lines[request.id] ?? nil
    }

    // The requests for a swarm brief in a chat, each with the reply that followed it, and
    // the replies the chat folds under the request's one line. The reply is nil while it
    // has not said anything yet.
    package static func briefFolds(in messages: some Collection<ChatMessage>)
        -> (lines: [UUID: String?], hidden: Set<UUID>) {
        var lines: [UUID: String?] = [:]
        var hidden: Set<UUID> = []
        var open: UUID?
        var reply: [String] = []
        func close() {
            if let open { lines[open] = reply.isEmpty ? nil : reply.joined(separator: "\n\n") }
            open = nil
            reply = []
        }
        for message in messages {
            if message.role == .user {
                close()
                if message.swarmBrief == true { open = message.id }
            } else if open != nil, message.role == .assistant {
                hidden.insert(message.id)
                if !message.text.isBlank { reply.append(message.text.trimmed) }
            }
        }
        close()
        return (lines, hidden)
    }

    private func landDraftedBrief(for sessionID: UUID) {
        guard drafts[sessionID]?.drafting == true else { return }
        guard let brief = Self.draftedBrief(in: store.transcript(of: sessionID)) else {
            editDraft(sessionID) {
                $0.drafting = false
                $0.refusal = "The agent wrote no brief. Try again, or write it yourself."
            }
            return
        }
        editDraft(sessionID) { $0.land(brief) }
    }

    // Starts the swarm the session has set up, led by a coordinator made for it. The
    // coordinator is a hidden session with a worktree of its own, so the session's
    // checkout and its agent stay free while the swarm works. False when the swarm did
    // not start, and a refusal is left in the draft.
    @discardableResult
    package func startHosted(_ hostID: UUID) async -> Bool {
        guard let draft = drafts[hostID], !preparing.contains(hostID) else { return false }
        func refuse(_ message: String) -> Bool {
            drafts[hostID]?.refusal = message
            return false
        }
        drafts[hostID]?.refusal = nil
        if draft.task.isBlank { return refuse("Say what the team should do.") }
        if let blocker = startBlocker(for: hostID) { return refuse(blocker.message) }
        guard let host = store.session(hostID) else { return refuse("This session is no longer in the app.") }

        preparing.insert(hostID)
        defer { preparing.remove(hostID) }
        if let dirty = await uncommittedWork(in: hostID) { return refuse(dirty.message) }
        let lead: ChatSession
        switch await createCoordinator(from: host) {
        case .failure(let failure): return refuse(failure.message)
        case .success(let made): lead = made
        }
        let name = nextSwarmName(for: hostID)
        store.renameSession(lead.id, to: "Coordinator · \(name)")
        if var settings = host.settings {
            settings.model = store.session(lead.id)?.settings?.model
            store.setSettings(settings, for: lead.id)
        }

        // The board is made as the coordinator begins, and reads its owner and name from
        // the draft the coordinator holds.
        var handed = drafts[hostID] ?? draft
        handed.host = hostID
        handed.name = name
        drafts[lead.id] = handed
        let failure = hands.begin(lead.id, handed.task, handed.attachments, handed.hints)
        drafts[lead.id] = nil
        if let failure {
            _ = await hands.removeSession(lead)
            return refuse(failure.message)
        }
        drafts[hostID] = nil
        settingUp.remove(hostID)
        openRooms[hostID] = lead.id
        return true
    }

    // Swarms are numbered in the order the session started them. A number is never
    // given twice, even once its swarm has ended, because the chat keeps a line for
    // every swarm the session started and two lines with one name would read as one swarm.
    private func nextSwarmName(for hostID: UUID) -> String {
        let lines = store.transcript(of: hostID).compactMap(\.swarmLine).filter { $0.kind == .started }
        let live = hosted(by: hostID)
        let taken = Set((lines.map(\.name) + live.map(\.label)).map { $0.lowercased() })
        var number = Set(lines.map(\.swarm) + live.map(\.id)).count + 1
        while taken.contains("swarm \(number)") { number += 1 }
        return "Swarm \(number)"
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
                                                copyingLayout: true, opens: false)
            result = await SessionLifecycle.createWorkspaceSession(choice, in: workspace, store: store,
                                                                   worktrees: worktrees)
        } else if let project = store.project(host.projectID), host.workspaceID == nil {
            result = await SessionLifecycle.createWorktreeSession(
                in: project, id: id, base: host.worktreeBranch, agent: host.agent, model: host.settings?.model,
                agentAvatarName: host.agentAvatarName, opens: false, store: store, worktrees: worktrees)
        } else {
            return .failure(Swarm.Failure("The project or workspace is no longer available."))
        }
        return result.mapError { Swarm.Failure("\($0.title): \($0.message)") }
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
            swarm.name = drafts[sessionID]?.name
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
        if let handedBack = takeHandBackNote(for: sessionID) { return handedBack }
        guard let (swarm, member) = membership(of: sessionID),
              let note = swarm.stopNote(for: member.name) else { return nil }
        update(swarm.id) { $0.clearStop(of: member.name) }
        save()
        return note
    }

    // What the owning session's agent is told at the start of its next turn about results
    // the person handed back since its last one. A swarm says nothing to that agent on its
    // own.
    private func takeHandBackNote(for sessionID: UUID) -> String? {
        var notes = owedHandBackNotes.removeValue(forKey: sessionID) ?? []
        for swarm in hosted(by: sessionID) where swarm.handedBackAt != nil && swarm.handBackTold != true {
            if let note = swarm.handBackNote { notes.append(note) }
            update(swarm.id) { $0.handBackTold = true }
        }
        guard !notes.isEmpty else { return nil }
        save()
        return notes.joined(separator: "\n\n")
    }

    // The longest report the session's agent is handed. It goes into another agent's
    // context, and the board keeps the rest.
    package static let handBackReportLimit = 4000

    // What the session's agent is told, and what the person reads on the chat's card: the
    // code that came back, and the coordinator's report.
    package static func handBackNote(for swarm: Swarm, brought: SwarmGit.Progress) -> String {
        var lines = ["The person handed back \(swarm.label), the swarm started from this chat to: \(swarm.title)"]
        let merged = swarm.team.filter { $0.merged != nil }.map { "@\($0.name)" }
        if brought.commits > 0 {
            let branches = merged.isEmpty ? "" : " from the branches of \(merged.joined(separator: ", "))"
            lines.append("Its work is now merged into your checkout\(branches): \(counted(brought.commits, "commit")), "
                + "+\(brought.added) -\(brought.removed). Read the changes before you build on them.")
        } else {
            lines.append("It changed no code.")
        }
        guard let report = swarm.report else {
            lines.append("The coordinator wrote no report, so the changes are all there is to go on.")
            return lines.joined(separator: "\n")
        }
        var text = report.text
        if text.count > handBackReportLimit {
            let kept = Swarm.Report(summary: report.summary, open: report.open, date: report.date).text
            text = String(kept.prefix(handBackReportLimit)) + "\n\nThe rest of the report is in the swarm's room."
        }
        lines.append("The coordinator's report:\n\n" + text)
        return lines.joined(separator: "\n")
    }

    private func handBackSummary(of swarm: Swarm, brought: SwarmGit.Progress) -> String {
        guard brought.commits > 0 else {
            return "Handed back \(swarm.label): " + (swarm.report == nil ? "no code and no report" : "report, no code changed")
        }
        let branches = swarm.team.count { $0.merged != nil }
        return "Handed back \(swarm.label): "
            + (branches > 0 ? "\(counted(branches, "branch", plural: "branches")) merged, " : "")
            + "\(counted(brought.commits, "commit")), +\(brought.added) -\(brought.removed)"
    }

    // Whether the swarm holds merged work the session that owns it does not have yet.
    package func notHandedBack(_ swarmID: UUID) async -> Bool {
        guard let swarm = swarm(swarmID), let hostID = swarm.host, let host = store.session(hostID),
              let lead = swarm.coordinator.flatMap({ store.session($0.sessionID) }) else { return false }
        for pair in pairs(worker: lead, coordinator: host) {
            if await SwarmGit.unlanded(pair) != nil { return true }
        }
        return false
    }

    // Gives the swarm's result back to the session that owns it, the way a tool call gives
    // back its result: the merged work goes into the session's checkout when there is any,
    // and the coordinator's report goes to its agent at the start of its next turn. The
    // chat keeps one card with the same words. Refused while either side has a turn
    // running, since a merge changes files under it.
    package func handBack(
        _ swarmID: UUID, reviewed: [SwarmGit.ReviewRange]? = nil,
        merge: @MainActor (SwarmGit.Pair) async -> Result<String, Swarm.Failure> = SwarmGit.merge
    ) async -> Result<String, Swarm.Failure> {
        guard let swarm = swarm(swarmID), let hostID = swarm.host, let host = store.session(hostID),
              let lead = swarm.coordinator.flatMap({ store.session($0.sessionID) }) else {
            return .failure(Swarm.Failure("That swarm is no longer in the app."))
        }
        guard swarm.handedBackAt == nil, !ending.contains(swarmID),
              !hosted(by: hostID).contains(where: { handingBack.contains($0.id) }) else {
            return .failure(Swarm.Failure("A handover is already in progress or this swarm is no longer pending."))
        }
        handingBack.insert(swarmID)
        defer { handingBack.remove(swarmID) }
        guard !isAtWork(swarm) else {
            return .failure(Swarm.Failure("The swarm is still working. Hand it back once it has stopped."))
        }
        guard !hands.isBusy(hostID) else {
            return .failure(Swarm.Failure("Wait for this session's turn to end, so the merge does not change files under it."))
        }
        var brought = SwarmGit.Progress()
        var ahead: [SwarmGit.Pair] = []
        for pair in pairs(worker: lead, coordinator: host) {
            guard let progress = await SwarmGit.progress(pair) else {
                return .failure(Swarm.Failure("\(pair.projectName): could not tell what \(pair.branch) holds."))
            }
            guard progress.commits > 0 else { continue }
            brought = brought + progress
            ahead.append(pair)
        }
        guard !ahead.isEmpty || swarm.report != nil else {
            return .failure(Swarm.Failure("The swarm changed no code and wrote no report, so there is nothing to hand back. "
                + "Ask the coordinator for a report first."))
        }
        // The person may have switched branches or the coordinator may have
        // committed again while the review was open. Check every project first.
        var ranges: [SwarmGit.ReviewRange] = []
        for pair in ahead {
            if let range = try? await SwarmGit.reviewRange(pair) { ranges.append(range) }
        }
        if let reviewed, ranges.count != ahead.count || reviewed != ranges {
            return .failure(Swarm.Failure("The changes or destination have changed. Review them again before handing back."))
        }
        guard let latest = self.swarm(swarmID), !isAtWork(latest), !hands.isBusy(hostID) else {
            return .failure(Swarm.Failure("Wait for the swarm and session to finish their turns before handing back."))
        }
        var problems: [String] = []
        for pair in ahead {
            if case .failure(let failure) = await merge(pair) { problems.append(failure.message) }
        }
        guard problems.isEmpty else { return .failure(Swarm.Failure(problems.joined(separator: "\n"))) }
        let current = self.swarm(swarmID) ?? swarm
        let note = Self.handBackNote(for: current, brought: brought)
        update(swarmID) {
            $0.handedBackAt = Date()
            $0.handBackTold = false
            $0.handBackNote = note
            $0.handBackRanges = ranges.count == ahead.count ? ranges : nil
        }
        save()
        let summary = handBackSummary(of: current, brought: brought)
        store.append(ChatMessage(role: .system, text: summary,
                                 swarmLine: SwarmLine(swarm: swarmID, name: swarm.label, kind: .handedBack,
                                                      report: note)),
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
        guard !handingBack.contains(swarmID) else {
            return .failure(Swarm.Failure("Wait for the handover to finish before ending the swarm."))
        }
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
            if current.handedBackAt != nil, current.handBackTold != true, let note = current.handBackNote {
                owedHandBackNotes[host, default: []].append(note)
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
        if drafts[sessionID]?.drafting == true {
            // The runner reports the end before it has let the session go.
            Task { @MainActor [weak self] in self?.landDraftedBrief(for: sessionID) }
            return
        }
        guard let (swarm, member) = membership(of: sessionID) else { return }
        var cleared = false
        update(swarm.id) { cleared = $0.clearNotices(of: member.name, onlyTurnClaims: true) }
        if cleared { save() }
        Task { @MainActor [weak self] in
            guard let self else { return }
            deliverUnread(to: member.name, in: swarm.id)
            // A swarm reports through the session that owns it, and its coordinator's last
            // turn ending is the end of its work too. A session that leads a swarm itself
            // is told of its own turns as any session is.
            guard let current = self.swarm(swarm.id), let host = current.host, store.session(host) != nil,
                  current.coordinator.map({ store.session($0.sessionID) != nil }) == true,
                  !isAtWork(current) else { return }
            hands.teamSettled(host)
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

        let bot = SwarmBots.deal(to: swarm.team.count, coordinator: coordinator.agentAvatarName,
                                 bots: hands.bots())
        let created = await createSession(for: new, coordinator: coordinator, swarmID: swarmID, bot: bot)
        let session: ChatSession
        switch created {
        case .failure(let failure): return .failure(failure)
        case .success(let made): session = made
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
                copyingLayout: true, opens: false)
            result = await SessionLifecycle.createWorkspaceSession(choice, in: workspace, store: store,
                                                                   worktrees: worktrees)
        } else if let lead = checkouts.first, let project = store.project(lead.projectID) {
            result = await SessionLifecycle.createWorktreeSession(
                in: project, id: sessionID, base: lead.worktreeBranch, branch: branch, agent: new.agent,
                model: model, agentAvatarName: bot, opens: false, store: store, worktrees: worktrees)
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
        if [.add, .remove, .merge, .report].contains(action), member.role != .coordinator {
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
        case .report:
            func text(_ key: String) -> String? { (input[key] as? String).flatMap { $0.isBlank ? nil : $0.trimmed } }
            guard let summary = text("summary") else {
                return .failure(Swarm.Failure("Say in summary what the swarm did."))
            }
            let replaced = swarm(swarmID)?.report != nil
            update(swarmID) {
                $0.report = Swarm.Report(summary: summary, decisions: text("decisions"), open: text("open"),
                                         findings: text("findings"))
            }
            save()
            return .success((replaced ? "Replaced your report." : "Saved your report.")
                + " The person hands it back to their session with the merged work. End your turn now.")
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
                tool(.report, "Write the swarm's report once the team is done and its work is merged. It goes back to the person's own session with the merge, and that session's agent has none of the board, so keep it short and concrete. Calling it again replaces the report.",
                     ["summary": ["type": "string", "description": "What the swarm did."],
                      "decisions": ["type": "string", "description": "What was chosen and why, including what was tried and dropped."],
                      "open": ["type": "string", "description": "Known issues, the verifier's notes, and what is left for the session to do."],
                      "findings": ["type": "string", "description": "For a swarm that looked into something rather than changed code: what it found."]],
                     required: ["summary"]),
            ]
        }
        return tools
    }
}
