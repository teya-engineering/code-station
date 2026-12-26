import Foundation
import Observation

package struct PersistenceFailure: LocalizedError, Equatable, Sendable {
    package let message: String

    package init(message: String) {
        self.message = message
    }
    package var errorDescription: String? { message }
}

package struct PendingSessionRemoval: Identifiable, Codable, Equatable {
    package struct Worktree: Codable, Equatable, Sendable {
        package let path: String
        package let projectPath: String?
        package let branch: String?
    }

    package var id: UUID { session.id }
    package let session: ChatSession
    package let worktrees: [Worktree]

    package init(session: ChatSession, worktrees: [Worktree]) {
        self.session = session
        self.worktrees = worktrees
    }
}

package enum SessionDestination: Hashable {
    case conversation
    // The Design board behind the session's tab, which is where a session whose Design
    // companion is the live conversation belongs.
    case design
    case troubleshoot
    case changes
    case change(root: String, path: String)
    case explorer
    case reviews
}

package struct SessionOpenRequest: Hashable {
    package let sessionID: UUID
    package let destination: SessionDestination

    package init(sessionID: UUID, destination: SessionDestination) {
        self.sessionID = sessionID
        self.destination = destination
    }
}

package struct SidebarDestination: Equatable {
    package let containerID: UUID
    package var sessionID: UUID? = nil

    package init(containerID: UUID, sessionID: UUID? = nil) {
        self.containerID = containerID
        self.sessionID = sessionID
    }
}

// Something that has left the app for good, named by what it was so whatever else is
// keyed to it can be matched without guessing which kind of id this is.
package enum RemovedOwner: Hashable {
    case project(UUID)
    case workspace(UUID)
    case session(UUID)
}

// Projects and their conversations. What the app knows about a session - its title, what
// it cost, where it runs - lives in one index file and is always in memory. The
// conversation itself is a file per session, read when the session is opened and dropped
// when nothing needs it, so a hundred sessions cost what one of them does.
//
// Agent connections and processes are owned by SessionRunner.
@MainActor
@Observable
package final class ProjectStore {
    // MARK: - Projects and sessions

    package private(set) var projects: [Project] = []
    // Folders that are looked up like projects but never listed as one: a plain folder a
    // workspace holds, and the folder made for a workspace that has no project.
    package private(set) var folders: [Project] = []
    package private(set) var workspaces: [ProjectWorkspace] = []
    // Session records. The conversations are kept apart, one object each, so a reply
    // streaming into one session redraws only what shows that conversation.
    package private(set) var sessions: [ChatSession] = []
    @ObservationIgnored private var transcripts: [UUID: Transcript] = [:]
    @ObservationIgnored private var sidebarSessionCache: [ChatSession] = []
    private var sidebarSessionRevision = 0
    // The Design conversation behind a session, keyed by the session it belongs to. A
    // companion has no row of its own, so this is published beside the cards: it is what
    // lets a row say what Design is doing and open on the board instead of the chat.
    package private(set) var designCompanions: [UUID: ChatSession] = [:]
    // A checkout exists before its session can be saved. Keeping that short gap visible
    // prevents an orphan scan from offering the checkout for deletion while it is claimed.
    package private(set) var creatingWorktreePaths: [UUID: Set<String>] = [:]
    // Known projects each session's agent has worked in without the session holding them,
    // and repositories it opened pull requests on that no project holds, read back from
    // its transcript. Not saved: the transcript can always be read again.
    package private(set) var projectReach: [UUID: ProjectReach.Survey] = [:]
    @ObservationIgnored private var reachScans: [UUID: Int] = [:]

    // MARK: - Navigation and attention

    package let navigation: ProjectNavigation
    package let attention = SessionAttention()
    @ObservationIgnored private var snoozeExpiry: Task<Void, Never>?
    // Sessions whose timed snooze ran out on its own, with the snooze they had, waiting
    // for the window to tell the person they are back. A snooze ended by a reply, a
    // question or a click needs no reminder, since that already says so.
    package private(set) var snoozeReminders: [(sessionID: UUID, snooze: SessionSnooze)] = []

    // MARK: - Removal

    // Told when a project, workspace or session leaves the app for good, so whatever else
    // is keyed to it can go at the same time. A running terminal is the reason this
    // exists: the store owns none of that and should not have to know it is there.
    @ObservationIgnored package var onRemoved: ((RemovedOwner) -> Void)?
    // Told when a project, task or workspace joins the app, so whatever starts out with
    // every place, such as the main message board, can take it in.
    @ObservationIgnored package var onAdded: ((UUID) -> Void)?
    // Told about a session once its removal is certain but before its transcript is
    // deleted, so Stats can keep what it counted when the person asked it to.
    @ObservationIgnored package var onSessionLeaving: ((ChatSession) -> Void)?
    // A project or workspace leaves the lists before its sessions are taken down, so it
    // is held here while they go, and a leaving session can still say where it lived.
    @ObservationIgnored private var leavingProjects: [Project] = []
    @ObservationIgnored private var leavingWorkspaces: [ProjectWorkspace] = []
    package private(set) var pendingSessionRemovals: [PendingSessionRemoval] = []

    // MARK: - Files

    package let storeURL: URL
    // One file per conversation, named by session id.
    package let transcriptsURL: URL
    // Design output stays beside the conversation store instead of becoming an untracked
    // file in the repository it is previewing.
    package let designsURL: URL
    package let removalJournalURL: URL
    // Where a workspace with no project gets a folder of its own to work in.
    package let workspaceHomesURL: URL
    private let files: PersistentFileClient
    private let persistence: ProjectPersistence

    // MARK: - Failures

    package private(set) var loadError: String?
    package private(set) var saveError: String?
    package private(set) var transcriptLoadErrors: [UUID: String] = [:]
    @ObservationIgnored private var indexLoadError: String?
    @ObservationIgnored private var removalJournalLoadError: String?

    // MARK: - Conversations in memory

    // Why a conversation is in memory. The session on screen is held while it is open,
    // and a session with a turn in flight is held whether or not anyone is watching it,
    // since the reply has to land somewhere. A session nobody holds gives its messages
    // back to disk.
    package enum TranscriptHold: Hashable { case open, running, remote, swarm(UUID) }

    @ObservationIgnored private var holds: [UUID: Set<TranscriptHold>] = [:]
    // Conversations being read in. One read at a time per session, and cancelled if the
    // hold that asked for it is given back before it lands.
    private var transcriptLoads: [UUID: Task<Void, Never>] = [:]
    // Conversations nothing holds any more that still owe a write. They go once the
    // bytes are on disk.
    @ObservationIgnored private var evictWhenWritten: Set<UUID> = []

    // MARK: - Imports

    @ObservationIgnored private var importsInFlight: Set<String> = []
    @ObservationIgnored private var historyIndexReads: [UUID: Task<Set<String>?, Never>] = [:]

    // MARK: - Saving

    // Coalesce the burst of writes that a streaming reply produces into one file write.
    @ObservationIgnored private lazy var saver = DebouncedSaver(delay: .seconds(1)) { [weak self] in
        self?.startSave()
    }
    // What has changed since the last write. A streamed reply touches one conversation
    // and the numbers the sidebar shows for it, so those are the only two files that
    // ever need rewriting, however many sessions the app is holding.
    @ObservationIgnored private var dirtyTranscripts: Set<UUID> = []
    @ObservationIgnored private var transcriptRevisions: [UUID: Int] = [:]
    @ObservationIgnored private var indexDirty = false
    @ObservationIgnored private var indexRevision = 0
    @ObservationIgnored private var saveGeneration = 0
    @ObservationIgnored private var lastCompletedGeneration = 0
    @ObservationIgnored private var asynchronousWriteInFlight = false
    @ObservationIgnored private var saveAfterCurrentWrite = false
    @ObservationIgnored private var saveWaiters: [CheckedContinuation<Bool, Never>] = []

    private struct RemovalJournal: Codable {
        package var removals: [PendingSessionRemoval]
    }

    package nonisolated static var defaultStoreURL: URL {
        (ProcessInfo.processInfo.environment["CODE_STATION_STORE"]
            ?? ProcessInfo.processInfo.environment["CONDUCTOR_STORE"])
            .map { URL(fileURLWithPath: $0) }
            ?? AppPaths.supportFile("projects.json", movedFrom: AppPaths.legacy("projects.json"))
    }

    package init(preferences: UserDefaults = .standard, storeURL: URL? = nil, files: PersistentFileClient = .live) {
        navigation = ProjectNavigation(preferences: preferences)
        self.storeURL = storeURL ?? Self.defaultStoreURL
        self.files = files
        persistence = ProjectPersistence(storeURL: self.storeURL, files: files)
        // Named after the index rather than fixed, so a store pointed somewhere else -
        // a test, a second copy of the app - takes its conversations with it.
        transcriptsURL = self.storeURL.deletingLastPathComponent()
            .appendingPathComponent(self.storeURL.deletingPathExtension().lastPathComponent
                + "-transcripts", isDirectory: true)
        designsURL = self.storeURL.deletingLastPathComponent()
            .appendingPathComponent(self.storeURL.deletingPathExtension().lastPathComponent
                + "-designs", isDirectory: true)
        removalJournalURL = self.storeURL.deletingLastPathComponent()
            .appendingPathComponent(self.storeURL.deletingPathExtension().lastPathComponent
                + "-removals.json")
        workspaceHomesURL = self.storeURL.deletingLastPathComponent()
            .appendingPathComponent(self.storeURL.deletingPathExtension().lastPathComponent
                + "-workspace-homes", isDirectory: true)
        loadRemovalJournal()
        load()
    }

    // MARK: - Selection

    package var selection: SidebarSelection? {
        get { navigation.selection }
        set {
            let previous = navigation.selection
            guard newValue != previous else { return }
            navigation.selection = newValue
            if case .session(let id) = previous {
                markSessionSeen(id)
                release(id, for: .open)
            }
            if case .session(let id) = newValue {
                attention.clearFinished(id)
                if markedUnread.contains(id) { setMarkedUnread(false, for: id) }
                hold(id, for: .open)
            }
        }
    }

    package var selectedProjectID: UUID? {
        get { navigation.selectedProjectID }
        set {
            // A plain folder's page opens only through selectProject, so a folder is
            // never the project the window falls back to when nothing else is selected.
            navigation.selectedProjectID = folders.contains { $0.id == newValue } ? nil : newValue
        }
    }

    package var history: NavigationHistory { navigation.history }
    package var sessionOpenRequest: SessionOpenRequest? { navigation.sessionOpenRequest }

    package func pointSidebarItem(_ id: UUID, _ hovering: Bool) {
        navigation.pointSidebarItem(id, hovering: hovering)
    }

    package func armSidebarDisclosure(_ id: UUID, _ armed: Bool) {
        navigation.armSidebarDisclosure(id, armed: armed)
    }

    package var finished: Set<UUID> { attention.finished }
    package var markedUnread: Set<UUID> { attention.markedUnread }

    // MARK: - Lookups

    package func project(_ id: UUID) -> Project? {
        projects.element(withID: id) ?? folders.element(withID: id)
    }
    package func workspace(_ id: UUID) -> ProjectWorkspace? { workspaces.element(withID: id) }
    // The member a workspace's sessions work in. Nil while it has none.
    package func lead(of workspace: ProjectWorkspace) -> Project? {
        workspace.leadProjectID.flatMap(project)
    }
    // Also finds one that is being removed right now, for whatever is told about its
    // sessions as they go.
    package func owningProject(_ id: UUID) -> Project? {
        project(id) ?? leavingProjects.first { $0.id == id }
    }
    package func owningWorkspace(_ id: UUID) -> ProjectWorkspace? {
        workspace(id) ?? leavingWorkspaces.first { $0.id == id }
    }
    package func session(_ id: UUID) -> ChatSession? { sessions.element(withID: id) }

    package var protectedWorktreePaths: Set<String> {
        var paths = Set(pendingSessionRemovals.flatMap(\.worktrees).map(\.path))
        for reserved in creatingWorktreePaths.values { paths.formUnion(reserved) }
        for session in sessions {
            paths.formUnion(checkoutProjects(for: session).compactMap(\.worktreePath))
        }
        return Set(paths.map(Self.standardizedPath))
    }

    package func protectedWorktreePaths(for project: Project) -> Set<String> {
        var paths = Set(pendingSessionRemovals.flatMap(\.worktrees).map(\.path))
        paths.formUnion(creatingWorktreePaths[project.id, default: []])
        for session in sessions {
            paths.formUnion(checkoutProjects(for: session).compactMap { checkout in
                checkout.projectID == project.id ? checkout.worktreePath : nil
            })
        }
        return Set(paths.map(Self.standardizedPath))
    }

    package func protectsWorktree(at path: String) -> Bool {
        protectedWorktreePaths.contains(Self.standardizedPath(path))
    }

    package func reserveWorktree(at path: String, for projectID: UUID) {
        creatingWorktreePaths[projectID, default: []].insert(Self.standardizedPath(path))
    }

    package func releaseWorktreeReservation(at path: String, for projectID: UUID) {
        creatingWorktreePaths[projectID]?.remove(Self.standardizedPath(path))
        if creatingWorktreePaths[projectID]?.isEmpty == true {
            creatingWorktreePaths[projectID] = nil
        }
    }

    private static func standardizedPath(_ path: String) -> String {
        URL(fileURLWithPath: path).standardizedFileURL.path
    }

    // Companion Design conversations are reached through their source session rather
    // than appearing as duplicate sessions everywhere the app lists conversations.
    package var userSessions: [ChatSession] { sessions.filter { !$0.isDesignSession } }

    package var regularProjects: [Project] {
        projects.filter { $0.kind == .project }
    }

    // Folders that workspaces hold without them being projects.
    package var plainFolders: [Project] {
        folders.filter { $0.kind == .folder }
    }

    // The rail's cards: every session that has a row of its own, with what its Design
    // companion has done folded in.
    package var sidebarSessions: [ChatSession] {
        _ = sidebarSessionRevision
        return sidebarSessionCache
    }

    package func sidebarSession(_ id: UUID) -> ChatSession? {
        sidebarSessions.element(withID: id)
    }

    package func standaloneSessions(for projectID: UUID) -> [ChatSession] {
        userSessions.filter { $0.projectID == projectID && $0.workspaceID == nil }
            .sorted(by: SessionSort.pinnedFirstByLastActivity)
    }

    package func sessions(in workspaceID: UUID) -> [ChatSession] {
        userSessions.filter { $0.workspaceID == workspaceID }
            .sorted(by: SessionSort.pinnedFirstByLastActivity)
    }

    // The workspace the window is in: the one whose page is open, or the one the open
    // session belongs to.
    package var workspaceInView: ProjectWorkspace? {
        switch selection {
        case .workspace(let id): workspace(id)
        case .session(let id): session(id)?.workspaceID.flatMap(workspace)
        case .home, .remote, .tools, .tool, .board, nil: nil
        }
    }

    package var sidebarDestination: SidebarDestination? {
        switch selection {
        case .session(let id):
            guard let session = sidebarSession(id) else { return nil }
            return SidebarDestination(containerID: session.containerID,
                                      sessionID: session.id)
        case .workspace(let id):
            return workspace(id).map { SidebarDestination(containerID: $0.id) }
        case nil:
            return selectedProjectID.flatMap(project).map { SidebarDestination(containerID: $0.id) }
        case .home, .remote, .tools, .tool, .board:
            return nil
        }
    }

    package var selectedProject: Project? {
        switch selection {
        case .session(let id): return session(id).flatMap { project($0.projectID) }
        case .home, .remote, .tools, .tool, .workspace, .board: return nil
        case nil: return selectedProjectID.flatMap(project)
        }
    }

    // MARK: - What is on screen
    //
    // Navigation is a preference, not project data. Persist it directly so moving around
    // the app never rewrites the project index.

    // Home sits above project navigation. The last project stays remembered so leaving
    // Home takes the user back to the same working context instead of changing their place.
    package func selectHome() {
        selection = .home
        navigation.arrived()
    }

    package func selectRemote() {
        selection = .remote
        navigation.arrived()
    }

    package func selectTools() {
        selection = .tools
        navigation.arrived()
    }

    package func selectTool(_ page: ToolPage) {
        selection = .tool(page)
        navigation.arrived()
    }

    // Boards are kept by their own store, so it answers whether one is still there.
    @ObservationIgnored package var boardExists: (UUID) -> Bool = { _ in false }

    package func selectBoard(_ id: UUID) {
        guard boardExists(id) else { return }
        selection = .board(id)
        navigation.arrived()
    }

    // Choosing a project is different from opening a conversation. Keeping the two
    // actions separate leaves the project screen available until a session is chosen.
    // A plain folder opens its page only when asked for by name like this. It has no
    // sidebar row, so it is never revealed there.
    package func selectProject(_ id: UUID, revealingInSidebar: Bool = true) {
        guard let project = project(id) else { return }
        navigation.selectedProjectID = id
        selection = nil
        navigation.revealProject(id, enabled: revealingInSidebar && project.kind != .folder)
    }

    package func selectSession(_ id: UUID, destination: SessionDestination = .conversation,
                       revealingInSidebar: Bool = true) {
        let visibleID = userFacingSessionID(for: id)
        guard let session = session(visibleID) else { return }
        // Asking for a Design conversation means asking for the board it draws on. It has
        // no row of its own, so it is reached through the tab of the session that owns it.
        let landing: SessionDestination = destination == .conversation && id != visibleID
            ? .design
            : destination
        selectedProjectID = session.projectID
        selection = .session(visibleID)
        navigation.revealSession(visibleID, destination: landing, enabled: revealingInSidebar)
    }

    package func selectWorkspace(_ id: UUID, revealingInSidebar: Bool = true) {
        guard workspace(id) != nil else { return }
        selection = .workspace(id)
        navigation.revealProject(id, enabled: revealingInSidebar)
    }

    // MARK: - Back and forward
    //
    // Cmd+[ and Cmd+] are Back and Forward everywhere else on the Mac, so here they walk
    // the places already visited rather than the order the sidebar happens to be in.

    // Where the app is pointed right now. A project is chosen without opening anything,
    // so it is the one place that is read from `selectedProjectID` instead of `selection`.
    package var currentPlace: NavigationPlace? { navigation.currentPlace }

    package var canGoBack: Bool { history.canGoBack }
    package var canGoForward: Bool { history.canGoForward }

    @discardableResult
    package func goBack() -> Bool {
        guard let place = navigation.history.goBack(reachable: stillExists) else { return false }
        open(place)
        return true
    }

    @discardableResult
    package func goForward() -> Bool {
        guard let place = navigation.history.goForward(reachable: stillExists) else { return false }
        open(place)
        return true
    }

    package func noteSessionTab(_ destination: SessionDestination, for sessionID: UUID) {
        navigation.lastSessionTabs[sessionID] = destination
    }

    private func open(_ place: NavigationPlace) {
        navigation.walk(place) { place in
            switch place {
            case .home: selectHome()
            case .remote: selectRemote()
            case .tools: selectTools()
            case .tool(let page): selectTool(page)
            case .project(let id): selectProject(id)
            case .session(let id): selectSession(id, destination: lastTab(of: id))
            case .workspace(let id): selectWorkspace(id)
            case .board(let id): selectBoard(id)
            }
        }
    }

    // A board that has since been removed is not worth coming back to: opening the Design
    // tab without one would start a fresh Design instead.
    package func lastTab(of sessionID: UUID) -> SessionDestination {
        let destination = navigation.lastSessionTabs[sessionID] ?? .conversation
        guard destination == .design, let session = session(sessionID) else { return destination }
        return designSession(for: sessionID) != nil || session.sourceDesignSessionID != nil
            ? .design
            : .conversation
    }

    private func stillExists(_ place: NavigationPlace) -> Bool {
        switch place {
        case .home, .remote, .tools, .tool: true
        case .project(let id): project(id) != nil
        case .session(let id): session(id) != nil
        case .workspace(let id): workspace(id) != nil
        case .board(let id): boardExists(id)
        }
    }

    // MARK: - Turns worth knowing about

    // A turn that ended. The session on screen needs no marker while the app is active,
    // since its result is already being read. A selected session can still finish while
    // another app has the keyboard, so that result stays marked until this app returns.
    @discardableResult
    package func noteTurnEnded(for sessionID: UUID) -> Bool {
        let visibleID = userFacingSessionID(for: sessionID)
        guard sessions.contains(where: { $0.id == visibleID }) else { return false }
        // A snooze that was to last until the reply has had it, so the reply is told of
        // like any other.
        if snooze(of: visibleID)?.endsOnReply == true { wake(visibleID) }
        attention.secondOpinionReady.remove(visibleID)
        let isVisible = sessionID != visibleID
            ? holds[sessionID]?.contains(.open) == true
            : selection == .session(visibleID)
        return attention.noteTurnEnded(visibleID, isVisible: isVisible,
                                       isRemote: holds[sessionID]?.contains(.remote) == true)
    }

    // Leaving the app is another way to finish reading the selected conversation.
    package func applicationWillResignActive() {
        attention.applicationIsActive = false
        if case .session(let sessionID) = selection { markSessionSeen(sessionID) }
    }

    package func applicationDidBecomeActive() {
        attention.applicationIsActive = true
    }

    package func clearFinished(_ sessionID: UUID) {
        attention.clearFinished(userFacingSessionID(for: sessionID))
    }

    // A Build can have a separate Design conversation. Dismissing the visible recap clears
    // either account so an older hidden one cannot take its place.
    package func markSessionSeen(_ sessionID: UUID) {
        let visibleID = userFacingSessionID(for: sessionID)
        var changed = false
        for conversationID in resumeConversationIDs(for: visibleID) {
            guard let i = index(conversationID), sessions[i].recap != nil else { continue }
            sessions[i].recap = nil
            changed = true
        }
        attention.clearFinished(visibleID)
        if changed {
            publishSidebarSessions()
            scheduleIndexSave()
        }
    }

    package func recap(for sessionID: UUID) -> SessionRecap? {
        let visibleID = userFacingSessionID(for: sessionID)
        return resumeConversationIDs(for: visibleID)
            .compactMap { session($0)?.recap }
            .max(by: { $0.generatedAt < $1.generatedAt })
    }

    package func setRecap(_ recap: SessionRecap, for sessionID: UUID) {
        update(sessionID) { $0.recap = recap }
    }

    private func resumeConversationIDs(for visibleID: UUID) -> [UUID] {
        guard let designID = designSession(for: visibleID)?.id,
              designID != visibleID else { return [visibleID] }
        return [visibleID, designID]
    }

    package func hasFinished(_ sessionID: UUID) -> Bool { finished.contains(sessionID) }

    @discardableResult
    package func noteSecondOpinionReady(for sessionID: UUID) -> Bool {
        guard noteTurnEnded(for: sessionID) else { return false }
        attention.secondOpinionReady.insert(userFacingSessionID(for: sessionID))
        return true
    }

    package func hasSecondOpinionReady(_ sessionID: UUID) -> Bool {
        finished.contains(sessionID) && attention.secondOpinionReady.contains(sessionID)
    }

    // Whether the session is waiting to be read, either because a turn ended unseen or
    // because the person marked it to come back to.
    package func isUnread(_ sessionID: UUID) -> Bool {
        finished.contains(sessionID) || markedUnread.contains(sessionID)
    }

    // A collapsed project hides its sessions, so the count is what says how much is
    // waiting behind it.
    package func unreadCount(in projectID: UUID) -> Int {
        sidebarSessions.count {
            $0.projectID == projectID && $0.workspaceID == nil && isUnread($0.id)
                && !isSnoozed($0.id)
        }
    }

    package func unreadCount(inWorkspace workspaceID: UUID) -> Int {
        sidebarSessions.count { $0.workspaceID == workspaceID && isUnread($0.id) && !isSnoozed($0.id) }
    }

    package func setMarkedUnread(_ isMarked: Bool, for sessionID: UUID) {
        let visibleID = userFacingSessionID(for: sessionID)
        guard update(visibleID, { $0.isMarkedUnread = isMarked }) else { return }
        if isMarked {
            attention.markedUnread.insert(visibleID)
        } else {
            attention.markedUnread.remove(visibleID)
        }
    }

    // Marking as read clears both kinds of unread, so the row stops asking for the person
    // without them having to open it.
    package func markRead(_ sessionID: UUID) {
        clearFinished(sessionID)
        setMarkedUnread(false, for: sessionID)
    }

    // MARK: - Snoozing

    // Hands over the reminders still worth giving, so each one is shown once.
    package func takeSnoozeReminders() -> [(session: ChatSession, snooze: SessionSnooze)] {
        let due = snoozeReminders.compactMap { reminder in
            session(reminder.sessionID).map { (session: $0, snooze: reminder.snooze) }
        }
        snoozeReminders = []
        return due
    }

    // Read off the rail's copy, so a sidebar asking about every row observes the rows and
    // not the transcripts behind them.
    package func snooze(of sessionID: UUID, now: Date = Date()) -> SessionSnooze? {
        guard let snooze = sidebarSession(userFacingSessionID(for: sessionID))?.snooze,
              snooze.isActive(now: now) else { return nil }
        return snooze
    }

    package func isSnoozed(_ sessionID: UUID, now: Date = Date()) -> Bool {
        snooze(of: sessionID, now: now) != nil
    }

    package func snooze(_ sessionID: UUID, _ snooze: SessionSnooze) {
        guard update(userFacingSessionID(for: sessionID), { $0.snooze = snooze }) else { return }
        scheduleSnoozeExpiry()
    }

    // Ends a snooze early. The agent asking for something is one reason; the person
    // changing their mind is the other.
    package func wake(_ sessionID: UUID) {
        guard update(userFacingSessionID(for: sessionID), { $0.snooze = nil }) else { return }
        scheduleSnoozeExpiry()
    }

    // Lets go of the timed snoozes that have run out. The row comes back the moment the
    // time passes rather than the next time something else redraws the rail.
    package func expireSnoozes(now: Date = Date()) {
        var changed = false
        for i in sessions.indices {
            guard let snooze = sessions[i].snooze, !snooze.isActive(now: now) else { continue }
            snoozeReminders.append((sessions[i].id, snooze))
            sessions[i].snooze = nil
            changed = true
        }
        guard changed else { return }
        publishSidebarSessions()
        scheduleIndexSave()
    }

    private func scheduleSnoozeExpiry(now: Date = Date()) {
        snoozeExpiry?.cancel()
        guard let soonest = sessions.compactMap({ $0.snooze?.deadline })
            .filter({ $0 > now }).min() else {
            snoozeExpiry = nil
            return
        }
        snoozeExpiry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(soonest.timeIntervalSince(now) + 0.5))
            guard !Task.isCancelled, let self else { return }
            self.expireSnoozes()
            self.scheduleSnoozeExpiry()
        }
    }

    // MARK: - Projects

    // A folder can only be added once: two projects on the same directory would be two
    // agents writing to the same files.
    @discardableResult
    package func addProject(at url: URL) -> Project? {
        let path = url.standardizedFileURL.path
        guard !isInsideWorkspaceHomes(path) else { return nil }
        if let existing = projects.first(where: { $0.path == path }) {
            selectedProjectID = existing.id
            return nil
        }
        // A folder a workspace already holds becomes a project under the id it has, so
        // the workspaces and sessions that use it carry on unchanged.
        var project = Project(url: url.standardizedFileURL)
        if let i = folders.firstIndex(where: { $0.path == path && $0.kind == .folder }) {
            project = folders.remove(at: i)
            project.kind = .project
        }
        projects.append(project)
        projects.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        selectedProjectID = project.id
        saveIndex()
        onAdded?(project.id)
        return project
    }

    // A folder for a workspace to hold without it becoming a project. One the app already
    // knows, as a project or as a folder, is handed back rather than added twice.
    @discardableResult
    package func addFolder(at url: URL) -> Project? {
        let path = url.standardizedFileURL.path
        guard !isInsideWorkspaceHomes(path) else { return nil }
        if let known = (projects + folders).first(where: { $0.path == path }) {
            return known.kind.joinsWorkspaces ? known : nil
        }
        let folder = Project(name: url.lastPathComponent, path: path, kind: .folder)
        folders.append(folder)
        saveIndex()
        return folder
    }

    // The app deletes a workspace's own folder along with the workspace, so nothing the
    // person adds may live in there.
    private func isInsideWorkspaceHomes(_ path: String) -> Bool {
        path.pathRelative(to: workspaceHomesURL.path) != nil
    }

    // A hidden folder is kept only while a workspace or a session points at it. A
    // workspace's own folder was made by the app, so it leaves the disk too. A folder the
    // person chose is theirs: only the record goes.
    package func forgetUnusedFolders() {
        var used = Set(workspaces.flatMap { $0.projectIDs + [$0.homeProjectID].compactMap { $0 } })
        for session in sessions {
            used.insert(session.projectID)
            used.formUnion(session.sessionProjects?.map(\.projectID) ?? [])
        }
        let unused = folders.filter { !used.contains($0.id) }
        guard !unused.isEmpty else { return }
        folders.removeAll { !used.contains($0.id) }
        // Checked against the folder the app makes them in, so a record that was edited
        // by hand can never point this at a folder of the person's own.
        for folder in unused where folder.kind == .workspaceHome
            && folder.path.pathRelative(to: workspaceHomesURL.path)?.isEmpty == false {
            try? FileManager.default.removeItem(at: folder.url)
        }
        markIndexDirty()
    }

    @discardableResult
    package func addTask(named name: String, prompt: String,
                 in root: URL = AppPaths.support
                    .appendingPathComponent("ad-hoc-tasks", isDirectory: true))
        -> Result<Project, PersistenceFailure> {
        let trimmed = name.trimmed
        guard !trimmed.isEmpty else {
            return .failure(PersistenceFailure(message: "Enter a name for the task."))
        }

        let directory = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory,
                                                    withIntermediateDirectories: true)
        } catch {
            return .failure(PersistenceFailure(
                message: "The empty task folder could not be created: \(error.localizedDescription)"))
        }

        let previousProjectID = selectedProjectID
        let spec = TaskSpec(prompt: prompt.trimmed)
        let project = Project(name: trimmed, path: directory.standardizedFileURL.path,
                              kind: .adHoc, task: spec)
        projects.append(project)
        projects.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        selectedProjectID = project.id
        markIndexDirty()
        let saved = saveOrRollBack(project, failure: "The task could not be saved.") {
            projects.removeAll { $0.id == project.id }
            selectedProjectID = previousProjectID
            navigation.savedProjectID = previousProjectID
            try? FileManager.default.removeItem(at: directory)
        }
        if case .success = saved { onAdded?(project.id) }
        return saved
    }

    // The prompt can be reworked between runs; the folder and sessions stay.
    package func setTaskSpec(_ spec: TaskSpec, for projectID: UUID) {
        guard let i = projects.firstIndex(where: { $0.id == projectID }),
              projects[i].kind == .adHoc, projects[i].task != spec else { return }
        projects[i].task = spec
        saveIndex()
    }

    package func removeProject(_ id: UUID) {
        // A workspace can hold any number of members, none included, so losing one leaves
        // it standing. Only the sessions that worked in the project go with it.
        let affected = Set(sessions.filter { session in
            session.projectID == id
                || session.sessionProjects?.contains(where: { $0.projectID == id }) == true
        }.map(\.id))
        let removed = project(id)
        leavingProjects = removed.map { [$0] } ?? []
        defer { leavingProjects = [] }
        projects.removeAll { $0.id == id }
        onRemoved?(.project(id))
        // A task's folder was created by the app inside its own support directory, so
        // deleting the task takes the folder with it. A user-chosen folder always stays.
        if let removed, removed.kind == .adHoc {
            try? FileManager.default.removeItem(at: removed.url)
        }
        for i in workspaces.indices { dropMember(id, fromWorkspaceAt: i) }
        if selectedProjectID == id { selectedProjectID = projects.first?.id }
        if case .session(let sessionID) = selection, affected.contains(sessionID) { selection = nil }
        saveIndex()
        removeSessions(affected)
    }

    // Takes a member out and hands the lead to the next one, or to nobody.
    private func dropMember(_ projectID: UUID, fromWorkspaceAt i: Int) {
        workspaces[i].projectIDs.removeAll { $0 == projectID }
        workspaces[i].worktreeProjectIDs.removeAll { $0 == projectID }
        if workspaces[i].leadProjectID == projectID {
            workspaces[i].leadProjectID = workspaces[i].projectIDs.first
        }
    }

    // A plain folder has a page of its own too, so the edits made there reach it as well.
    private func updateMember(_ id: UUID, _ change: (inout Project) -> Void) {
        if let i = projects.firstIndex(where: { $0.id == id }) {
            change(&projects[i])
        } else if let i = folders.firstIndex(where: { $0.id == id }) {
            change(&folders[i])
        } else {
            return
        }
        scheduleIndexSave()
    }

    package func renameProject(_ id: UUID, to name: String) {
        let trimmed = name.trimmed
        guard !trimmed.isEmpty, project(id)?.name != trimmed else { return }
        updateMember(id) { $0.name = trimmed }
    }

    package func setPinned(_ isPinned: Bool, forProject id: UUID) {
        guard let i = projects.firstIndex(where: { $0.id == id }),
              projects[i].isPinned != isPinned else { return }
        projects[i].isPinned = isPinned
        scheduleIndexSave()
    }

    package func setBaseBranch(_ ref: String?, forProject id: UUID) {
        guard let current = project(id), current.baseBranch != ref else { return }
        updateMember(id) { $0.baseBranch = ref }
    }

    // Gives the project another day before its old sessions are offered for deletion or
    // taken by the sweep. Repeatable: each call adds a day to the deadline it already has.
    package func snoozeCleanup(forProject id: UUID, now: Date = Date()) {
        guard let i = projects.firstIndex(where: { $0.id == id }) else { return }
        projects[i].snoozedUntil = ProjectSnooze.extended(projects[i].snoozedUntil, now: now)
        scheduleIndexSave()
    }

    package func wakeCleanup(forProject id: UUID) {
        guard let i = projects.firstIndex(where: { $0.id == id }),
              projects[i].snoozedUntil != nil else { return }
        projects[i].snoozedUntil = nil
        scheduleIndexSave()
    }

    package func snoozeCleanup(forWorkspace id: UUID, now: Date = Date()) {
        guard let i = workspaces.firstIndex(where: { $0.id == id }) else { return }
        workspaces[i].snoozedUntil = ProjectSnooze.extended(workspaces[i].snoozedUntil, now: now)
        scheduleIndexSave()
    }

    // The snooze standing over a session. A workspace session is held back by a snooze on
    // its workspace or on the project it works in, whichever lasts longer.
    package func snoozeDeadline(for session: ChatSession) -> Date? {
        let fromProject = project(session.projectID)?.snoozedUntil
        let fromWorkspace = session.workspaceID.flatMap(workspace)?.snoozedUntil
        return [fromProject, fromWorkspace].compactMap(\.self).max()
    }

    package func setSidebarAvatarIndex(_ index: Int, forProject id: UUID) {
        updateMember(id) { $0.sidebarAvatarIndex = index }
    }

    // MARK: - Workspaces

    @discardableResult
    package func addWorkspace(name: String, projectIDs: [UUID], leadProjectID: UUID?,
                      worksInOwnFolder: Bool = false,
                      removeWhenEmptyAfterDays: Int? = nil, now: Date = Date())
        -> ProjectWorkspace? {
        let workspace = insertWorkspace(name: name, projectIDs: projectIDs,
                                        leadProjectID: leadProjectID,
                                        worksInOwnFolder: worksInOwnFolder,
                                        removeWhenEmptyAfterDays: removeWhenEmptyAfterDays,
                                        now: now)
        if workspace != nil { saveIndex() }

        return workspace
    }

    // Any number of members makes a workspace, none included. Without a lead named, the
    // first member leads, unless the workspace is to work in its own folder.
    private func insertWorkspace(name: String, projectIDs: [UUID], leadProjectID: UUID?,
                                 worksInOwnFolder: Bool = false,
                                 removeWhenEmptyAfterDays: Int?, now: Date)
        -> ProjectWorkspace? {
        let trimmed = name.trimmed
        var seen: Set<UUID> = []
        let members = projectIDs.filter {
            project($0)?.kind.joinsWorkspaces == true && seen.insert($0).inserted
        }
        guard !trimmed.isEmpty else { return nil }
        if let leadProjectID, !members.contains(leadProjectID) { return nil }

        let leadProjectID = worksInOwnFolder ? nil : leadProjectID ?? members.first
        let ordered = [leadProjectID].compactMap { $0 } + members.filter { $0 != leadProjectID }
        let worktreeProjectIDs = ordered.filter { id in
            project(id)?.isGitRepository ?? false
        }
        let workspace = ProjectWorkspace(name: trimmed, projectIDs: ordered,
                                         leadProjectID: leadProjectID,
                                         worksInOwnFolder: worksInOwnFolder,
                                         worktreeProjectIDs: worktreeProjectIDs,
                                         removeWhenEmptyAfterDays: removeWhenEmptyAfterDays
                                             .map(OldSessions.resolvedDays),
                                         emptySince: now)
        workspaces.append(workspace)
        workspaces.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        onAdded?(workspace.id)

        return workspace
    }

    package func renameWorkspace(_ id: UUID, to name: String) {
        guard let i = workspaces.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = name.trimmed
        guard !trimmed.isEmpty else { return }
        workspaces[i].name = trimmed
        workspaces.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        scheduleIndexSave()
    }

    package func setPinned(_ isPinned: Bool, forWorkspace id: UUID) {
        guard let i = workspaces.firstIndex(where: { $0.id == id }),
              workspaces[i].isPinned != isPinned else { return }
        workspaces[i].isPinned = isPinned
        scheduleIndexSave()
    }

    // Turns off removal when empty, so the workspace stays until it is deleted by hand.
    package func keepForGood(workspace id: UUID) {
        guard let i = workspaces.firstIndex(where: { $0.id == id }),
              workspaces[i].removeWhenEmptyAfterDays != nil else { return }
        workspaces[i].removeWhenEmptyAfterDays = nil
        saveIndex()
    }

    // Sets how many days the workspace may sit empty before it removes itself. Turning
    // the rule on starts the wait from now: time spent empty before the rule existed is
    // never counted, so nothing goes within the hour by surprise. `keepingClock` is for
    // taking back a keep for good, which puts the rule back with the wait it had.
    package func removeWhenEmpty(workspace id: UUID, afterDays days: Int, keepingClock: Bool = false,
                         now: Date = Date()) {
        guard let i = workspaces.firstIndex(where: { $0.id == id }) else { return }
        let days = OldSessions.resolvedDays(days)
        guard workspaces[i].removeWhenEmptyAfterDays != days else { return }
        if workspaces[i].removeWhenEmptyAfterDays == nil, !keepingClock {
            workspaces[i].emptySince = now
        }
        workspaces[i].removeWhenEmptyAfterDays = days
        saveIndex()
    }

    // Any session keeps a workspace, design sessions included, since removing the
    // workspace would take them with it.
    package func holdsSessions(workspace id: UUID) -> Bool {
        sessions.contains { $0.workspaceID == id }
    }

    package func setSidebarAvatarIndex(_ index: Int, forWorkspace id: UUID) {
        guard let i = workspaces.firstIndex(where: { $0.id == id }) else { return }
        workspaces[i].sidebarAvatarIndex = index
        scheduleIndexSave()
    }

    // A workspace is only a grouping of folders the user added elsewhere, so the projects
    // themselves stay. Its sessions cannot exist outside it and go with it, and so does
    // the folder the app made for it.
    package func removeWorkspace(_ id: UUID) {
        let affected = Set(sessions.filter { $0.workspaceID == id }.map(\.id))
        leavingWorkspaces = workspace(id).map { [$0] } ?? []
        defer { leavingWorkspaces = [] }
        workspaces.removeAll { $0.id == id }
        onRemoved?(.workspace(id))
        if selection == .workspace(id) { selection = nil }
        saveIndex()
        removeSessions(affected)
        forgetUnusedFolders()
        save()
    }

    // Removes each session and keeps going after one refuses, so a session that cannot
    // be cleaned up does not strand the rest. It runs after the caller's own write on
    // purpose: a write that lands clears the error it shows, and the reasons a session
    // stayed are the ones the reader still needs to see.
    private func removeSessions(_ ids: Set<UUID>) {
        let failures = ids.compactMap { id -> String? in
            guard case .failure(let failure) = removeSession(id) else { return nil }
            return failure.message
        }
        guard !failures.isEmpty else { return }
        saveError = failures.joined(separator: "\n")
    }

    package func setLeadProject(_ projectID: UUID, inWorkspace id: UUID) {
        guard let i = workspaces.firstIndex(where: { $0.id == id }),
              workspaces[i].projectIDs.contains(projectID) else { return }
        workspaces[i].leadProjectID = projectID
        workspaces[i].worksInOwnFolder = false
        workspaces[i].projectIDs.removeAll { $0 == projectID }
        workspaces[i].projectIDs.insert(projectID, at: 0)
        scheduleIndexSave()
    }

    // On, no member leads: new sessions work in the workspace's own folder with every
    // member attached. Off, the first member leads again. Sessions that already exist
    // stay where they are either way.
    package func setWorksInOwnFolder(_ worksInOwnFolder: Bool, inWorkspace id: UUID) {
        guard let i = workspaces.firstIndex(where: { $0.id == id }),
              workspaces[i].worksInOwnFolder != worksInOwnFolder else { return }
        workspaces[i].worksInOwnFolder = worksInOwnFolder
        workspaces[i].leadProjectID = worksInOwnFolder ? nil : workspaces[i].projectIDs.first
        scheduleIndexSave()
    }

    package func setUsesWorktree(_ usesWorktree: Bool, for projectID: UUID, inWorkspace id: UUID) {
        guard let i = workspaces.firstIndex(where: { $0.id == id }),
              workspaces[i].projectIDs.contains(projectID) else { return }
        workspaces[i].worktreeProjectIDs.removeAll { $0 == projectID }
        if usesWorktree { workspaces[i].worktreeProjectIDs.append(projectID) }
        scheduleIndexSave()
    }

    @discardableResult
    package func addProject(_ projectID: UUID, toWorkspace id: UUID) -> Bool {
        let usesWorktree = project(projectID)?.isGitRepository ?? false
        guard insertProject(projectID, intoWorkspace: id, usesWorktree: usesWorktree) else { return false }
        saveIndex()

        return true
    }

    @discardableResult
    private func insertProject(_ projectID: UUID, intoWorkspace id: UUID,
                               usesWorktree: Bool, at position: Int? = nil) -> Bool {
        guard let project = project(projectID), project.kind.joinsWorkspaces,
              let i = workspaces.firstIndex(where: { $0.id == id }),
              !workspaces[i].projectIDs.contains(projectID) else { return false }
        let end = workspaces[i].projectIDs.count
        workspaces[i].projectIDs.insert(projectID, at: min(position ?? end, end))
        if workspaces[i].leadProjectID == nil, !workspaces[i].worksInOwnFolder {
            workspaces[i].leadProjectID = projectID
        }
        if usesWorktree {
            workspaces[i].worktreeProjectIDs.append(projectID)
        }

        return true
    }

    // Takes back an add, leaving the workspace's projects and checkout choices as they
    // were in `before`.
    package func undoAddProject(_ projectID: UUID, toWorkspace before: ProjectWorkspace) {
        guard let i = workspaces.firstIndex(where: { $0.id == before.id }),
              workspaces[i].projectIDs.contains(projectID),
              !before.projectIDs.contains(projectID) else { return }
        let kept = workspaces[i].projectIDs.filter { $0 != projectID }
        workspaces[i].projectIDs = kept
        workspaces[i].worktreeProjectIDs = before.worktreeProjectIDs.filter(kept.contains)
        workspaces[i].leadProjectID = before.leadProjectID.flatMap { kept.contains($0) ? $0 : nil }
            ?? (workspaces[i].worksInOwnFolder ? nil : kept.first)
        forgetUnusedFolders()
        saveIndex()
    }

    package func removeProject(_ projectID: UUID, fromWorkspace id: UUID) {
        guard let i = workspaces.firstIndex(where: { $0.id == id }),
              workspaces[i].projectIDs.contains(projectID) else { return }
        dropMember(projectID, fromWorkspaceAt: i)
        forgetUnusedFolders()
        saveIndex()
    }

    package func undoRemoveProject(_ member: Project, fromWorkspace before: ProjectWorkspace) {
        guard let i = workspaces.firstIndex(where: { $0.id == before.id }),
              let position = before.projectIDs.firstIndex(of: member.id) else { return }
        // A plain folder can lose its last reference when it leaves the workspace.
        guard let restored = project(member.id) ?? (member.kind == .folder ? addFolder(at: member.url) : nil),
              insertProject(restored.id, intoWorkspace: before.id,
                            usesWorktree: before.worktreeProjectIDs.contains(member.id), at: position) else { return }
        if before.leadProjectID == member.id, !workspaces[i].worksInOwnFolder {
            workspaces[i].leadProjectID = restored.id
        }
        saveIndex()
    }

    // MARK: - Sessions

    package func startDesign(for sourceSessionID: UUID) -> Result<ChatSession, PersistenceFailure> {
        guard let source = session(sourceSessionID), !source.isDesignSession else {
            return .failure(PersistenceFailure(message: "The session is no longer available."))
        }
        if source.isActivelyDesigning { return .success(source) }
        if let existing = designSession(for: sourceSessionID) { return .success(existing) }
        guard source.sourceDesignSessionID == nil else {
            return .failure(PersistenceFailure(
                message: "This session already has a Design reference."))
        }

        var design = ChatSession(projectID: source.projectID, agent: source.agent)
        design.title = "Design"
        design.mode = .design
        design.designPhase = .designing
        design.designSourceSessionID = source.id
        design.worktreePath = source.worktreePath
        design.worktreeBranch = source.worktreeBranch
        design.workspaceID = source.workspaceID
        design.sessionProjects = source.sessionProjects
        design.grantedDirectories = source.grantedDirectories
        design.settings = source.settings
        design.agentAvatarName = source.agentAvatarName

        sessions.append(design)
        transcript(for: design.id).isLoaded = true
        publishSidebarSessions()
        markIndexDirty()
        return saveOrRollBack(design, failure: "The Design session could not be saved.") {
            sessions.removeAll { $0.id == design.id }
            clearSessionMemory(design.id)
            publishSidebarSessions()
        }
    }

    // Everything a new session starts with that does not depend on where it runs. The
    // place - one project folder, a worktree of it, or a workspace's several checkouts -
    // is the argument beside this rather than a field in it, because it is the one thing
    // the two kinds of session do not share.
    package struct SessionSeed {
        package var id: UUID = UUID()
        package var agent: AgentKind = .claudeCode
        package var model: String?
        package var agentAvatarName: String?
        package var mode: SessionMode = .chat
        package var isTroubleshooting = false
        package var troubleshootEnvironment: String?
        // A session made for someone else, such as a swarm member, is not opened. Opening
        // it would let go of the session on show and drop its messages until they reload.
        package var opens = true

        package init(id: UUID = UUID(), agent: AgentKind = .claudeCode, model: String? = nil, agentAvatarName: String? = nil, mode: SessionMode = .chat, isTroubleshooting: Bool = false, troubleshootEnvironment: String? = nil, opens: Bool = true) {
            self.id = id
            self.agent = agent
            self.model = model
            self.agentAvatarName = agentAvatarName
            self.mode = mode
            self.isTroubleshooting = isTroubleshooting
            self.troubleshootEnvironment = troubleshootEnvironment
            self.opens = opens
        }
    }

    @discardableResult
    package func newSession(in projectID: UUID, worktreePath: String? = nil,
                    worktreeBranch: String? = nil,
                    seed: SessionSeed = SessionSeed()) -> ChatSession {
        let session = makeSession(from: seed, in: projectID, worktreePath: worktreePath,
                                  worktreeBranch: worktreeBranch)
        adopt(session)
        saveIndex()
        return session
    }

    @discardableResult
    package func newSession(in workspaceID: UUID, projects: [SessionProject],
                    copyingLayout: Bool = false,
                    seed: SessionSeed = SessionSeed()) -> ChatSession? {
        guard let session = makeSession(from: seed, in: workspaceID, projects: projects,
                                        copyingLayout: copyingLayout) else { return nil }
        adopt(session)
        saveIndex()
        return session
    }

    package func insertSession(in projectID: UUID, worktreePath: String? = nil,
                       worktreeBranch: String? = nil,
                       seed: SessionSeed = SessionSeed())
        -> Result<ChatSession, PersistenceFailure> {
        let session = makeSession(from: seed, in: projectID, worktreePath: worktreePath,
                                  worktreeBranch: worktreeBranch)
        return insertSession(session, opens: seed.opens)
    }

    package func insertSession(in workspaceID: UUID, projects: [SessionProject],
                       copyingLayout: Bool = false,
                       seed: SessionSeed = SessionSeed())
        -> Result<ChatSession, PersistenceFailure> {
        guard let session = makeSession(from: seed, in: workspaceID, projects: projects,
                                        copyingLayout: copyingLayout) else {
            return .failure(PersistenceFailure(
                message: "The session could not start. The workspace's projects changed, or its own folder could not be made."))
        }
        return insertSession(session, opens: seed.opens)
    }

    // The caller may remove the worktree on failure. Only open the session once
    // the pending transcripts and the index that names the worktree are on disk.
    private func insertSession(_ session: ChatSession, opens: Bool) -> Result<ChatSession, PersistenceFailure> {
        markIndexDirty()
        writeNow(inserting: session)
        guard everythingIsSaved else {
            return .failure(persistenceFailure("The session could not be saved."))
        }
        adopt(session, opens: opens)
        return .success(session)
    }

    private func adopt(_ session: ChatSession, opens: Bool = true) {
        transcript(for: session.id).isLoaded = true
        sessions.append(session)
        publishSidebarSessions()
        guard opens else { return }
        selectedProjectID = session.projectID
        selection = .session(session.id)
        navigation.arrived()
    }

    private func makeSession(from seed: SessionSeed, in projectID: UUID,
                             worktreePath: String? = nil, worktreeBranch: String? = nil) -> ChatSession {
        var session = ChatSession(id: seed.id, projectID: projectID, agent: seed.agent)
        session.worktreePath = worktreePath
        session.worktreeBranch = worktreeBranch
        session.mode = seed.mode
        session.designPhase = seed.mode == .design ? .designing : nil
        session.settings = SessionSettings(model: ModelChoice.valid(seed.model, for: seed.agent))
        session.agentAvatarName = seed.agentAvatarName
        session.isTroubleshooting = seed.isTroubleshooting
        session.troubleshootEnvironment = seed.isTroubleshooting ? seed.troubleshootEnvironment : nil
        return session
    }

    private func makeSession(from seed: SessionSeed, in workspaceID: UUID,
                             projects: [SessionProject], copyingLayout: Bool) -> ChatSession? {
        guard let workspace = workspace(workspaceID),
              Set(projects.map(\.projectID)).count == projects.count,
              projects.allSatisfy({ project($0.projectID) != nil }) else { return nil }
        // A copied session keeps its layout even if the workspace has since changed.
        guard let lead = projects.first, copyingLayout || !workspace.worksInOwnFolder else {
            guard let home = homeProject(forWorkspace: workspaceID) else { return nil }
            var session = makeSession(from: seed, in: home.id)
            session.workspaceID = workspaceID
            if !projects.isEmpty {
                session.sessionProjects = [SessionProject(projectID: home.id)] + projects
            }
            return session
        }
        // A workspace with no member has no lead to hold the session to, so a project
        // attached to this session alone leads it.
        if !copyingLayout, let expected = workspace.leadProjectID, lead.projectID != expected { return nil }

        var session = makeSession(from: seed, in: lead.projectID)
        session.workspaceID = workspaceID
        session.sessionProjects = projects
        if !copyingLayout || project(lead.projectID)?.kind != .workspaceHome {
            session.worktreePath = lead.worktreePath
            session.worktreeBranch = lead.worktreeBranch
        }
        return session
    }

    // The workspace's own folder for something that needs it on disk now, such as a
    // terminal or Finder. It is made here if no session has needed it yet.
    package func ownFolder(ofWorkspace id: UUID) -> Project? {
        let known = workspace(id)?.homeProjectID
        let home = homeProject(forWorkspace: id)
        if home != nil, known == nil { scheduleIndexSave() }
        return home
    }

    // The folder a workspace works in while it has no project, made the first time it is
    // needed and kept for as long as the workspace is.
    private func homeProject(forWorkspace id: UUID) -> Project? {
        guard let w = workspaces.firstIndex(where: { $0.id == id }) else { return nil }
        let known = workspaces[w].homeProjectID.flatMap(project)
        let directory = known?.url
            ?? workspaceHomesURL.appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory,
                                                    withIntermediateDirectories: true)
        } catch {
            return nil
        }
        // A repository lets the agent and the person commit, diff and branch scratch work
        // the same way as in a project. A folder without git still works, so a failed
        // init is not an error. It runs before the folder is handed out, because a session
        // can start in the folder straight away and has to find the repository there.
        if !FileManager.default.fileExists(atPath: directory.appendingPathComponent(".git").path),
           let git = Git.tool() {
            _ = Git.run(git, ["init", "-q"], in: directory, timeout: 10)
        }
        if let known { return known }

        let home = Project(name: ProjectWorkspace.homeName,
                           path: directory.standardizedFileURL.path, kind: .workspaceHome)
        folders.append(home)
        workspaces[w].homeProjectID = home.id
        return home
    }

    // A session that has no workspace yet moves into a new one, which removes itself
    // after the given days empty, or stays for good when there are none.
    package func attachProject(_ checkout: SessionProject, toSession sessionID: UUID,
                       newWorkspaceRemovalDays: Int?)
        -> Result<ChatSession, PersistenceFailure> {
        let refused = PersistenceFailure(message: "The project could not be attached to this session.")
        guard let i = index(sessionID), let attached = project(checkout.projectID) else {
            return .failure(refused)
        }
        let before = sessions[i]
        let sessionsBefore = sessions
        let workspacesBefore = workspaces
        let checkouts = checkoutProjects(for: before)
        guard !checkouts.contains(where: { $0.projectID == checkout.projectID }) else {
            return .failure(refused)
        }
        if let workspaceID = before.workspaceID {
            insertProject(checkout.projectID, intoWorkspace: workspaceID,
                          usesWorktree: checkout.worktreePath != nil)
        } else {
            guard let lead = project(before.projectID),
                  let workspace = insertWorkspace(
                      name: ProjectWorkspace.name(joining: lead.name, attached.name),
                      projectIDs: [lead.id, attached.id], leadProjectID: lead.id,
                      removeWhenEmptyAfterDays: newWorkspaceRemovalDays, now: Date()) else {
                return .failure(refused)
            }
            if let w = workspaces.firstIndex(where: { $0.id == workspace.id }) {
                workspaces[w].worktreeProjectIDs = (before.worktreePath == nil ? [] : [lead.id])
                    + (checkout.worktreePath == nil ? [] : [attached.id])
            }
            sessions[i].workspaceID = workspace.id
        }
        sessions[i].sessionProjects = checkouts + [checkout]
        if let design = designSession(for: sessionID), let d = index(design.id) {
            sessions[d].workspaceID = sessions[i].workspaceID
            sessions[d].sessionProjects = sessions[i].sessionProjects
        }
        publishSidebarSessions()
        markIndexDirty()

        return saveOrRollBack(sessions[i], failure: "The session could not be saved.") {
            sessions = sessionsBefore
            workspaces = workspacesBefore
            publishSidebarSessions()
        }
    }

    // The folder a session's agent runs in: its own worktree when it has one,
    // otherwise the project folder itself.
    package func workingDirectory(for session: ChatSession) -> String? {
        workingDirectories(for: session).first
    }

    // All roots visible to the agent, with the lead first.
    package func workingDirectories(for session: ChatSession) -> [String] {
        checkoutProjects(for: session).compactMap(root(of:))
    }

    // The folder one checkout lives in: its worktree when it has one, otherwise the
    // project folder itself.
    package func root(of checkout: SessionProject) -> String? {
        checkout.worktreePath ?? project(checkout.projectID)?.path
    }

    // Every checkout the session works in, with the lead first. A single-project session
    // carries no list of its own, so its one checkout is read off the session itself.
    package func checkoutProjects(for session: ChatSession) -> [SessionProject] {
        if let checkouts = session.sessionProjects, !checkouts.isEmpty { return checkouts }
        return [SessionProject(projectID: session.projectID, worktreePath: session.worktreePath,
                               worktreeBranch: session.worktreeBranch)]
    }

    // A session with several projects can be in a worktree for some and on the project
    // folder for others. Only the whole picture says whether it can run beside another
    // session, so the lead checkout alone is never enough.
    package func worktreeCoverage(for session: ChatSession) -> WorktreeCoverage {
        var coverage = WorktreeCoverage()
        for checkout in checkoutProjects(for: session) {
            let name = project(checkout.projectID)?.name ?? "Unknown project"
            if checkout.worktreePath == nil {
                coverage.shared.append(name)
            } else {
                coverage.isolated.append(name)
            }
        }
        return coverage
    }

    // A Git worktree keeps its writable metadata in the source repository. Codex needs
    // each of these roots explicitly because they sit outside all checkout directories.
    package func gitMetadataDirectories(for session: ChatSession) -> [String] {
        checkoutProjects(for: session).compactMap { checkout in
            guard checkout.worktreePath != nil, let project = project(checkout.projectID) else {
                return nil
            }
            return project.path + "/.git"
        }
    }

    // Remembers a folder the person opened up from a permission card, so every turn after
    // this one starts with the same view and does not ask again.
    package func grantDirectory(_ path: String, to sessionID: UUID) {
        update(sessionID) {
            if !$0.grantedDirectories.contains(path) { $0.grantedDirectories.append(path) }
        }
    }

    // The projects worth offering to attach to a session: worked in, not attached since
    // and not turned down.
    package func reachSuggestions(for sessionID: UUID) -> [ProjectReach.Hit] {
        guard let session = session(sessionID), canAttachProjects(to: session),
              let hits = projectReach[sessionID]?.hits else { return [] }
        let held = Set(checkoutProjects(for: session).map(\.projectID))
        return hits.filter { hit in
            !held.contains(hit.projectID) && !session.dismissedReachProjectIDs.contains(hit.projectID)
                && project(hit.projectID) != nil
        }
    }

    // Repositories worth offering to clone and attach: a pull request opened there, no
    // project holding them yet, and not turned down.
    package func repositorySuggestions(for sessionID: UUID) -> [ProjectReach.NewRepository] {
        guard let session = session(sessionID), canAttachProjects(to: session),
              let repositories = projectReach[sessionID]?.repositories else { return [] }
        return repositories.filter { !session.dismissedReachRepositories.contains($0.id) }
    }

    // Reads the session's transcript again for work in other projects. Run as a turn ends
    // and as a session opens, so one left for days still says where its work went.
    package func refreshProjectReach(_ sessionID: UUID) async {
        guard let session = session(sessionID), !session.isDesignSession, canAttachProjects(to: session),
              let messages = loadedTranscript(of: sessionID) else { return }
        reachScans[sessionID, default: 0] &+= 1
        let scan = reachScans[sessionID]
        let held = Set(checkoutProjects(for: session).map(\.projectID))
        let context = ProjectReach.Context(
            candidates: projects
                .filter { $0.kind == .project && !held.contains($0.id) }
                .map { .init(id: $0.id, path: $0.path) },
            // A folder opened up from a permission card is left out on purpose: when it is
            // a known project, that is exactly the project worth attaching.
            sessionRoots: workingDirectories(for: session),
            workingDirectory: workingDirectory(for: session))
        let survey = await Task.detached(priority: .utility) {
            ProjectReach.survey(messages, context: context)
        }.value
        // A scan started on open can finish after one started at the end of a later turn,
        // and only the newest one read the whole transcript.
        guard reachScans[sessionID] == scan, self.session(sessionID) != nil,
              projectReach[sessionID] ?? .init() != survey else { return }
        projectReach[sessionID] = survey.isEmpty ? nil : survey
    }

    // A project can join a session that already sits in a workspace, or one led by a
    // project, which then moves into a workspace. A run of a task stays as it is.
    package func canAttachProjects(to session: ChatSession) -> Bool {
        session.workspaceID != nil || project(session.projectID)?.kind == .project
    }

    // The person said no to bringing a project in, which holds until they attach it by hand.
    package func dismissReach(_ projectID: UUID, in sessionID: UUID) {
        update(sessionID) { $0.dismissedReachProjectIDs.insert(projectID) }
    }

    package func dismissReach(repository id: String, in sessionID: UUID) {
        update(sessionID) { $0.dismissedReachRepositories.insert(id) }
    }

    // What a run of a task was given for the holes in its prompt, kept on the run so the
    // list can say what each one was about.
    package func setTaskValues(_ values: [String: String], for sessionID: UUID) {
        guard let i = index(sessionID), sessions[i].taskValues != values else { return }
        sessions[i].taskValues = values
        saveIndex()
    }

    package func markScheduledRun(_ sessionID: UUID) {
        guard let i = index(sessionID), !sessions[i].isScheduledRun else { return }
        sessions[i].isScheduledRun = true
        saveIndex()
    }

    // A session becomes a diagnosis the moment a brief is sent from its Troubleshoot tab.
    // The marker is what the sidebar filter and the header chip read, so it has to outlive
    // the turn that set it.
    package func markTroubleshooting(_ sessionID: UUID, environment: String? = nil,
                             timeWindow: String? = nil, brief: TroubleshootSentBrief? = nil) {
        guard let i = index(sessionID), !sessions[i].isTroubleshooting else { return }
        sessions[i].isTroubleshooting = true
        sessions[i].troubleshootEnvironment = environment
        sessions[i].troubleshootTimeWindow = timeWindow?.trimmed.nilIfBlank
        sessions[i].troubleshootBrief = brief
        publishSidebarSessions()
        saveIndex()
    }

    // The diagnosis leaves read-only once, when the person asks for the fix. A second
    // ask keeps the first moment, since that is when Chat opened.
    package func handOffTroubleshooting(_ sessionID: UUID, at date: Date = .now) {
        guard let i = index(sessionID), sessions[i].isTroubleshooting,
              sessions[i].troubleshootHandedOffAt == nil else { return }
        sessions[i].troubleshootHandedOffAt = date
        saveIndex()
    }

    // What the next turn in this session runs with. The agent, model and other run
    // controls can all change between turns.
    package func setSettings(_ settings: SessionSettings, for sessionID: UUID) {
        update(sessionID) { $0.settings = settings }
    }

    // Every session that lists the server by name follows its rename.
    package func renameMCPServer(_ oldName: String, to newName: String) {
        for session in sessions where session.settings != nil {
            update(session.id) { $0.settings?.renameMCPServer(oldName, to: newName) }
        }
    }

    // Moves the session to another agent between turns. Every agent's resume id is left
    // where it is, so the one handing over keeps its conversation for a switch back.
    package func switchAgent(_ sessionID: UUID, to agent: AgentKind, settings: SessionSettings,
                     record: AgentSwitchRecord) {
        update(sessionID) {
            $0.agent = agent
            $0.settings = settings
            $0.agentSwitches.append(record)
        }
    }

    package func setDesignAmbitionRan(_ ambition: DesignAmbition, for sessionID: UUID) {
        update(sessionID) { $0.designAmbitionRan = ambition.rawValue }
    }

    package func saveDesignRevision(_ sessionID: UUID, screenshot: Data?,
                            sourceRevisions: [String: String], promptID: UUID? = nil)
        -> Result<DesignRevision, PersistenceFailure> {
        storeDesignRevision(sessionID, screenshot: screenshot,
                            sourceRevisions: sourceRevisions, promptID: promptID,
                            approved: false)
    }

    package func approveDesign(_ sessionID: UUID, screenshot: Data?,
                       sourceRevisions: [String: String], promptID: UUID? = nil)
        -> Result<DesignRevision, PersistenceFailure> {
        storeDesignRevision(sessionID, screenshot: screenshot,
                            sourceRevisions: sourceRevisions, promptID: promptID,
                            approved: true)
    }

    // Approves a version that is already saved, so handing over what is on the canvas
    // does not save the same files a second time under a new number.
    package func approveDesignRevision(_ revisionID: UUID, for sessionID: UUID)
        -> Result<DesignRevision, PersistenceFailure> {
        guard let i = index(sessionID), sessions[i].ownsDesign,
              let revision = sessions[i].designRevisions.first(where: { $0.id == revisionID }) else {
            return .failure(PersistenceFailure(message: "The Design revision is no longer available."))
        }
        let previous = sessions[i].approvedDesignRevisionID
        sessions[i].approvedDesignRevisionID = revision.id
        markIndexDirty()
        return saveOrRollBack(revision, failure: "The approved Design could not be saved.") {
            sessions[i].approvedDesignRevisionID = previous
        }
    }

    private func storeDesignRevision(_ sessionID: UUID, screenshot: Data?,
                                     sourceRevisions: [String: String], promptID: UUID?,
                                     approved: Bool)
        -> Result<DesignRevision, PersistenceFailure> {
        guard let i = index(sessionID), sessions[i].ownsDesign else {
            return .failure(PersistenceFailure(message: "The Design session is no longer available."))
        }
        let directory = designDirectory(for: sessions[i])
        let manifest = DesignManifest.read(from: directory)
        let revision = DesignRevision(
            id: UUID(),
            number: (sessions[i].designRevisions.map(\.number).max() ?? 0) + 1,
            createdAt: Date(),
            sourceRevisions: sourceRevisions,
            screens: manifest.screens,
            promptID: promptID)
        let fallback = fallbackHandoff(for: sessions[i], revision: revision)
        do {
            try DesignArtifacts.saveRevision(revision, from: directory,
                                             screenshot: screenshot,
                                             fallbackHandoff: fallback)
        } catch {
            return .failure(PersistenceFailure(message: error.localizedDescription))
        }

        let previousApprovedRevisionID = sessions[i].approvedDesignRevisionID
        sessions[i].designRevisions.append(revision)
        if approved { sessions[i].approvedDesignRevisionID = revision.id }
        publishSidebarSessions()
        markIndexDirty()
        return saveOrRollBack(revision, failure: "The approved Design could not be saved.") {
            try? FileManager.default.removeItem(
                at: DesignArtifacts.revisionDirectory(revision, designDirectory: directory))
            sessions[i].designRevisions.removeAll { $0.id == revision.id }
            sessions[i].approvedDesignRevisionID = previousApprovedRevisionID
        }
    }

    package func beginImplementation(_ sessionID: UUID, revisionID: UUID,
                             settings: DesignImplementationSettings? = nil)
        -> Result<UUID, PersistenceFailure> {
        guard let i = index(sessionID), sessions[i].ownsDesign,
              let revision = sessions[i].designRevisions.first(where: { $0.id == revisionID }) else {
            return .failure(PersistenceFailure(message: "The approved Design is no longer available."))
        }

        if let sourceID = sessions[i].designSourceSessionID, session(sourceID) != nil {
            return linkImplementation(sourceID, to: sessionID, revisionID: revisionID, settings: settings)
                .map { sourceID }
        }

        // The visible session becomes Build while Design moves behind its tab. Keeping two
        // conversations preserves each agent's context without creating another sidebar row.
        let conversation = transcript(of: sessionID)
        let original = sessions[i]
        var design = original
        design.id = UUID()
        design.title = "Design"
        design.designSourceSessionID = original.id
        design.sourceDesignSessionID = nil
        design.handedOffDesignRevisionID = nil
        design.approvedDesignRevisionID = revisionID

        var implementation = original
        if let settings {
            implementation.agent = settings.agent
            implementation.settings = settings.applying(to: original.settings)
        }
        implementation.mode = .chat
        implementation.designPhase = .implementing
        implementation.designRevisions = []
        implementation.approvedDesignRevisionID = nil
        implementation.sourceDesignSessionID = design.id
        implementation.handedOffDesignRevisionID = revisionID
        implementation.designSourceSessionID = nil
        implementation.claudeSessionID = nil
        implementation.codexSessionID = nil
        implementation.copilotSessionID = nil
        implementation.kiroSessionID = nil
        implementation.opencodeSessionID = nil
        implementation.usage = nil
        implementation.summary = SessionSummary()

        let sourceDirectory = designDirectory(for: original)
        let designStorageDirectory = designDirectory(for: design)
        let referenceDirectory = designDirectory(for: implementation)
            .appendingPathComponent("reference", isDirectory: true)
        // Putting the files back, needed both when the move itself fails partway and when
        // the index will not take the split that follows it. The move back only happens if
        // it actually went, so a failure on the first step cannot delete what it never took.
        let restoreDesignFiles = {
            try? FileManager.default.removeItem(at: self.designDirectory(for: implementation))
            if FileManager.default.fileExists(atPath: designStorageDirectory.path),
               !FileManager.default.fileExists(atPath: sourceDirectory.path) {
                try? FileManager.default.moveItem(at: designStorageDirectory, to: sourceDirectory)
            }
        }
        do {
            try FileManager.default.moveItem(at: sourceDirectory, to: designStorageDirectory)
            try DesignArtifacts.copyReference(
                revision, from: designStorageDirectory, to: referenceDirectory)
        } catch {
            restoreDesignFiles()
            return .failure(PersistenceFailure(message: error.localizedDescription))
        }

        sessions[i] = implementation
        sessions.append(design)
        transcript(for: design.id).fill(conversation)
        transcript(for: implementation.id).fill([])
        dirtyTranscripts.insert(implementation.id)
        dirtyTranscripts.insert(design.id)
        transcriptRevisions[implementation.id, default: 0] &+= 1
        transcriptRevisions[design.id, default: 0] &+= 1
        publishSidebarSessions()
        markIndexDirty()
        return saveOrRollBack(implementation.id,
                              failure: "The implementation handoff could not be saved.") {
            sessions[i] = original
            sessions.removeAll { $0.id == design.id }
            transcript(for: original.id).fill(conversation)
            transcripts[design.id] = nil
            dirtyTranscripts.remove(design.id)
            transcriptRevisions[design.id] = nil
            dirtyTranscripts.insert(original.id)
            transcriptRevisions[original.id, default: 0] &+= 1
            restoreDesignFiles()
            publishSidebarSessions()
        }
    }

    package func linkImplementation(_ implementationID: UUID, to designSessionID: UUID,
                            revisionID: UUID, settings: DesignImplementationSettings? = nil) -> Result<Void, PersistenceFailure> {
        guard let implementationIndex = index(implementationID),
              let design = session(designSessionID), design.ownsDesign,
              let revision = design.designRevisions.first(where: { $0.id == revisionID }) else {
            return .failure(PersistenceFailure(message: "The approved Design is no longer available."))
        }
        let original = sessions[implementationIndex]
        if let settings, settings.agent != original.agent,
           original.hasStarted || !transcript(for: original.id).messages.isEmpty {
            return .failure(PersistenceFailure(message:
                "This Design returns to an existing \(original.agent.title) conversation. Choose \(original.agent.title), or start a separate Design session to implement with another agent."))
        }
        let destination = designDirectory(for: sessions[implementationIndex])
            .appendingPathComponent("reference", isDirectory: true)
        do {
            try DesignArtifacts.copyReference(
                revision,
                from: designDirectory(for: design),
                to: destination)
        } catch {
            return .failure(PersistenceFailure(message: error.localizedDescription))
        }
        if let settings {
            sessions[implementationIndex].agent = settings.agent
            sessions[implementationIndex].settings = settings.applying(to: original.settings)
        }
        sessions[implementationIndex].sourceDesignSessionID = designSessionID
        sessions[implementationIndex].handedOffDesignRevisionID = revisionID
        markIndexDirty()
        return saveOrRollBack((), failure: "The implementation handoff could not be saved.") {
            sessions[implementationIndex] = original
            try? FileManager.default.removeItem(at: destination)
        }
    }

    package func syncDesignReference(for implementationID: UUID)
        -> Result<DesignRevision, PersistenceFailure> {
        guard let implementationIndex = index(implementationID),
              let sourceID = sessions[implementationIndex].sourceDesignSessionID,
              let design = session(sourceID),
              let revision = approvedDesignRevision(for: design) else {
            return .failure(PersistenceFailure(message: "There is no newer approved Design."))
        }
        let destination = designDirectory(for: sessions[implementationIndex])
            .appendingPathComponent("reference", isDirectory: true)
        do {
            try DesignArtifacts.copyReference(
                revision,
                from: designDirectory(for: design),
                to: destination)
        } catch {
            return .failure(PersistenceFailure(message: error.localizedDescription))
        }
        let previousRevisionID = sessions[implementationIndex].handedOffDesignRevisionID
        sessions[implementationIndex].handedOffDesignRevisionID = revision.id
        markIndexDirty()
        return saveOrRollBack(revision,
                              failure: "The updated Design reference could not be saved.") {
            sessions[implementationIndex].handedOffDesignRevisionID = previousRevisionID
            if let previousRevisionID,
               let previous = design.designRevisions.first(where: { $0.id == previousRevisionID }) {
                try? DesignArtifacts.copyReference(
                    previous,
                    from: designDirectory(for: design),
                    to: destination)
            }
        }
    }

    package func restoreDesignRevision(_ revisionID: UUID, for sessionID: UUID)
        -> Result<Void, PersistenceFailure> {
        guard let i = index(sessionID), sessions[i].ownsDesign,
              let revision = sessions[i].designRevisions.first(where: { $0.id == revisionID }) else {
            return .failure(PersistenceFailure(message: "The Design revision is no longer available."))
        }
        do {
            try DesignArtifacts.restore(revision, in: designDirectory(for: sessions[i]))
            sessions[i].designPhase = .designing
            saveIndex()
            return .success(())
        } catch {
            return .failure(PersistenceFailure(message: error.localizedDescription))
        }
    }

    package func renameSession(_ sessionID: UUID, to title: String) {
        let trimmed = title.trimmed
        guard !trimmed.isEmpty else { return }
        update(sessionID) {
            $0.title = trimmed
            $0.titleRevision = UUID()
        }
    }

    package func setGeneratedTitle(_ title: String, for request: SessionTitleRequest) {
        guard let session = session(request.sessionID),
              session.title == request.originalTitle,
              session.titleRevision == request.revision else { return }
        renameSession(request.sessionID, to: title)
    }

    // Takes the session out of cleanup until the date, after which it is old again and
    // asked about again.
    package func deferCleanup(of sessionID: UUID, until date: Date) {
        update(sessionID) { $0.cleanupDeferredUntil = date }
    }

    package func setPinned(_ isPinned: Bool, forSession sessionID: UUID) {
        update(sessionID) { $0.isPinned = isPinned }
    }

    // Gives a session, project or workspace the date a drag in the sidebar worked out
    // for it, so the "Last used" order keeps it where it was dropped.
    package func placeInSidebar(_ id: UUID, at date: Date, now: Date = Date()) {
        let placement = SidebarPlacement(date: date, placedAt: now)
        if session(id) != nil {
            update(id) { $0.sidebarPlacement = placement }
            return
        }
        if let i = projects.firstIndex(where: { $0.id == id }) {
            projects[i].sidebarPlacement = placement
        } else if let i = workspaces.firstIndex(where: { $0.id == id }) {
            workspaces[i].sidebarPlacement = placement
        } else {
            return
        }
        scheduleIndexSave()
    }

    package func setAgentAvatarName(_ name: String?, for sessionID: UUID) {
        update(sessionID) { $0.agentAvatarName = name }
    }

    package func recordUsage(_ turn: TurnUsage, from agent: AgentKind, for sessionID: UUID) {
        update(sessionID) {
            var usage = $0.usage ?? SessionUsage()
            usage.add(turn, from: agent)
            $0.usage = usage
        }
    }

    // The running cost total an agent last reported for one of its conversations, which
    // the next process that resumes that conversation counts on from.
    package func recordReportedCost(_ total: Double, conversation: String, for sessionID: UUID) {
        update(sessionID) {
            var usage = $0.usage ?? SessionUsage()
            usage.reportedCostTotals = (usage.reportedCostTotals ?? [:]).merging([conversation: total]) { $1 }
            $0.usage = usage
        }
    }

    package func recordContext(_ tokens: Int, contextWindow: Int?, model: String?,
                       from agent: AgentKind, for sessionID: UUID) {
        update(sessionID) {
            var usage = $0.usage ?? SessionUsage()
            usage.noteContext(tokens, contextWindow: contextWindow, model: model, from: agent)
            $0.usage = usage
        }
    }

    // Forgets how full the window was, without touching what the session has spent.
    // Goes with dropping the conversation the next turn would have resumed.
    package func clearContextUsage(for sessionID: UUID) {
        update(sessionID) { $0.usage?.noteCleared() }
    }

    // The conversation has been summarised, so the last reading no longer describes it
    // and no new one has arrived yet.
    package func recordCompaction(for sessionID: UUID) {
        update(sessionID) { $0.usage?.noteCompacted() }
    }

    package func notePullRequest(_ pullRequest: PullRequest, for sessionID: UUID) {
        update(sessionID) { session in
            guard !session.pullRequests.contains(where: { $0.url == pullRequest.url }) else { return }
            session.pullRequests.append(pullRequest)
        }
    }

    // Sessions that opened pull requests before the app watched for them, and sessions
    // resumed from a transcript the app did not see arrive. Run when a session is opened,
    // so the card is right whatever the conversation has been through. Reads what is in
    // memory rather than fetching it: the caller waits for the conversation it opened.
    // One found for the checkout's branch has no line in the transcript, so what is on
    // the record is kept and the transcript's are added in front of it.
    package func findPullRequests(in sessionID: UUID) {
        guard let session = session(sessionID), let messages = loadedTranscript(of: sessionID) else { return }
        let merged = (PullRequestScanner.find(in: messages) + session.pullRequests).deduplicatedByURL()
        update(sessionID) { $0.pullRequests = merged }
    }

    @discardableResult
    package func removeSession(_ id: UUID) -> Result<Void, PersistenceFailure> {
        if session(id) == nil, !pendingSessionRemovals.contains(where: { $0.id == id }) {
            return .success(())
        }
        if let design = designSession(for: id),
           case .failure(let failure) = removeSession(design.id) {
            return .failure(failure)
        }
        switch prepareSessionRemoval(id) {
        case .success:
            return finishSessionRemoval(id)
        case .failure(let failure):
            return .failure(failure)
        }
    }

    package func prepareSessionRemoval(_ sessionID: UUID)
        -> Result<PendingSessionRemoval, PersistenceFailure> {
        if let pending = pendingSessionRemovals.first(where: { $0.id == sessionID }) {
            return .success(pending)
        }
        guard let session = session(sessionID) else {
            return .failure(PersistenceFailure(message: "The session is no longer in the app."))
        }
        guard save() else {
            return .failure(persistenceFailure(
                "The session could not be saved before removal started."))
        }
        let leaving = session
        let worktrees = session.isDesignSession ? [] : worktreesGoing(with: session).compactMap { checkout in
            checkout.worktreePath.map { path in
                PendingSessionRemoval.Worktree(
                    path: path,
                    projectPath: project(checkout.projectID)?.path,
                    branch: checkout.worktreeBranch)
            }
        }
        let pending = PendingSessionRemoval(session: session, worktrees: worktrees)
        let updated = pendingSessionRemovals + [pending]
        switch persistRemovalJournal(updated) {
        case .success:
            pendingSessionRemovals = updated
            if !session.isDesignSession { handOverSharedWorktrees(of: session) }
            onSessionLeaving?(leaving)
            removeSessionFromMemory(sessionID)
            return .success(pending)
        case .failure(let failure):
            return .failure(failure)
        }
    }

    // The worktrees removed from disk along with a session. One it only borrowed stays,
    // and so does one another session still works in, even when this session made it.
    package func worktreesGoing(with session: ChatSession) -> [SessionProject] {
        let shared = worktreesHeld(besides: session.id)
        return checkoutProjects(for: session).filter { checkout in
            guard let path = checkout.ownedWorktreePath else { return false }
            return !shared.contains(Self.standardizedPath(path))
        }
    }

    private func worktreesHeld(besides sessionID: UUID) -> Set<String> {
        var paths = Set(pendingSessionRemovals.filter { $0.id != sessionID }.flatMap(\.worktrees).map(\.path))
        for other in sessions where other.id != sessionID {
            paths.formUnion(checkoutProjects(for: other).compactMap(\.worktreePath))
        }
        return Set(paths.map(Self.standardizedPath))
    }

    // A worktree this session made that another one borrowed passes to the borrower, so
    // it still goes when the last session working in it does.
    private func handOverSharedWorktrees(of session: ChatSession) {
        for path in checkoutProjects(for: session).compactMap(\.ownedWorktreePath) {
            let path = Self.standardizedPath(path)
            guard let heir = sessions.first(where: { other in
                other.id != session.id && (other.sessionProjects ?? []).contains {
                    $0.worktreePath.map(Self.standardizedPath) == path
                }
            }) else { continue }
            let isOwnedAlready = (heir.sessionProjects ?? []).contains {
                $0.worktreePath.map(Self.standardizedPath) == path && $0.ownsWorktree != false
            }
            guard !isOwnedAlready else { continue }
            update(heir.id) { heir in
                guard let i = heir.sessionProjects?.firstIndex(where: {
                    $0.worktreePath.map(Self.standardizedPath) == path
                }) else { return }
                heir.sessionProjects?[i].ownsWorktree = nil
            }
        }
    }

    package func finishSessionRemoval(_ sessionID: UUID) -> Result<Void, PersistenceFailure> {
        guard let pending = pendingSessionRemovals.first(where: { $0.id == sessionID }) else {
            return session(sessionID) == nil
                ? .success(())
                : .failure(PersistenceFailure(
                    message: "The session removal was not prepared before cleanup."))
        }

        removeSessionFromMemory(sessionID)
        forgetUnusedFolders()
        let transcriptResult = deleteTranscript(sessionID)
        let designResult = deleteDesignDirectory(pending.session)
        markIndexDirty()
        let indexSaved = save()

        var failures: [String] = []
        if case .failure(let failure) = transcriptResult { failures.append(failure.message) }
        if case .failure(let failure) = designResult { failures.append(failure.message) }
        if !indexSaved {
            failures.append(persistenceFailure("The session index could not be saved.").message)
        }
        guard failures.isEmpty else {
            saveError = failures.joined(separator: "\n")
            return .failure(PersistenceFailure(message: saveError ?? failures[0]))
        }

        let updated = pendingSessionRemovals.filter { $0.id != sessionID }
        switch persistRemovalJournal(updated) {
        case .success:
            pendingSessionRemovals = updated
            saveError = nil
            return .success(())
        case .failure(let failure):
            saveError = failure.message
            return .failure(failure)
        }
    }

    // A session that leaves memory is out of the app for good: a prepared removal is
    // never called off, only finished. So this is where whatever else was keyed to the
    // session, such as a running shell, is told to go too.
    private func removeSessionFromMemory(_ sessionID: UUID) {
        guard let i = index(sessionID) else { return }
        ToolPresentationCache.forget(transcript(for: sessionID).messages.flatMap(\.tools).map(\.id))
        let workspaceID = sessions[i].workspaceID
        sessions.remove(at: i)
        publishSidebarSessions()
        clearSessionMemory(sessionID)
        if case .session(sessionID) = selection { selection = nil }
        if let workspaceID { startEmptyClock(workspaceID) }
        onRemoved?(.session(sessionID))
    }

    // The days a workspace may sit empty are counted from when its last session went,
    // however long ago the workspace itself was made.
    private func startEmptyClock(_ workspaceID: UUID, now: Date = Date()) {
        guard !holdsSessions(workspace: workspaceID),
              let w = workspaces.firstIndex(where: { $0.id == workspaceID }) else { return }
        workspaces[w].emptySince = now
        markIndexDirty()
    }

    private func clearSessionMemory(_ sessionID: UUID) {
        attention.clearFinished(sessionID)
        attention.markedUnread.remove(sessionID)
        holds[sessionID] = nil
        transcripts[sessionID] = nil
        projectReach[sessionID] = nil
        reachScans[sessionID] = nil
        transcriptLoads[sessionID]?.cancel()
        transcriptLoads[sessionID] = nil
        evictWhenWritten.remove(sessionID)
        dirtyTranscripts.remove(sessionID)
        transcriptRevisions[sessionID] = nil
        transcriptLoadErrors[sessionID] = nil
    }

    private func deleteTranscript(_ sessionID: UUID) -> Result<Void, PersistenceFailure> {
        let url = transcriptURL(sessionID)
        // A debounced write may already be queued with an older snapshot. Delete on the
        // same queue after it, so that snapshot cannot recreate the removed transcript.
        return persistence.removeTranscript(at: url)
    }

    private func deleteDesignDirectory(_ session: ChatSession)
        -> Result<Void, PersistenceFailure> {
        let url = designDirectory(for: session)
        guard FileManager.default.fileExists(atPath: url.path) else { return .success(()) }
        do {
            try FileManager.default.removeItem(at: url)
            return .success(())
        } catch {
            return .failure(PersistenceFailure(
                message: "The design at \(url.path) could not be deleted: \(error.localizedDescription)"))
        }
    }

    // MARK: - Holding a conversation in memory

    // Says this conversation is needed and reads it in if it is not already there. Every
    // hold has to be given back, but the same reason twice is one hold: a turn that
    // starts while the session is already running does not add a second.
    //
    // Chat and the swarm board can wait for a background read. Watching the board
    // leaves each chat's attention mark alone. A turn and the remote write immediately,
    // so they need the messages in memory before this returns.
    package func hold(_ sessionID: UUID, for reason: TranscriptHold) {
        guard index(sessionID) != nil else { return }
        if reason == .open || reason == .remote {
            attention.clearFinished(userFacingSessionID(for: sessionID))
        }
        holds[sessionID, default: []].insert(reason)
        evictWhenWritten.remove(sessionID)
        switch reason {
        case .open, .swarm:
            startTranscriptLoad(sessionID)
        case .running, .remote:
            loadTranscript(sessionID)
        }
    }

    package func release(_ sessionID: UUID, for reason: TranscriptHold) {
        holds[sessionID]?.remove(reason)
        if holds[sessionID]?.isEmpty ?? false { holds[sessionID] = nil }
        guard holds[sessionID] == nil else { return }
        // A read that nothing is waiting for any more has nowhere to land.
        transcriptLoads[sessionID]?.cancel()
        transcriptLoads[sessionID] = nil
        guard transcripts[sessionID]?.isLoaded == true else { return }
        // Nothing may be dropped that is not on disk yet, and waiting here for the write
        // would put encoding a whole conversation inside the click that closed it. The
        // messages stay until the write that is already owed lands.
        if dirtyTranscripts.contains(sessionID) {
            evictWhenWritten.insert(sessionID)
            startSave()
            return
        }
        evict(sessionID)
    }

    // Drops the messages of a session nothing is holding. Their presentations are left in
    // the cache: they are keyed by call id and a call never changes, so the same session
    // opened again reads them back instead of building every diff a second time.
    private func evict(_ sessionID: UUID) {
        evictWhenWritten.remove(sessionID)
        transcripts[sessionID]?.empty()
    }

    // Whether this session's conversation is in memory. Only worth asking in tests and
    // when deciding what to drop - everything else goes through a hold.
    package func isTranscriptLoaded(_ sessionID: UUID) -> Bool {
        transcripts[sessionID]?.isLoaded ?? false
    }

    // Whether the conversation is on its way in. What is on screen reads this to tell an
    // empty conversation apart from one that has not arrived yet.
    package func isTranscriptLoading(_ sessionID: UUID) -> Bool {
        transcriptLoads[sessionID] != nil
    }

    // Waits for a conversation being read in, and returns at once if there is none.
    package func transcriptReady(_ sessionID: UUID) async {
        await transcriptLoads[sessionID]?.value
    }

    // Reads the conversation on the writer queue, which keeps it behind any write of the
    // same file, and hands the messages back on the main actor.
    private func startTranscriptLoad(_ sessionID: UUID) {
        guard index(sessionID) != nil, !isTranscriptLoaded(sessionID),
              transcriptLoads[sessionID] == nil else { return }
        let url = transcriptURL(sessionID)
        let persistence = persistence
        transcriptLoads[sessionID] = Task { [weak self] in
            let outcome = await persistence.readTranscript(at: url)
            guard !Task.isCancelled else { return }
            self?.finishTranscriptLoad(sessionID, outcome: outcome)
        }
    }

    private func finishTranscriptLoad(_ sessionID: UUID, outcome: ProjectPersistence.TranscriptRead) {
        transcriptLoads[sessionID] = nil
        // Something needing the messages sooner will have read them in on the spot, and
        // whatever it found is the answer rather than this one.
        guard holds[sessionID] != nil, index(sessionID) != nil,
              !isTranscriptLoaded(sessionID) else { return }
        noteTranscriptLoadError(outcome.error, for: sessionID)
        transcript(for: sessionID).fill(outcome.messages)
    }

    // A transcript nobody asked for still has to be read before it can be changed, so
    // every mutation below goes through here first. A missing file is an empty
    // conversation. A file that cannot be read stays protected from later writes.
    @discardableResult
    private func loadTranscript(_ sessionID: UUID) -> Transcript {
        let transcript = transcript(for: sessionID)
        guard !transcript.isLoaded else { return transcript }
        transcriptLoads[sessionID]?.cancel()
        transcriptLoads[sessionID] = nil
        let outcome = persistence.readTranscriptAndWait(at: transcriptURL(sessionID))
        noteTranscriptLoadError(outcome.error, for: sessionID)
        transcript.fill(outcome.messages)
        return transcript
    }

    // The one conversation object a session has for as long as it is in the app. It is
    // made on first ask, loaded or not, so a view can watch it before the file is read.
    private func transcript(for sessionID: UUID) -> Transcript {
        if let transcript = transcripts[sessionID] { return transcript }
        let transcript = Transcript()
        transcripts[sessionID] = transcript
        return transcript
    }

    // Everything that shows a banner reads the errors, so they are only written when
    // one comes or goes.
    private func noteTranscriptLoadError(_ error: String?, for sessionID: UUID) {
        if transcriptLoadErrors[sessionID] != error { transcriptLoadErrors[sessionID] = error }
    }

    private func transcriptURL(_ sessionID: UUID) -> URL {
        transcriptsURL.appendingPathComponent("\(sessionID.uuidString).json")
    }

    // MARK: - Mutating a conversation
    //
    // SessionRunner calls these as events stream in. Writes are frequent, so they are
    // debounced rather than run on every token.

    package func append(_ message: ChatMessage, to sessionID: UUID) {
        guard let i = index(sessionID) else { return }
        loadTranscript(sessionID).messages.append(message)
        if let checkpoint = message.checkpoint {
            for (agent, id) in [(AgentKind.claudeCode, checkpoint.claudeSessionID), (.codex, checkpoint.codexSessionID), (.copilot, checkpoint.copilotSessionID), (.kiro, checkpoint.kiroSessionID), (.opencode, checkpoint.opencodeSessionID)] {
                if let id { sessions[i].knownAgentSessionIDs?.insert(ImportedSessionOrigin.key(agent: agent, sessionID: id)) }
            }
        }
        sessions[i].summary.lastMessageAt = message.date
        if message.role == .user {
            sessions[i].retitleIfNeeded(from: message)
            // A Design companion is named "Design" and has no row. The first thing asked
            // of it is what names the session it sits behind, which is the row the user
            // reads.
            if let sourceID = sessions[i].designSourceSessionID, let source = index(sourceID) {
                sessions[source].retitleIfNeeded(from: message)
            }
        }
        // The sidebar has its own lightweight copy, so activity must be published here
        // rather than waiting for the deferred transcript summary write.
        publishSidebarSessions()
        transcriptChanged(sessionID)
    }

    package func updateMessage(_ messageID: UUID, in sessionID: UUID, _ change: (inout ChatMessage) -> Void) {
        guard index(sessionID) != nil else { return }
        let transcript = loadTranscript(sessionID)
        // A turn writes into the message it started last, so the search runs from the end.
        guard let m = transcript.messages.lastIndex(where: { $0.id == messageID }) else { return }
        change(&transcript.messages[m])
        transcriptChanged(sessionID)
    }

    // An answer given in the middle of a turn, written into the conversation between the
    // reply so far and the rest of it. A turn puts everything it says into the one
    // message it started with, so without splitting that in two the answer sits below
    // work that only happened because of it. Hands back the message the turn carries on
    // in, or nil if the session is gone.
    package func recordAnswer(_ text: String, in sessionID: UUID, continuing messageID: UUID) -> UUID? {
        guard index(sessionID) != nil else { return nil }
        let transcript = loadTranscript(sessionID)
        // The question can come before the turn has said anything at all, and an empty
        // half of a reply is not worth keeping either side of the answer.
        if transcript.messages.first(where: { $0.id == messageID })?.isEmpty ?? false {
            transcript.messages.removeAll { $0.id == messageID }
        }
        transcript.messages.append(ChatMessage(role: .user, text: text))
        let carriesOn = ChatMessage(role: .assistant)
        transcript.messages.append(carriesOn)
        transcriptChanged(sessionID)
        return carriesOn.id
    }

    // The conversation this session is having, read in if it is not in memory. Anything
    // that needs the messages themselves rather than what the sidebar says about them
    // comes through here.
    package func transcript(of sessionID: UUID) -> [ChatMessage] {
        guard index(sessionID) != nil else { return [] }
        return loadTranscript(sessionID).messages
    }

    // The conversation as a view shows it: whatever is in memory now, empty until a hold
    // has brought it in. Reading it watches this one conversation and no other.
    package func messages(of sessionID: UUID) -> [ChatMessage] {
        guard index(sessionID) != nil else { return [] }
        return transcript(for: sessionID).messages
    }

    // The conversation as it already stands in memory, or nil when it is not held there.
    // Unlike `transcript(of:)` this never pulls the file in, so a caller that only wants
    // to read what is already there is not the reason a hundred of them are held.
    package func loadedTranscript(of sessionID: UUID) -> [ChatMessage]? {
        guard let transcript = transcripts[sessionID], transcript.isLoaded else { return nil }
        return transcript.messages
    }

    // The session feed compares this cheap number before building anything. A live answer
    // can change many times a second, so rebuilding the whole transcript merely to discover
    // that it stayed still would make a watcher cost more than the app's own window.
    package func transcriptRevision(_ sessionID: UUID) -> Int {
        transcriptRevisions[sessionID] ?? 0
    }

    // The summary the sidebar reads is rebuilt when the write lands rather than here:
    // a streaming reply changes the transcript many times a second, and deriving the
    // summary walks every call in the conversation.
    private func transcriptChanged(_ sessionID: UUID) {
        dirtyTranscripts.insert(sessionID)
        transcriptRevisions[sessionID, default: 0] &+= 1
        markIndexDirty()
        scheduleSave()
    }

    package func setAgentSessionID(_ agentID: String, agent: AgentKind, for sessionID: UUID) {
        update(sessionID) { session in
            guard session.agent == agent, session.agentSessionID(for: agent) != agentID else { return }
            if let previous = session.agentSessionID(for: agent) {
                session.knownAgentSessionIDs?.insert(ImportedSessionOrigin.key(agent: agent, sessionID: previous))
            }
            session.knownAgentSessionIDs?.insert(ImportedSessionOrigin.key(agent: agent, sessionID: agentID))
            switch agent {
            case .claudeCode: session.claudeSessionID = agentID
            case .codex: session.codexSessionID = agentID
            case .copilot: session.copilotSessionID = agentID
            case .kiro: session.kiroSessionID = agentID
            case .opencode: session.opencodeSessionID = agentID
            }
        }
    }

    // An agent keeps its own conversation history, and it can be pruned or removed
    // behind our back. Once that happens every resume fails, so the id has to be
    // droppable to let the next turn start a fresh conversation instead.
    package func clearAgentSessionID(agent: AgentKind, for sessionID: UUID) {
        update(sessionID) {
            switch agent {
            case .claudeCode: $0.claudeSessionID = nil
            case .codex: $0.codexSessionID = nil
            case .copilot: $0.copilotSessionID = nil
            case .kiro: $0.kiroSessionID = nil
            case .opencode: $0.opencodeSessionID = nil
            }
        }
    }

    // Which prompts the conversation can be wound back to. A checkpoint freezes Claude
    // Code's conversation but not the one shared conversation Codex and Copilot keep, so
    // a turn on either of those seals itself and everything before it.
    package func rewindableMessageIDs(in sessionID: UUID) -> Set<UUID> {
        var ids: Set<UUID> = []
        let current = session(sessionID)?.agent
        for message in transcript(of: sessionID).reversed() {
            // Winding back past a switch would leave the session on an agent that never
            // saw the turns it is being wound back to.
            if message.marker?.kind == .agent { break }
            guard message.role == .user, let checkpoint = message.checkpoint else { continue }
            guard !checkpoint.agent.reusesConversationID, checkpoint.agent == current else { break }
            ids.insert(message.id)
        }
        return ids
    }

    // Cuts the conversation off from this message onward. What the removed turns spent
    // stays spent; only the words go.
    package func truncateTranscript(from messageID: UUID, in sessionID: UUID) {
        guard let i = index(sessionID) else { return }
        let transcript = loadTranscript(sessionID)
        guard let m = transcript.messages.firstIndex(where: { $0.id == messageID }) else { return }
        ToolPresentationCache.forget(transcript.messages[m...].flatMap(\.tools).map(\.id))
        transcript.messages.removeSubrange(m...)
        sessions[i].summary.lastMessageAt = transcript.messages.last?.date
        publishSidebarSessions()
        transcriptChanged(sessionID)
    }

    // Puts every resume id back the way a checkpoint recorded them. Unlike
    // setAgentSessionID this can also clear one, and it does not care which agent the
    // session is on now: the checkpoint speaks for all of them.
    package func restoreAgentSessionIDs(claudeSessionID: String?, codexSessionID: String?,
                                copilotSessionID: String? = nil,
                                kiroSessionID: String? = nil,
                                opencodeSessionID: String? = nil,
                                for sessionID: UUID) {
        update(sessionID) {
            $0.claudeSessionID = claudeSessionID
            $0.codexSessionID = codexSessionID
            $0.copilotSessionID = copilotSessionID
            $0.kiroSessionID = kiroSessionID
            $0.opencodeSessionID = opencodeSessionID
        }
    }

    // MARK: - Forking a session

    // Whether a new session could pick this conversation up from just before this
    // prompt. Only Claude Code can share a conversation between sessions - resuming
    // forks a fresh id, so the two never write over each other - while Codex and Copilot
    // keep one shared conversation. A worktree or workspace session is tied to a checkout
    // of its own that a fork would not have, so those stay whole.
    package func canForkSession(_ sessionID: UUID, before messageID: UUID) -> Bool {
        guard let source = session(sessionID),
              source.worktreePath == nil, source.workspaceID == nil else { return false }
        guard let message = transcript(of: sessionID).first(where: { $0.id == messageID }),
              message.role == .user, let checkpoint = message.checkpoint else { return false }

        return !checkpoint.agent.reusesConversationID
    }

    // A new session in the same project holding the conversation up to just before this
    // prompt. The original keeps everything and carries on; the fork goes its own way
    // from here.
    @discardableResult
    package func forkSession(_ sessionID: UUID, before messageID: UUID) -> ChatSession? {
        guard canForkSession(sessionID, before: messageID),
              let source = session(sessionID) else { return nil }
        let messages = transcript(of: sessionID)
        guard let m = messages.firstIndex(where: { $0.id == messageID }),
              let checkpoint = messages[m].checkpoint else { return nil }

        var fork = ChatSession(projectID: source.projectID, agent: source.agent)
        fork.title = source.title == "New session" ? source.title : "\(source.title) · fork"
        fork.settings = source.settings
        fork.agentAvatarName = source.agentAvatarName
        fork.importedOrigin = source.importedOrigin
        fork.importedAt = source.importedAt
        fork.knownAgentSessionIDs = source.knownAgentSessionIDs
        fork.claudeSessionID = checkpoint.claudeSessionID
        let forked = messages[..<m] + [ChatMessage(
            role: .system, text: "Forked from \"\(source.title)\" at this point.")]
        fork.summary.lastMessageAt = forked.last?.date
        sessions.append(fork)
        transcript(for: fork.id).fill(Array(forked))
        dirtyTranscripts.insert(fork.id)
        transcriptRevisions[fork.id, default: 0] &+= 1
        publishSidebarSessions()
        selectedProjectID = fork.projectID
        selection = .session(fork.id)
        navigation.arrived()
        saveIndex()
        return fork
    }

    // MARK: - Importing sessions

    package struct SessionImport: Sendable {
        package let candidate: ExternalSessionCandidate
        package let messages: [ChatMessage]
        package var resumeID: String? = nil

        package init(candidate: ExternalSessionCandidate, messages: [ChatMessage], resumeID: String? = nil) {
            self.candidate = candidate
            self.messages = messages
            self.resumeID = resumeID
        }
    }

    // Older indexes need one background pass over their checkpoints. The decoded
    // messages never enter the store, and later checks use only these saved IDs.
    package func knownAgentSessionIDs(inProject projectID: UUID) async -> Set<String> {
        let missing = sessions.filter { $0.projectID == projectID && $0.knownAgentSessionIDs == nil }.map(\.id)
        for id in missing {
            guard !Task.isCancelled else { break }
            guard session(id)?.knownAgentSessionIDs == nil else { continue }
            let persistence = persistence
            let url = transcriptURL(id)
            let read = historyIndexReads[id] ?? Task { await persistence.conversationIDs(at: url) }
            historyIndexReads[id] = read
            let ids = await read.value
            historyIndexReads[id] = nil
            guard let ids else { continue }
            update(id) { $0.knownAgentSessionIDs = ($0.knownAgentSessionIDs ?? []).union(ids) }
        }
        var known: Set<String> = []
        for session in sessions {
            known.formUnion(session.knownAgentSessionIDs ?? [])
            for agent in AgentKind.allCases {
                if let id = session.agentSessionID(for: agent) {
                    known.insert(ImportedSessionOrigin.key(agent: agent, sessionID: id))
                }
            }
            if let origin = session.importedOrigin {
                known.insert(ImportedSessionOrigin.key(agent: origin.agent, sessionID: origin.sessionID))
            }
        }
        return known
    }

    package func importSession(_ item: SessionImport, into projectID: UUID) async
        -> Result<ChatSession, PersistenceFailure> {
        guard let project = project(projectID), loadError == nil else {
            return .failure(PersistenceFailure(message: loadError ?? "The project is no longer in the app."))
        }
        if let existing = sessions.first(where: {
            $0.importedOrigin?.sessionID == item.candidate.sessionID
                && $0.importedOrigin?.agent == item.candidate.agent
        }) { return .success(existing) }
        guard !item.messages.isEmpty else {
            return .failure(PersistenceFailure(message: "The session has no readable conversation."))
        }
        guard importsInFlight.insert(item.candidate.id).inserted else {
            return .failure(PersistenceFailure(message: "This session is already being imported."))
        }
        defer { importsInFlight.remove(item.candidate.id) }
        var session = ChatSession(projectID: projectID, agent: item.candidate.agent)
        session.settings = SessionSettings(model: ModelChoice.valid(nil, for: session.agent))
        let resumeID = item.resumeID ?? item.candidate.sessionID
        switch session.agent {
        case .claudeCode: session.claudeSessionID = resumeID
        case .codex: session.codexSessionID = resumeID
        case .copilot: session.copilotSessionID = resumeID
        case .kiro: session.kiroSessionID = resumeID
        case .opencode: session.opencodeSessionID = resumeID
        }
        session.importedOrigin = item.candidate.origin
        session.importedAt = Date()
        session.knownAgentSessionIDs = [item.candidate.id,
            ImportedSessionOrigin.key(agent: session.agent, sessionID: resumeID)]
        session.createdAt = item.candidate.startedAt ?? item.messages.first?.date ?? Date()
        if let title = item.candidate.title, !title.isBlank {
            session.title = title
        } else if let first = item.messages.first(where: { $0.role == .user }) {
            session.retitleIfNeeded(from: first)
        }
        let written = await persistence.importTranscript(.init(
            sessionID: session.id, revision: 0, messages: item.messages,
            projectPath: project.path, url: transcriptURL(session.id)))
        switch written {
        case .failure(let error): return .failure(error)
        case .success(let summary): session.summary = summary
        }
        guard self.project(projectID) != nil else {
            _ = await persistence.removeTranscriptInBackground(at: transcriptURL(session.id))
            return .failure(PersistenceFailure(message: "The project is no longer in the app."))
        }
        if session.summary.lastMessageAt == nil { session.summary.lastMessageAt = item.candidate.lastActivity }
        sessions.append(session)
        publishSidebarSessions()
        markIndexDirty()
        guard await saveInBackground() else {
            let failure = persistenceFailure("The imported session could not be saved.")
            sessions.removeAll { $0.id == session.id }
            publishSidebarSessions()
            markIndexDirty()
            _ = await persistence.removeTranscriptInBackground(at: transcriptURL(session.id))
            return .failure(failure)
        }
        return .success(session)
    }

    // A turn that fails before the agent produces anything leaves an empty assistant
    // message behind; without this it would sit in the transcript forever.
    package func removeMessage(_ messageID: UUID, from sessionID: UUID) {
        guard index(sessionID) != nil else { return }
        loadTranscript(sessionID).messages.removeAll { $0.id == messageID }
        transcriptChanged(sessionID)
    }

    private func index(_ sessionID: UUID) -> Int? {
        sessions.position(of: sessionID)
    }

    // The one way to change what the app knows about a session, so the rail's copy and the
    // index file can never be left behind. Says whether anything changed.
    @discardableResult
    private func update(_ sessionID: UUID, _ change: (inout ChatSession) -> Void) -> Bool {
        guard let i = index(sessionID) else { return false }
        var edited = sessions[i]
        change(&edited)
        guard edited != sessions[i] else { return false }
        sessions[i] = edited
        publishSidebarSessions()
        scheduleIndexSave()
        return true
    }

    // MARK: - Persistence

    // The index carries what the sidebar reads, so anything that changes a title, a
    // number or where a session runs goes through one of these.
    //
    // Only the index is written here. A conversation that is still streaming keeps its
    // place in the debounced write, so a click that renames or adds something does not
    // stop to encode every reply in flight.
    private func saveIndex() {
        markIndexDirty()
        writeNow(indexOnly: true)
        if !dirtyTranscripts.isEmpty { scheduleSave() }
    }

    private func scheduleIndexSave() {
        markIndexDirty()
        scheduleSave()
    }

    private func markIndexDirty() {
        indexDirty = true
        indexRevision &+= 1
    }

    private func scheduleSave() {
        saver.schedule()
    }

    // Writes on the spot and returns true only when everything is on disk. This is what
    // dropping a transcript from memory relies on, debounce or no debounce.
    @discardableResult
    package func save() -> Bool {
        writeNow()
        return everythingIsSaved
    }

    private func writeNow(indexOnly: Bool = false, inserting session: ChatSession? = nil) {
        if canSave(), let batch = nextBatch(indexOnly: indexOnly, inserting: session) {
            finishWrite(persistence.writeAndWait(batch), asynchronous: false)
        }
    }

    // Starts a write off the main thread and returns before it lands. Asked again while
    // that write is still out, it leaves a note for another to follow it.
    private func startSave() {
        guard canSave() else { return }
        if asynchronousWriteInFlight {
            saveAfterCurrentWrite = true
            return
        }
        guard let batch = nextBatch() else { return }
        asynchronousWriteInFlight = true
        persistence.write(batch) { [weak self] completion in
            Task { @MainActor in self?.finishWrite(completion, asynchronous: true) }
        }
    }

    // Starts a write and waits for it without holding the main thread. True only when
    // everything is on disk.
    private func saveInBackground() async -> Bool {
        await withCheckedContinuation { continuation in
            startSave()
            guard asynchronousWriteInFlight else {
                continuation.resume(returning: everythingIsSaved)
                return
            }
            saveWaiters.append(continuation)
        }
    }

    private var everythingIsSaved: Bool {
        loadError == nil && !indexDirty && dirtyTranscripts.isEmpty
    }

    // Any save takes the place of the one waiting on the debounce. An index that could
    // not be read is never written over.
    private func canSave() -> Bool {
        saver.cancel()
        guard loadError == nil else {
            saveError = "Changes were not saved because the existing project index could not be loaded."
            return false
        }
        return true
    }

    // What has changed since the last write, or nil when none of it can be written.
    private func nextBatch(indexOnly: Bool = false, inserting session: ChatSession? = nil)
        -> ProjectPersistence.Batch? {
        var transcripts: [ProjectPersistence.PendingTranscript] = []
        var blockedFailures: [String] = []
        for sessionID in dirtyTranscripts {
            if let error = transcriptLoadErrors[sessionID] {
                blockedFailures.append(error)
                continue
            }
            // A session removed before its last write landed has nothing to write to.
            guard let i = index(sessionID), let messages = loadedTranscript(of: sessionID) else {
                blockedFailures.append("The transcript for session \(sessionID) is not loaded and could not be saved.")
                continue
            }
            guard !indexOnly else { continue }
            let root = workingDirectory(for: sessions[i]) ?? ""
            transcripts.append(ProjectPersistence.PendingTranscript(
                sessionID: sessionID, revision: transcriptRevisions[sessionID] ?? 0,
                messages: messages, projectPath: root, url: transcriptURL(sessionID)))
        }

        var persisted: ProjectPersistence.PendingIndex?
        if indexDirty, blockedFailures.isEmpty {
            navigation.persistSelection()
            var index = ProjectPersistence.Index(projects: projects, sessions: sessions,
                                                 workspaces: workspaces,
                                                 folders: folders.isEmpty ? nil : folders)
            if let session { index.sessions.append(session) }
            persisted = ProjectPersistence.PendingIndex(revision: indexRevision, value: index)
        }
        guard !transcripts.isEmpty || persisted != nil else {
            saveError = blockedFailures.isEmpty ? nil : blockedFailures.joined(separator: "\n")
            return nil
        }

        saveGeneration &+= 1
        return ProjectPersistence.Batch(generation: saveGeneration, transcripts: transcripts,
                                        index: persisted, blockedFailures: blockedFailures)
    }

    private func finishWrite(_ completion: ProjectPersistence.WriteCompletion, asynchronous: Bool) {
        defer {
            if !asynchronousWriteInFlight {
                let waiting = saveWaiters
                saveWaiters.removeAll()
                for waiter in waiting {
                    waiter.resume(returning: everythingIsSaved)
                }
            }
        }
        var summaryChanged = false
        for (sessionID, summary) in completion.summaries
        where transcriptRevisions[sessionID] == summary.revision {
            guard let i = index(sessionID) else { continue }
            summaryChanged = summaryChanged || sessions[i].summary != summary.value
            sessions[i].summary = summary.value
        }
        if summaryChanged { publishSidebarSessions() }
        for (sessionID, revision) in completion.transcriptSuccesses
        where transcriptRevisions[sessionID] == revision {
            dirtyTranscripts.remove(sessionID)
        }
        if completion.indexSucceeded, completion.indexRevision == indexRevision {
            indexDirty = false
        }
        // A closed conversation whose write has landed. One that failed to write stays in
        // memory, where it is the only copy there is.
        for sessionID in evictWhenWritten where !dirtyTranscripts.contains(sessionID) {
            evict(sessionID)
        }
        if asynchronous {
            asynchronousWriteInFlight = false
            if saveAfterCurrentWrite {
                saveAfterCurrentWrite = false
                if !dirtyTranscripts.isEmpty || indexDirty {
                    // Messages waiting on a write are held in memory until it lands, so
                    // the one they wait for is not left sitting behind the debounce.
                    if evictWhenWritten.isEmpty && saveWaiters.isEmpty { scheduleSave() } else { startSave() }
                }
            }
        }
        guard completion.generation >= lastCompletedGeneration else { return }
        lastCompletedGeneration = completion.generation
        let failures = completion.failures
        saveError = failures.isEmpty ? nil : failures.joined(separator: "\n")
    }

    private func persistRemovalJournal(_ removals: [PendingSessionRemoval])
        -> Result<Void, PersistenceFailure> {
        guard removalJournalLoadError == nil else {
            return .failure(PersistenceFailure(
                message: "The pending removal journal could not be loaded and was not overwritten."))
        }
        do {
            let data = try PersistentFile.makeEncoder().encode(RemovalJournal(removals: removals))
            try persistence.writeRemovalJournal(data, to: removalJournalURL)
            return .success(())
        } catch {
            let failure = PersistenceFailure(
                message: PersistentFile.saveMessage(for: removalJournalURL, error: error))
            saveError = failure.message
            return .failure(failure)
        }
    }

    private func loadRemovalJournal() {
        let data: Data?
        do {
            data = try files.readIfPresent(removalJournalURL)
        } catch {
            removalJournalLoadError = PersistentFile.loadMessage(
                for: removalJournalURL, error: error)
            refreshLoadError()
            return
        }
        guard let data else {
            removalJournalLoadError = nil
            pendingSessionRemovals = []
            refreshLoadError()
            return
        }

        do {
            pendingSessionRemovals = try PersistentFile.makeDecoder()
                .decode(RemovalJournal.self, from: data).removals
            removalJournalLoadError = nil
        } catch {
            removalJournalLoadError = PersistentFile.decodeMessage(
                for: removalJournalURL, error: error)
        }
        refreshLoadError()
    }

    private func refreshLoadError() {
        loadError = removalJournalLoadError ?? indexLoadError
    }

    private func persistenceFailure(_ fallback: String) -> PersistenceFailure {
        PersistenceFailure(message: saveError ?? fallback)
    }

    // For edits already made in memory, the undo is itself a change to the index.
    private func saveOrRollBack<Value>(_ value: Value, failure message: String,
                                       undo: () -> Void) -> Result<Value, PersistenceFailure> {
        guard save() else {
            undo()
            markIndexDirty()
            return .failure(persistenceFailure(message))
        }
        return .success(value)
    }

    package func load() {
        defer { publishSidebarSessions() }
        let data: Data?
        do {
            data = try files.readIfPresent(storeURL)
        } catch {
            indexLoadError = PersistentFile.loadMessage(for: storeURL, error: error)
            refreshLoadError()
            return
        }
        guard let data else {
            indexLoadError = nil
            refreshLoadError()
            return
        }
        let saved: ProjectPersistence.Index
        // Conversations an older index carries inside it. One that cannot be read fails
        // the load like the rest of the file, so the next save cannot write over it.
        let inline: [UUID: [ChatMessage]]
        do {
            saved = try PersistentFile.makeDecoder().decode(ProjectPersistence.Index.self, from: data)
            inline = try ProjectPersistence.inlineTranscripts(in: data)
        } catch {
            indexLoadError = PersistentFile.decodeMessage(for: storeURL, error: error)
            refreshLoadError()
            return
        }
        indexLoadError = nil
        refreshLoadError()
        projects = saved.projects
        folders = saved.folders ?? []
        workspaces = saved.workspaces ?? []
        let pendingIDs = Set(pendingSessionRemovals.map(\.id))
        sessions = saved.sessions.filter { !pendingIDs.contains($0.id) }
        forgetUnusedFolders()
        moveTranscriptsOutOfTheIndex(inline)
        dateImportsMadeBeforeTheirDateWasKept()
        selectedProjectID = navigation.savedProjectID ?? saved.selectedProjectID ?? projects.first?.id
        if let id = navigation.savedSessionID ?? saved.selectedSessionID,
           sessions.contains(where: { $0.id == id }) {
            selection = .session(id)
        } else if let id = navigation.savedWorkspaceID, workspace(id) != nil {
            selection = .workspace(id)
        }
        // Filled in after the selection is restored, so the session that was open when it
        // was marked does not count as opened again and lose its mark at launch.
        attention.markedUnread = Set(sessions.filter(\.isMarkedUnread).map(\.id))
        // A snooze can run out while the app is closed, and is owed its reminder all the same.
        expireSnoozes()
        scheduleSnoozeExpiry()
        navigation.recordVisit()
    }

    private func publishSidebarSessions() {
        var cards: [ChatSession] = []
        var companions: [UUID: ChatSession] = [:]
        for session in sessions {
            let card = session
            if let sourceID = session.designSourceSessionID {
                companions[sourceID] = card
            } else {
                cards.append(card)
            }
        }
        // A companion's turns are the session's own work. The card takes the newer of the
        // two, so a row does not read as untouched while Design is the side running.
        for i in cards.indices {
            guard let companion = companions[cards[i].id],
                  let spoke = companion.summary.lastMessageAt,
                  spoke > cards[i].summary.lastMessageAt ?? .distantPast else { continue }
            cards[i].summary.lastMessageAt = spoke
            cards[i].summary.lastTool = companion.summary.lastTool
        }
        sidebarSessionCache = cards
        if companions != designCompanions { designCompanions = companions }
        sidebarSessionRevision &+= 1
    }

    // An index written before conversations had files of their own carries them inline.
    // Each is written out to its own file once, which is also what fills in the summaries
    // that version never had. The next index written holds no messages to find.
    private func moveTranscriptsOutOfTheIndex(_ inline: [UUID: [ChatMessage]]) {
        let inline = inline.filter { sessionID, _ in index(sessionID) != nil }
        guard !inline.isEmpty else { return }
        for (sessionID, messages) in inline {
            transcript(for: sessionID).fill(messages)
            dirtyTranscripts.insert(sessionID)
            transcriptRevisions[sessionID, default: 0] &+= 1
        }
        markIndexDirty()
        save()
        for (sessionID, messages) in inline where !dirtyTranscripts.contains(sessionID) {
            ToolPresentationCache.forget(messages.flatMap(\.tools).map(\.id))
            evict(sessionID)
        }
    }

    // A session imported before imports were dated would age by its original conversation,
    // and could be offered for deletion, or taken, the first launch after an update. The
    // transcript file is the nearest record of the import. Every save replaces the whole
    // file, so its date is the last write: the import itself when the session was never
    // used, or the last turn when it was. A last write close to the last turn means the
    // session was used, and it ages from that turn like any other. Without a file, the
    // clock starts now, which can keep a session too long but never too short.
    // The write is left to the debounced save, so it runs after the selection is restored
    // and off the main thread.
    private func dateImportsMadeBeforeTheirDateWasKept(now: Date = Date()) {
        let undated = sessions.indices.filter {
            sessions[$0].importedOrigin != nil && sessions[$0].importedAt == nil
        }
        guard !undated.isEmpty else { return }
        for i in undated {
            let path = transcriptURL(sessions[i].id).path
            let attributes = try? FileManager.default.attributesOfItem(atPath: path)
            let written = min(attributes?[.creationDate] as? Date ?? now, now)
            let lastTurn = sessions[i].lastActivity
            sessions[i].importedAt = written > lastTurn.addingTimeInterval(3_600) ? written : lastTurn
        }
        scheduleIndexSave()
    }

    // Projects whose folder has since been moved or deleted; sessions there cannot run.
    // Reads the disk on every call.
    package func isMissing(_ project: Project) -> Bool {
        var isDirectory: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: project.path, isDirectory: &isDirectory)
        return !(exists && isDirectory.boolValue)
    }
}

// One conversation in memory. A session keeps the same one for as long as it is in the
// app, so whatever shows the conversation watches this and not the list of sessions.
// Only the store writes to it.
@MainActor
@Observable
package final class Transcript {
    package init() {}
    fileprivate(set) var messages: [ChatMessage] = []
    // False while the conversation is still on disk, which is not the same as empty.
    fileprivate(set) var isLoaded = false

    fileprivate func fill(_ messages: [ChatMessage]) {
        self.messages = messages
        isLoaded = true
    }

    fileprivate func empty() {
        messages = []
        isLoaded = false
    }
}
