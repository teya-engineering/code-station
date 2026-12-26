import SwiftUI
import StationCore

struct WorkspaceSessionQuery {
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

struct WorkspaceSessionTable: View {
    let workspace: ProjectWorkspace
    let metrics: WorkspaceMetrics
    let canStart: Bool
    let start: () -> Void

    @Environment(ProjectStore.self) private var store
    @Environment(SessionRunner.self) private var runner
    @Environment(WorkingTreeWatch.self) private var workingTrees
    @Environment(DialogPresenter.self) private var dialogs
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var query = WorkspaceSessionQuery()
    @State private var travel: Edge?
    @FocusState private var searching: Bool

    var body: some View {
        let sessions = store.userSessions.filter { $0.workspaceID == workspace.id }
        let (window, rows) = query.results(in: sessions, unread: store.isUnread) { session in
            let names = store.checkoutProjects(for: session).compactMap { checkout -> String? in
                guard let project = store.project(checkout.projectID) else { return nil }
                return project.kind == .workspaceHome ? "Own folder" : project.name
            }
            return ([activity(session)] + names).joined(separator: " ")
        }
        VStack(spacing: metrics.titleGap) {
            SheetTitle(name: "Sessions", count: window.total, showsZero: true) {
                search
                filter
            }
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
                    .frame(minHeight: window.last > 1 ? metrics.rowHeight * CGFloat(WorkspaceSessionQuery.pageSize) : nil,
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
            WorkspaceSessionQuery.Filter.allCases.map { option in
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
                Text("Projects").frame(width: metrics.repositoryWidth, alignment: .leading)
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

    private func sortButton(_ column: WorkspaceSessionQuery.Column) -> some View {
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
                    detail: noSessions ? "Start a session to work in \(workspace.name)."
                        : "Try another name or clear your filters.") {
            if noSessions {
                ActionButton(title: "New session", tone: .green, icon: "plus", action: start)
                    .disabled(!canStart)
            } else {
                ActionButton(title: "Clear filters", tone: .outlined, action: clearFilters)
                    .accessibilityLabel("Clear filters")
            }
        }
        .frame(minHeight: metrics.listHeight)
    }

    private func activity(_ session: ChatSession) -> String {
        let line = SessionActivity.line(for: session, store: store, runner: runner, compact: true)
        return line == SessionActivity.notStarted ? "Not started" : line
    }

    private func row(_ session: ChatSession) -> some View {
        let repositories = store.checkoutProjects(for: session).compactMap { checkout -> SessionRow.Repository? in
            guard let project = store.project(checkout.projectID) else { return nil }
            return SessionRow.Repository(id: project.id, name: project.kind == .workspaceHome ? "Own folder" : project.name,
                                         usesWorktree: checkout.worktreePath != nil,
                                         tint: Theme.projectTint(for: project.name))
        }
        return SessionRow(session: session, tone: SessionTone(session.id, store: store, runner: runner),
                          branch: nil, activity: activity(session),
                          detail: .workspace(repositories, metrics, unread: store.isUnread(session.id)),
                          onOpen: { store.selectSession(session.id) },
                          menu: { sessionMenu(session) })
    }

    private func sessionMenu(_ session: ChatSession) -> [MenuEntry] {
        [
            .item("Open session") { store.selectSession(session.id) },
            SessionTitle.menuEntry(for: session.id, runner: runner, store: store),
            .item(session.isPinned ? "Unpin" : "Pin", icon: session.isPinned ? "pin.slash" : "pin") {
                travel = nil
                query.page = 1
                store.setPinned(!session.isPinned, forSession: session.id)
            },
            SessionUnread.menuEntry(for: session.id, store: store),
            .separator,
            .item("Delete session", kind: .destructive) {
                SessionRemoval.confirm(session, in: store, runner: runner,
                                       workingTrees: workingTrees, dialogs: dialogs)
            }
        ]
    }
}

extension SessionRow {
    func workspaceRow(_ repositories: [Repository], metrics: WorkspaceMetrics, unread: Bool) -> some View {
        let status = tone == .needsYou ? "Needs you" : tone.word.capitalized
        let date = RelativeTime.stamp(session.lastActivity)
        let stamp = date.prefix(1).uppercased() + date.dropFirst()
        let changes = session.summary
        let diff = changes.added + changes.removed == 0 ? "No changes"
            : "\(changes.added) added, \(changes.removed) removed"
        let checkouts = repositories.map { "\($0.name) (\($0.usesWorktree ? "worktree" : "project folder"))" }
        let details = ([status, diff] + checkouts).joined(separator: ", ")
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
                        repositoryDetails(repositories, metrics: metrics)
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

    @ViewBuilder private var changeCounts: some View {
        let added = session.summary.added
        let removed = session.summary.removed
        if added + removed > 0 {
            VStack(alignment: .leading, spacing: Space.xs) {
                DiffPair(added: added, removed: removed, size: Typography.Size.detail, spacing: Space.sm)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                DiffBar(added: added, removed: removed, scale: added + removed,
                        length: WorkspaceMetrics.changesBar)
                    .wipesIn()
            }
        } else {
            Text("-").font(Typography.detail).foregroundStyle(.secondary)
                .accessibilityLabel("No changes")
        }
    }

    private func repositoryDetails(_ repositories: [Repository], metrics: WorkspaceMetrics) -> some View {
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
