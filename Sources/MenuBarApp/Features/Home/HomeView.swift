import SwiftUI
import StationCore

// Where the app opens, so it answers the three questions you have on landing: what
// happened, what needs me, and what do I go back to. It is a status screen rather than a
// pitch - the case for the app is only made once, on the empty state, when there is no
// status to report yet.
struct HomeView: View {
    let openStatsSettings: () -> Void

    @Environment(ProjectStore.self) private var store
    @Environment(SessionRunner.self) private var runner
    @Environment(AppSettings.self) private var appSettings
    @Environment(WorkingTreeWatch.self) private var workingTrees
    @Environment(SessionTimeWatch.self) private var sessionTimes
    @Environment(MessageBoardStore.self) private var boards
    @Environment(DialogPresenter.self) private var dialogs

    // The map builds itself up when Home opens, and then only follows the work.
    @State private var mapOpened = false

    // Recomputed once per redraw and handed down, because every section below counts over
    // the same list of sessions.
    private struct Standing {
        var sessions: [HomeLive] = []
        var resumable: [HomeLive] = []
        var addedToday = 0
        var removedToday = 0
        var sessionsToday = 0
        var sessionsChangedToday = 0
        // Held as paths rather than counted per session, since every session checked out
        // into the same worktree is looking at the one directory.
        var worktrees: Set<String> = []
        var worktreeSessions = 0
        // Every session the time breakdown could have something to draw for, and the
        // scans that back them.
        var timeline: [RibbonSession] = []
        var timeRequests: [SessionTimeWatch.Request] = []
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            if store.projects.isEmpty && store.workspaces.isEmpty {
                HomeIntroduction()
            } else {
                let standing = standing
                status(standing)
            }
        }
        .background(Theme.background)
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: Space.lg) {
            RoundedRectangle(cornerRadius: 2)
                .fill(Theme.brand)
                .frame(width: 8, height: 8)
            Text("Home")
                .font(Typography.title)
            SectionLabel(Date().formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
                            .uppercased()
                         + " · " + Date().formatted(date: .omitted, time: .shortened),
                         style: .field)

            Spacer(minLength: 12)

            if appSettings.mobileAccessEnabled {
                MobileAccessButton()
            }
        }
        .padding(.horizontal, Space.xxxl)
        .headerBand()
    }

    // MARK: - Status

    private func status(_ standing: Standing) -> some View {
        let map = HomeWorkMap(sessions: standing.sessions)
        return GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 0) {
                    StationScene(height: StationSceneArt.bannerHeight(forWidth: geometry.size.width)) {
                        introduction(map)
                            .frame(maxWidth: geometry.size.width * 0.42, alignment: .leading)
                            .padding(.horizontal, Space.xxxl)
                    }
                    VStack(alignment: .leading, spacing: Space.xxxl) {
                        // The page's padding and the card's own come off the width.
                        HomeWorkMapView(map: map,
                                        width: geometry.size.width - 48 - 40,
                                        hasChanges: { hasChanges(in: $0.session) },
                                        workTime: workTime,
                                        open: { live, destination in
                                            store.selectSession(live.id, destination: destination)
                                        },
                                        answer: answer,
                                        reveal: reveal,
                                        opening: !mapOpened,
                                        onOpened: { mapOpened = true })
                            // A session card on the map can hang below it, over the next section.
                            .zIndex(1)
                            // The opening belongs to opening Home. Whatever the map first
                            // shows has had its chance, so an orbit that only appears later,
                            // when work starts in the background, arrives already built.
                            .onAppear { mapOpened = true }
                        BoardHomeSection(onNewBoard: {
                            NewBoardDialog.show(preselecting: nil, dialogs: dialogs, boards: boards,
                                                store: store, note: nil)
                        })
                        glance(standing)
                        resume(standing)
                    }
                    .padding(Space.xxxl)
                }
            }
        }
    }

    private func introduction(_ map: HomeWorkMap) -> some View {
        let ending = map.waiting.isEmpty ? "You're all caught up." : "\(map.waiting.count) need your attention."
        return VStack(alignment: .leading, spacing: Space.md) {
            Text("Your work, in motion.").font(.serif(36, .medium))
                .fixedSize(horizontal: false, vertical: true)
            if map.active.contains(where: { $0.board != nil }) {
                BoardBannerLine(map: map, ending: ending)
            } else {
                Text("\(map.progressSummary). " + ending)
                    .font(Typography.body).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func open(_ live: HomeLive) {
        let destination = live.primaryAction(hasChanges: hasChanges(in: live.session)).destination
        store.selectSession(live.id, destination: destination)
    }

    private func reveal(_ group: HomeWorkMap.Group) {
        if let workspace = group.identity.session.workspaceID {
            store.selectWorkspace(workspace)
        } else {
            store.selectProject(group.identity.session.projectID)
        }
    }

    // Every turn the session has taken, including those of a Design conversation working
    // beside it.
    private func workTime(_ live: HomeLive) -> TimeInterval {
        let sources = live.liveID == live.id ? [live.id] : [live.id, live.liveID]
        return sources.flatMap(sessionTimes.spans(for:)).reduce(0) { $0 + $1.seconds }
    }

    // Answered from Home exactly as the session's own card would answer it.
    private func answer(_ live: HomeLive, _ answer: PermissionAnswer) {
        guard let request = live.permission else { return }
        runner.answer(request, with: answer, sessionID: live.liveID)
    }

    // What today's turns wrote, rather than everything the sessions that ran today have
    // ever written. Until the scans behind it land the day is not measured, and a card
    // saying nothing changed would be claiming an answer it does not have yet.
    private func changedNote(_ standing: Standing) -> String {
        guard standing.sessionsToday > 0 else { return "No sessions have run today" }
        guard scanned(standing) else { return "Adding up today's changes" }
        guard standing.sessionsChangedToday > 0 else { return "No files were changed" }
        return "across \(counted(standing.sessionsChangedToday, "session"))"
    }

    // Whether every session the day covers has been read off disk yet.
    private func scanned(_ standing: Standing) -> Bool {
        standing.timeRequests.allSatisfy { sessionTimes.hasScanned($0.id) }
    }

    // MARK: - Where the time went

    private func glance(_ standing: Standing) -> some View {
        GlanceSection(
            timeline: standing.timeline,
            spans: sessionTimes.spans(for:),
            scanned: scanned(standing),
            today: GlanceToday(added: standing.addedToday,
                               removed: standing.removedToday,
                               sessions: standing.sessionsToday,
                               worktrees: standing.worktrees.count,
                               worktreeSessions: standing.worktreeSessions,
                               measured: scanned(standing),
                               changedNote: changedNote(standing)),
            onOpen: { id in
                if let live = standing.sessions.first(where: { $0.id == id }) { open(live) }
            },
            openStatsSettings: openStatsSettings)
            .task(id: standing.timeRequests) {
                sessionTimes.refresh(standing.timeRequests)
            }
    }

    private func hasChanges(in session: ChatSession) -> Bool {
        let roots = store.workingDirectories(for: session)
        guard roots.allSatisfy(workingTrees.hasInspected) else {
            return session.summary.added > 0 || session.summary.removed > 0
        }
        return roots.contains(where: workingTrees.isDirty)
    }

    // "All" only reads right when there is more than one to choose from.
    static func allSessionsTitle(_ count: Int) -> String {
        count == 1 ? counted(count, "session") : "All " + counted(count, "session")
    }

    private func resume(_ standing: Standing) -> some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            HStack {
                Text("Still on your mind?").font(Typography.display)
                Spacer()
                // With nothing to list, the menu would only say no search matched.
                if !standing.sessions.isEmpty {
                    ActionButton(title: Self.allSessionsTitle(standing.sessions.count), tone: .outlined,
                                 height: ControlHeight.md, size: Typography.Size.detail, disclosure: true)
                        .appMenu {
                            [.searchable(standing.sessions.map { live in
                                MenuItem(label: live.session.title, projectTint: live.tint,
                                         badge: live.status, subtitle: live.containerName,
                                         handler: { open(live) })
                            }, prompt: "Find a session", noResults: "No sessions match your search.")]
                        }
                        .transition(.fadeIn)
                }
            }
            // The row keeps the button's height while it is hidden, so the cards below
            // do not shift when the first session starts or the last one goes.
            .frame(minHeight: ControlHeight.md)
            .motion(Motion.reveal, value: standing.sessions.isEmpty)
            if !standing.resumable.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: Space.lg)], spacing: Space.lg) {
                    ForEach(standing.resumable.prefix(6)) { live in
                        ResumeCard(live: live) { open(live) }
                    }
                }
            } else {
                Text("Recent conversations will appear here when you're ready to return to them.")
                    .font(Typography.body).foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Reading the store

    // A session whose last message falls outside the band can still hold a turn whose
    // calls reported in after it, so the net is cast a little wider than the band itself.
    private static let timelineGrace: TimeInterval = 6 * 3_600

    private var standing: Standing {
        var standing = Standing()
        let calendar = Calendar.current
        let timelineStart = DayRibbon.axis(endingAt: Date()).start
            .addingTimeInterval(-Self.timelineGrace)

        for session in store.sidebarSessions.sorted(by: { $0.lastActivity > $1.lastActivity }) {
            // A Design conversation has no row of its own, so while it is the side
            // working, the session that opened it is what Home has to describe.
            let live = LiveConversation.of(session.id, store: store, runner: runner) ?? session
            let busy = runner.state(live.id).isBusy
            let permission = runner.question(live.id)
            let finished = store.isUnread(session.id)
            let identity = identity(of: session)
            let card = describe(session, identity: identity, live: live, busy: busy,
                                permission: permission, finished: finished)

            if session.lastActivity > timelineStart || busy {
                // A session and the Design conversation working beside it are one piece
                // of work, so their turns land on one block rather than two.
                let sources = live.id == session.id ? [session.id] : [session.id, live.id]
                let projectPath = store.workingDirectory(for: session) ?? ""
                standing.timeline.append(
                    RibbonSession(id: session.id,
                                  title: session.title,
                                  subject: RibbonSubject(name: identity.name,
                                                         tint: identity.tint,
                                                         subjectID: session.containerID),
                                  sources: sources,
                                  isOpen: busy))
                standing.timeRequests.append(
                    SessionTimeWatch.Request(id: session.id, mark: session.summary,
                                             isRunning: busy && live.id == session.id,
                                             projectPath: projectPath))
                if live.id != session.id {
                    standing.timeRequests.append(
                        SessionTimeWatch.Request(id: live.id, mark: live.summary,
                                                 isRunning: busy, projectPath: projectPath))
                }

                let today = sources.flatMap(sessionTimes.changes(for:))
                    .filter { calendar.isDateInToday($0.date) }
                if !today.isEmpty {
                    standing.addedToday += today.reduce(0) { $0 + $1.added }
                    standing.removedToday += today.reduce(0) { $0 + $1.removed }
                    standing.sessionsChangedToday += 1
                }
            }

            standing.sessions.append(card)
            if card.tone == .idle, session.hasStarted || live.hasStarted {
                standing.resumable.append(card)
            }

            if calendar.isDateInToday(session.lastActivity) { standing.sessionsToday += 1 }

            let worktrees = store.checkoutProjects(for: session).compactMap(\.worktreePath)
            standing.worktrees.formUnion(worktrees)
            if !worktrees.isEmpty { standing.worktreeSessions += 1 }
        }
        return standing
    }

    // What a session is called and what colour it wears, worked out once so a row, a
    // resume card and a block on the band cannot disagree about either.
    private struct Identity {
        let name: String
        let tint: Theme.ProjectTint
        let avatar: SidebarAvatar
        let emptyWorkspace: Bool
    }

    private func identity(of session: ChatSession) -> Identity {
        let workspace = session.workspaceID.flatMap(store.workspace)
        let project = store.project(session.projectID)
        let name = workspace?.name ?? project?.name ?? "Unknown project"
        let avatar = if let workspace {
            workspace.sidebarAvatar
        } else if let project {
            project.sidebarAvatar
        } else {
            SidebarAvatar(subject: .project, id: session.projectID)
        }
        // A workspace is not one repository, so it sits outside the project wheel rather
        // than being split across the projects it holds.
        let fallbackTint = workspace == nil
            ? Theme.projectTint(for: name)
            : Theme.workspaceTint
        return Identity(
            name: name,
            tint: avatar.identityTint(iconSet: appSettings.sidebarIconSet,
                                      style: appSettings.diceBearAvatarStyle,
                                      name: name,
                                      monogramTint: fallbackTint),
            avatar: avatar,
            emptyWorkspace: workspace?.projectIDs.isEmpty == true)
    }

    private func describe(_ session: ChatSession, identity: Identity, live: ChatSession,
                          busy: Bool, permission: PermissionRequest?,
                          finished: Bool) -> HomeLive {
        let waiting = runner.state(live.id) == .waiting
        let checkouts = store.checkoutProjects(for: session)
        let board = boards.standing(of: session.id)
        let queued = board?.isWaiting == true
        return HomeLive(
            session: session,
            liveID: live.id,
            containerName: identity.name,
            tint: identity.tint,
            avatar: identity.avatar,
            emptyWorkspace: identity.emptyWorkspace,
            tone: SessionTone(busy: busy, needsInput: permission != nil, finished: finished,
                              waiting: waiting, waitIsStale: runner.waitIsStale(live.id), queued: queued),
            // A session in a queue has no turn running, so its place is what it is doing.
            activity: queued && !busy ? board?.line ?? "" : SessionActivity.line(
                permission: permission,
                runningTool: busy ? runner.runningTool(live.id) : nil,
                root: store.workingDirectory(for: session) ?? "",
                lastTool: live.summary.lastTool,
                finished: finished,
                busy: busy,
                failed: runner.state(live.id).isFailed,
                replied: live.summary.hasReply,
                backgroundTasks: runner.backgroundTasks(live.id)),
            location: location(session, checkouts: checkouts),
            destination: live.id == session.id ? .conversation : .design,
            permission: permission,
            finished: finished,
            board: board)
    }

    private func location(_ session: ChatSession, checkouts: [SessionProject]) -> String {
        if checkouts.count > 1 { return "\(checkouts.count) projects" }
        if session.worktreePath != nil { return session.worktreeBranch ?? "worktree" }
        return "project folder"
    }
}

private struct ResumeCard: View {
    let live: HomeLive
    let onOpen: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: onOpen) {
            VStack(alignment: .leading, spacing: Space.sm) {
                HStack(spacing: Space.sm) {
                    ProjectDot(tint: live.tint, size: 6)
                    Text(live.containerName.uppercased())
                        .font(Font.mono(Typography.Size.micro))
                        .kerning(0.5)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(RelativeTime.short(live.session.lastActivity))
                        .font(Font.mono(Typography.Size.micro))
                        .foregroundStyle(.tertiary)
                }
                Text(live.session.title)
                    .font(Typography.body.weight(.semibold))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: Space.sm) {
                    DiffPair(added: live.session.summary.added,
                             removed: live.session.summary.removed, size: Typography.Size.caption, spacing: Space.xs)
                    Spacer(minLength: 4)
                    Text(live.location)
                        .font(Font.mono(Typography.Size.micro))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, Space.lg)
            .padding(.vertical, Space.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Radius.floating)
                .fill(hovering ? Theme.field : Theme.sunken))
            .contentShape(RoundedRectangle(cornerRadius: Radius.floating))
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens this session")
        .hoverLift(hovering)
        .onPointerHover { hovering = $0 }
    }
}

// MARK: - Empty state

// The case for the app, made once. It only appears while there is no work to report, so
// it never competes with the status screen it is standing in for.
private struct HomeIntroduction: View {
    private let highlights = [
        Highlight(icon: "arrow.triangle.branch",
                  title: "Work in parallel",
                  detail: "Give each session an isolated Git worktree, or let it work directly in the project folder."),
        Highlight(icon: "doc.text.magnifyingglass",
                  title: "See everything that changed",
                  detail: "Follow the conversation, tool activity, files, diffs, token use and terminal without losing context."),
        Highlight(icon: "person.2.fill",
                  title: "Use the right agent",
                  detail: "Start each session with Claude Code, Codex, Copilot, Kiro or OpenCode and choose its model, reasoning and access settings."),
        Highlight(icon: "wrench.and.screwdriver.fill",
                  title: "Stay in flow",
                  detail: "Answer permissions, manage Git, inspect Docker, send API requests and use MCP tools inside Code Station.")
    ]

    private struct Highlight: Identifiable {
        let icon: String
        let title: String
        let detail: String

        var id: String { title }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xxxl) {
                HStack(alignment: .top, spacing: Space.xxl) {
                    AppMark()
                        .frame(width: 84, height: 84)
                    VStack(alignment: .leading, spacing: Space.lg) {
                        Text("Run the work. See the whole change.")
                            .font(.serif(30))
                            .fixedSize(horizontal: false, vertical: true)
                        Text("Add a project from the rail on the left and Code Station starts reporting on it here: what is running, what is waiting on you, and what you left half done.")
                            .font(Typography.body)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: 650, alignment: .leading)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                LazyVGrid(columns: [GridItem(.flexible(minimum: 250), spacing: Space.lg),
                                    GridItem(.flexible(minimum: 250), spacing: Space.lg)],
                          alignment: .leading, spacing: Space.lg) {
                    ForEach(highlights) { highlight in
                        VStack(alignment: .leading, spacing: Space.lg) {
                            Image(systemName: highlight.icon)
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(Theme.accent)
                                .frame(width: 34, height: 34)
                                .background(Circle().fill(Theme.accent.opacity(0.09)))
                            VStack(alignment: .leading, spacing: Space.xs) {
                                Text(highlight.title).font(Typography.title)
                                Text(highlight.detail)
                                    .font(Typography.body)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .padding(Space.xl)
                        .frame(maxWidth: .infinity, minHeight: 142, alignment: .topLeading)
                        .cardSurface(cornerRadius: Radius.floating)
                    }
                }
            }
            .padding(Space.xxxl)
            .frame(maxWidth: 920, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
        }
    }
}
