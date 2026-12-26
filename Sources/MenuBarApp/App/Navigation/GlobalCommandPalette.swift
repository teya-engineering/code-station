import Observation
import SwiftUI
import StationCore

@MainActor
@Observable
final class GlobalCommandPaletteController {
    var isPresented = false
    // Kept for as long as the app runs, so someone working inside one workspace does not
    // turn the filter on again each time they search. It only narrows anything while a
    // workspace is in view.
    var onlyCurrentWorkspace = false
    private(set) var newSessionRequest = 0
    private(set) var sidebarFocusRequest = 0

    func open() {
        isPresented = true
    }

    func close() {
        isPresented = false
    }

    func dismiss() {
        close()
        sidebarFocusRequest += 1
    }

    func requestNewSession() {
        newSessionRequest += 1
        close()
    }
}

enum GlobalCommandCategory: String, CaseIterable, Identifiable {
    case all
    case sessions
    case projects
    case actions

    var id: Self { self }

    var title: String {
        switch self {
        case .all: "All"
        case .sessions: "Sessions"
        case .projects: "Projects"
        case .actions: "Actions"
        }
    }
}

enum GlobalCommandGroup: Int, CaseIterable, Comparable {
    case needsYou
    case recent
    case projects
    case actions

    static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    var title: String {
        switch self {
        case .needsYou: "NEEDS YOU"
        case .recent: "RECENT"
        case .projects: "PROJECTS"
        case .actions: "ACTIONS"
        }
    }
}

enum GlobalCommandDestination: Hashable {
    case session(UUID)
    case project(UUID)
    case workspace(UUID)
    case newSession
    case settings
}

struct GlobalCommandItem: Identifiable, Equatable {
    let destination: GlobalCommandDestination
    let category: GlobalCommandCategory
    let group: GlobalCommandGroup
    let title: String
    let subtitle: String
    var keywords = ""
    var badge: String?
    var needsAttention = false
    var priority = 0
    var activity = Date.distantPast
    // The workspaces the row belongs to: a session's own, a workspace itself, and every
    // workspace a project is a member of.
    var workspaces: Set<UUID> = []

    var id: GlobalCommandDestination { destination }

    fileprivate var searchableText: String {
        [title, subtitle, keywords].joined(separator: " ").foldedForSearch
    }
}

enum GlobalCommandSearch {
    // With a workspace, only what belongs to it is kept. Actions stay: they are things
    // to do rather than things kept in a workspace.
    static func results(in items: [GlobalCommandItem], query: String,
                        category: GlobalCommandCategory,
                        workspace: UUID? = nil) -> [GlobalCommandItem] {
        let words = query.foldedForSearch.split(whereSeparator: \.isWhitespace).map(String.init)
        return items.filter { item in
            guard category == .all || item.category == category else { return false }
            if let workspace, item.category != .actions,
               !item.workspaces.contains(workspace) { return false }
            return words.allSatisfy(item.searchableText.contains)
        }
        .sorted { lhs, rhs in
            if lhs.priority != rhs.priority { return lhs.priority < rhs.priority }
            let leftScore = matchScore(lhs, query: query)
            let rightScore = matchScore(rhs, query: query)
            if leftScore != rightScore { return leftScore < rightScore }
            if lhs.activity != rhs.activity { return lhs.activity > rhs.activity }
            return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
        }
    }

    private static func matchScore(_ item: GlobalCommandItem, query: String) -> Int {
        let query = query.foldedForSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return 0 }
        let title = item.title.foldedForSearch
        if title == query { return 0 }
        if title.hasPrefix(query) { return 1 }
        if title.contains(query) { return 2 }
        return 3
    }
}

struct GlobalCommandResultWindow: Equatable {
    let openingPage: Int
    let step: Int
    private(set) var visibleCount: Int

    init(openingPage: Int = 40, step: Int = 40) {
        self.openingPage = max(1, openingPage)
        self.step = max(1, step)
        visibleCount = self.openingPage
    }

    func visibleResults<Element>(in results: [Element]) -> ArraySlice<Element> {
        results.prefix(visibleCount)
    }

    func hasMore(totalCount: Int) -> Bool {
        visibleCount < totalCount
    }

    mutating func loadMore(totalCount: Int) {
        guard hasMore(totalCount: totalCount) else { return }
        visibleCount = min(totalCount, visibleCount + step)
    }

    mutating func reset() {
        visibleCount = openingPage
    }
}

private extension String {
    var foldedForSearch: String {
        folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .lowercased()
    }
}

struct GlobalCommandPalette: View {
    @Environment(ProjectStore.self) private var store
    @Environment(SessionRunner.self) private var runner
    @Environment(GlobalCommandPaletteController.self) private var controller
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.keyBindings) private var keyBindings

    let openSettings: () -> Void

    @State private var query = ""
    @State private var category = GlobalCommandCategory.projects
    @State private var selected: GlobalCommandDestination?
    // Kept apart from `selected` because hover must not scroll: scrolling slides
    // another row under the mouse, which would hover it and scroll again.
    @State private var scrollTarget: GlobalCommandDestination?
    // Rows also report hover when the list moves under a still mouse, after a
    // key press or a new filter. Only a real mouse move should pick a row.
    @State private var lastPointer: CGPoint?
    @State private var resultWindow = GlobalCommandResultWindow()
    @FocusState private var searchFocused: Bool

    private var results: [GlobalCommandItem] {
        GlobalCommandSearch.results(in: items, query: query, category: category,
                                    workspace: scope?.id)
    }

    // The workspace the search is kept to, when the filter is on and there is one in view.
    private var scope: ProjectWorkspace? {
        controller.onlyCurrentWorkspace ? store.workspaceInView : nil
    }

    private var onlyCurrentWorkspace: Binding<Bool> {
        Binding(get: { controller.onlyCurrentWorkspace },
                set: { on in
                    controller.onlyCurrentWorkspace = on
                    searchFocused = true
                })
    }

    var body: some View {
        let results = results
        VStack(spacing: 0) {
            searchBar
            categories
            resultList(results)
            footer
        }
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: Radius.floating))
        .overlay(RoundedRectangle(cornerRadius: Radius.floating).stroke(Theme.settingsBorder))
        .elevation(.floating)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Search Code Station")
        .accessibilityAddTraits(.isModal)
        .background {
            Button("", action: clearOrDismiss)
                .buttonStyle(.plain)
                .keyboardShortcut(.escape, modifiers: [])
                .opacity(0)
                .accessibilityHidden(true)
        }
        .task {
            resultWindow.reset()
            selected = results.first?.destination
            lastPointer = NSEvent.mouseLocation
            await Task.yield()
            searchFocused = true
        }
        .onChange(of: query) { _, _ in resetResults() }
        .onChange(of: category) { _, _ in resetResults() }
        .onChange(of: controller.onlyCurrentWorkspace) { _, _ in resetResults() }
        .motion(Motion.reveal, value: resultWindow.visibleResults(in: results).map(\.id))
    }

    private var searchBar: some View {
        HStack(spacing: Space.lg) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.tertiary)
            TextField("Search projects, sessions, and actions", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 15))
                .focused($searchFocused)
                .accessibilityLabel("Search Code Station")
                .onSubmit { activateSelection() }
                .onExitCommand(perform: clearOrDismiss)
                .onKeyPress(.downArrow) {
                    moveSelection(by: 1)
                    return .handled
                }
                .onKeyPress(.upArrow) {
                    moveSelection(by: -1)
                    return .handled
                }
            if !query.isEmpty {
                Button(action: clearSearch) {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .sidebarFocusRing()
                .accessibilityLabel("Clear search")
            }
            Text("ESC")
                .font(Font.mono(Typography.Size.micro))
                .foregroundStyle(.tertiary)
                .padding(.horizontal, Space.sm)
                .frame(height: 22)
                .fieldSurface(cornerRadius: Radius.inset)
        }
        .padding(.horizontal, Space.xl)
        .frame(height: 58)
        .overlay(alignment: .bottom) { Divider().overlay(Theme.hairline) }
    }

    private var categories: some View {
        HStack(spacing: Space.sm) {
            ForEach(GlobalCommandCategory.allCases) { option in
                ChoicePill(title: option.title, selected: category == option) {
                    category = option
                    searchFocused = true
                }
            }
            Spacer(minLength: 0)
            if let workspace = store.workspaceInView {
                // Drawn as one more pill in the row, so it reads as a filter of the same
                // weight as the kinds beside it rather than as a smaller afterthought.
                ChoicePill(title: "Only \(Self.shortName(workspace.name))",
                           selected: controller.onlyCurrentWorkspace,
                           icon: "line.3.horizontal.decrease") {
                    onlyCurrentWorkspace.wrappedValue.toggle()
                }
                .accessibilityLabel("Only search in \(workspace.name)")
                .accessibilityValue(controller.onlyCurrentWorkspace ? "On" : "Off")
                .accessibilityAddTraits(.isToggle)
            }
        }
        .padding(.horizontal, Space.lg)
        .padding(.vertical, Space.md)
    }

    // The chip never folds or squeezes its title, so a long workspace name is cut here
    // rather than pushing the row out of the card.
    static func shortName(_ name: String, limit: Int = 28) -> String {
        name.count > limit ? name.prefix(limit - 1).trimmingCharacters(in: .whitespaces) + "…" : name
    }

    private func resultList(_ results: [GlobalCommandItem]) -> some View {
        let visibleResults = resultWindow.visibleResults(in: results)
        return ScrollViewReader { proxy in
            ScrollView {
                if results.isEmpty {
                    VStack(spacing: Space.lg) {
                        Text(scope.map { "Nothing in \($0.name) matches." }
                             ?? "No matching projects, sessions, or actions.")
                            .font(Typography.body)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                            .contentTransition(.opacity)
                            .motion(Motion.control, value: scope?.id)
                        if scope != nil {
                            InlineLink(title: "Search everywhere") { onlyCurrentWorkspace.wrappedValue = false }
                        } else if !query.isEmpty {
                            InlineLink(title: "Clear search", action: clearSearch)
                        }
                    }
                    .padding(.horizontal, Space.xl)
                    .padding(.vertical, 44)
                    .frame(maxWidth: .infinity)
                } else {
                    LazyVStack(alignment: .leading, spacing: Space.xxs) {
                        ForEach(GlobalCommandGroup.allCases, id: \.self) { group in
                            let grouped = visibleResults.filter { $0.group == group }
                            if !grouped.isEmpty {
                                Text(group.title)
                                    .font(Typography.caps)
                                    .kerning(1.1)
                                    .foregroundStyle(.tertiary)
                                    .padding(.horizontal, Space.md)
                                    .padding(.top, Space.md)
                                    .padding(.bottom, Space.xs)
                                ForEach(grouped) { item in
                                    resultRow(item)
                                        .id(item.id)
                                }
                            }
                        }
                        if resultWindow.hasMore(totalCount: results.count) {
                            Color.clear
                                .frame(height: 1)
                                .id(resultWindow.visibleCount)
                                .onAppear {
                                    resultWindow.loadMore(totalCount: results.count)
                                }
                                .accessibilityHidden(true)
                        }
                    }
                    .padding(.horizontal, Space.md)
                    .padding(.bottom, Space.md)
                }
            }
            .onChange(of: scrollTarget) { _, destination in
                guard let destination else { return }
                withAnimation(reduceMotion ? nil : Motion.reveal) {
                    proxy.scrollTo(destination, anchor: .center)
                }
            }
        }
    }

    private func resultRow(_ item: GlobalCommandItem) -> some View {
        let isSelected = selected == item.destination
        return Button {
            activate(item)
        } label: {
            HStack(spacing: Space.md) {
                resultIcon(item)
                    .frame(width: 32, height: 32)

                VStack(alignment: .leading, spacing: Space.xxs) {
                    Text(item.title)
                        .font(Typography.body.weight(.semibold))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Text(item.subtitle)
                        .font(Font.mono(Typography.Size.micro))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if let badge = item.badge {
                    Text(badge)
                        .font(Typography.caps)
                        .foregroundStyle(item.needsAttention ? Theme.attentionText : .secondary)
                        .padding(.horizontal, Space.sm)
                        .padding(.vertical, Space.xxs)
                        .background(RoundedRectangle(cornerRadius: Radius.inset).fill(
                            item.needsAttention ? Theme.attention.opacity(0.12) : Theme.field))
                }
                if item.activity != .distantPast {
                    Text(RelativeTime.short(item.activity))
                        .font(Font.mono(Typography.Size.micro))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, Space.md)
            .padding(.vertical, Space.md)
            .background(RoundedRectangle(cornerRadius: Radius.card)
                .fill(isSelected ? Theme.accent.opacity(0.08) : Color.clear))
            .motion(Motion.hover, value: isSelected)
            .contentShape(RoundedRectangle(cornerRadius: Radius.card))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .onContinuousHover { phase in
            guard case .active = phase else { return }
            let pointer = NSEvent.mouseLocation
            guard pointer != lastPointer else { return }
            lastPointer = pointer
            selected = item.destination
        }
    }

    @ViewBuilder private func resultIcon(_ item: GlobalCommandItem) -> some View {
        switch item.destination {
        case .project(let id):
            if let project = store.project(id) {
                SidebarIdentityTile(avatar: project.sidebarAvatar,
                                    name: project.name,
                                    tint: Theme.projectTint(for: project.name),
                                    dashed: project.kind == .adHoc,
                                    side: 32)
            }
        case .workspace(let id):
            if let workspace = store.workspace(id) {
                SidebarIdentityTile(avatar: workspace.sidebarAvatar,
                                    name: workspace.name,
                                    tint: Theme.workspaceTint,
                                    stacked: true,
                                    ghostBack: workspace.projectIDs.isEmpty,
                                    side: 32)
            }
        case .session(let id):
            if let session = store.sidebarSession(id) ?? store.session(id),
               let workspace = session.workspaceID.flatMap(store.workspace) {
                SidebarIdentityTile(avatar: workspace.sidebarAvatar,
                                    name: workspace.name,
                                    tint: Theme.workspaceTint,
                                    stacked: true,
                                    ghostBack: workspace.projectIDs.isEmpty,
                                    side: 32)
            } else if let session = store.sidebarSession(id) ?? store.session(id),
                      let project = store.project(session.projectID) {
                SidebarIdentityTile(avatar: project.sidebarAvatar,
                                    name: project.name,
                                    tint: Theme.projectTint(for: project.name),
                                    dashed: project.kind == .adHoc,
                                    side: 32)
            }
        case .newSession:
            paletteSymbol("plus", tint: Theme.accent)
        case .settings:
            paletteSymbol("gearshape.fill", tint: Theme.accent)
        }
    }

    private func paletteSymbol(_ name: String, tint: Color) -> some View {
        Image(systemName: name)
            .font(Typography.body.weight(.semibold))
            .foregroundStyle(tint)
            .frame(width: 32, height: 32)
            .background(RoundedRectangle(cornerRadius: Radius.control).fill(Theme.field))
    }

    private var footer: some View {
        HStack(spacing: Space.xl) {
            keyHint("↑↓", "move")
            keyHint("↵", "open")
            keyHint("esc", query.isEmpty ? "close" : "clear")
            Spacer(minLength: 0)
            if let keys = keyBindings.keys(for: .commandPalette) {
                Text("\(keys.compactLabel) from anywhere")
            }
        }
        .font(Font.mono(Typography.Size.micro))
        .foregroundStyle(.tertiary)
        .padding(.horizontal, Space.lg)
        .frame(height: 37)
        .background(Theme.field)
        .overlay(alignment: .top) { Divider().overlay(Theme.hairline) }
    }

    private func keyHint(_ key: String, _ label: String) -> some View {
        HStack(spacing: Space.xs) {
            Text(key)
                .foregroundStyle(.secondary)
                .padding(.horizontal, Space.xs)
                .frame(height: 19)
                .background(RoundedRectangle(cornerRadius: Radius.tag).fill(Theme.card))
                .overlay(RoundedRectangle(cornerRadius: Radius.tag).stroke(Theme.border))
            Text(label)
        }
    }

    private func clearSearch() {
        query = ""
        searchFocused = true
    }

    private func clearOrDismiss() {
        if query.isEmpty { controller.dismiss() }
        else { clearSearch() }
    }

    private func resetResults() {
        resultWindow.reset()
        select(results.first?.destination)
    }

    private func select(_ destination: GlobalCommandDestination?) {
        selected = destination
        scrollTarget = destination
    }

    private func moveSelection(by offset: Int) {
        let results = results
        let visibleResults = resultWindow.visibleResults(in: results)
        guard !visibleResults.isEmpty else { return }
        let index = selected.flatMap { destination in
            visibleResults.firstIndex { $0.destination == destination }
        } ?? (offset > 0 ? -1 : 0)
        if offset > 0,
           index == visibleResults.count - 1,
           resultWindow.hasMore(totalCount: results.count) {
            resultWindow.loadMore(totalCount: results.count)
            select(results[index + 1].destination)
            return
        }
        select(visibleResults[
            (index + offset + visibleResults.count) % visibleResults.count
        ].destination)
    }

    private func activateSelection() {
        guard let selected,
              let item = results.first(where: { $0.destination == selected }) else { return }
        activate(item)
    }

    private func activate(_ item: GlobalCommandItem) {
        controller.close()
        switch item.destination {
        case .session(let id):
            store.selectSession(id)
        case .project(let id):
            store.selectProject(id, revealingInSidebar: true)
        case .workspace(let id):
            store.selectWorkspace(id)
        case .newSession:
            controller.requestNewSession()
        case .settings:
            openSettings()
        }
    }

    private var items: [GlobalCommandItem] {
        var found: [GlobalCommandItem] = []
        let selectedSessionID: UUID? = switch store.selection {
        case .session(let id): id
        case .home, .remote, .tools, .tool, .workspace, .board, nil: nil
        }

        for session in store.sidebarSessions.sorted(by: { $0.lastActivity > $1.lastActivity }) {
            let project = store.project(session.projectID)
            let workspace = session.workspaceID.flatMap(store.workspace)
            let container = workspace?.name ?? project?.name ?? "Missing project"
            let live = LiveConversation.id(of: session.id, store: store, runner: runner)
            let question = runner.question(live)
            let finished = store.isUnread(session.id)
            let busy = runner.state(live).isBusy || runner.isWorkingBeside(session.id)
            let needsAttention = question != nil || finished
            let badge: String? = if question != nil {
                "ANSWER"
            } else if finished {
                "REVIEW"
            } else if busy {
                runner.rowActivity(session.id, live: live)?.label.uppercased() ?? "RUNNING"
            } else {
                nil
            }
            let activity = SessionActivity.line(for: session, store: store, runner: runner)
            found.append(GlobalCommandItem(
                destination: .session(session.id),
                category: .sessions,
                group: needsAttention ? .needsYou : .recent,
                title: session.title,
                subtitle: "\(container) · \(activity)",
                keywords: [project?.path, workspace?.name, session.isTroubleshooting ? "troubleshoot" : nil]
                    .compactMap { $0 }.joined(separator: " "),
                badge: badge,
                needsAttention: needsAttention,
                priority: needsAttention ? 0 : (session.id == selectedSessionID ? 1 : 2),
                activity: session.lastActivity,
                workspaces: session.workspaceID.map { [$0] } ?? []))
        }

        for workspace in store.workspaces {
            let names = workspace.projectIDs.compactMap(store.project).map(\.name)
            found.append(GlobalCommandItem(
                destination: .workspace(workspace.id),
                category: .projects,
                group: .projects,
                title: workspace.name,
                subtitle: "Workspace · \(counted(workspace.projectIDs.count, "project"))",
                keywords: names.joined(separator: " "),
                badge: "WORKSPACE",
                priority: 3,
                workspaces: [workspace.id]))
        }

        for project in store.projects {
            let sessions = store.sidebarSessions.count { $0.projectID == project.id }
            found.append(GlobalCommandItem(
                destination: .project(project.id),
                category: .projects,
                group: .projects,
                title: project.name,
                subtitle: "\(project.kind == .adHoc ? "Task" : "Project") · \(counted(sessions, "session"))",
                keywords: project.path,
                badge: project.kind == .adHoc ? "TASK" : "PROJECT",
                priority: 3,
                workspaces: Set(store.workspaces.filter { $0.projectIDs.contains(project.id) }
                    .map(\.id))))
        }

        found.append(GlobalCommandItem(
            destination: .newSession,
            category: .actions,
            group: .actions,
            title: "New session",
            subtitle: "Start in the selected project or workspace",
            keywords: "add start command n",
            badge: keyBindings.keys(for: .newSession)?.compactLabel,
            priority: 5))
        found.append(GlobalCommandItem(
            destination: .settings,
            category: .actions,
            group: .actions,
            title: "Open Settings",
            subtitle: "Agents, appearance, projects, and integrations",
            keywords: "preferences configure command comma",
            badge: "⌘,",
            priority: 5))
        return found
    }
}
