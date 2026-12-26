import SwiftUI
import StationCore

struct OverviewSessionQuery {
    enum Filter: String, CaseIterable {
        case all = "All sessions"
        case changed = "With changes"
        case unchanged = "Without changes"
        case pinned = "Pinned"
        case unread = "Unread"
    }

    enum Column: String {
        case title = "Session"
        case changes = "Changes"
        case lastActive = "Last active"
    }

    static let pageSize = 5
    var page = 1
    var text = "" { didSet { page = 1 } }
    var filter = Filter.all { didSet { page = 1 } }
    private(set) var column = Column.lastActive
    private(set) var descending = true

    mutating func sort(by newColumn: Column) {
        descending = column == newColumn ? !descending : newColumn != .title
        column = newColumn
        page = 1
    }

    func results(in sessions: [ChatSession], unread: (UUID) -> Bool,
                 details: (ChatSession) -> String) -> (window: PageWindow, rows: ArraySlice<ChatSession>) {
        let term = text.trimmed
        let matches = sessions.filter { session in
            let changes = session.summary.added + session.summary.removed
            switch filter {
            case .changed where changes == 0, .unchanged where changes > 0: return false
            case .pinned where !session.isPinned: return false
            case .unread where !unread(session.id): return false
            default: break
            }
            return term.isEmpty || session.title.localizedStandardContains(term)
                || details(session).localizedStandardContains(term)
        }.sorted { first, second in
            if first.isPinned != second.isPinned { return first.isPinned }
            let (a, b) = descending ? (second, first) : (first, second)
            switch column {
            case .title: return a.title.localizedStandardCompare(b.title) == .orderedAscending
            case .changes: return a.summary.added + a.summary.removed < b.summary.added + b.summary.removed
            case .lastActive: return a.lastActivity < b.lastActivity
            }
        }
        let window = PageWindow(total: matches.count, page: page, size: Self.pageSize)
        return (window, matches[window.range])
    }
}

struct OverviewSessionTable<EmptyActions: View>: View {
    let sessions: [ChatSession]
    let metrics: SessionOverviewMetrics
    var project: Project?
    var folderBranch: String?
    let emptyDetail: String
    @ViewBuilder let emptyActions: EmptyActions

    @Environment(\.showExternalNote) private var showNote
    @Environment(ProjectStore.self) private var store
    @Environment(SessionRunner.self) private var runner
    @Environment(WorkingTreeWatch.self) private var workingTrees
    @Environment(DialogPresenter.self) private var dialogs
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var query = OverviewSessionQuery()
    @State private var travel: Edge?
    @FocusState private var searching: Bool

    var body: some View {
        let (window, rows) = query.results(in: sessions, unread: store.isUnread) { session in
            if let project {
                return [activity(session), branch(for: session), session.worktreePath ?? project.path]
                    .compactMap { $0 }.joined(separator: " ")
            }
            let names = store.checkoutProjects(for: session).compactMap { checkout -> String? in
                guard let project = store.project(checkout.projectID) else { return nil }
                return project.kind == .workspaceHome ? "Own folder" : project.name
            }
            return ([activity(session)] + names).joined(separator: " ")
        }
        VStack(spacing: metrics.titleGap) {
            SheetTitle(name: "Sessions", count: window.total, showsZero: true) {
                if project != nil, !metrics.stacked, !sessions.isEmpty, window.total == sessions.count {
                    ViewThatFits(in: .horizontal) {
                        Text(sessions.map { SessionTone($0.id, store: store, runner: runner) }.tally)
                            .font(.mono(Typography.Size.micro))
                            .foregroundStyle(.secondary)
                            .fixedSize()
                            .contentTransition(.numericText())
                        Color.clear.frame(width: 0)
                    }
                    .transition(.fadeIn)
                }
                search
                filter
            }
            .motion(Motion.control, value: window.total == sessions.count)
            VStack(spacing: 0) {
                if rows.isEmpty {
                    empty(noSessions: sessions.isEmpty)
                        .transition(.fadeIn)
                } else {
                    columns.transition(.fadeIn)
                    VStack(spacing: 0) {
                        ForEach(Array(rows.enumerated()), id: \.element.id) { index, session in
                            row(session)
                                .overlay(alignment: .top) { if index > 0 { Hairline() } }
                                .transition(.listRow(index: index, from: travel, reduceMotion: reduceMotion))
                        }
                    }
                    .frame(minHeight: window.last > 1 ? metrics.rowHeight * CGFloat(OverviewSessionQuery.pageSize) : nil,
                           alignment: .top)
                    if window.last > 1 {
                        CompactPager(window: window, items: "sessions", compact: metrics.stacked) { page in
                            travel = page > window.page ? .trailing : .leading
                            query.page = page
                        }
                        .padding(.horizontal, metrics.rowInset)
                        .frame(height: metrics.pagerHeight)
                        .background(Theme.sunken)
                        .overlay(alignment: .top) { Hairline() }
                        .transition(.fadeIn)
                    }
                }
            }
            .motion(Motion.flightAcross(), value: rows.map(\.id))
            .followingContentHeight()
            .clipShape(RoundedRectangle(cornerRadius: Radius.card))
            .cardSurface()
        }
        .onChange(of: window) { _, current in
            if query.page != current.page { query.page = current.page }
            let count = current.last > 1 ? current.reading + " sessions" : counted(current.total, "session")
            AccessibilityNotification.Announcement(count).post()
        }
    }

    private var search: some View {
        HStack(spacing: Space.sm) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Search sessions", text: Binding(get: { query.text }, set: {
                travel = nil
                query.text = $0
            }))
                .textFieldStyle(.plain)
                .focused($searching)
                .onExitCommand(perform: clearFilters)
                .accessibilityLabel("Search sessions")
            if !query.text.isEmpty {
                GlyphButton(icon: "xmark", side: ControlHeight.xs) {
                    travel = nil
                    query.text = ""
                    searching = true
                }
                .accessibilityLabel("Clear search")
                .transition(.fadeIn)
            }
        }
        .font(Typography.detail)
        .padding(.horizontal, Space.md)
        .frame(width: metrics.searchWidth, height: ControlHeight.md)
        .fieldSurface()
        .overlay(FocusRingStroke(focused: searching))
        .motion(Motion.hover, value: query.text.isEmpty)
    }

    private var filter: some View {
        let active = query.filter != .all
        let label = active ? query.filter.rawValue : "Filter"
        return Group {
            if metrics.stacked {
                GlyphButton(icon: "slider.horizontal.3", active: active, raised: true)
            } else {
                ActionButton(title: label, tone: active ? .toolbar(selected: true) : .outlined,
                             height: ControlHeight.md, icon: "slider.horizontal.3")
            }
        }
        .appMenu(showsFocusRing: true) {
            OverviewSessionQuery.Filter.allCases.map { option in
                .item(option.rawValue, checked: option == query.filter) {
                    travel = nil
                    query.filter = option
                }
            }
        }
        .motion(Motion.control, value: query.filter)
        .accessibilityLabel("Filter sessions")
        .accessibilityValue(query.filter.rawValue)
        .appTooltip(query.filter.rawValue)
    }

    private func clearFilters() {
        travel = nil
        query.text = ""
        query.filter = .all
        searching = true
    }

    private var columns: some View {
        HStack(spacing: metrics.gap) {
            sortButton(.title).frame(maxWidth: .infinity, alignment: .leading)
            if !metrics.stacked {
                Text(project == nil ? "Projects" : "Checkout")
                    .frame(width: metrics.repositoryWidth, alignment: .leading)
                Text("Status").frame(width: metrics.statusWidth, alignment: .leading)
            }
            if !metrics.narrow {
                sortButton(.changes).frame(width: metrics.changesWidth, alignment: .leading)
            }
            sortButton(.lastActive).frame(width: metrics.dateWidth, alignment: .trailing)
            Color.clear.frame(width: metrics.menuWidth)
        }
        .font(Typography.caption.weight(.semibold))
        .foregroundStyle(.secondary)
        .padding(.horizontal, metrics.rowInset)
        .frame(height: metrics.labelHeight)
        .background(Theme.sunken)
        .overlay(alignment: .bottom) { Hairline() }
    }

    private func sortButton(_ column: OverviewSessionQuery.Column) -> some View {
        let selected = query.column == column
        return Button {
            travel = nil
            query.sort(by: column)
        } label: {
            HStack(spacing: Space.xs) {
                Text(column.rawValue)
                if selected {
                    Image(systemName: query.descending ? "arrow.down" : "arrow.up")
                        .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                        .transition(.fadeIn)
                }
            }
            .frame(height: ControlHeight.sm)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverLift()
        .controlFocusRing()
        .motion(Motion.control, value: selected)
        .motion(Motion.control, value: query.descending)
        .accessibilityLabel("Sort by \(column.rawValue)")
        .accessibilityValue(selected ? (query.descending ? "Descending" : "Ascending") : "Unsorted")
    }

    private func empty(noSessions: Bool) -> some View {
        PaneMessage(icon: noSessions ? "square.stack.3d.up" : "magnifyingglass",
                    title: noSessions ? "No sessions yet" : "No matching sessions",
                    detail: noSessions ? emptyDetail
                        : "Try another name or clear your filters.") {
            if noSessions {
                emptyActions
            } else {
                ActionButton(title: "Clear filters", tone: .outlined, action: clearFilters)
                    .accessibilityLabel("Clear filters")
            }
        }
        .frame(minHeight: metrics.emptyListHeight)
    }

    private func activity(_ session: ChatSession) -> String {
        let line = SessionActivity.line(for: session, store: store, runner: runner, compact: true)
        return line == SessionActivity.notStarted ? "Not started" : line
    }

    private func branch(for session: ChatSession) -> String? {
        session.worktreeBranch ?? (session.worktreePath == nil ? folderBranch : nil)
    }

    private func row(_ session: ChatSession) -> some View {
        let checkout: SessionRow.Checkout
        if let project {
            let path = session.worktreePath ?? project.path
            checkout = .project(branch: branch(for: session), path: path,
                                worktree: session.worktreePath != nil,
                                changes: workingTrees.uncommittedFileCount(at: path))
        } else {
            checkout = .workspace(store.checkoutProjects(for: session).compactMap { checkout in
                guard let project = store.project(checkout.projectID) else { return nil }
                return SessionRow.Repository(id: project.id,
                                             name: project.kind == .workspaceHome ? "Own folder" : project.name,
                                             usesWorktree: checkout.worktreePath != nil,
                                             tint: Theme.projectTint(for: project.name))
            })
        }
        return SessionRow(session: session, tone: SessionTone(session.id, store: store, runner: runner),
                          activity: activity(session), checkout: checkout, metrics: metrics,
                          unread: store.isUnread(session.id), onOpen: { store.selectSession(session.id) },
                          menu: { sessionMenu(session) })
    }

    private func sessionMenu(_ session: ChatSession) -> [MenuEntry] {
        var items: [MenuEntry] = [
            .item("Open session") { store.selectSession(session.id) },
            SessionTitle.menuEntry(for: session.id, runner: runner, store: store),
            .item(session.isPinned ? "Unpin" : "Pin", icon: session.isPinned ? "pin.slash" : "pin") {
                travel = nil
                query.page = 1
                store.setPinned(!session.isPinned, forSession: session.id)
            },
            SessionUnread.menuEntry(for: session.id, store: store)
        ]
        if let project {
            items.append(.item("Reveal in Finder", icon: "folder") {
                NSWorkspace.shared.activateFileViewerSelecting(
                    [URL(fileURLWithPath: session.worktreePath ?? project.path)])
                showNote("Showed the session folder in Finder", "arrow.up.forward.app")
            })
        }
        items.append(.separator)
        let removesWorktree = project != nil && session.worktreePath != nil
        items.append(.item(removesWorktree ? "Remove worktree" : "Delete session", kind: .destructive) {
            SessionRemoval.confirm(session, in: store, runner: runner,
                                   workingTrees: workingTrees, dialogs: dialogs)
        })
        return items
    }
}

private struct SessionRow: View {
    struct Repository: Identifiable {
        let id: UUID
        let name: String
        let usesWorktree: Bool
        let tint: Theme.ProjectTint
    }

    enum Checkout {
        case workspace([Repository])
        case project(branch: String?, path: String, worktree: Bool, changes: Int)

        var description: String {
            switch self {
            case .workspace(let repositories):
                return repositories.map { "\($0.name) (\($0.usesWorktree ? "worktree" : "project folder"))" }
                    .joined(separator: ", ")
            case .project(let branch, let path, let worktree, let changes):
                let state = changes == 0 ? "Clean" : counted(changes, "uncommitted file")
                return [worktree ? "Worktree" : "Project folder", branch, path.abbreviatedPath, state]
                    .compactMap { $0 }.joined(separator: ", ")
            }
        }
    }

    let session: ChatSession
    let tone: SessionTone
    let activity: String
    let checkout: Checkout
    let metrics: SessionOverviewMetrics
    let unread: Bool
    let onOpen: () -> Void
    let menu: () -> [MenuEntry]

    var body: some View {
        let status = tone == .needsYou ? "Needs you" : tone.word.capitalized
        let date = RelativeTime.stamp(session.lastActivity)
        let stamp = date.prefix(1).uppercased() + date.dropFirst()
        let changes = session.summary
        let diff = changes.added + changes.removed == 0 ? "No changes"
            : "\(changes.added) added, \(changes.removed) removed"
        let details = [status, diff, checkout.description].filter { !$0.isEmpty }.joined(separator: ", ")
        return HStack(spacing: metrics.gap) {
            Button(action: onOpen) {
                HStack(spacing: metrics.gap) {
                    VStack(alignment: .leading, spacing: Space.xs) {
                        titleLine.foregroundStyle(unread ? Theme.addition : Color.primary)
                        HStack(spacing: Space.sm) {
                            if activity != "Not started" { Text(">_").font(Typography.data) }
                            Text(activity)
                                .font(activity == "Not started" ? Typography.caption : metrics.commandFont)
                                .lineLimit(1)
                        }
                        .font(Typography.caption)
                        .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .appTooltip([session.title, activity, metrics.stacked ? details : nil]
                        .compactMap { $0 }.joined(separator: "\n"))

                    if !metrics.stacked {
                        checkoutDetails
                        HStack(spacing: Space.sm) {
                            StateLight(tone: tone)
                            Text(status).font(Typography.detail).foregroundStyle(tone.wordColour)
                                .contentTransition(.opacity)
                        }
                        .frame(width: metrics.statusWidth, alignment: .leading)
                    }
                    if !metrics.narrow {
                        changeCounts
                            .frame(width: metrics.changesWidth, alignment: .leading)
                    }
                    Text(stamp)
                        .font(metrics.narrow ? Typography.caption : Typography.detail)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .lineLimit(2)
                        .multilineTextAlignment(.trailing)
                        .frame(width: metrics.dateWidth, alignment: .trailing)
                }
                .frame(height: metrics.rowHeight)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .controlFocusRing()
            .accessibilityLabel("Open \(session.title)")
            .accessibilityValue([session.isPinned ? "Pinned" : nil, unread ? "Unread" : nil, activity, details, stamp]
                .compactMap { $0 }.joined(separator: ", "))

            GlyphButton(icon: "ellipsis", side: metrics.menuWidth)
                .appMenu(showsFocusRing: true, menu)
                .accessibilityLabel("Actions for \(session.title)")
                .appTooltip("More session actions")
        }
        .padding(.horizontal, metrics.rowInset)
        .contentShape(Rectangle())
        .hoverFill(cornerRadius: 0)
        .appContextMenu(menu)
        .washes(on: session.isPinned, colour: Theme.accent, strength: 0.15, outset: 0)
        .motion(Motion.control, value: session.isPinned)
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

    @ViewBuilder private var checkoutDetails: some View {
        switch checkout {
        case .workspace(let repositories):
            repositoryDetails(repositories)
        case .project(let branch, _, let worktree, let changes):
            VStack(alignment: .leading, spacing: Space.xxs) {
                HStack(spacing: Space.xs) {
                    Image(systemName: branch == nil ? "folder" : "arrow.triangle.branch")
                    Text(branch ?? (worktree ? "Worktree" : "Project folder"))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .font(metrics.commandFont)
                HStack(spacing: Space.xs) {
                    if branch != nil && !metrics.showsOneProject {
                        Text(worktree ? "Worktree" : "Project folder")
                            .lineLimit(1)
                        StatusDot()
                    }
                    Text(changes == 0 ? "Clean" : "\(changes) uncommitted")
                        .foregroundStyle(changes == 0 ? Color.secondary : Theme.attentionText)
                        .layoutPriority(1)
                }
                .font(Typography.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            .frame(width: metrics.repositoryWidth, alignment: .leading)
            .appTooltip(checkout.description)
        }
    }

    @ViewBuilder private var changeCounts: some View {
        let added = session.summary.added
        let removed = session.summary.removed
        if added + removed > 0 {
            VStack(alignment: .leading, spacing: Space.xs) {
                DiffPair(added: added, removed: removed, size: Typography.Size.detail, spacing: Space.sm)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                DiffBar(added: added, removed: removed, scale: added + removed,
                        length: SessionOverviewMetrics.changesBar)
                    .wipesIn()
            }
        } else {
            Text("-").font(Typography.detail).foregroundStyle(.secondary)
                .accessibilityLabel("No changes")
        }
    }

    private func repositoryDetails(_ repositories: [Repository]) -> some View {
        let visible = repositories.prefix(metrics.showsOneProject ? 1 : 2)
        return HStack(spacing: Space.sm) {
            ForEach(visible) { repository in
                HStack(spacing: Space.sm) {
                    ProjectDot(tint: repository.tint, size: Space.sm)
                    Text(repository.name).font(metrics.commandFont).lineLimit(1)
                }
                .padding(.horizontal, Space.sm)
                .padding(.vertical, Space.xxs)
                .background(Theme.field, in: RoundedRectangle(cornerRadius: Radius.tag))
            }
            if repositories.count > visible.count {
                MonoChip(text: "+\(repositories.count - visible.count)")
            }
        }
        .frame(width: metrics.repositoryWidth, alignment: .leading)
        .appTooltip {
            Tooltip(title: "Projects in this session", rows: repositories.map {
                Tooltip.Row(label: $0.name, value: $0.usesWorktree ? "Worktree" : "Project folder")
            })
        }
    }
}
