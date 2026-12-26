import AppKit
import SwiftUI
import StationCore

// The state of one repository and the sessions running in it: what git thinks of the
// folder, which worktrees are still checked out, and every conversation that has touched
// it. Opening a session is the point where its transcript takes over the pane.
struct ProjectDetailView: View {
    let projectID: UUID
    var showSidebar: (() -> Void)?

    @Environment(ProjectStore.self) private var store
    @Environment(SessionRunner.self) private var runner
    @Environment(ShortcutStore.self) private var shortcuts
    @Environment(DialogPresenter.self) private var dialogs
    @Environment(WorkingTreeWatch.self) private var workingTrees
    @Environment(OrphanedWorktreeMonitor.self) private var orphanedWorktreeMonitor
    @Environment(TerminalStore.self) private var terminals
    @Environment(GitStatsCache.self) private var gitStats
    @Environment(AppSettings.self) private var settings
    @Environment(MessageBoardStore.self) private var messageBoards: MessageBoardStore?

    private enum Tab: Hashable { case sessions, changes, explorer }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var tab: Tab = .sessions
    // The file Changes asked the Explorer to open, cleared once it is shown.
    @State private var explorerReveal: ExplorerReveal?
    @State private var choosingSessionKind: Project?
    @State private var terminalFocused = false
    // Only what this screen read itself. The strip draws from the shared cache first,
    // so a branch switch or a commit made in the Changes tab shows here at once.
    @State private var ownSnapshot: GitSnapshot?
    @State private var orphanedWorktrees: [GitWorktree.Orphaned] = []
    @State private var pruningOrphans = false
    @State private var shortcutEditor: ShortcutEditorRequest?
    @State private var sessionImport: SessionImportRequest?
    // How many sessions the agents ran in this folder that the app does not hold yet. The
    // button that brings them in only shows when there is something to bring.
    @State private var importableCount = 0
    // The remote branches the project could take as its base, and the one origin names
    // as its default, which is the base while the project has none of its own.
    @State private var baseOptions: GitRemoteBranches?
    @State private var originDefault: String?
    @State private var note = TransientNote()
    @State private var renameRequests = 0

    private var terminalScope: TerminalScope { .project(projectID) }
    private var shortcutScope: ShortcutScope { .project(projectID) }

    var body: some View {
        if let project = store.project(projectID) {
            GeometryReader { proxy in
                overview(project, SessionOverviewMetrics(size: proxy.size, hasTabs: true))
            }
            .environment(\.showExternalNote, ExternalNote { text, icon in note.show(text, icon: icon) })
            .environment(\.openShell, OpenShell { directory in
                terminals.openShell(for: terminalScope, directory: directory)
                terminalFocused = true
            })
            .background(TerminalShortcut(scope: terminalScope, directory: project.path,
                                         focusTerminal: $terminalFocused)
                            .disabled(store.isMissing(project)))
            .sheet(item: $shortcutEditor) { request in
                ShortcutEditorView(request: request, subject: .init(name: project.name)) { shortcut in
                    guard shortcuts.saveShortcut(shortcut) else { return false }
                    note.show("Shortcut saved", icon: "checkmark")
                    return true
                }
                .appOverlays()
            }
            .task(id: project.path) {
                await readGit(project)
                await readBaseOptions(project)
            }
            // A session ending is the moment the folder is most likely to have moved on.
            .task(id: store.standaloneSessions(for: projectID).map(\.summary)) { await readGit(project) }
            .task(id: orphanRefreshID(project)) { await refreshWorktrees(for: project) }
            .task(id: importRefreshID(project)) {
                importableCount = await SessionImportRequest.load(
                    folder: project.path, projectID: project.id, store: store).candidates.count
            }
            .sheet(item: $choosingSessionKind) { project in
                NewSessionView(project: project) { choice in
                    startSession(choice, in: project)
                }
                .appOverlays()
            }
            .sheet(item: $sessionImport) { request in
                ImportSessionsView(request: request) { _ in }
                    .appOverlays()
            }
        } else {
            PaneMessage(icon: "folder.badge.questionmark",
                        title: "This project is gone",
                        detail: "Choose another project from the sidebar.")
        }
    }

    private func overview(_ project: Project, _ metrics: SessionOverviewMetrics) -> some View {
        VStack(spacing: 0) {
            header(project, metrics)
            projectTools(project, metrics)
            if store.isMissing(project) { missingFolder(project) }
            RetainedPane(hidden: terminals.isMaximized(terminalScope)) {
                // The group hands the transition to each page, so whichever one is
                // chosen lifts in under the tab that chose it.
                Group { content(project, metrics) }
                    .transition(.headerPage(reduceMotion: reduceMotion))
                if let openRun = shortcuts.output(for: shortcutScope) {
                    ShortcutOutputDrawer(run: openRun) {
                        shortcuts.showOutput(nil, for: shortcutScope)
                    }
                    .background {
                        if !terminalFocused {
                            Button("") { shortcuts.showOutput(nil, for: shortcutScope) }
                                .buttonStyle(.plain)
                                .keyboardShortcut(.cancelAction)
                                .accessibilityHidden(true)
                        }
                    }
                    .transition(.drawer(from: .bottom, reduceMotion: reduceMotion))
                }
            }
            if terminals.isOpen(terminalScope) {
                TerminalDrawer(scope: terminalScope,
                               directory: project.path,
                               focusTerminal: $terminalFocused)
                    .transition(.drawer(from: .bottom, reduceMotion: reduceMotion))
            }
        }
        .background(Theme.background)
        .motion(Motion.control, value: shortcuts.output(for: shortcutScope))
        .motion(Motion.reveal, value: project.kind)
        .motion(terminals.isOpen(terminalScope) ? Motion.reveal : Motion.leave,
                value: terminals.isOpen(terminalScope))
        // Choosing a tab asks to see it, so a maximized terminal gives the room back.
        .onChange(of: tab) { terminals.setMaximized(false, for: terminalScope) }
        .headerNote(note, top: metrics.header + ControlHeight.xl + Space.md, trailing: Space.xxxl)
    }

    // MARK: - Header

    private func header(_ project: Project, _ metrics: SessionOverviewMetrics) -> some View {
        let missing = store.isMissing(project)
        return OverviewHeader(metrics: metrics, showSidebar: showSidebar,
                              start: isFolder(project) ? nil : { requestNewSession(in: project) },
                              canStart: !missing, menuLabel: "Project actions", menu: { projectMenu(project) }) {
            Button { store.changeSidebarAvatar(forProject: project.id) } label: {
                SidebarIdentityTile(avatar: project.sidebarAvatar, name: project.name,
                                    tint: Theme.projectTint(for: project.name),
                                    side: metrics.stacked ? ControlHeight.xl : SessionOverviewMetrics.tile)
                    .contentShape(RoundedRectangle(cornerRadius: Radius.control))
            }
            .buttonStyle(.plain)
            .hoverLift(amount: Motion.smallLift)
            .accessibilityLabel("Change \(project.name) icon")
            .appTooltip("Change icon")

            VStack(alignment: .leading, spacing: Space.xs) {
                HStack(spacing: Space.sm) {
                    RenameableTitle(name: project.name, font: metrics.narrow ? Typography.title : Typography.display,
                                    tooltip: "Rename \(project.name)", editRequest: renameRequests) {
                        rename(project, to: $0)
                    }
                    if !isFolder(project) {
                        cleanupPolicy(project, compact: metrics.narrow)
                            .layoutPriority(1)
                    }
                }
                HStack(spacing: Space.md) {
                    if !metrics.stacked {
                        Text(isFolder(project) ? "Plain folder" : "Project")
                            .appTooltip(project.path)
                        StatusRule()
                    }
                    if let git, git.state == .ready {
                        checkout(git)
                    } else {
                        Text(gitVerdict).appTooltip(gitUnavailable)
                    }
                }
                .font(Typography.detail)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } tools: {
            TerminalToggle(isOpen: terminals.isOpen(terminalScope), directory: project.path, compact: metrics.stacked) {
                toggleTerminal(directory: project.path)
            }
            .disabled(missing)
            .opacity(missing ? 0.4 : 1)
        }
    }

    private func cleanupPolicy(_ project: Project, compact: Bool) -> some View {
        let snoozed = project.snoozedUntil.flatMap { ProjectSnooze.isActive($0) ? $0 : nil }
        let days = counted(settings.oldSessionDays, "day")
        let label = snoozed.map { "Snoozed until \(ProjectSnooze.wakeDay($0))" } ?? "Cleanup after \(days)"
        let detail = snoozed == nil ? "Clean up idle sessions after \(days)" : label
        let action = snoozed == nil ? "Snooze cleanup 1 day" : "Snooze cleanup 1 more day"
        return OverviewPolicyLabel(icon: "clock", text: label, iconOnly: compact,
                                   ink: snoozed == nil ? .secondary : Theme.accent,
                                   fill: snoozed == nil ? Theme.field : Theme.accent.opacity(0.1))
            .hoverLift()
            .appMenu(showsFocusRing: true) {
                [.item(action, icon: "clock", subtitle: detail) {
                    store.snoozeCleanup(forProject: project.id)
                    note.show(snoozed == nil ? "Cleanup snoozed for a day" : "Cleanup snoozed one more day",
                              icon: "clock")
                }]
            }
            .accessibilityLabel("Project cleanup")
            .accessibilityValue(detail)
            .appTooltip(detail)
    }

    private func projectMenu(_ project: Project) -> [MenuEntry] {
        var items: [MenuEntry] = [
            .item("Rename project", icon: "pencil") { renameRequests += 1 },
            .item("Change icon", icon: "square.grid.2x2") { store.changeSidebarAvatar(forProject: project.id) },
            .item("Reveal in Finder", icon: "folder", subtitle: project.collapsedPath) { reveal(project) }
        ]
        if importableCount > 0 && !isFolder(project) {
            items.append(.item("Import sessions", icon: "square.and.arrow.down",
                               detail: counted(importableCount, "session"), disabled: store.isMissing(project)) {
                requestSessionImport(project)
            })
        }
        if let messageBoards {
            items.append(.item("Message boards", icon: BoardMetrics.glyph) {
                BoardSettings.show(for: projectID, note: note, store: store, boards: messageBoards, dialogs: dialogs)
            })
        }
        items.append(.separator)
        if isFolder(project) {
            items.append(.item("Add to projects", icon: "plus", disabled: store.isMissing(project)) {
                promote(project)
            })
        } else {
            items.append(.item("Remove project…", kind: .destructive, icon: "trash") {
                ProjectRemoval.confirm(project, in: store, runner: runner, shortcuts: shortcuts, dialogs: dialogs)
            })
        }
        return items
    }

    // MARK: - Repository

    private var git: GitSnapshot? {
        store.project(projectID).flatMap { gitStats.snapshot(at: $0.path) } ?? ownSnapshot
    }

    private func readGit(_ project: Project) async {
        let fresh = await GitInspector.snapshot(at: project.path, lane: .interactive)
        guard !Task.isCancelled else { return }
        ownSnapshot = fresh
        gitStats.store(fresh, at: project.path)
    }

    private func projectTools(_ project: Project, _ metrics: SessionOverviewMetrics) -> some View {
        HStack(spacing: metrics.gap) {
            HeaderTabToggle(selection: $tab, options: [("Sessions", .sessions), ("Changes", .changes),
                                                       ("Explorer", .explorer)])
            shortcutsControl(project)
                .disabled(store.isMissing(project))
            if showsBase {
                baseControl(project)
                    .layoutPriority(1)
                    .transition(.fadeIn)
            }
            Spacer(minLength: 0)
            if let git, git.state == .ready && !metrics.stacked {
                lastCommit(git)
                    .appTooltip(git.lastCommitSubject)
            }
            if importableCount > 0 && !isFolder(project) && !metrics.stacked {
                InlineLink(title: "Import sessions", icon: "square.and.arrow.down") { requestSessionImport(project) }
                    .disabled(store.isMissing(project))
                    .controlFocusRing()
                    .appTooltip("Bring in \(counted(importableCount, "session")) the agents ran in this folder")
                    .transition(.fadeIn)
            }
        }
        .padding(.horizontal, metrics.inset)
        .headerBand(Theme.statusBand, height: ControlHeight.xl)
        .motion(Motion.reveal, value: showsBase)
        .motion(Motion.reveal, value: importableCount > 0)
    }

    // The remote branches are read after the page opens, so the control arrives late.
    private var showsBase: Bool {
        git?.state == .ready && baseOptions?.refs.isEmpty == false
    }

    private func checkout(_ git: GitSnapshot) -> some View {
        let dirty = git.files.count
        let branch = git.branch.isEmpty ? "detached" : git.branch
        let state = dirty == 0 ? "Clean" : counted(dirty, "uncommitted file")
        let detail = "\(branch) · \(state). \(driftSentence(git))"
        return Button { tab = .changes } label: {
            HStack(spacing: Space.md) {
                HStack(spacing: Space.xs) {
                    Image(systemName: "arrow.triangle.branch")
                    Text(branch).truncationMode(.middle)
                }
                .font(Typography.data.weight(.semibold))
                if git.ahead > 0 { drift("arrow.up", count: git.ahead) }
                if git.behind > 0 { drift("arrow.down", count: git.behind) }
                HStack(spacing: Space.xs) {
                    Image(systemName: dirty == 0 ? "checkmark.circle" : "pencil.circle")
                    Text(dirty == 0 ? "Clean" : "\(dirty) uncommitted")
                        .contentTransition(.numericText())
                }
                .foregroundStyle(dirty == 0 ? Theme.addition : Theme.attentionText)
                .fixedSize()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverLift()
        .controlFocusRing()
        .accessibilityLabel("Open Changes")
        .accessibilityValue(detail)
        .appTooltip([detail, git.lastCommitSubject].compactMap { $0 }.joined(separator: "\n"))
    }

    private func drift(_ icon: String, count: Int) -> some View {
        HStack(spacing: Space.xxs) {
            Image(systemName: icon)
                .font(.mono(Typography.Size.micro, .bold))
            Text("\(count)")
                .font(Typography.data.weight(.semibold))
        }
        .foregroundStyle(.secondary)
    }

    private func driftSentence(_ git: GitSnapshot) -> String {
        var parts: [String] = []
        if git.ahead > 0 { parts.append("\(counted(git.ahead, "commit")) to push") }
        if git.behind > 0 { parts.append("\(git.behind) to pull") }
        return parts.isEmpty ? "Open Changes" : parts.joined(separator: ", ") + ". Open Changes."
    }

    // The line that says the folder has moved on since you last looked, so it is worth
    // reading before starting a session in it.
    private func lastCommit(_ git: GitSnapshot) -> some View {
        HStack(spacing: Space.sm) {
            if let subject = git.lastCommitSubject {
                if let date = git.lastCommitDate {
                    StatusCaps(text: age(date), tint: Color.secondary.opacity(0.75))
                    StatusDot()
                }
                StatusValue(text: subject)
            } else {
                StatusValue(text: "nothing committed yet", tint: Color.secondary.opacity(0.75))
            }
        }
    }

    // "JUST NOW" rather than "NOW AGO", which is what the short form turns into when the
    // commit is a minute old.
    private func age(_ date: Date) -> String {
        let short = RelativeTime.short(date)
        return short == "now" ? "JUST NOW" : "\(short.uppercased()) AGO"
    }

    // Keep commands in reach from Changes and Explorer as well as Sessions.
    private func shortcutsControl(_ project: Project) -> some View {
        let saved = shortcuts.shortcuts(for: project.id).filter { $0.kind == .command }
        let running = shortcuts.runningCount(of: saved)
        let failed = shortcuts.failureCount(of: saved)
        let tint = running > 0 ? Theme.accent : failed > 0 ? Theme.deletion : Color.secondary
        return HStack(spacing: Space.sm) {
            Image(systemName: "bolt.fill")
                .font(.mono(Typography.Size.micro, .semibold))
            Text(saved.isEmpty ? "Add" : "\(saved.count)")
                .font(Typography.data.weight(.semibold))
            if running > 0 { RunningDot(size: Space.sm) }
        }
        .foregroundStyle(tint)
        .padding(.horizontal, Space.md)
        .frame(height: ControlHeight.xs)
        .surface(Theme.card, cornerRadius: Radius.inset,
                 border: running > 0 || failed > 0 ? tint.opacity(0.5) : Theme.border)
        .hoverLift()
        .appMenu(showsFocusRing: true) { shortcutMenu(project, saved: saved) }
        .accessibilityLabel("Project commands")
        .appTooltip(saved.isEmpty
                    ? "Save a command for this project"
                    : "\(counted(saved.count, "saved command")), run in the project folder")
    }

    // The branch new sessions start from and Changes compares with: origin's default
    // unless the project names one of its own, as a fork does with upstream/main. A base
    // the last fetch did not find reads in amber, since work then starts from origin's.
    private func baseControl(_ project: Project) -> some View {
        let own = project.baseBranch
        let shown = own ?? originDefault ?? "origin"
        let missing = own.map { baseOptions?.refs.contains($0) == false } ?? false
        return HStack(spacing: Space.xs) {
            StatusCaps(text: "BASE")
            Text(shown)
                .font(Typography.data.weight(.semibold))
                .foregroundStyle(missing ? Theme.attentionText : own == nil ? Color.secondary : Color.primary)
                .lineLimit(1)
                .truncationMode(.middle)
                .contentTransition(.opacity)
            MenuChevron()
        }
        .contentShape(Rectangle())
        .hoverLift()
        .motion(Motion.control, value: shown)
        .appMenu(showsFocusRing: true, refreshOnOpen: { await readBaseOptions(project) }) { baseMenu(project) }
        .appTooltip(missing
                    ? "\(shown) was not found at the last fetch, so new sessions start from origin's default"
                    : own == nil
                    ? "New sessions start from origin's default branch. Pick another, such as upstream/main in a fork"
                    : "New sessions start from \(shown), and Changes compares with it")
        .accessibilityLabel("Base branch, \(shown)")
    }

    private func baseMenu(_ project: Project) -> [MenuEntry] {
        let branches = baseOptions ?? GitRemoteBranches()
        let current = project.baseBranch ?? originDefault
        func item(_ ref: String) -> MenuItem {
            MenuItem(label: ref, checked: ref == current,
                     detail: ref == originDefault ? "Origin's default" : nil) {
                // Origin's default is followed rather than written down, so the project
                // moves with it if origin renames its main branch.
                store.setBaseBranch(ref == originDefault ? nil : ref, forProject: project.id)
            }
        }
        let groups = branches.remotes.map { remote in
            MenuItemGroup(title: remote, items: branches.refs(on: remote).map(item))
        }
        return [.note("New sessions start from this branch, and Changes compares with it. Pushing still goes to origin."),
                .searchable(groups: groups, prompt: "Filter remote branches",
                            noResults: "No remote branch matches. Fetch to see new ones.")]
    }

    private func readBaseOptions(_ project: Project) async {
        let branches = await GitInspector.remoteBranches(at: project.path)
        let fallback = await GitInspector.originDefaultRef(at: project.path)
        guard !Task.isCancelled else { return }
        baseOptions = branches
        originDefault = fallback
    }

    private func shortcutMenu(_ project: Project, saved: [Shortcut]) -> [MenuEntry] {
        var entries: [MenuEntry] = saved.map { shortcut in
            let run = ShortcutRun(shortcut.id, in: shortcut.directory(projectPath: project.path))
            let state = shortcuts.state(run)
            return .item(state.isActive ? "Stop \(shortcut.name)" : shortcut.name,
                         icon: shortcut.icon,
                         subtitle: shortcut.text,
                         detail: shortcutDetail(shortcut, state: state),
                         detailColour: colour(of: state)) {
                toggle(run)
            }
        }
        if !entries.isEmpty {
            entries.append(.separator)
            if shortcuts.output(for: shortcutScope) != nil {
                entries.append(.item("Hide output") {
                    shortcuts.showOutput(nil, for: shortcutScope)
                })
            }
        }
        entries.append(.item("New shortcut…", icon: "plus") {
            shortcutEditor = ShortcutEditorRequest(projectID: project.id,
                                                   projectName: project.name)
        })
        return entries
    }

    private func shortcutDetail(_ shortcut: Shortcut,
                                state: ShortcutStore.State) -> String? {
        let stateDetail = detail(of: state)
        guard shortcut.availableInAllProjects else { return stateDetail }
        return stateDetail.map { "all projects · \($0)" } ?? "all projects"
    }

    private func detail(of state: ShortcutStore.State) -> String? {
        switch state {
        case .stopped: nil
        case .running(let since): "running · \(RelativeTime.duration(since: since))"
        case .finished: "exit 0"
        case .failed(_, let code, _): code.map { "exit \($0)" } ?? "failed"
        }
    }

    private func colour(of state: ShortcutStore.State) -> Color? {
        switch state {
        case .failed: Theme.deletion
        case .finished: Theme.addition
        default: nil
        }
    }

    // Starting a run opens its output, the way it does in a session: a command is worth
    // running because of what it prints.
    private func toggle(_ run: ShortcutRun) {
        if shortcuts.state(run).isActive {
            shortcuts.stop(run)
        } else {
            shortcuts.start(run)
            shortcuts.showOutput(run, for: shortcutScope)
        }
    }

    @ViewBuilder private func content(_ project: Project, _ metrics: SessionOverviewMetrics) -> some View {
        switch tab {
        case .sessions:
            sessions(project, metrics)
        case .changes:
            ChangesView(root: project.path,
                        repositories: [ChangesRepository(root: project.path,
                                                         name: (project.path as NSString).lastPathComponent,
                                                         base: project.baseBranch)])
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .environment(\.showInExplorer, ShowInExplorerAction(roots: [project.path]) { target in
                    explorerReveal = ExplorerReveal(path: target.path, line: target.line)
                    tab = .explorer
                })
        case .explorer:
            ExplorerView(root: project.path, reveal: $explorerReveal)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: - Sessions tab

    private func sessions(_ project: Project, _ metrics: SessionOverviewMetrics) -> some View {
        let folder = isFolder(project)
        let missing = store.isMissing(project)
        let detail = folder
            ? "Sessions that use this folder live in its workspaces. Add it to projects to start sessions here and keep it in the sidebar when it leaves its last workspace."
            : "Start a session to work in \(project.name)."
        return OverviewLayout(metrics: metrics) {
            if !orphanedWorktrees.isEmpty { orphanedStrip(project) }
            OverviewSessionTable(sessions: store.standaloneSessions(for: project.id),
                                 metrics: metrics, project: project, folderBranch: GitHead.branch(at: project.path),
                                 emptyDetail: detail) {
                if folder {
                    ActionButton(title: "Add to projects", tone: .outlined, icon: "plus") { promote(project) }
                        .disabled(missing)
                        .accessibilityLabel("Add \(project.name) to projects")
                } else {
                    HStack(spacing: Space.lg) {
                        ActionButton(title: "New session", tone: .green, icon: "plus") { requestNewSession(in: project) }
                        if importableCount > 0 {
                            InlineLink(title: "Import \(counted(importableCount, "existing session"))") {
                                requestSessionImport(project)
                            }
                        }
                    }
                    .disabled(missing)
                }
            }
            .arrivesInTurn(0)
        } related: {
            workspaces(project, metrics)
        } shortcuts: {
            shortcutsCard(project, metrics)
        } summary: {
            if let messageBoards {
                BoardSummary(placeID: project.id, boards: messageBoards, metrics: metrics, note: note)
            }
        }
    }

    private func isFolder(_ project: Project) -> Bool {
        project.kind == .folder
    }

    private func promote(_ project: Project) {
        guard store.addProject(at: project.url) != nil else { return }
        store.selectProject(project.id)
        note.show("Added \(project.name) to projects", icon: "plus")
    }

    private func workspaces(_ project: Project, _ metrics: SessionOverviewMetrics) -> some View {
        let memberships = store.workspaces.filter { $0.projectIDs.contains(project.id) }
        let missing = store.isMissing(project)
        return VStack(spacing: metrics.titleGap) {
            SheetTitle(name: "Workspaces", count: memberships.count) {
                InlineMenuLink(title: "Add to a workspace", icon: "plus")
                    .appMenu(showsFocusRing: true) {
                        WorkspaceAddition.menu(for: project, store: store) {
                            store.navigation.conversionRequest = project.id
                        }
                    }
                    .disabled(missing)
                    .accessibilityLabel("Add to a workspace")
            }
            .frame(height: ControlHeight.md)

            VStack(spacing: 0) {
                ForEach(Array(memberships.enumerated()), id: \.element.id) { index, workspace in
                    membershipRow(workspace, project: project, metrics: metrics)
                        .frame(height: metrics.projectRowHeight)
                        .overlay(alignment: .bottom) { Hairline() }
                        .transition(.listRow(index: index, from: nil, reduceMotion: reduceMotion))
                }
                VStack(spacing: Space.md) {
                    if memberships.isEmpty {
                        WiredSlots {
                            SidebarIdentityTile(avatar: project.sidebarAvatar, name: project.name,
                                                tint: Theme.projectTint(for: project.name))
                        }
                        .transition(.fadeIn)
                    }
                    if memberships.count <= 1 {
                        Text("Let \(project.name) lead a new workspace and attach other projects to the same sessions.")
                            .font(Typography.detail)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            .transition(.fadeIn)
                    }
                    ActionButton(title: "Convert to workspace…", tone: .outlined,
                                 height: ControlHeight.md, icon: "square.stack.3d.up") {
                        store.navigation.conversionRequest = project.id
                    }
                    .accessibilityLabel("Convert to workspace")
                    .controlFocusRing()
                    .disabled(missing)
                }
                .padding(.horizontal, metrics.rowInset)
                .padding(.vertical, Space.md)
                .frame(maxWidth: .infinity, minHeight: memberships.isEmpty ? metrics.emptyListHeight : nil)
            }
            .motion(Motion.flightAcross(), value: memberships.map(\.id))
            .cardSurface()
        }
    }

    private func membershipRow(_ workspace: ProjectWorkspace, project: Project, metrics: SessionOverviewMetrics) -> some View {
        let leads = workspace.leadProjectID == project.id
        return Button { store.selectWorkspace(workspace.id) } label: {
            HStack(spacing: metrics.gap) {
                SidebarIdentityTile(avatar: workspace.sidebarAvatar, name: workspace.name,
                                    tint: Theme.workspaceTint, stacked: true,
                                    side: metrics.tight ? ControlHeight.md : ControlHeight.xl)
                VStack(alignment: .leading, spacing: Space.xxs) {
                    Text(workspace.name)
                        .font(Typography.body.weight(.semibold))
                        .lineLimit(1)
                    Text(workspace.memberTally(in: store))
                        .font(Typography.detail)
                        .foregroundStyle(.secondary)
                        .contentTransition(.numericText())
                }
                Spacer(minLength: 0)
                MonoChip(text: leads ? "Lead" : "Attached", tint: leads ? Theme.accent : Theme.secondaryText, mono: false)
                Image(systemName: "chevron.right").font(Typography.caption).foregroundStyle(.secondary)
            }
            .padding(.horizontal, metrics.rowInset)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .controlFocusRing()
        .hoverFill(cornerRadius: Radius.control)
        .accessibilityLabel("Open \(workspace.name), where \(project.name) \(leads ? "leads" : "is attached")")
    }

    // A project screen is not looking at any one worktree, so commands run in the
    // project folder.
    private func shortcutsCard(_ project: Project, _ metrics: SessionOverviewMetrics) -> some View {
        ShortcutsCard(
            entries: shortcuts.shortcuts(for: project.id).map { shortcut in
                ShortcutsCard.Entry(shortcut: shortcut,
                                    run: ShortcutRun(shortcut.id,
                                                     in: shortcut.directory(projectPath: project.path)))
            },
            scope: shortcutScope,
            ownerName: project.name,
            overview: metrics,
            onNew: {
                shortcutEditor = ShortcutEditorRequest(projectID: project.id, projectName: project.name)
            },
            onEdit: { shortcut in
                shortcutEditor = ShortcutEditorRequest(shortcut: shortcut, projectName: project.name)
            })
            .disabled(store.isMissing(project))
    }

    // The sidebar keeps its own Rename…, which edits the row in place. Here the header is
    // the field, and the sidebar row glows so the eye finds where the name changed too.
    private func rename(_ project: Project, to name: String) {
        let old = project.name
        store.renameProject(project.id, to: name)
        if !isFolder(project) { store.navigation.sidebarHighlight = project.id }
        note.show("Renamed to \(name)", icon: "pencil",
                  action: HeaderNote.Action(title: "Undo") {
                      store.renameProject(project.id, to: old)
                      note.dismiss()
                  },
                  staysFor: .seconds(5))
    }

    private var gitVerdict: String {
        switch git?.state {
        case .notARepo: "Not a Git repository"
        case .gitMissing: "Git not found"
        case .missingFolder: "Folder missing"
        case .failed: "Git could not read this folder"
        case .ready, nil: "Reading…"
        }
    }

    private var gitUnavailable: String {
        switch git?.state {
        case .notARepo: "This folder is not a git repository, so there is nothing to track."
        case .gitMissing: "git was not found on PATH."
        case .missingFolder: "The folder is no longer on disk."
        case .failed(let message): message
        case .ready, nil: "Reading the repository…"
        }
    }

    // A worktree is represented by its session everywhere else. The only separate rows
    // are registered app checkouts which no session points at any more.
    private func orphanedStrip(_ project: Project) -> some View {
        let count = orphanedWorktrees.count
        let pruning = pruningOrphans || orphanedWorktreeMonitor.isPruning
        return HStack(spacing: Space.lg) {
            Text("ORPHANED")
                .font(Typography.caps)
                .kerning(1.1)
                .foregroundStyle(Theme.attentionText)
            Text("\(counted(count, "worktree")) with no session")
                .font(Typography.body.weight(.semibold))
                .fixedSize()
            Text(orphanedSummary)
                .font(Typography.data)
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 8)
            ActionButton(title: pruning ? "Pruning…" : "Prune all",
                         tone: .outlined, height: ControlHeight.md, size: Typography.Size.detail) {
                confirmPruneOrphans(project)
            }
            .disabled(pruning)
        }
        .padding(.horizontal, Space.lg)
        .padding(.vertical, Space.md)
        .background(RoundedRectangle(cornerRadius: Radius.card).fill(Theme.attention.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: Radius.card)
            .stroke(Theme.attention.opacity(0.35), lineWidth: 1.2))
    }

    private var orphanedSummary: String {
        var parts = orphanedWorktrees.compactMap(\.branch)
        let bytes = orphanedWorktrees.reduce(Int64(0)) { $0 + $1.allocatedBytes }
        if bytes > 0 { parts.append(bytes.formatted(.byteCount(style: .file))) }
        return parts.joined(separator: " · ")
    }

    private func activeWorktreePaths(for project: Project) -> Set<String> {
        Set(store.sessions.flatMap { session in
            store.checkoutProjects(for: session).compactMap { checkout in
                checkout.projectID == project.id ? checkout.worktreePath : nil
            }
        })
    }

    private func orphanRefreshID(_ project: Project) -> [String] {
        Array(store.protectedWorktreePaths(for: project)).sorted()
    }

    private func refreshWorktrees(for project: Project) async {
        let active = activeWorktreePaths(for: project)
        workingTrees.refresh(active.union([project.path]))
        let protectedPaths = store.protectedWorktreePaths(for: project)
        let found = await GitWorktree.orphaned(
            projectPath: project.path, excluding: protectedPaths)
        guard !Task.isCancelled else { return }
        let protectedNow = store.protectedWorktreePaths(for: project)
        let unclaimed = found.filter { !protectedNow.contains($0.path) }
        orphanedWorktrees = unclaimed
        orphanedWorktreeMonitor.replace(unclaimed, for: project)
    }

    // MARK: - Terminal

    private func toggleTerminal(directory: String) {
        terminalFocused = terminals.toggle(terminalScope, directory: directory)
    }

    // The banner asks for a removal, so it carries the button for it: the same action
    // sits in the sidebar's context menu, which is not where someone reading this looks.
    private func missingFolder(_ project: Project) -> some View {
        WarningStrip("Folder not found at \(project.collapsedPath). Move it back or remove the project before starting a session.") {
            ActionButton(title: "Remove project", tone: .outlined, height: ControlHeight.md, size: Typography.Size.detail) {
                ProjectRemoval.confirm(project, in: store, runner: runner, shortcuts: shortcuts,
                                       dialogs: dialogs)
            }
            .fixedSize()
        }
    }

    // MARK: - Creating and removing

    // Every session chooses its conversation mode up front. Git repositories also offer
    // an isolated worktree, while plain folders show only their direct folder.
    private func requestNewSession(in project: Project) {
        guard !store.isMissing(project) else { return }
        choosingSessionKind = project
    }

    private func requestSessionImport(_ project: Project) {
        Task {
            sessionImport = await SessionImportRequest.load(folder: project.path,
                                                          projectID: project.id, store: store)
        }
    }

    // Looked at again whenever the project's sessions change, since an import or a new
    // turn changes what is already held.
    private func importRefreshID(_ project: Project) -> [String] {
        [project.path] + store.standaloneSessions(for: project.id).flatMap { session in
            AgentKind.allCases.compactMap { session.agentSessionID(for: $0) }
        }
    }

    private func startSession(_ choice: NewSessionChoice, in project: Project) {
        switch choice {
        case .worktree(let sessionID, let base, let branch, let carryChanges, let agent,
                       let model, let agentAvatarName, let mode, let boardChoice):
            createWorktreeSession(in: project, id: sessionID, base: base, branch: branch,
                                  carryChanges: carryChanges, agent: agent, model: model,
                                  agentAvatarName: agentAvatarName, mode: mode, boards: boardChoice)
        case .folder(let sessionID, let agent, let model, let agentAvatarName, let mode, let boardChoice):
            switch store.insertSession(
                in: project.id,
                seed: .init(id: sessionID, agent: agent, model: model,
                            agentAvatarName: agentAvatarName, mode: mode)) {
            case .success(let session):
                messageBoards?.sessionCreated(session.id, with: boardChoice)
            case .failure(let failure):
                dialogs.show(.notice("Could not create the session", message: failure.message))
            }
        }
    }

    private func createWorktreeSession(in project: Project, id sessionID: UUID, base: String?,
                                       branch: String?, carryChanges: Bool, agent: AgentKind,
                                       model: String?, agentAvatarName: String?,
                                       mode: SessionMode, boards boardChoice: SessionBoardChoice?) {
        Task {
            switch await SessionLifecycle.createWorktreeSession(
                in: project, id: sessionID, base: base, branch: branch,
                agent: agent, model: model,
                agentAvatarName: agentAvatarName, mode: mode, carryChanges: carryChanges,
                store: store, composer: runner.composer) {
            case .success:
                messageBoards?.sessionCreated(sessionID, with: boardChoice)
            case .failure(let failure):
                dialogs.show(.notice(failure.title, message: failure.message))
            }
        }
    }

    private func confirmPruneOrphans(_ project: Project) {
        let orphans = orphanedWorktrees.map {
            OrphanedWorktree(projectID: project.id,
                             projectName: project.name,
                             projectPath: project.path,
                             path: $0.path,
                             branch: $0.branch,
                             allocatedBytes: $0.allocatedBytes)
        }
        guard !orphans.isEmpty else { return }
        dialogs.show(OrphanedWorktreePruning.confirmation(for: orphans) {
            pruneOrphans(orphans, for: project)
        })
    }

    private func pruneOrphans(_ orphans: [OrphanedWorktree], for project: Project) {
        guard !orphanedWorktreeMonitor.isPruning else { return }
        pruningOrphans = true
        Task {
            let result = await orphanedWorktreeMonitor.prune(orphans, in: store)
            var messages = result.failures.map(\.message)
            messages += await SessionLifecycle.resumePendingRemovals(in: store).map(\.message)
            await refreshWorktrees(for: project)
            pruningOrphans = false
            guard !messages.isEmpty else { return }
            dialogs.show(.notice("Could not prune some worktrees",
                                 message: messages.joined(separator: "\n")))
        }
    }

    private func reveal(_ project: Project) {
        NSWorkspace.shared.activateFileViewerSelecting([project.url])
        note.show("Showed \(project.name) in Finder", icon: "arrow.up.forward.app")
    }
}
