import AppKit
import SwiftUI
import StationCore

struct WorkspaceDetailView: View {
    let workspaceID: UUID
    var showSidebar: (() -> Void)?

    @Environment(ProjectStore.self) private var store
    @Environment(SessionRunner.self) private var runner
    @Environment(ShortcutStore.self) private var shortcuts
    @Environment(DialogPresenter.self) private var dialogs
    @Environment(TerminalStore.self) private var terminals
    @Environment(WorkingTreeWatch.self) private var workingTrees
    @Environment(AppSettings.self) private var settings
    // Only the final hour is read from here, so the page still draws without one.
    @Environment(CleanupCoordinator.self) private var cleanup: CleanupCoordinator?
    @Environment(MessageBoardStore.self) private var messageBoards: MessageBoardStore?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var creatingSession: ProjectWorkspace?
    @State private var shortcutEditor: ShortcutEditorRequest?
    @State private var terminalFocused = false
    // How each repository's checkout relates to the default branch and its remote, so
    // the rows can say which projects are on main and up to date. Filled in two passes:
    // the local refs first, then the same read again after a fetch.
    @State private var freshness: [UUID: GitFreshness.Report] = [:]
    // The repositories a requested fix - a branch switch, a pull - is still moving.
    // Their chips show the work instead of a verdict that is about to change.
    @State private var updating: Set<UUID> = []
    @State private var note = TransientNote()
    // Moved on twice a minute while the workspace removes itself, which is as fine as
    // its countdown speaks.
    @State private var tick = Date()
    // Set while the header tile wears its ring, so the ring can close when the workspace
    // is kept for good rather than vanish with the rule.
    @State private var ringed = false
    // Off until the page has been drawn once with the rule on, so the ring's arc draws
    // itself out rather than appearing whole.
    @State private var ringDrawn = false
    // The days the rule had when it was last turned off here, so turning it back on
    // picks up where the person left it.
    @State private var lastRemovalDays: Int?
    // Set when a change of days made here put the workspace past its wait.
    @State private var shortenedPastWait = false
    @State private var showsLifetime = false
    @State private var lifetimeZone = ClickAwayZone()
    @State private var lifetimeAnchor = CGRect.zero
    @State private var renameRequests = 0
    @State private var keptRipples = 0
    @FocusState private var lifeSwitchFocused: Bool
    private var terminalScope: TerminalScope { .workspace(workspaceID) }
    private var shortcutScope: ShortcutScope { .workspace(workspaceID) }

    // The folder a shell opens in: the lead project, or a workspace's own folder while it
    // has no project at all.
    private func terminalDirectory(_ workspace: ProjectWorkspace) -> String? {
        if let lead = store.lead(of: workspace) { return lead.path }
        return ownFolder(workspace)?.path
    }

    var body: some View {
        if let workspace = store.workspace(workspaceID) {
            GeometryReader { proxy in
                overview(workspace, SessionOverviewMetrics(size: proxy.size))
            }
            .environment(\.showExternalNote, ExternalNote { text, _ in showNote(text) })
            .task(id: workspace.projectIDs) { await checkFreshness(workspace) }
            .task(id: workspace.projectIDs) { await watchWorkingTrees(workspace) }
            .onChange(of: workspace.removeWhenEmptyAfterDays != nil, initial: true) { _, temporary in
                // With no motion there is no closing to wait for.
                if temporary { ringed = true } else if reduceMotion { ringed = false }
                if !temporary { ringDrawn = false }
            }
            .task(id: workspace.removeWhenEmptyAfterDays != nil) {
                guard workspace.removeWhenEmptyAfterDays != nil else { return }
                ringDrawn = true
                while !Task.isCancelled {
                    tick = Date()
                    try? await Task.sleep(for: .seconds(30))
                }
            }
            // Long enough for the ring to close and its rings to spread before it goes.
            .task(id: justKept(workspace)) {
                guard ringed, workspace.removeWhenEmptyAfterDays == nil else { return }
                if justKept(workspace) {
                    try? await Task.sleep(for: .seconds(Motion.ringDuration + Motion.ringGap + Motion.controlDuration))
                }
                ringed = false
            }
            .sheet(item: $shortcutEditor) { request in
                ShortcutEditorView(request: request, subject: .init(name: workspace.name, kind: .workspace,
                                                                     empty: workspace.projectIDs.isEmpty)) { shortcut in
                    guard shortcuts.saveShortcut(shortcut) else { return false }
                    note.show("Shortcut saved", icon: "checkmark")
                    return true
                }
                .appOverlays()
            }
            .sheet(item: $creatingSession) { workspace in
                NewWorkspaceSessionView(workspace: workspace) { choice in
                    startSession(choice, in: workspace)
                }
                .appOverlays()
            }
        } else {
            PaneMessage(icon: "square.stack.3d.up.slash",
                        title: "This workspace is gone",
                        detail: "Choose another workspace or project from the sidebar.")
        }
    }

    private func overview(_ workspace: ProjectWorkspace, _ metrics: SessionOverviewMetrics) -> some View {
        VStack(spacing: 0) {
            header(workspace, metrics)
            RetainedPane(hidden: terminals.isMaximized(terminalScope)
                         && terminalDirectory(workspace) != nil) {
                content(workspace, metrics)
                    .transition(.headerPage(reduceMotion: reduceMotion))
                if let openRun = shortcuts.output(for: shortcutScope) {
                    ShortcutOutputDrawer(run: openRun) {
                        shortcuts.showOutput(nil, for: shortcutScope)
                    }
                    .background {
                        if !showsLifetime && !terminalFocused {
                            Button("") { shortcuts.showOutput(nil, for: shortcutScope) }
                                .buttonStyle(.plain)
                                .keyboardShortcut(.cancelAction)
                                .accessibilityHidden(true)
                        }
                    }
                    .transition(.drawer(from: .bottom, reduceMotion: reduceMotion))
                }
            }
            if terminals.isOpen(terminalScope), let directory = terminalDirectory(workspace) {
                TerminalDrawer(scope: terminalScope,
                               directory: directory,
                               focusTerminal: $terminalFocused)
                    .transition(.drawer(from: .bottom, reduceMotion: reduceMotion))
            }
        }
        .background(Theme.background)
        .background(TerminalShortcut(scope: terminalScope,
                                     directory: terminalDirectory(workspace) ?? "",
                                     focusTerminal: $terminalFocused)
                        .disabled(hasMissingProjects(workspace)
                                  || terminalDirectory(workspace) == nil))
        .headerNote(note, top: metrics.header + Space.md, trailing: Space.xxxl)
        .coordinateSpace(name: workspaceID)
        .overlay(alignment: .topLeading) {
            if showsLifetime {
                let width = min(SessionOverviewMetrics.panelWidth, metrics.size.width - Space.xl)
                lifetime(workspace)
                    .frame(width: width)
                    .fixedSize(horizontal: false, vertical: true)
                    .focusBoundary()
                    .clickAway(lifetimeZone) { showsLifetime = false }
                    .offset(SessionView.place(CGSize(width: width, height: 0),
                                              under: lifetimeAnchor, in: metrics.size, trailing: false))
                    .transition(.popover(reduceMotion: reduceMotion))
                    .onAppear { lifeSwitchFocused = true }
            }
        }
        .motion(showsLifetime ? Motion.reveal : Motion.leave, value: showsLifetime)
        .motion(Motion.control, value: shortcuts.output(for: shortcutScope))
    }

    // MARK: - Header

    private func header(_ workspace: ProjectWorkspace, _ metrics: SessionOverviewMetrics) -> some View {
        let line = lifeLine(workspace)
        let temporary = workspace.removeWhenEmptyAfterDays != nil
        let justKept = justKept(workspace)
        let missing = hasMissingProjects(workspace)
        return OverviewHeader(metrics: metrics, showSidebar: showSidebar,
                              start: { creatingSession = workspace }, canStart: !missing,
                              menuLabel: "Workspace actions", menu: { workspaceMenu(workspace) }) {
            Button { store.changeSidebarAvatar(forWorkspace: workspace.id) } label: {
                SidebarIdentityTile(
                    avatar: workspace.sidebarAvatar,
                    name: workspace.name,
                    tint: Theme.workspaceTint,
                    stacked: true,
                    ghostBack: workspace.projectIDs.isEmpty,
                    side: metrics.stacked ? ControlHeight.xl : SessionOverviewMetrics.tile,
                    stackShift: temporary || justKept ? ProjectTileBack.ringedShift : ProjectTileBack.shift)
                    .contentShape(RoundedRectangle(cornerRadius: Radius.control))
                    // The same ring the sidebar row wears: a dashed edge while sessions
                    // keep the workspace, the time left once it sits empty, and a green
                    // close when it is kept for good.
                    .background {
                        if temporary || justKept {
                            TileRing(share: justKept ? 1
                                         : line?.timeLeft == nil ? nil
                                         : ringDrawn || reduceMotion ? line?.share : 0,
                                     colour: justKept ? Theme.dotOnText
                                         : line?.isFinalHour == true ? Theme.attention : Theme.workspaceTint.ink,
                                     ghost: !justKept,
                                     landing: justKept ? 1 : nil)
                                .transition(.fold)
                        }
                    }
                    .motion(Motion.leave, value: temporary || justKept)
            }
            .buttonStyle(.plain)
            .hoverLift(amount: Motion.smallLift)
            .accessibilityLabel("Change \(workspace.name) icon")
            .appTooltip("Change icon")

            VStack(alignment: .leading, spacing: Space.xs) {
                HStack(spacing: Space.sm) {
                    RenameableTitle(name: workspace.name, font: metrics.narrow ? Typography.title : Typography.display,
                                    editRequest: renameRequests) { rename(workspace, to: $0) }
                    ViewThatFits(in: .horizontal) {
                        if !metrics.narrow {
                            lifePill(workspace, line: line, compact: false)
                            lifePill(workspace, line: line, compact: true)
                        }
                        lifePill(workspace, line: line, compact: true, iconOnly: true)
                    }
                    .layoutPriority(1)
                    .clickAwayMember(lifetimeZone)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(workspaceID)) } action: {
                        lifetimeAnchor = $0
                    }
                }
                HStack(spacing: Space.md) {
                    if !metrics.stacked {
                        Text("Workspace")
                        StatusRule()
                    }
                    Text(workspace.memberTally(in: store))
                        .contentTransition(.numericText())
                        .motion(Motion.pop, value: workspace.projectIDs.count)
                    if !metrics.narrow {
                        freshnessVerdict(workspace)
                        uncommittedVerdict(workspace)
                    }
                }
                .font(Typography.detail)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } tools: {
            let shellBlocked = missing || (workspace.leadProjectID == nil && !workspace.projectIDs.isEmpty)
            TerminalToggle(isOpen: terminals.isOpen(terminalScope),
                           directory: terminalDirectory(workspace) ?? "", compact: metrics.stacked) {
                toggleTerminal(workspace)
            }
            .disabled(shellBlocked)
            .opacity(shellBlocked ? 0.4 : 1)
        }
    }

    private func workspaceMenu(_ workspace: ProjectWorkspace) -> [MenuEntry] {
        var items: [MenuEntry] = [
            .item("Rename workspace", icon: "pencil") { renameRequests += 1 },
            .item("Change icon", icon: "square.grid.2x2") { store.changeSidebarAvatar(forWorkspace: workspace.id) },
            .item("Workspace lifetime", icon: "hourglass") { showsLifetime = true }
        ]
        if let messageBoards {
            items.append(.item("Message boards", icon: BoardMetrics.glyph) {
                BoardSettings.show(for: workspaceID, note: note, store: store, boards: messageBoards, dialogs: dialogs)
            })
        }
        if let lead = store.lead(of: workspace) {
            items.append(.item("Reveal lead in Finder", icon: "folder") { reveal(lead) })
        } else if let home = workspace.homeProjectID.flatMap(store.project) {
            items.append(.item("Reveal in Finder", icon: "folder", subtitle: home.collapsedPath) { reveal(home) })
        }
        items.append(.separator)
        items.append(.item("Delete workspace…", kind: .destructive, icon: "trash") {
            WorkspaceRemoval.confirm(workspace, in: store, runner: runner, dialogs: dialogs)
        })
        return items
    }

    private func lifePill(_ workspace: ProjectWorkspace,
                          line: EmptyWorkspaceSweep.LifeLine?, compact: Bool, iconOnly: Bool = false) -> some View {
        let days = workspace.removeWhenEmptyAfterDays
        let finalHour = line?.isFinalHour == true
        let ink = finalHour ? Theme.attentionText : days == nil ? Color.secondary : Theme.workspaceTint.ink
        let text = compact ? WorkspaceLifetime.shortHeadline(days: days, line: line)
                           : WorkspaceLifetime.headline(days: days, line: line)
        return Button {
            showsLifetime.toggle()
        } label: {
            OverviewPolicyLabel(icon: days == nil ? "checkmark.seal" : "hourglass",
                                text: text, iconOnly: iconOnly, ink: ink,
                                fill: finalHour ? Theme.attention.opacity(0.16)
                                    : days == nil ? Theme.field : Theme.workspaceTint.fill)
                .environment(\.menuIsOpen, showsLifetime)
        }
        .buttonStyle(.plain)
        .hoverLift()
        .fixedSize()
        .controlFocusRing()
        .accessibilityLabel("Workspace lifetime")
        .accessibilityValue(line?.text ?? WorkspaceLifetime.headline(days: days, line: line))
        .accessibilityHint("Shows the lifetime setting.")
        .appTooltip(iconOnly ? text : "Change how long this workspace lives")
    }

    // The folder made for a workspace with no member. It exists only once a session has
    // needed it, so until then there is no path to show.
    private func ownFolder(_ workspace: ProjectWorkspace) -> Project? {
        guard workspace.projectIDs.isEmpty else { return nil }
        return workspace.homeProjectID.flatMap(store.project)
    }

    // One word for the whole workspace: what the chips on the rows below add up to.
    @ViewBuilder private func freshnessVerdict(_ workspace: ProjectWorkspace) -> some View {
        let repositories = workspace.projectIDs.compactMap(store.project).filter(\.isGitRepository)
        let reports = repositories.compactMap { freshness[$0.id] }
        if !updating.isEmpty {
            StatusRule()
            Text("Updating…")
        } else if reports.count == repositories.count, !reports.isEmpty {
            let stale = reports.count(where: \.isStale)
            StatusRule()
            HStack(spacing: Space.xs) {
                Image(systemName: stale == 0 ? "checkmark.circle" : "exclamationmark.triangle")
                Text(stale == 0 ? "All up to date" : "\(stale) of \(reports.count) not up to date")
            }
            .foregroundStyle(stale == 0 ? Theme.addition : Theme.attentionText)
            .appTooltip(stale == 0
                        ? "Every repository is on its default branch at the latest revision."
                        : "Open the rows below to switch branch or pull.")
        }
    }

    // Dirtiness is a separate question from freshness, so it gets a reading of its own:
    // a workspace can be on the latest revision everywhere and still hold work no
    // worktree session would carry. Nothing shows when every folder is clean, which is
    // the usual case and not worth a word.
    @ViewBuilder private func uncommittedVerdict(_ workspace: ProjectWorkspace) -> some View {
        let dirty = workspace.projectIDs.compactMap(store.project)
            .filter(\.isGitRepository)
            .count { workingTrees.isDirty($0.path) }
        if dirty > 0 {
            StatusDot()
            Text("\(dirty) with uncommitted work")
                .foregroundStyle(Theme.attentionText)
                .appTooltip("The rows below say which. A worktree session starts from the last commit, so this work stays in the project folder.")
        }
    }

    // MARK: - Body

    private func content(_ workspace: ProjectWorkspace, _ metrics: SessionOverviewMetrics) -> some View {
        let missing = hasMissingProjects(workspace)
        return OverviewLayout(metrics: metrics) {
            if missing { missingFolders(workspace) }
            OverviewSessionTable(sessions: store.userSessions.filter { $0.workspaceID == workspace.id },
                                 metrics: metrics, emptyDetail: "Start a session to work in \(workspace.name).") {
                ActionButton(title: "New session", tone: .green, icon: "plus") { creatingSession = workspace }
                    .disabled(missing)
            }
            .arrivesInTurn(0)
        } related: {
            projects(workspace, metrics)
        } shortcuts: {
            shortcutsCard(workspace, metrics)
        } summary: {
            VStack(spacing: metrics.group) {
                CleanupSummary(tint: Theme.workspaceTint, snoozedUntil: workspace.snoozedUntil,
                               metrics: metrics, note: note) {
                    store.snoozeCleanup(forWorkspace: workspace.id)
                }
                if let messageBoards {
                    BoardSummary(placeID: workspaceID, boards: messageBoards, metrics: metrics, note: note)
                }
            }
        }
    }

    // A shared shortcut shows once and runs where sessions here start: the lead, or the
    // workspace's own folder when nothing leads. A project's own shortcut runs in that
    // project, so with more than one project its row names which. The own folder is only
    // read here, never made, since drawing the page should not create a folder on disk.
    private func shortcutsCard(_ workspace: ProjectWorkspace, _ metrics: SessionOverviewMetrics) -> some View {
        let lead = store.lead(of: workspace)
        let home = lead ?? workspace.homeProjectID.flatMap(store.project)
        let members = [home?.id].compactMap { $0 } + workspace.projectIDs.filter { $0 != home?.id }
        let names = workspace.projectIDs.count > 1
        let entries = shortcuts.shortcuts(for: members, workspace: workspace.id).compactMap { placement -> ShortcutsCard.Entry? in
            guard let project = store.project(placement.projectID) else { return nil }
            let shortcut = placement.shortcut
            let owned = names && shortcut.projectID != nil
            return ShortcutsCard.Entry(
                shortcut: shortcut,
                run: ShortcutRun(shortcut.id, in: shortcut.directory(projectPath: project.path)),
                tint: owned ? Theme.projectTint(for: project.name) : nil,
                place: owned ? project.name : nil)
        }
        return ShortcutsCard(
            entries: entries,
            scope: shortcutScope,
            ownerName: workspace.name,
            overview: metrics,
            onNew: {
                shortcutEditor = ShortcutEditorRequest(projectID: lead?.id, projectName: lead?.name)
            },
            onEdit: { shortcut in
                shortcutEditor = ShortcutEditorRequest(
                    shortcut: shortcut,
                    projectName: shortcut.projectID.flatMap(store.project)?.name)
            })
            .disabled(hasMissingProjects(workspace))
    }

    private func projects(_ workspace: ProjectWorkspace, _ metrics: SessionOverviewMetrics) -> some View {
        let members = workspace.projectIDs.compactMap(store.project)
        return VStack(spacing: metrics.titleGap) {
            SheetTitle(name: "Projects", count: members.count) {
                InlineMenuLink(title: "Add project or folder", icon: "plus")
                    .appMenu(showsFocusRing: true) { addMenu(workspace) }
                    .accessibilityLabel("Add project or folder")
            }
            .frame(height: ControlHeight.md)

            VStack(spacing: 0) {
                if members.isEmpty {
                    PaneMessage(icon: "folder", title: "No projects yet",
                                detail: "Sessions work in the workspace’s own folder with your MCP servers and skills.")
                        .frame(minHeight: metrics.emptyListHeight)
                } else {
                    if workspace.leadProjectID == nil {
                        Text("No project leads. Sessions work in the workspace’s own folder, with these attached for context.")
                            .font(Typography.detail)
                            .foregroundStyle(.secondary)
                            .padding(Space.lg)
                            .transition(.fadeIn)
                    }
                    ForEach(Array(members.enumerated()), id: \.element.id) { index, project in
                        memberRow(project, workspace: workspace, metrics: metrics)
                            .frame(height: metrics.projectRowHeight)
                            .overlay(alignment: .top) {
                                if index > 0 || workspace.leadProjectID == nil { Hairline() }
                            }
                            .transition(.listRow(index: index, from: nil, reduceMotion: reduceMotion))
                    }
                }
            }
            .motion(Motion.flightAcross(), value: workspace.projectIDs)
            .motion(Motion.flightAcross(), value: workspace.leadProjectID)
            .cardSurface()
        }
    }

    private func memberRow(_ project: Project, workspace: ProjectWorkspace, metrics: SessionOverviewMetrics) -> some View {
        let lead = workspace.leadProjectID == project.id
        let branch = freshness[project.id]?.currentBranch ?? GitHead.branch(at: project.path)
        let missing = store.isMissing(project)
        return HStack(spacing: metrics.gap) {
            Button { open(project) } label: {
                HStack(spacing: metrics.gap) {
                    ProjectTileView(name: project.name, tint: Theme.projectTint(for: project.name),
                                    side: metrics.tight ? ControlHeight.md : ControlHeight.xl)
                    VStack(alignment: .leading, spacing: Space.xxs) {
                        HStack(spacing: Space.sm) {
                            Text(project.name).font(Typography.body.weight(.semibold)).lineLimit(1)
                            if lead {
                                MonoChip(text: "Lead", tint: Theme.accent, mono: false)
                                    .transition(.fadeIn)
                            }
                        }
                        HStack(spacing: Space.xs) {
                            Image(systemName: branch == nil ? "folder" : "arrow.triangle.branch")
                            Text(branch ?? "Folder").lineLimit(1).truncationMode(.middle)
                            uncommittedChip(project, workspace: workspace)
                        }
                        .font(metrics.commandFont)
                        .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .controlFocusRing()
            .appTooltip("Open \(project.name)\(branch.map { " · " + $0 } ?? "")")

            if missing {
                MonoChip(text: "Missing", tint: Theme.deletion, mono: false)
            } else {
                freshnessChip(project, compact: metrics.tight || (!metrics.stacked && metrics.projectsWidth < FormMetrics.dialogWidth))
                checkoutControl(project, workspace: workspace, height: ControlHeight.md)
                    .fixedSize()
                    .accessibilityLabel("Checkout for \(project.name)")
                    .accessibilityValue(workspace.worktreeProjectIDs.contains(project.id) ? "Worktree" : "Project folder")
                    .accessibilityHint("Applies to new sessions only.")
            }
            GlyphButton(icon: "ellipsis", side: ControlHeight.sm)
                .appMenu(showsFocusRing: true) { projectMenu(project, workspace: workspace, isLead: lead) }
                .appTooltip("More project actions")
                .accessibilityLabel("\(project.name) actions")
        }
        .padding(.horizontal, metrics.rowInset)
        .hoverFill(cornerRadius: Radius.control)
        .appContextMenu { projectMenu(project, workspace: workspace, isLead: lead) }
        .washes(on: lead, colour: Theme.accent, strength: 0.15, outset: 0)
    }

    private func open(_ project: Project) {
        store.selectProject(project.id, revealingInSidebar: true)
    }

    // Answers "is this project on main and up to date?" at a glance, next to the name.
    // Nothing shows until the first report lands, so a repository never wears a verdict
    // that is really just "still reading". The tooltip carries the full sentence.
    // A chip that has something to complain about opens a menu offering the fix.
    @ViewBuilder private func freshnessChip(_ project: Project, compact: Bool) -> some View {
        if updating.contains(project.id) {
            LoopSpinner(size: Typography.Size.micro)
                .accessibilityLabel("Updating")
                .transition(.fadeIn)
        } else if let report = freshness[project.id] {
            let stale = report.isStale
            let unpushed = !stale && report.unpushed > 0
            let label = report.summary
            let reading = HStack(spacing: Space.xs) {
                Image(systemName: stale ? "exclamationmark.triangle"
                      : unpushed ? "arrow.up.circle" : "checkmark.circle")
                if !compact { Text(label).lineLimit(1).truncationMode(.middle) }
            }
            .font(Typography.detail)
            .foregroundStyle(stale ? Theme.attentionText : unpushed ? Theme.secondaryText : Theme.addition)
            .accessibilityLabel(label)
            let pushes = report.canPushDefaultBranch
            Group {
                if stale || pushes {
                    reading.hoverLift().appMenu(showsFocusRing: true) { freshenMenu(project, report: report) }
                } else {
                    reading.fixedSize()
                }
            }
            .appTooltip(stale ? report.explanation + " Click to bring the checkout up to date."
                        : pushes ? report.explanation + " Click to push."
                        : report.explanation)
            .transition(.fadeIn)
        }
    }

    // The other half of "what state is this checkout in": the chip beside it is about the
    // branch, this one is about the folder. It belongs next to the name because a worktree
    // session starts from the last commit, so work waiting here is work that session will
    // not see, and that is worth knowing before one is started rather than while it is.
    @ViewBuilder private func uncommittedChip(_ project: Project,
                                              workspace: ProjectWorkspace) -> some View {
        let count = workingTrees.uncommittedFileCount(at: project.path)
        Group {
            if count > 0 {
                MonoChip(text: "\(count) UNCOMMITTED",
                         size: Typography.Size.micro, tint: Theme.attention)
                    .appTooltip(workspace.worktreeProjectIDs.contains(project.id)
                                ? "\(counted(count, "file")) changed in the project folder. A worktree session starts from the last commit, so this work stays behind."
                                : "\(counted(count, "file")) changed in the project folder. Sessions here run in it, so they start with this work in place.")
            }
        }
    }

    private func freshenMenu(_ project: Project, report: GitFreshness.Report) -> [MenuEntry] {
        guard let branch = report.defaultBranch else { return [] }
        if !report.onDefaultBranch {
            return [.item(report.remoteRef == nil
                              ? "Switch to \(branch)"
                              : "Switch to \(branch) and pull",
                          subtitle: "Uncommitted changes stay in place; git stops if they conflict.") {
                freshen(project, report: report)
            }]
        }
        var entries: [MenuEntry] = []
        if report.behind > 0 {
            entries.append(.item("Pull \(counted(report.behind, "commit"))",
                                 subtitle: "Fast-forward pull from \(report.remoteRef ?? "origin").") {
                freshen(project, report: report)
            })
        }
        if report.canPushDefaultBranch {
            entries.append(.item("Push \(counted(report.unpushed, "commit"))",
                                 subtitle: "Review the commits, then send them to origin.") {
                reviewPush(project, branch: branch)
            })
            if let target = report.remoteRef {
                entries.append(.item("Move to a branch and open a PR",
                                     subtitle: "Push them on a new branch and put \(branch) back to \(target).") {
                    moveToBranch(project, branch: branch, target: target, commits: report.unpushed)
                })
            }
        }
        return entries
    }

    // The same review the Changes view shows before a push, so nothing leaves this
    // computer on one click. The chip re-reads the repository when the dialog reports back.
    private func reviewPush(_ project: Project, branch: String) {
        Task {
            let upstream = await GitActions.upstream(at: project.path)
            let review = PushReviewModel(root: project.path, hasUpstream: upstream != nil)
            dialogs.show(Dialog(title: "Review your push", content: AnyView(
                PushReviewView(model: review, repository: project.name, branch: branch, upstream: upstream) {
                    let fresh = await GitFreshness.check(at: project.path, fetch: false, base: project.baseBranch)
                    withAnimation(reduceMotion ? nil : Motion.reveal) {
                        if let fresh { freshness[project.id] = fresh }
                    }
                }), actions: [], onCancel: { review.invalidate() },
                width: 560, isModal: true, framesItself: true, fitsWindow: true, hugsContent: true,
                maximumHeight: 480, canDismiss: { !review.isWorking }))
        }
    }

    // For commits that landed on the default branch but should go through review. Only
    // GitHub's page for a new pull request is known, so on any other host the branch is
    // pushed and the person is told where it went.
    private func moveToBranch(_ project: Project, branch: String, target: String, commits: Int) {
        let form = MoveToBranchDialog(root: project.path, branch: branch, target: target,
                                      commits: commits) { name, checkedOut in
            Task {
                let origin = await GitBlame.originURL(in: URL(fileURLWithPath: project.path))
                let page = origin.flatMap { GitBlame.newPullRequestPage(origin: $0, base: branch, branch: name) }
                let fresh = await GitFreshness.check(at: project.path, fetch: false, base: project.baseBranch)
                withAnimation(reduceMotion ? nil : Motion.reveal) {
                    if let fresh { freshness[project.id] = fresh }
                }
                let stayed = checkedOut
                    ? " \(project.name) is now on \(name), since its uncommitted changes could not go back to \(branch)."
                    : ""
                if let page {
                    NSWorkspace.shared.open(page)
                    if checkedOut {
                        dialogs.show(.notice("Pushed \(name)", message: "The pull request page is open in your browser." + stayed))
                    } else {
                        note.show("Pushed \(name) and opened its pull request page.", icon: "arrow.up.right.square")
                    }
                } else {
                    dialogs.show(.notice("Pushed \(name)",
                                         message: "Open the pull request on your Git host." + stayed))
                }
            }
        }
        dialogs.show(Dialog(title: "Move to a branch", content: AnyView(form), actions: [], width: 460, isModal: true))
    }

    // Fixes what the chip complains about: the checkout ends up on the default branch at
    // its latest revision. The pull runs even when the old report counted no commits,
    // because the local default branch can trail its remote even when the branch just
    // left did not. Whatever git refuses is shown in its own words, and the chip re-reads
    // the repository either way.
    private func freshen(_ project: Project, report: GitFreshness.Report) {
        guard updating.insert(project.id).inserted else { return }
        Task {
            var error: String?
            if let branch = report.defaultBranch {
                error = report.remoteRef == nil
                    ? await GitActions.switchBranch(branch, at: project.path)
                    : await GitActions.updateCheckout(to: branch, on: report.remote, at: project.path)
            }
            let fresh = await GitFreshness.check(at: project.path, fetch: false, base: project.baseBranch)
            withAnimation(reduceMotion ? nil : Motion.reveal) {
                if let fresh { freshness[project.id] = fresh }
                updating.remove(project.id)
            }
            if let error {
                dialogs.show(.notice("Could not update \(project.name)", message: error))
            }
        }
    }

    private func checkFreshness(_ workspace: ProjectWorkspace) async {
        let repositories = workspace.projectIDs.compactMap(store.project)
            .filter(\.isGitRepository)
            .map { (id: $0.id, path: $0.path, base: $0.baseBranch) }
        for fetch in [false, true] {
            // These land on their own after the page opens, so they arrive without motion.
            await GitFreshness.checkAll(repositories, fetch: fetch) { id, report in
                freshness[id] = report
            }
        }
    }

    // Freshness is read once when the page opens, but dirtiness changes under the page:
    // a commit in a terminal, a session writing files. So the folders are re-read for as
    // long as the page is up, at the same slow rate the sidebar uses.
    private func watchWorkingTrees(_ workspace: ProjectWorkspace) async {
        let folders = Set(workspace.projectIDs.compactMap(store.project)
            .filter(\.isGitRepository)
            .map(\.path))
        while !Task.isCancelled {
            workingTrees.refresh(folders)
            try? await Task.sleep(for: WorkingTreeWatch.interval)
        }
    }

    // One control rather than two competing buttons: the current mode is the label, and
    // the other is a menu away. A plain folder has no choice to offer, so it says so.
    @ViewBuilder private func checkoutControl(_ project: Project, workspace: ProjectWorkspace,
                                              height: CGFloat) -> some View {
        if project.isGitRepository {
            let worktree = workspace.worktreeProjectIDs.contains(project.id)
            ActionButton(title: worktree ? "Worktree" : "Project folder",
                         tone: .sunken, height: height, size: Typography.Size.detail, disclosure: true)
                .appMenu(showsFocusRing: true) {
                    [.item("Worktree", checked: worktree,
                           subtitle: "A checkout of its own for each session.") {
                        store.setUsesWorktree(true, for: project.id, inWorkspace: workspace.id)
                        note.show("New sessions will use a worktree for \(project.name).", icon: "checkmark")
                    },
                     .item("Project folder", checked: !worktree,
                           subtitle: "Work directly in the folder as it is checked out.") {
                        store.setUsesWorktree(false, for: project.id, inWorkspace: workspace.id)
                        note.show("New sessions will use the project folder for \(project.name).", icon: "checkmark")
                    },
                     .separator, .note("Applies to new sessions only.")]
                }
                .motion(Motion.control, value: worktree)
        } else {
            Text("Project folder")
                .font(Typography.label)
                .foregroundStyle(.tertiary)
                .frame(height: height)
                .appTooltip("Not a git repository, so there are no worktrees to make.")
        }
    }

    private func addMenu(_ workspace: ProjectWorkspace) -> [MenuEntry] {
        let projects = attachableProjects(workspace)
        let projectItems = projects.map { project in
            MenuItem(label: project.name, icon: "folder", subtitle: project.collapsedPath,
                     handler: {
                         add(project.id, to: workspace)
                     })
        }

        var entries: [MenuEntry] = []
        if !projectItems.isEmpty {
            entries.append(.searchable(projectItems,
                                       prompt: "Filter projects by name or path",
                                       noResults: "No project matches this filter."))
            entries.append(.separator)
        }
        entries.append(.item("Attach a folder…", icon: "folder.badge.plus") {
            addFolder(to: workspace)
        })
        return entries
    }

    private func projectMenu(_ project: Project, workspace: ProjectWorkspace,
                             isLead: Bool) -> [MenuEntry] {
        var entries: [MenuEntry] = [.item(project.kind == .folder ? "Open folder" : "Open project") { open(project) }]
        if project.kind == .folder {
            entries.append(.item("Add to projects") { store.addProject(at: project.url) })
        }
        entries.append(.item("Reveal in Finder") { reveal(project) })
        if isLead {
            entries.append(.item("Work in the workspace's own folder") {
                store.setWorksInOwnFolder(true, inWorkspace: workspace.id)
                note.show("New sessions start in the workspace folder.", icon: "folder")
            })
        } else {
            entries.append(.item("Make lead") {
                store.setLeadProject(project.id, inWorkspace: workspace.id)
                note.show("\(project.name) now leads new sessions.", icon: "checkmark")
            })
        }
        entries.append(.separator)
        entries.append(.item("Remove from workspace", kind: .destructive) {
            store.removeProject(project.id, fromWorkspace: workspace.id)
            note.show("Removed \(project.name) from \(workspace.name)", icon: "folder.badge.minus",
                      action: HeaderNote.Action(title: "Undo") {
                          store.undoRemoveProject(project, fromWorkspace: workspace)
                          note.dismiss()
                      }, staysFor: .seconds(5))
        })
        return entries
    }

    // MARK: - Lifetime

    private func lifetime(_ workspace: ProjectWorkspace) -> some View {
        let line = lifeLine(workspace)
        let days = workspace.removeWhenEmptyAfterDays
        return VStack(alignment: .leading, spacing: Space.lg) {
            SheetTitle(name: "Workspace lifetime") {
                GlyphButton(icon: "xmark", side: ControlHeight.sm) { showsLifetime = false }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityLabel("Close lifetime settings")
            }
            WorkspaceLifeCard(
                workspaceName: workspace.name,
                offNote: "Off: the workspace stays until you delete it. Turn on for a short job.",
                onNote: workspace.projectIDs.isEmpty
                    ? "It goes once it has had no session for a while. Its folder goes with it."
                    : "It goes once it has had no session for a while. Its projects stay.",
                isOn: days != nil,
                days: days ?? lastRemovalDays ?? EmptyWorkspaceSweep.defaultDays,
                oldSessionDays: settings.oldSessionDays,
                line: line,
                caution: caution(workspace, line: line),
                switchFocus: $lifeSwitchFocused,
                onToggle: { on in
                    if on { removeWhenEmpty(workspace) } else { keepForGood(workspace) }
                },
                onDays: { setRemovalDays($0, for: workspace) },
                onKeepForGood: { keepForGood(workspace) })
        }
        .padding(Space.xl)
        .background {
            // One green ripple when the workspace is kept for good.
            Color.clear
                .washes(on: keptRipples, colour: Theme.addition, strength: 0.25,
                        cornerRadius: Radius.floating, outset: 0)
        }
        .floatingCard(cornerRadius: Radius.floating)
    }

    // The life line as the sidebar row reads it, so the page and the row never disagree.
    private func lifeLine(_ workspace: ProjectWorkspace) -> EmptyWorkspaceSweep.LifeLine? {
        guard workspace.removeWhenEmptyAfterDays != nil else { return nil }
        let removal = cleanup?.workspaceRemoval
        // The store can change between ticks, so the line is never read at a time before
        // the change it reports.
        return EmptyWorkspaceSweep.lifeLine(
            for: workspace, holdsSessions: store.holdsSessions(workspace: workspace.id),
            removalAt: removal?.goes(workspace.id) == true ? removal?.at : nil,
            now: max(tick, Date()))
    }

    private func justKept(_ workspace: ProjectWorkspace) -> Bool {
        ringed && workspace.removeWhenEmptyAfterDays == nil && !reduceMotion
    }

    // Lowering the days below the time already spent empty starts the warning hour at
    // once. The card says why, since the countdown would otherwise seem to come from nowhere.
    private func caution(_ workspace: ProjectWorkspace,
                         line: EmptyWorkspaceSweep.LifeLine?) -> String? {
        guard shortenedPastWait, line != nil, let since = workspace.emptySince,
              pastWait(workspace) else { return nil }
        let quietDays = Int(max(0, Date().timeIntervalSince(since)) / 86_400)
        return "It has already sat empty for \(counted(quietDays, "day")), so its one hour warning has started."
    }

    private func pastWait(_ workspace: ProjectWorkspace) -> Bool {
        EmptyWorkspaceSweep.turnsOldAt(workspace,
                                       holdsSessions: store.holdsSessions(workspace: workspace.id))
            .map { $0 <= Date() } ?? false
    }

    private func removeWhenEmpty(_ workspace: ProjectWorkspace) {
        note.dismiss()
        shortenedPastWait = false
        withAnimation(reduceMotion ? nil : Motion.reveal) {
            store.removeWhenEmpty(workspace: workspace.id,
                                  afterDays: lastRemovalDays ?? EmptyWorkspaceSweep.defaultDays)
        }
    }

    // Only the switch turns the rule on. Days that arrive while it is off are dropped.
    private func setRemovalDays(_ days: Int, for workspace: ProjectWorkspace) {
        guard workspace.removeWhenEmptyAfterDays != nil else { return }
        let wasPastWait = pastWait(workspace)
        withAnimation(reduceMotion ? nil : Motion.control) {
            store.removeWhenEmpty(workspace: workspace.id, afterDays: days)
            let isPastWait = store.workspace(workspace.id).map(pastWait) ?? false
            shortenedPastWait = isPastWait && (!wasPastWait || shortenedPastWait)
        }
    }

    // Ends the rule and says so, with a way back that puts the same days and the same
    // wait in place again.
    private func keepForGood(_ workspace: ProjectWorkspace) {
        guard let days = workspace.removeWhenEmptyAfterDays else { return }
        lastRemovalDays = days
        keptRipples += 1
        withAnimation(reduceMotion ? nil : Motion.leave) {
            store.keepForGood(workspace: workspace.id)
        }
        note.show("Kept for good. It stays until you delete it.", icon: "checkmark",
                  action: HeaderNote.Action(title: "Undo") {
                      withAnimation(reduceMotion ? nil : Motion.reveal) {
                          store.removeWhenEmpty(workspace: workspace.id, afterDays: days,
                                                keepingClock: true)
                      }
                      note.dismiss()
                  },
                  staysFor: .seconds(5))
    }

    // The sidebar keeps its own Rename…, which edits the row in place. Here the header is
    // the field, and the sidebar row glows so the eye finds where the name changed too.
    private func rename(_ workspace: ProjectWorkspace, to name: String) {
        let old = workspace.name
        store.renameWorkspace(workspace.id, to: name)
        store.navigation.sidebarHighlight = workspace.id
        note.show("Renamed to \(name)", icon: "pencil",
                  action: HeaderNote.Action(title: "Undo") {
                      store.renameWorkspace(workspace.id, to: old)
                      note.dismiss()
                  },
                  staysFor: .seconds(5))
    }

    // MARK: - Helpers

    private func toggleTerminal(_ workspace: ProjectWorkspace) {
        let directory = store.lead(of: workspace)?.path
            ?? (workspace.projectIDs.isEmpty ? store.ownFolder(ofWorkspace: workspace.id)?.path : nil)
        guard let directory else { return }
        terminalFocused = terminals.toggle(terminalScope, directory: directory)
    }

    private func missingFolders(_ workspace: ProjectWorkspace) -> some View {
        let names = workspace.projectIDs.compactMap(store.project).filter(store.isMissing).map(\.name)
        return HStack(alignment: .top, spacing: Space.md) {
            Image(systemName: "exclamationmark.triangle.fill")
            Text("Folder not found for \(names.joined(separator: ", ")). Restore it or remove it from the workspace before starting a session.")
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .warningCard()
    }

    private func attachableProjects(_ workspace: ProjectWorkspace) -> [Project] {
        store.regularProjects.filter { !workspace.projectIDs.contains($0.id) }
    }

    private func addFolder(to workspace: ProjectWorkspace) {
        guard let url = FilePicker.chooseFolder(
            prompt: "Add Folder",
            message: "Pick a folder to add to this workspace.") else { return }
        // A folder that is already a project joins as that project.
        guard let id = store.addFolder(at: url)?.id else { return }
        add(id, to: workspace)
    }

    // The keyboard way to the same add a drop in the sidebar makes: the row folds into
    // the card and the count rolls here, while the sidebar lands the tile in the
    // workspace's row and follows with the receipt.
    private func add(_ projectID: UUID, to workspace: ProjectWorkspace) {
        WorkspaceAddition.addAndLand(projectID, to: workspace.id, store: store)
    }

    private func reveal(_ project: Project) {
        NSWorkspace.shared.activateFileViewerSelecting([project.url])
        showNote("Showed \(project.name) in Finder")
    }

    private func showNote(_ text: String) {
        note.show(text, icon: "arrow.up.forward.app")
    }

    private func hasMissingProjects(_ workspace: ProjectWorkspace) -> Bool {
        workspace.projectIDs.compactMap(store.project).contains(where: store.isMissing)
    }

    private func startSession(_ choice: WorkspaceSessionChoice,
                              in workspace: ProjectWorkspace) {
        Task {
            switch await SessionLifecycle.createWorkspaceSession(
                choice, in: workspace, store: store, composer: runner.composer) {
            case .success:
                messageBoards?.sessionCreated(choice.sessionID, with: choice.boards)
            case .failure(let failure):
                dialogs.show(.notice(failure.title, message: failure.message))
            }
        }
    }
}

extension ProjectWorkspace {
    @MainActor func memberTally(in store: ProjectStore) -> String {
        let members = projectIDs.compactMap(store.project)
        let folders = members.count { $0.kind == .folder }
        let projects = members.count - folders
        guard !members.isEmpty else { return "No projects" }
        return [projects > 0 ? counted(projects, "project") : nil,
                folders > 0 ? counted(folders, "folder") : nil]
            .compactMap { $0 }.joined(separator: " · ")
    }
}
