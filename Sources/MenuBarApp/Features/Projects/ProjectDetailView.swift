import AppKit
import SwiftUI
import StationCore

// The state of one repository and the sessions running in it: what git thinks of the
// folder, which worktrees are still checked out, and every conversation that has touched
// it. Opening a session is the point where its transcript takes over the pane.
struct ProjectDetailView: View {
    let projectID: UUID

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
    // Moved on by the rail's Rename, which hands the edit to the header's name.
    @State private var renameRequests = 0

    private var terminalScope: TerminalScope { .project(projectID) }
    private var shortcutScope: ShortcutScope { .project(projectID) }

    var body: some View {
        if let project = store.project(projectID) {
            VStack(spacing: 0) {
                header(project)
                statusStrip(project)
                if store.isMissing(project) { missingFolder(project) }
                RetainedPane(hidden: terminals.isMaximized(terminalScope)) {
                    // The group hands the transition to each page, so whichever one is
                    // chosen lifts in under the tab that chose it.
                    Group { content(project) }
                        .transition(.headerPage(reduceMotion: reduceMotion))
                    if let openRun = shortcuts.output(for: shortcutScope) {
                        ShortcutOutputDrawer(run: openRun) {
                            shortcuts.showOutput(nil, for: shortcutScope)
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
            .motion(terminals.isOpen(terminalScope) ? Motion.reveal : Motion.leave,
                    value: terminals.isOpen(terminalScope))
            // Choosing a tab asks to see it, so a maximized terminal gives the room back.
            .onChange(of: tab) { terminals.setMaximized(false, for: terminalScope) }
            .headerNote(note, top: Theme.headerHeight + Space.md, trailing: Space.xxxl)
            .environment(\.showExternalNote, ExternalNote { text, icon in note.show(text, icon: icon) })
            .environment(\.openShell, OpenShell { directory in
                terminals.openShell(for: terminalScope, directory: directory)
                terminalFocused = true
            })
            .background(TerminalShortcut(scope: terminalScope, directory: project.path,
                                         focusTerminal: $terminalFocused)
                            .disabled(store.isMissing(project)))
            .sheet(item: $shortcutEditor) { request in
                ShortcutEditorView(request: request) { shortcut in
                    shortcuts.saveShortcut(shortcut)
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

    // MARK: - Header

    // Which project this is, and nothing else: its icon, its full name - never cut
    // short - the views it can be read in, and the one action the screen is offering.
    // The state of the folder reads on the strip under this one. The path is only a
    // tooltip: it says the same thing the name does, at four times the length.
    private func header(_ project: Project) -> some View {
        // Asked once for the whole row: it is a stat call, and the row redraws often.
        let missing = store.isMissing(project)
        return HStack(spacing: Space.lg) {
            Button { store.changeSidebarAvatar(forProject: project.id) } label: {
                SidebarIdentityTile(
                    avatar: project.sidebarAvatar,
                    name: project.name,
                    tint: Theme.projectTint(for: project.name))
                    .contentShape(RoundedRectangle(cornerRadius: Radius.control))
            }
            .buttonStyle(.plain)
            .hoverLift(amount: Motion.smallLift)
            .accessibilityLabel("Change \(project.name) icon")
            .appTooltip("Change icon")
            RenameableTitle(name: project.name, tooltip: "Rename \(project.name)",
                            editRequest: renameRequests) { rename(project, to: $0) }
                .layoutPriority(1)

            Spacer(minLength: 12)

            // Held at their natural width so a long project name is what gives way,
            // rather than the controls shrinking until their labels wrap.
            HStack(spacing: Space.lg) {
                HeaderTabToggle(selection: $tab,
                                options: [("Sessions", .sessions),
                                          ("Changes", .changes),
                                          ("Explorer", .explorer)])
                TerminalToggle(isOpen: terminals.isOpen(terminalScope),
                               directory: project.path) {
                    toggleTerminal(directory: project.path)
                }
                .disabled(missing)
                .opacity(missing ? 0.4 : 1)

                if importableCount > 0 && !isFolder(project) {
                    ActionButton(title: "Import sessions", tone: .outlined, size: Typography.Size.detail,
                                 icon: "square.and.arrow.down") {
                        requestSessionImport(project)
                    }
                    .disabled(missing)
                    .help("Bring in \(counted(importableCount, "session")) the agents ran in this folder")
                }

                if !isFolder(project) {
                    ActionButton(title: "New session", tone: .green, size: Typography.Size.detail) {
                        requestNewSession(in: project)
                    }
                    .disabled(missing)
                }
            }
            .fixedSize(horizontal: true, vertical: false)
            .layoutPriority(1)
        }
        .padding(.horizontal, Space.xxxl)
        .headerBand()
    }

    // MARK: - Status strip

    private var git: GitSnapshot? {
        store.project(projectID).flatMap { gitStats.snapshot(at: $0.path) } ?? ownSnapshot
    }

    private func readGit(_ project: Project) async {
        let fresh = await GitInspector.snapshot(at: project.path, lane: .interactive)
        guard !Task.isCancelled else { return }
        ownSnapshot = fresh
        gitStats.store(fresh, at: project.path)
    }

    // Repository state stays beside the project name so the session list remains above
    // the fold.
    private func statusStrip(_ project: Project) -> some View {
        HStack(spacing: Space.lg) {
            if let git, git.state == .ready {
                checkout(git)
            } else {
                // The strip has room for the verdict; the tooltip carries the explanation.
                StatusCaps(text: gitVerdict).appTooltip(gitUnavailable)
            }

            StatusRule()
            shortcutsControl(project)
            if showsBase {
                StatusRule()
                    .transition(.fadeIn)
                baseControl(project)
                    .transition(.fadeIn)
            }

            Spacer(minLength: 12)

            if let git, git.state == .ready { lastCommit(git) }
            InlineLink(title: "Reveal in Finder", size: Typography.Size.detail) { reveal(project) }
                .fixedSize()
                .layoutPriority(1)
        }
        .motion(Motion.reveal, value: showsBase)
        .statusBand(padding: 24)
    }

    // The remote branches are read after the page opens, so the control arrives late.
    private var showsBase: Bool {
        git?.state == .ready && baseOptions?.refs.isEmpty == false
    }

    // Branch, drift and dirtiness as one reading, because they are one question: what
    // state is this checkout in. Ahead and behind only appear when they are not zero -
    // "0 / 0" is a figure that has to be read to learn there is nothing to say. Clicking
    // opens the changes, which is what the reading is about.
    private func checkout(_ git: GitSnapshot) -> some View {
        let dirty = git.files.count
        return Button { tab = .changes } label: {
            HStack(spacing: Space.md) {
                HStack(spacing: Space.xs) {
                    Image(systemName: "arrow.triangle.branch")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text(git.branch.isEmpty ? "detached" : git.branch)
                        .font(Typography.data.weight(.semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                if git.ahead > 0 { drift("arrow.up", count: git.ahead) }
                if git.behind > 0 { drift("arrow.down", count: git.behind) }
                StatusCaps(text: dirty == 0
                               ? "CLEAN"
                               : counted(dirty, "UNCOMMITTED FILE", plural: "UNCOMMITTED FILES"),
                           tint: dirty == 0 ? Color.secondary : Theme.attentionText)
            }
            .fixedSize()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverLift()
        .appTooltip(driftSentence(git))
    }

    private func drift(_ icon: String, count: Int) -> some View {
        HStack(spacing: Space.xxs) {
            Image(systemName: icon)
                .font(.system(size: 8, weight: .bold))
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

    // The commands available to this project, collapsed to a count and a menu. The
    // Shortcuts card on the rail lists them in full, but the rail only shows on the
    // Sessions tab, and the strip keeps them in reach from Changes and Explorer too. A
    // run happens in the project folder, since a project screen is not looking at any
    // one worktree.
    private func shortcutsControl(_ project: Project) -> some View {
        let saved = shortcuts.shortcuts(for: project.id).filter { $0.kind == .command }
        let running = shortcuts.runningCount(of: saved)
        let failed = shortcuts.failureCount(of: saved)
        let tint = running > 0 ? Theme.accent : failed > 0 ? Theme.deletion : Color.secondary
        return HStack(spacing: Space.sm) {
            Image(systemName: "bolt.fill")
                .font(.system(size: 9, weight: .semibold))
            Text(saved.isEmpty ? "Add" : "\(saved.count)")
                .font(Typography.data.weight(.semibold))
            if running > 0 { RunningDot(size: 5) }
        }
        .foregroundStyle(tint)
        .padding(.horizontal, Space.md)
        .frame(height: 20)
        .surface(Theme.card, cornerRadius: Radius.inset,
                 border: running > 0 || failed > 0 ? tint.opacity(0.5) : Theme.border)
        .appMenu { shortcutMenu(project, saved: saved) }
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
        .fixedSize()
        .contentShape(Rectangle())
        .hoverLift()
        .motion(Motion.control, value: shown)
        .appMenu(refreshOnOpen: { await readBaseOptions(project) }) { baseMenu(project) }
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

    @ViewBuilder private func content(_ project: Project) -> some View {
        switch tab {
        case .sessions:
            sessions(project)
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

    // Sessions on the left and what you change about the project on the rail, so its
    // facts and its way into a workspace never need a hover or a menu.
    private func sessions(_ project: Project) -> some View {
        let available = store.standaloneSessions(for: project.id)
        return SettingsRail {
            sessionList(project, sessions: available)
                .arrivesInTurn(0)
        } rail: {
            if messageBoards != nil {
                BoardsRailCard(placeID: project.id, note: note)
                    .arrivesInTurn(1)
            }
            workspacesCard(project)
                .arrivesInTurn(1)
            shortcutsCard(project)
                .arrivesInTurn(2)
            projectCard(project)
                .arrivesInTurn(3)
            Group {
                if isFolder(project) {
                    folderCard(project)
                } else {
                    removalCard(project, sessions: available)
                }
            }
            .transition(.fadeIn)
            .arrivesInTurn(4)
        }
        .motion(Motion.reveal, value: project.kind)
    }

    // A plain folder that a workspace holds without it being a project. It has no
    // sidebar row and no sessions of its own, so the page only reads it and offers to
    // make it a project. It keeps its id, so its workspaces carry on unchanged.
    private func isFolder(_ project: Project) -> Bool {
        project.kind == .folder
    }

    // MARK: - Rail

    // The way into a workspace leads the rail. Converting makes a new workspace the
    // project leads; adding joins one that exists. Either way the project and its
    // sessions stay here.
    private func workspacesCard(_ project: Project) -> some View {
        let memberships = store.workspaces.filter { $0.projectIDs.contains(project.id) }
        return RailCard(title: memberships.isEmpty ? "Work across repositories"
                                                   : "Work on it with other repositories") {
            VStack(alignment: .leading, spacing: Space.lg) {
                WiredSlots {
                    SidebarIdentityTile(avatar: project.sidebarAvatar, name: project.name,
                                        tint: Theme.projectTint(for: project.name))
                }
                Text("Convert \(project.name) into a workspace. It leads as the working directory, and the projects you attach join the same sessions.")
                    .font(Typography.detail)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if !memberships.isEmpty {
                    VStack(alignment: .leading, spacing: Space.xxs) {
                        Text("ALREADY IN")
                            .capsText()
                            .foregroundStyle(.tertiary)
                        ForEach(memberships) { workspace in
                            membershipRow(workspace, project: project)
                                .transition(.fadeIn)
                        }
                    }
                    .motion(Motion.reveal, value: memberships.map(\.id))
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Space.md) { workspaceButtons(project) }
                    VStack(alignment: .leading, spacing: Space.md) { workspaceButtons(project) }
                }
            }
        }
    }

    @ViewBuilder private func workspaceButtons(_ project: Project) -> some View {
        ActionButton(title: "Convert to workspace…", tone: .green, height: ControlHeight.md,
                     size: Typography.Size.detail, icon: "square.stack.3d.up") {
            store.navigation.conversionRequest = project.id
        }
        .fixedSize()
        .disabled(store.isMissing(project))
        ActionButton(title: "Add to a workspace", tone: .outlined, height: ControlHeight.md,
                     size: Typography.Size.detail, disclosure: true)
            .fixedSize()
            .appMenu {
                WorkspaceAddition.menu(for: project, store: store) {
                    store.navigation.conversionRequest = project.id
                }
            }
            .disabled(store.isMissing(project))
    }

    private func membershipRow(_ workspace: ProjectWorkspace, project: Project) -> some View {
        let leads = workspace.leadProjectID == project.id
        return Button { store.selectWorkspace(workspace.id) } label: {
            HStack(spacing: Space.md) {
                SidebarIdentityTile(avatar: workspace.sidebarAvatar, name: workspace.name,
                                    tint: Theme.workspaceTint, stacked: true,
                                    ghostBack: workspace.projectIDs.isEmpty)
                Text(workspace.name)
                    .font(Typography.body.weight(.semibold))
                    .lineLimit(1)
                Spacer(minLength: Space.md)
                MonoChip(text: leads ? "LEAD" : "ATTACHED", size: Typography.Size.micro,
                         tint: leads ? Theme.accent : Theme.secondaryText)
            }
            .padding(.horizontal, Space.sm)
            .padding(.vertical, Space.xs)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverFill(cornerRadius: Radius.control)
        .padding(.horizontal, -Space.sm)
        .accessibilityLabel("Open \(workspace.name), where \(project.name) \(leads ? "leads" : "is attached")")
    }

    // A project screen is not looking at any one worktree, so commands run in the
    // project folder.
    private func shortcutsCard(_ project: Project) -> some View {
        ShortcutsCard(
            entries: shortcuts.shortcuts(for: project.id).map { shortcut in
                ShortcutsCard.Entry(shortcut: shortcut,
                                    run: ShortcutRun(shortcut.id,
                                                     in: shortcut.directory(projectPath: project.path)))
            },
            scope: shortcutScope,
            ownerName: project.name,
            onNew: {
                shortcutEditor = ShortcutEditorRequest(projectID: project.id, projectName: project.name)
            },
            onEdit: { shortcut in
                shortcutEditor = ShortcutEditorRequest(shortcut: shortcut, projectName: project.name)
            })
            .disabled(store.isMissing(project))
    }

    // The facts that used to need a hover or a menu, each beside the action that changes it.
    private func projectCard(_ project: Project) -> some View {
        RailCard(title: "Project") {
            VStack(alignment: .leading, spacing: 0) {
                RailFact(label: "Name", value: project.name) {
                    GlyphButton(icon: "pencil", side: ControlHeight.sm) { renameRequests += 1 }
                        .appTooltip("Rename")
                        .accessibilityLabel("Rename \(project.name)")
                }
                Hairline()
                RailFact(label: "Folder", value: project.collapsedPath, monospaced: true) {
                    GlyphButton(icon: "arrow.up.forward.app", side: ControlHeight.sm) { reveal(project) }
                        .appTooltip("Reveal in Finder")
                        .accessibilityLabel("Reveal \(project.name) in Finder")
                }
                .appTooltip(project.path)
                if showsBase {
                    Hairline()
                    baseFact(project)
                        .transition(.fadeIn)
                }
                if !isFolder(project) {
                    Hairline()
                    cleanupFact(project)
                }
            }
            .motion(Motion.reveal, value: showsBase)
        }
    }

    private func baseFact(_ project: Project) -> some View {
        let own = project.baseBranch
        let shown = own ?? originDefault ?? "origin"
        let missing = own.map { baseOptions?.refs.contains($0) == false } ?? false
        return RailFact(label: "Base branch", value: shown, monospaced: true,
                        valueTint: missing ? Theme.attentionText : .primary) {
            GlyphButton(icon: "chevron.down", side: ControlHeight.sm)
                .appMenu(refreshOnOpen: { await readBaseOptions(project) }) { baseMenu(project) }
                .appTooltip("Change base")
                .accessibilityLabel("Change base branch, \(shown)")
        }
        .motion(Motion.control, value: shown)
    }

    private func cleanupFact(_ project: Project) -> some View {
        let snoozed = project.snoozedUntil.flatMap { ProjectSnooze.isActive($0) ? $0 : nil }
        let value = snoozed.map { "Snoozed until \(ProjectSnooze.wakeDay($0))" }
            ?? "Idle sessions after \(counted(settings.oldSessionDays, "day"))"
        return RailFact(label: "Cleanup", value: value) {
            GlyphButton(icon: "clock", side: ControlHeight.sm) {
                store.snoozeCleanup(forProject: project.id)
                note.show(snoozed == nil ? "Cleanup snoozed for a day" : "Cleanup snoozed one more day",
                          icon: "clock")
            }
            .appTooltip(snoozed == nil ? "Snooze cleanup 1 day" : "Snooze cleanup 1 more day")
            .accessibilityLabel(snoozed == nil ? "Snooze cleanup 1 day" : "Snooze cleanup 1 more day")
        }
    }

    private func removalCard(_ project: Project, sessions: [ChatSession]) -> some View {
        RailCard(title: "Remove project", tone: .danger) {
            HStack(alignment: .center, spacing: Space.lg) {
                Text("Its \(counted(sessions.count, "session")) go. The folder on disk stays.")
                    .font(Typography.detail)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                ActionButton(title: "Remove…", tone: .danger, size: Typography.Size.detail) {
                    ProjectRemoval.confirm(project, in: store, runner: runner, shortcuts: shortcuts,
                                           dialogs: dialogs)
                }
                .fixedSize()
                .accessibilityLabel("Remove \(project.name)")
            }
        }
    }

    private func folderCard(_ project: Project) -> some View {
        RailCard(title: "Plain folder") {
            HStack(alignment: .center, spacing: Space.lg) {
                Text("It has no row in the sidebar and is forgotten once no workspace holds it.")
                    .font(Typography.detail)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                ActionButton(title: "Add to projects", tone: .outlined, size: Typography.Size.detail) {
                    guard store.addProject(at: project.url) != nil else { return }
                    store.selectProject(project.id)
                    note.show("Added \(project.name) to projects", icon: "plus")
                }
                .fixedSize()
                .disabled(store.isMissing(project))
                .accessibilityLabel("Add \(project.name) to projects")
            }
        }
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
        case .notARepo: "NOT A GIT REPOSITORY"
        case .gitMissing: "GIT NOT FOUND"
        case .missingFolder: "FOLDER MISSING"
        case .failed: "GIT COULD NOT READ THIS FOLDER"
        case .ready, nil: "READING…"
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

    private func sessionList(_ project: Project, sessions: [ChatSession]) -> some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            SectionRule(title: "SESSIONS · \(sessions.count)") {
                if !sessions.isEmpty {
                    Text(sessions.map { tone($0) }.tally)
                        .font(Font.mono(Typography.Size.micro))
                        .kerning(0.6)
                        .foregroundStyle(.tertiary)
                }
            }

            if !orphanedWorktrees.isEmpty { orphanedStrip(project) }

            if sessions.isEmpty {
                emptySessions(project)
            } else {
                LazyVStack(spacing: Space.md) {
                    ForEach(sessions) { session in
                        SessionRow(session: session,
                                   tone: tone(session),
                                   branch: branch(session, project: project),
                                   activity: SessionActivity.line(for: session, store: store,
                                                                  runner: runner),
                                   detail: .location(location(session, project: project)),
                                   onOpen: { store.selectSession(session.id) },
                                   menu: { sessionMenu(session, project: project) })
                    }
                }
            }
        }
    }

    private func emptySessions(_ project: Project) -> some View {
        VStack(alignment: .leading, spacing: Space.md) {
            Text("No sessions yet")
                .font(Typography.body.weight(.semibold))
            Text(isFolder(project)
                 ? "Sessions that use this folder live in its workspaces. Add it to projects to start sessions here on its own."
                 : "Start a session when you are ready to work in this project.")
                .font(Typography.body)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if !isFolder(project) {
                HStack(spacing: Space.lg) {
                    ActionButton(title: "Start a new session", tone: .green) {
                        requestNewSession(in: project)
                    }
                    .disabled(store.isMissing(project))
                    if importableCount > 0 {
                        InlineLink(title: "Import \(importableCount) existing sessions") {
                            requestSessionImport(project)
                        }
                        .disabled(store.isMissing(project))
                    }
                }
                .padding(.top, Space.xxs)
            }
        }
        .padding(Space.xl)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Radius.floating).fill(Theme.sunken))
        .overlay(RoundedRectangle(cornerRadius: Radius.floating)
            .stroke(Theme.border, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
    }

    // MARK: - Reading a session

    private func tone(_ session: ChatSession) -> SessionTone {
        SessionTone(session.id, store: store, runner: runner)
    }

    private func location(_ session: ChatSession, project: Project) -> String {
        let path = session.worktreePath ?? project.path
        let count = workingTrees.uncommittedFileCount(at: path)
        let state = count == 0 ? "clean" : "\(count) uncommitted"
        return "\(path.abbreviatedPath) · \(state)"
    }

    private func branch(_ session: ChatSession, project: Project) -> String? {
        session.worktreeBranch ?? GitHead.branch(at: project.path)
    }

    private func sessionMenu(_ session: ChatSession, project: Project) -> [MenuEntry] {
        [
            .item("Open session") { store.selectSession(session.id) },
            SessionTitle.menuEntry(for: session.id, runner: runner, store: store),
            .item(session.isPinned ? "Unpin" : "Pin",
                  icon: session.isPinned ? "pin.slash" : "pin") {
                store.setPinned(!session.isPinned, forSession: session.id)
            },
            SessionUnread.menuEntry(for: session.id, store: store),
            .item("Reveal in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting(
                    [URL(fileURLWithPath: session.worktreePath ?? project.path)])
                showNote("Showed the session folder in Finder")
            },
            .separator,
            .item(session.worktreePath == nil ? "Delete session" : "Remove worktree",
                  kind: .destructive) { confirmRemove(session) }
        ]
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

    private func confirmRemove(_ session: ChatSession) {
        SessionRemoval.confirm(session, in: store, runner: runner,
                               workingTrees: workingTrees, dialogs: dialogs)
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
        showNote("Showed \(project.name) in Finder")
    }

    private func showNote(_ text: String) {
        note.show(text, icon: "arrow.up.forward.app")
    }
}

// One session as a row. Project and Workspace share it, so the two screens cannot drift
// apart on what a session is: state and title on the left, what it is doing and where in
// the middle, and its diff, last activity and menu on the right. The row itself opens the
// session, leaving the scarce trailing space for actions that are not available elsewhere.
struct SessionRow: View {
    // Where the session's files live. A single project says it in one line; a workspace
    // names its first repositories and keeps the complete checkout detail in a tooltip.
    // A session in a workspace with no project always works in the same folder, so its
    // row says which agent runs it instead, beside what it last did.
    enum Detail {
        case location(String)
        case repositories([Repository])
        case agent(AgentKind)
    }

    struct Repository: Identifiable {
        let id: UUID
        let name: String
        let usesWorktree: Bool
        let tint: Theme.ProjectTint
    }

    let session: ChatSession
    let tone: SessionTone
    let branch: String?
    let activity: String
    let detail: Detail
    let onOpen: () -> Void
    let menu: () -> [MenuEntry]

    @State private var hovering = false

    var body: some View {
        if case .agent(let agent) = detail {
            agentRow(agent)
        } else {
            fullRow
        }
    }

    // State, name, who runs it and what it last did, and when. A change count only shows
    // once there is one, and the menu only under the pointer or keyboard focus, so a row
    // nobody has worked in yet reads as one quiet line.
    private func agentRow(_ agent: AgentKind) -> some View {
        HStack(spacing: Space.xl) {
            VStack(alignment: .leading, spacing: Space.xs) {
                stateLine
                titleLine
                HStack(spacing: Space.sm) {
                    RoundedRectangle(cornerRadius: Radius.tag / 2)
                        .fill(agent.tint)
                        .frame(width: Space.md, height: Space.md)
                    Text("\(agent.title) · \(activity)")
                        .font(Typography.detail)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if session.summary.added > 0 || session.summary.removed > 0 {
                DiffPair(added: session.summary.added,
                         removed: session.summary.removed, size: Typography.Size.detail, spacing: Space.sm)
            }
            Text(RelativeTime.stamp(session.lastActivity))
                .font(Typography.data)
                .foregroundStyle(.tertiary)
            GlyphButton(icon: "ellipsis")
                .appMenu(revealedOnHover: hovering, menu)
                .appTooltip("More session actions")
                .accessibilityLabel("Session actions")
        }
        .modifier(RowSurface(tone: tone, hovering: $hovering, onOpen: onOpen, menu: menu))
    }

    private var stateLine: some View {
        HStack(spacing: Space.sm) {
            StateLight(tone: tone)
            Text(tone.word)
                .font(Typography.caps)
                .kerning(0.9)
                .foregroundStyle(tone.colour)
                .contentTransition(.opacity)
        }
    }

    private var titleLine: some View {
        HStack(spacing: Space.sm) {
            Text(session.title)
                .font(Typography.body.weight(.semibold))
                .lineLimit(1)
                .truncationMode(.tail)
            if session.isPinned { PinnedMark() }
        }
    }

    private var fullRow: some View {
        HStack(spacing: Space.xl) {
            VStack(alignment: .leading, spacing: Space.sm) {
                HStack(spacing: Space.sm) {
                    StateLight(tone: tone)
                    Text(tone.word)
                        .font(Typography.caps)
                        .kerning(0.9)
                        .foregroundStyle(tone.colour)
                    if let branch {
                        Text(branch)
                            .font(Font.mono(Typography.Size.micro))
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                HStack(spacing: Space.sm) {
                    Text(session.title)
                        .font(Typography.body.weight(.semibold))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    if session.isPinned { PinnedMark() }
                }
            }
            .frame(minWidth: 220, idealWidth: 280, maxWidth: 320, alignment: .leading)

            VStack(alignment: .leading, spacing: Space.sm) {
                Text(activity)
                    .font(Typography.data)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                switch detail {
                case .location(let text):
                    Text(text)
                        .font(Typography.data)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                case .repositories(let repositories):
                    repositoryDetails(repositories)
                case .agent:
                    EmptyView()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .trailing, spacing: Space.sm) {
                DiffPair(added: session.summary.added,
                         removed: session.summary.removed, size: Typography.Size.detail, spacing: Space.sm)
                Text(RelativeTime.stamp(session.lastActivity))
                    .font(Typography.data)
                    .foregroundStyle(.tertiary)
            }

            // Destructive actions live in the menu: a bare bin in a row is one
            // mis-click from losing a conversation.
            GlyphButton(icon: "ellipsis")
                .appMenu(menu)
                .appTooltip("More session actions")
        }
        .modifier(RowSurface(tone: tone, hovering: $hovering, onOpen: onOpen, menu: menu))
    }

    // The card every session row sits on, and what it does under the pointer and a click.
    private struct RowSurface: ViewModifier {
        let tone: SessionTone
        @Binding var hovering: Bool
        let onOpen: () -> Void
        let menu: () -> [MenuEntry]

        func body(content: Content) -> some View {
            content
                .padding(.horizontal, Space.xl)
                .padding(.vertical, Space.lg)
                .background(RoundedRectangle(cornerRadius: Radius.floating)
                    .fill(hovering ? Theme.field : Theme.card))
                .overlay(RoundedRectangle(cornerRadius: Radius.floating)
                    .stroke(tone.ring, lineWidth: tone.ringWidth))
                .contentShape(RoundedRectangle(cornerRadius: Radius.floating))
                .onTapGesture(perform: onOpen)
                .appContextMenu(menu)
                .accessibilityAction(named: "Open session", onOpen)
                .motion(Motion.hover, value: hovering)
                .onPointerHover { hovering = $0 }
        }
    }

    @ViewBuilder
    private func repositoryDetails(_ repositories: [Repository]) -> some View {
        if repositories.isEmpty {
            Text("No repositories")
                .font(Typography.data)
                .foregroundStyle(.tertiary)
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Space.sm) {
                    ForEach(Array(repositories.prefix(2))) { repository in
                        repositoryChip(repository,
                                       showsMode: hasMixedCheckoutModes(repositories))
                    }
                    if repositories.count > 2 {
                        MonoChip(text: "+\(repositories.count - 2)", size: Typography.Size.micro)
                    }
                    if !hasMixedCheckoutModes(repositories) {
                        Text(checkoutSummary(repositories))
                            .font(Typography.caps)
                            .foregroundStyle(.tertiary)
                            .fixedSize()
                    }
                }
                .fixedSize(horizontal: true, vertical: false)

                HStack(spacing: Space.sm) {
                    ProjectDot(tint: repositories[0].tint, size: 5)
                    Text("\(repositories.count) repositories")
                    Text("·")
                        .foregroundStyle(.tertiary)
                    Text(checkoutSummary(repositories))
                }
                .font(Font.mono(Typography.Size.micro))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)

                Text("\(repositories.count) repositories · \(checkoutSummary(repositories))")
                    .font(Font.mono(Typography.Size.micro))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .appTooltip {
                Tooltip(
                    title: "Repositories in this session",
                    rows: repositories.map {
                        Tooltip.Row(label: $0.name,
                                    value: $0.usesWorktree ? "Worktree" : "Folder")
                    })
            }
        }
    }

    private func repositoryChip(_ repository: Repository, showsMode: Bool) -> some View {
        HStack(spacing: Space.xs) {
            ProjectDot(tint: repository.tint, size: 5)
            Text(repository.name)
                .font(Font.mono(Typography.Size.micro))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
            if showsMode {
                Text("· \(repository.usesWorktree ? "worktree" : "folder")")
                    .font(Typography.caps)
                    .foregroundStyle(.tertiary)
                    .fixedSize()
            }
        }
        .padding(.horizontal, Space.sm)
        .padding(.vertical, Space.xxs)
        .background(RoundedRectangle(cornerRadius: Radius.inset).fill(Theme.field))
        .fixedSize(horizontal: true, vertical: false)
    }

    private func hasMixedCheckoutModes(_ repositories: [Repository]) -> Bool {
        repositories.contains(where: \.usesWorktree)
            && repositories.contains { !$0.usesWorktree }
    }

    private func checkoutSummary(_ repositories: [Repository]) -> String {
        let worktrees = repositories.count(where: \.usesWorktree)
        let folders = repositories.count - worktrees
        if folders == 0 { return counted(worktrees, "worktree") }
        if worktrees == 0 { return counted(folders, "folder") }
        return "\(counted(worktrees, "worktree")) · \(counted(folders, "folder"))"
    }
}
