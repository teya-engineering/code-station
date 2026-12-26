import AppKit
import SwiftUI
import StationCore

// One multi-project conversation. The structure carries the meaning: the lead project is
// the working directory and the others are indented under it, so nothing has to say in
// words which folder the agent will actually run in.
struct WorkspaceDetailView: View {
    let workspaceID: UUID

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
    // The project row under the pointer. Only one row can be hovered, so the id is
    // enough and each row does not need state of its own.
    @State private var hoveredProjectID: UUID?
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
    @State private var lifeCardWashes = 0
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
            VStack(spacing: 0) {
                header(workspace)
                statusStrip(workspace)
                RetainedPane(hidden: terminals.isMaximized(terminalScope)
                             && terminalDirectory(workspace) != nil) {
                    content(workspace)
                        .transition(.headerPage(reduceMotion: reduceMotion))
                    if let openRun = shortcuts.output(for: shortcutScope) {
                        ShortcutOutputDrawer(run: openRun) {
                            shortcuts.showOutput(nil, for: shortcutScope)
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
            .headerNote(note, top: Theme.headerHeight + Space.md, trailing: Space.xxxl)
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
                ShortcutEditorView(request: request) { shortcut in
                    shortcuts.saveShortcut(shortcut)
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

    // MARK: - Header

    // The same two rows every screen has: the name on its own up here, and what the
    // workspace is in - which folder the agent runs in, how its checkouts are doing -
    // on the strip under it.
    private func header(_ workspace: ProjectWorkspace) -> some View {
        let line = lifeLine(workspace)
        let temporary = workspace.removeWhenEmptyAfterDays != nil
        let justKept = justKept(workspace)
        return HStack(spacing: Space.lg) {
            Button { store.changeSidebarAvatar(forWorkspace: workspace.id) } label: {
                SidebarIdentityTile(
                    avatar: workspace.sidebarAvatar,
                    name: workspace.name,
                    tint: Theme.workspaceTint,
                    stacked: true,
                    ghostBack: workspace.projectIDs.isEmpty,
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

            RenameableTitle(name: workspace.name) { rename(workspace, to: $0) }
                .layoutPriority(2)

            // The name keeps its room first: in a narrow header the pill gives up its
            // sentence and keeps only the days.
            ViewThatFits(in: .horizontal) {
                lifePill(workspace, line: line, compact: false)
                lifePill(workspace, line: line, compact: true)
            }
            .layoutPriority(1)

            Spacer(minLength: Space.lg)

            HStack(spacing: Space.lg) {
                // Both shells land in the same folder the drawer uses.
                // A workspace with no project makes its own folder on the first click.
                let shellBlocked = hasMissingProjects(workspace)
                    || (workspace.leadProjectID == nil && !workspace.projectIDs.isEmpty)
                TerminalToggle(isOpen: terminals.isOpen(terminalScope),
                               directory: terminalDirectory(workspace) ?? "") {
                    toggleTerminal(workspace)
                }
                .disabled(shellBlocked)
                .opacity(shellBlocked ? 0.4 : 1)

                ActionButton(title: "New session", tone: .green, size: Typography.Size.detail) {
                    creatingSession = workspace
                }
                .disabled(hasMissingProjects(workspace))
            }
            .fixedSize(horizontal: true, vertical: false)
            .layoutPriority(1)
        }
        .padding(.horizontal, Space.xxxl)
        .headerBand()
    }

    // MARK: - Status strip

    // What a workspace is, in the order the questions come: how many repositories it
    // groups, which of them the agent actually runs in, and whether those checkouts are
    // where they should be. The verdict is the same one the rows below wear, gathered
    // into a single word so the page does not have to be scanned to learn that one
    // repository has drifted.
    //
    // Every reading here keeps its full width, so together they can be wider than the
    // window. When they do not fit, the strip drops readings from the right instead of
    // pushing the page wider than the window. What it drops is also on the rows
    // below: each row has its own chips and a Reveal in Finder item in its menu.
    private func statusStrip(_ workspace: ProjectWorkspace) -> some View {
        let lead = store.lead(of: workspace)
        return ViewThatFits(in: .horizontal) {
            statusReadings(workspace, lead: lead, verdicts: true, revealLink: true)
            statusReadings(workspace, lead: lead, verdicts: true, revealLink: false)
            statusReadings(workspace, lead: lead, verdicts: false, revealLink: false)
        }
        .statusBand(padding: 24)
    }

    private func statusReadings(_ workspace: ProjectWorkspace, lead: Project?,
                                verdicts: Bool, revealLink: Bool) -> some View {
        HStack(spacing: Space.lg) {
            StatusCaps(text: "WORKSPACE · \(memberTally(workspace))",
                       tint: Theme.workspaceTint.ink)
                .contentTransition(.numericText())
                .motion(Motion.pop, value: workspace.projectIDs.count)
            StatusRule()
            if let lead {
                leadTag(lead)
            } else {
                StatusCaps(text: "WORKS IN")
                StatusValue(text: "Its own folder")
                    .appTooltip(workspace.projectIDs.isEmpty
                                ? "With no project, each session works in a folder made for this workspace."
                                : "No project leads. Each session works in a folder made for this workspace, with its projects attached for context.")
                if verdicts, let home = ownFolder(workspace) {
                    StatusRule()
                    StatusValue(text: home.collapsedPath, truncation: .middle)
                }
            }
            if verdicts {
                freshnessVerdict(workspace)
                uncommittedVerdict(workspace)
            }
            Spacer(minLength: 12)

            if revealLink, let lead {
                InlineLink(title: "Reveal lead in Finder", size: Typography.Size.detail) { reveal(lead) }
                    .fixedSize()
                    .layoutPriority(1)
            } else if revealLink, let home = ownFolder(workspace) {
                InlineLink(title: "Reveal in Finder", size: Typography.Size.detail) {
                    NSWorkspace.shared.activateFileViewerSelecting([home.url])
                    showNote("Showed the workspace's folder in Finder")
                }
                .fixedSize()
                .layoutPriority(1)
            }
        }
    }

    // How long the workspace lives, in one line beside its name. It is a way to the card
    // that sets the rule, not a second control: a click washes the card and hands its
    // switch the keyboard.
    private func lifePill(_ workspace: ProjectWorkspace,
                          line: EmptyWorkspaceSweep.LifeLine?, compact: Bool) -> some View {
        let days = workspace.removeWhenEmptyAfterDays
        let finalHour = line?.isFinalHour == true
        let ink = finalHour ? Theme.attentionText : days == nil ? Color.secondary : Theme.workspaceTint.ink
        let text = compact ? WorkspaceLifetime.shortHeadline(days: days, line: line)
                           : WorkspaceLifetime.headline(days: days, line: line)
        return Button {
            lifeCardWashes += 1
            lifeSwitchFocused = true
        } label: {
            HStack(spacing: Space.xs) {
                Image(systemName: days == nil ? "checkmark.seal" : "hourglass")
                    .font(Typography.caption.weight(.semibold))
                    .contentTransition(.symbolEffect(.replace))
                Text(text)
                    .font(Typography.label)
                    .lineLimit(1)
                    .contentTransition(.numericText())
            }
            .foregroundStyle(ink)
            .padding(.horizontal, Space.md)
            .frame(height: ControlHeight.sm)
            .background(Capsule().fill(finalHour ? Theme.attention.opacity(0.16)
                                       : days == nil ? Theme.field : Theme.workspaceTint.fill))
            .contentShape(Capsule())
            .motion(Motion.control, value: text)
            .motion(Motion.control, value: finalHour)
        }
        .buttonStyle(.plain)
        .hoverLift()
        .fixedSize()
        .accessibilityLabel(line?.text ?? WorkspaceLifetime.headline(days: days, line: line))
        .accessibilityHint("Shows the lifetime setting.")
        .appTooltip("Change how long this workspace lives")
    }

    // The folder made for a workspace with no member. It exists only once a session has
    // needed it, so until then there is no path to show.
    private func ownFolder(_ workspace: ProjectWorkspace) -> Project? {
        guard workspace.projectIDs.isEmpty else { return nil }
        return workspace.homeProjectID.flatMap(store.project)
    }

    // How many projects and plain folders the workspace holds, in the strip's capitals.
    private func memberTally(_ workspace: ProjectWorkspace) -> String {
        let members = workspace.projectIDs.compactMap(store.project)
        let folders = members.count { $0.kind == .folder }
        let projects = members.count - folders
        guard !members.isEmpty else { return "NO PROJECTS" }
        return [projects > 0 ? counted(projects, "project") : nil,
                folders > 0 ? counted(folders, "folder") : nil]
            .compactMap { $0 }.joined(separator: " · ").uppercased()
    }

    // The lead project reads as a path into it rather than as a label: it is the folder
    // every session here starts in, and it is the one row on this screen worth leaving
    // for.
    private func leadTag(_ project: Project) -> some View {
        let branch = freshness[project.id]?.currentBranch
        return Button { open(project) } label: {
            HStack(spacing: Space.sm) {
                ProjectDot(tint: Theme.projectTint(for: project.name), size: 7)
                Text(project.name)
                    .font(Typography.data.weight(.semibold))
                    .lineLimit(1)
                    .layoutPriority(1)
                if let branch {
                    StatusDot()
                    StatusValue(text: branch, truncation: .middle)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverLift()
        .appTooltip("\(project.name) is the working directory here. Open it.")
    }

    // One word for the whole workspace: what the chips on the rows below add up to.
    @ViewBuilder private func freshnessVerdict(_ workspace: ProjectWorkspace) -> some View {
        let repositories = workspace.projectIDs.compactMap(store.project).filter(\.isGitRepository)
        let reports = repositories.compactMap { freshness[$0.id] }
        if !updating.isEmpty {
            StatusCaps(text: "UPDATING…")
        } else if reports.count == repositories.count, !reports.isEmpty {
            let stale = reports.count(where: \.isStale)
            StatusCaps(text: stale == 0
                           ? "ALL UP TO DATE"
                           : "\(stale) OF \(reports.count) NOT UP TO DATE",
                       tint: stale == 0 ? Theme.addition : Theme.attentionText)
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
            StatusCaps(text: "\(dirty) WITH UNCOMMITTED WORK", tint: Theme.attentionText)
                .appTooltip("The rows below say which. A worktree session starts from the last commit, so this work stays in the project folder.")
        }
    }

    // MARK: - Body

    // Sessions on the left and what you change about the workspace on the rail, so the
    // lifetime, the projects and the way out stay on screen however many sessions there are.
    private func content(_ workspace: ProjectWorkspace) -> some View {
        let sessions = store.sessions(in: workspace.id)

        return SettingsRail(revealID: Self.lifetimeSection, revealTrigger: lifeCardWashes) {
            VStack(alignment: .leading, spacing: Space.xxl) {
                if hasMissingProjects(workspace) { missingFolders(workspace) }
                sessionList(workspace, sessions: sessions)
                    .arrivesInTurn(0)
            }
        } rail: {
            if messageBoards != nil {
                BoardsRailCard(placeID: workspace.id, note: note)
                    .arrivesInTurn(1)
            }
            lifetime(workspace)
                .id(Self.lifetimeSection)
                .arrivesInTurn(1)
            projects(workspace)
                .arrivesInTurn(2)
            shortcutsCard(workspace)
                .arrivesInTurn(3)
            removal(workspace, sessions: sessions)
                .arrivesInTurn(4)
        }
    }

    private static let lifetimeSection = "lifetime"

    // A shared shortcut shows once and runs where sessions here start: the lead, or the
    // workspace's own folder when nothing leads. A project's own shortcut runs in that
    // project, so with more than one project its row names which. The own folder is only
    // read here, never made, since drawing the page should not create a folder on disk.
    private func shortcutsCard(_ workspace: ProjectWorkspace) -> some View {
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

    private func projects(_ workspace: ProjectWorkspace) -> some View {
        let lead = store.lead(of: workspace)
        let attached = workspace.projectIDs
            .filter { $0 != workspace.leadProjectID }
            .compactMap(store.project)

        return RailCard(title: "Projects") {
            RailReading(text: "\(workspace.projectIDs.count)")
                .motion(Motion.pop, value: workspace.projectIDs.count)
        } content: {
            VStack(alignment: .leading, spacing: Space.md) {
                if let lead {
                    leadRow(lead, workspace: workspace)
                        .transition(.fadeIn)
                } else {
                    Text(attached.isEmpty
                         ? "No projects yet. Sessions here work in a folder of the workspace's own, with your MCP servers and skills."
                         : "No project leads. Sessions work in the workspace's own folder, with these attached for context.")
                        .font(Typography.detail)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .transition(.fadeIn)
                }

                VStack(alignment: .leading, spacing: Space.xs) {
                    ForEach(attached) { project in
                        attachedRow(project, workspace: workspace)
                            .transition(.fold)
                    }
                    addProjectRow(workspace)
                }
                .motion(Motion.reveal, value: workspace.projectIDs)
                .padding(.leading, lead == nil ? 0 : Space.lg)
                .overlay(alignment: .leading) {
                    if lead != nil { Rectangle().fill(Theme.border).frame(width: 1.5) }
                }
            }
            // Giving up the lead moves no project, so the rows are told to move by it.
            .motion(Motion.reveal, value: workspace.worksInOwnFolder)
        }
    }

    private func leadRow(_ project: Project, workspace: ProjectWorkspace) -> some View {
        memberRow(project, workspace: workspace, isLead: true)
    }

    private func attachedRow(_ project: Project, workspace: ProjectWorkspace) -> some View {
        memberRow(project, workspace: workspace, isLead: false)
            .padding(.leading, Space.md)
    }

    // One project on the rail: its tile and name, where its checkout stands, and how new
    // sessions check it out. The rest of what can be done to it is in its menu, which
    // shows under the pointer.
    private func memberRow(_ project: Project, workspace: ProjectWorkspace, isLead: Bool) -> some View {
        let hovered = hoveredProjectID == project.id
        return HStack(spacing: Space.sm) {
            ProjectTileView(name: project.name,
                            tint: Theme.projectTint(for: project.name),
                            side: ControlHeight.md)

            VStack(alignment: .leading, spacing: Space.xxs) {
                nameLine(project, workspace: workspace, spacing: Space.sm, isLead: isLead) {
                    Text(project.name)
                        .font(Typography.body.weight(.semibold))
                        .lineLimit(1)
                }
                checkoutLine(project, workspace: workspace)
            }

            Spacer(minLength: 0)

            checkoutControl(project, workspace: workspace, height: ControlHeight.sm)
            GlyphButton(icon: "ellipsis", side: ControlHeight.sm)
                .appMenu(revealedOnHover: hovered) { projectMenu(project, workspace: workspace, isLead: isLead) }
                .appTooltip("More project actions")
                .accessibilityLabel("\(project.name) actions")
        }
        .padding(.horizontal, Space.sm)
        .padding(.vertical, Space.sm)
        .background(RoundedRectangle(cornerRadius: Radius.control)
            .fill(hovered ? Theme.field : .clear))
        .contentShape(RoundedRectangle(cornerRadius: Radius.control))
        .onTapGesture { open(project) }
        .appContextMenu { projectMenu(project, workspace: workspace, isLead: isLead) }
        .motion(Motion.hover, value: hoveredProjectID)
        .onPointerHover { hovering(project, $0) }
        .appTooltip("Open \(project.name)")
        .padding(.horizontal, -Space.sm)
    }

    // The branch and the chips about the checkout. In the narrow rail the branch goes
    // first, then the freshness chip, since the strip and the tooltips say the same.
    private func checkoutLine(_ project: Project, workspace: ProjectWorkspace) -> some View {
        let branch = freshness[project.id]?.currentBranch ?? GitHead.branch(at: project.path)
        let branchText = branch.map {
            Text($0)
                .font(Typography.data)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize()
        }
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: Space.sm) {
                branchText
                freshnessChip(project)
                uncommittedChip(project, workspace: workspace)
            }
            HStack(spacing: Space.sm) {
                freshnessChip(project)
                uncommittedChip(project, workspace: workspace)
            }
            HStack(spacing: Space.sm) {
                uncommittedChip(project, workspace: workspace)
            }
            HStack(spacing: Space.sm) {
                branchText
            }
        }
    }

    // The chips keep their full width, so in a narrow pane they are dropped from the end
    // rather than pushing the page wider than the window. The lead chip goes first, since
    // the indent already says which project leads. A missing folder is always shown.
    private func nameLine<Name: View>(_ project: Project, workspace: ProjectWorkspace,
                                      spacing: CGFloat, isLead: Bool,
                                      @ViewBuilder name: () -> Name) -> some View {
        let name = name()
        let missing = store.isMissing(project)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: spacing) {
                name
                if project.kind == .folder {
                    MonoChip(text: "FOLDER", size: Typography.Size.micro, tint: Theme.secondaryText)
                }
                if isLead {
                    MonoChip(text: "LEAD", size: Typography.Size.micro, tint: Theme.accent)
                        .appTooltip("The lead is the working directory. Defaults can still be changed per session.")
                }
                if missing { MonoChip(text: "MISSING", size: Typography.Size.micro, tint: Theme.deletion) }
            }
            HStack(spacing: spacing) {
                name
                if missing { MonoChip(text: "MISSING", size: Typography.Size.micro, tint: Theme.deletion) }
            }
        }
    }

    private func hovering(_ project: Project, _ isInside: Bool) {
        if isInside {
            hoveredProjectID = project.id
        } else if hoveredProjectID == project.id {
            hoveredProjectID = nil
        }
    }

    // Leaving a workspace for one of its projects means leaving the rail's place in the
    // list as well, so the project screen opens with its row scrolled into view.
    private func open(_ project: Project) {
        store.selectProject(project.id, revealingInSidebar: true)
    }

    // Answers "is this project on main and up to date?" at a glance, next to the name.
    // Nothing shows until the first report lands, so a repository never wears a verdict
    // that is really just "still reading". The tooltip carries the full sentence.
    // A chip that has something to complain about opens a menu offering the fix.
    @ViewBuilder private func freshnessChip(_ project: Project) -> some View {
        if updating.contains(project.id) {
            HStack(spacing: Space.xs) {
                LoopSpinner(size: 10)
                Text("UPDATING…")
                    .font(Typography.caps)
                    .kerning(0.6)
                    .foregroundStyle(.secondary)
            }
            .transition(.fadeIn)
        } else if let report = freshness[project.id] {
            Group {
                if !report.onDefaultBranch, let expected = report.defaultBranch {
                    MonoChip(text: "NOT ON \(expected.uppercased())", size: Typography.Size.micro,
                             tint: Theme.attention)
                        .hoverLift()
                        .appMenu { freshenMenu(project, report: report) }
                } else if report.behind > 0 {
                    MonoChip(text: "\(report.behind) BEHIND", size: Typography.Size.micro, tint: Theme.attention)
                        .hoverLift()
                        .appMenu { freshenMenu(project, report: report) }
                } else {
                    MonoChip(text: "UP TO DATE", size: Typography.Size.micro, tint: Theme.addition)
                }
            }
            .appTooltip(report.isStale
                        ? report.explanation + " Click to bring the checkout up to date."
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
        return [.item("Pull \(counted(report.behind, "commit"))",
                      subtitle: "Fast-forward pull from \(report.remoteRef ?? "origin").") {
            freshen(project, report: report)
        }]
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
                .appMenu {
                    [.item("Worktree", checked: worktree,
                           subtitle: "A checkout of its own for each session.") {
                        store.setUsesWorktree(true, for: project.id, inWorkspace: workspace.id)
                    },
                     .item("Project folder", checked: !worktree,
                           subtitle: "Work directly in the folder as it is checked out.") {
                        store.setUsesWorktree(false, for: project.id, inWorkspace: workspace.id)
                    }]
                }
        } else {
            Text("Project folder")
                .font(Typography.label)
                .foregroundStyle(.tertiary)
                .frame(height: height)
                .appTooltip("Not a git repository, so there are no worktrees to make.")
        }
    }

    private func addProjectRow(_ workspace: ProjectWorkspace) -> some View {
        HStack(spacing: Space.sm) {
            Image(systemName: "plus")
                .font(Typography.caption.weight(.semibold))
            Text("Add project or folder")
                .font(Typography.body.weight(.semibold))
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .foregroundStyle(Theme.accent)
        .padding(.horizontal, Space.lg)
        .padding(.vertical, Space.md)
        .dashedSlot(Theme.border, cornerRadius: Radius.card)
        .contentShape(RoundedRectangle(cornerRadius: Radius.card))
        .hoverFill(cornerRadius: Radius.card)
        .appMenu { addMenu(workspace) }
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
            })
        } else {
            entries.append(.item("Make lead") {
                store.setLeadProject(project.id, inWorkspace: workspace.id)
            })
        }
        entries.append(.separator)
        entries.append(.item("Remove from workspace", kind: .destructive) {
            store.removeProject(project.id, fromWorkspace: workspace.id)
        })
        return entries
    }

    // MARK: - Sessions

    private func sessionList(_ workspace: ProjectWorkspace,
                             sessions: [ChatSession]) -> some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            SectionRule(title: "SESSIONS · \(sessions.count)") {
                if !sessions.isEmpty {
                    Text(sessions.map { tone($0) }.tally)
                        .font(Font.mono(Typography.Size.micro))
                        .kerning(0.6)
                        .foregroundStyle(.tertiary)
                }
            }

            if sessions.isEmpty {
                VStack(alignment: .leading, spacing: Space.sm) {
                    Text("No sessions yet")
                        .font(Typography.body.weight(.semibold))
                    Text(workspace.projectIDs.isEmpty
                         ? "Start one with New session. It works in this workspace's own folder."
                         : "The checkout choices beside this are what the first session will start with.")
                        .font(Typography.body)
                        .foregroundStyle(.secondary)
                }
                .padding(Space.xl)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: Radius.floating).fill(Theme.sunken))
                .overlay(RoundedRectangle(cornerRadius: Radius.floating)
                    .stroke(Theme.border, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
            } else {
                LazyVStack(spacing: Space.md) {
                    ForEach(sessions) { session in
                        SessionRow(session: session,
                                   tone: tone(session),
                                   branch: nil,
                                   activity: SessionActivity.line(for: session, store: store,
                                                                  runner: runner),
                                   detail: .repositories(repositories(session)),
                                   onOpen: { store.selectSession(session.id) },
                                   menu: { sessionMenu(session) })
                    }
                }
            }
        }
    }

    // The row shows a compact repository summary. It keeps the mode on each value so the
    // full mapping remains available when a workspace mixes worktrees and plain folders.
    private func repositories(_ session: ChatSession) -> [SessionRow.Repository] {
        store.checkoutProjects(for: session).compactMap { checkout in
            guard let project = store.project(checkout.projectID) else { return nil }
            return SessionRow.Repository(
                id: project.id,
                name: project.name.lowercased(),
                usesWorktree: checkout.worktreePath != nil,
                tint: Theme.projectTint(for: project.name))
        }
    }

    private func tone(_ session: ChatSession) -> SessionTone {
        SessionTone(session.id, store: store, runner: runner)
    }

    private func sessionMenu(_ session: ChatSession) -> [MenuEntry] {
        [
            .item("Open session") { store.selectSession(session.id) },
            SessionTitle.menuEntry(for: session.id, runner: runner, store: store),
            .item(session.isPinned ? "Unpin" : "Pin",
                  icon: session.isPinned ? "pin.slash" : "pin") {
                store.setPinned(!session.isPinned, forSession: session.id)
            },
            SessionUnread.menuEntry(for: session.id, store: store),
            .separator,
            .item("Delete session", kind: .destructive) { confirmRemove(session) }
        ]
    }

    private func confirmRemove(_ session: ChatSession) {
        SessionRemoval.confirm(session, in: store, runner: runner,
                               workingTrees: workingTrees, dialogs: dialogs)
    }

    // MARK: - Lifetime

    // First on the rail, so the rule is on screen however many sessions there are.
    private func lifetime(_ workspace: ProjectWorkspace) -> some View {
        let line = lifeLine(workspace)
        let days = workspace.removeWhenEmptyAfterDays
        return RailCard(title: "Lifetime") {
            RailReading(text: days.map { counted($0, "day") } ?? "Kept for good",
                        tint: line?.isFinalHour == true ? Theme.attentionText : .secondary)
        } content: {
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
        .background {
            // One green ripple when the workspace is kept for good.
            Color.clear
                .washes(on: keptRipples, colour: Theme.addition, strength: 0.25,
                        cornerRadius: Radius.floating, outset: 0)
        }
        .washes(on: lifeCardWashes, strength: 0.3, cornerRadius: Radius.floating, outset: 0)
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

    // The way out of a workspace, last on the rail rather than in the header, so it is
    // never the button next to the one that starts work.
    private func removal(_ workspace: ProjectWorkspace,
                         sessions: [ChatSession]) -> some View {
        let members = workspace.projectIDs.compactMap(store.project)
        let folders = members.count { $0.kind == .folder }
        // With nothing in it there is nothing to say stays. A mix is not counted out: the
        // dialog behind the button names each one.
        let noun = folders == 0 ? "project" : "folder"
        let kept = members.isEmpty ? ""
            : folders > 0 && folders < members.count ? " What it holds stays."
            : members.count == 1 ? " Its \(noun) stays."
            : " Its \(noun)s stay."
        return RailCard(title: "Delete workspace", tone: .danger) {
            HStack(alignment: .center, spacing: Space.lg) {
                Text("\(counted(sessions.count, "session")) and their worktrees go.\(kept)")
                    .font(Typography.detail)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                ActionButton(title: "Delete…", tone: .danger, size: Typography.Size.detail) {
                    WorkspaceRemoval.confirm(workspace, in: store, runner: runner, dialogs: dialogs)
                }
                .fixedSize()
                .accessibilityLabel("Delete \(workspace.name)")
            }
        }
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
        guard let before = WorkspaceAddition.add(projectID, to: workspace.id, store: store) else { return }
        store.navigation.workspaceAddition = AddedToWorkspace(projectID: projectID, before: before)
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
