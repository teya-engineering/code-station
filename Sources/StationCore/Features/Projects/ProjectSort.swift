import Foundation

package enum SidebarItem: Identifiable {
    case project(Project)
    case workspace(ProjectWorkspace)

    package var id: UUID {
        switch self {
        case .project(let project): project.id
        case .workspace(let workspace): workspace.id
        }
    }

    package var name: String {
        switch self {
        case .project(let project): project.name
        case .workspace(let workspace): workspace.name
        }
    }

    package var group: SidebarGroup {
        switch self {
        case .workspace: .workspaces
        case .project(let project): project.kind == .adHoc ? .tasks : .projects
        }
    }

    package var isPinned: Bool {
        switch self {
        case .project(let project): project.isPinned
        case .workspace(let workspace): workspace.isPinned
        }
    }

    package var sidebarPlacement: SidebarPlacement? {
        switch self {
        case .project(let project): project.sidebarPlacement
        case .workspace(let workspace): workspace.sidebarPlacement
        }
    }
}

// The kinds the rail can be split into, in the order the sections are shown. The raw
// value is written to preferences, so it has to stay as it is.
package enum SidebarGroup: String, CaseIterable {
    case tasks
    case workspaces
    case projects

    package var title: String {
        switch self {
        case .tasks: "Tasks"
        case .workspaces: "Workspaces"
        case .projects: "Projects"
        }
    }
}

// A run of the rail under one heading. A flat list is a single section with no group,
// and a section without a heading cannot be folded away.
package struct SidebarSection: Identifiable {
    package let group: SidebarGroup?
    package let items: [SidebarItem]

    package init(group: SidebarGroup?, items: [SidebarItem]) {
        self.group = group
        self.items = items
    }

    package var id: String { group?.rawValue ?? "" }
}

// Grouping decides what the rail is a list of. By project and by type both list the
// projects and workspaces with their sessions under them, the second split into kinds;
// ungrouped drops the rows and lists every session on its own. The chosen sort still
// orders each section. The raw values are written to preferences: "flat" is what the
// project list without headings was saved as before sessions could stand on their own,
// so it stays the name of that list.
package enum ProjectGrouping: String, CaseIterable, Identifiable {
    case byProject = "flat"
    case kind
    case ungrouped = "sessions"

    package var id: String { rawValue }

    package var label: String {
        switch self {
        case .byProject: "By project"
        case .kind: "By type"
        case .ungrouped: "Ungrouped"
        }
    }

    package var hint: String {
        switch self {
        case .byProject: "Sessions under their project"
        case .kind: "Tasks, workspaces and projects"
        case .ungrouped: "Every session in one list"
        }
    }

    package var icon: String {
        switch self {
        case .byProject: "folder"
        case .kind: "square.grid.2x2"
        case .ungrouped: "list.bullet"
        }
    }

    // Whether the rail lists sessions alone, without the rows they belong to.
    package var listsSessions: Bool { self == .ungrouped }

    package func sections(of items: [SidebarItem]) -> [SidebarSection] {
        switch self {
        case .byProject, .ungrouped:
            return [SidebarSection(group: nil, items: items)]
        case .kind:
            return SidebarGroup.allCases.compactMap { group in
                let members = items.filter { $0.group == group }
                return members.isEmpty ? nil : SidebarSection(group: group, items: members)
            }
        }
    }
}

// "Last used" comes from the sessions rather than from the container: the newest
// session shown under a project or workspace is the last time anyone worked there. A row
// the person dragged to a new place keeps that place until it is used again.
package enum ProjectSort: String, CaseIterable, Identifiable {
    case name
    case lastUsed

    package var id: String { rawValue }

    package var label: String {
        switch self {
        case .name: "Name, A to Z"
        case .lastUsed: "Last used"
        }
    }

    package var hint: String {
        switch self {
        case .name: "Find a project by its name"
        case .lastUsed: "Pick up where you left off"
        }
    }

    package var icon: String { self == .name ? "textformat.abc" : "clock" }

    package func apply(to items: [SidebarItem], sessions: [ChatSession]) -> [SidebarItem] {
        let pinned = Self.pinnedIDs(of: items, sessions: sessions)
        let latest = self == .lastUsed ? Self.sortDates(of: items, sessions: sessions) : [:]
        return items.sorted { a, b in
            let aIsPinned = pinned.contains(a.id)
            if aIsPinned != pinned.contains(b.id) { return aIsPinned }
            // Unused items follow used ones; equal dates fall back to the name.
            switch (latest[a.id], latest[b.id]) {
            case let (left?, right?): return left == right ? byName(a, b) : left > right
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): return byName(a, b)
            }
        }
    }

    // Whether a row counts as pinned in the order `apply` gives: a pinned session pins
    // the row it sits under.
    package static func pinnedIDs(of items: [SidebarItem], sessions: [ChatSession]) -> Set<UUID> {
        let pinnedContainerIDs = Set(sessions.lazy.filter(\.isPinned).map(\.containerID))
        return Set(items.lazy.filter { $0.isPinned || pinnedContainerIDs.contains($0.id) }.map(\.id))
    }

    // The date each row is ordered by under "Last used". The sessions' own drag places
    // are left out: moving a session inside its row says nothing about the row.
    package static func sortDates(of items: [SidebarItem], sessions: [ChatSession]) -> [UUID: Date] {
        let activity: [UUID: Date] = sessions.reduce(into: [:]) { latest, session in
            let containerID = session.containerID
            let seen = latest[containerID] ?? .distantPast
            if session.lastActivity > seen { latest[containerID] = session.lastActivity }
        }
        return items.reduce(into: [:]) { dates, item in
            dates[item.id] = item.sidebarPlacement?.sortDate(activity: activity[item.id])
                ?? activity[item.id]
        }
    }

    private func byName(_ a: SidebarItem, _ b: SidebarItem) -> Bool {
        a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
    }
}

package enum SessionSort {
    package static func pinnedFirstByLastActivity(_ a: ChatSession, _ b: ChatSession) -> Bool {
        if a.isPinned != b.isPinned { return a.isPinned }
        return a.sidebarDate > b.sidebarDate
    }

    // The order of the ungrouped rail, where the rail's sort applies to the sessions
    // themselves. Pinned sessions stay at the top either way, as pinned rows do.
    package static func ordered(_ sessions: [ChatSession], by sort: ProjectSort) -> [ChatSession] {
        switch sort {
        case .lastUsed:
            return sessions.sorted(by: pinnedFirstByLastActivity)
        case .name:
            return sessions.sorted { a, b in
                if a.isPinned != b.isPinned { return a.isPinned }
                let order = a.title.localizedCaseInsensitiveCompare(b.title)
                return order == .orderedSame ? a.sidebarDate > b.sidebarDate : order == .orderedAscending
            }
        }
    }
}
