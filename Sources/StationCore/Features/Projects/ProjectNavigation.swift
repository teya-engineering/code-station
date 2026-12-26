import Foundation
import Observation

@MainActor
@Observable
package final class ProjectNavigation {
    @ObservationIgnored private let preferences: UserDefaults

    package init(preferences: UserDefaults = .standard) {
        self.preferences = preferences
    }

    package var savedProjectID: UUID? {
        get { savedID("selectedProjectID") }
        set { preferences.set(newValue?.uuidString, forKey: "selectedProjectID") }
    }
    package var savedSessionID: UUID? { savedID("selectedSessionID") }
    package var savedWorkspaceID: UUID? { savedID("selectedWorkspaceID") }

    private func savedID(_ key: String) -> UUID? {
        preferences.string(forKey: key).flatMap(UUID.init(uuidString:))
    }

    package var selection: SidebarSelection?
    package var selectedProjectID: UUID?
    package var history = NavigationHistory()
    package var sessionOpenRequest: SessionOpenRequest?
    package var projectToReveal: UUID?
    package var sessionToReveal: UUID?
    package var sidebarHighlight: UUID?
    // A project added to a workspace somewhere other than the sidebar. The sidebar plays
    // the landing in the workspace's row and shows the receipt, so taking the add back
    // flies the tile home the same way wherever it was added.
    package var workspaceAddition: AddedToWorkspace?
    // A workspace that has just been made. Its row in the sidebar lands with rings.
    package var workspaceLanding: UUID?
    // A project to turn into a workspace, asked for outside the sidebar. The sidebar
    // owns the sheet that does it, so it opens it and clears this.
    package var conversionRequest: UUID?
    package var pointedSidebarItem: UUID?
    // The row whose chevron is pointed at and ready to act, so the cards under it can
    // gather toward it.
    package var armedSidebarDisclosure: UUID?
    @ObservationIgnored package var lastSessionTabs: [UUID: SessionDestination] = [:]
    @ObservationIgnored package var isWalkingHistory = false

    package var currentPlace: NavigationPlace? {
        switch selection {
        case .home: .home
        case .remote: .remote
        case .tools: .tools
        case .tool(let page): .tool(page)
        case .session(let id): .session(id)
        case .workspace(let id): .workspace(id)
        case .board(let id): .board(id)
        case nil: selectedProjectID.map(NavigationPlace.project)
        }
    }

    package func revealProject(_ id: UUID, enabled: Bool) {
        if enabled { projectToReveal = id }
        sidebarHighlight = enabled ? id : nil
        arrived()
    }

    package func revealSession(_ id: UUID, destination: SessionDestination, enabled: Bool) {
        sessionOpenRequest = SessionOpenRequest(sessionID: id, destination: destination)
        sessionToReveal = id
        sidebarHighlight = enabled ? id : nil
        arrived()
    }

    package func pointSidebarItem(_ id: UUID, hovering: Bool) {
        if hovering { pointedSidebarItem = id }
        else if pointedSidebarItem == id { pointedSidebarItem = nil }
    }

    package func armSidebarDisclosure(_ id: UUID, armed: Bool) {
        if armed { armedSidebarDisclosure = id }
        else if armedSidebarDisclosure == id { armedSidebarDisclosure = nil }
    }

    package func walk(_ place: NavigationPlace, open: (NavigationPlace) -> Void) {
        isWalkingHistory = true
        defer { isWalkingHistory = false }
        open(place)
    }

    package func arrived() {
        persistSelection()
        recordVisit()
    }

    package func recordVisit() {
        guard !isWalkingHistory, let currentPlace else { return }
        history.visit(currentPlace)
    }

    // Navigation is a preference and never needs to rewrite the project index.
    package func persistSelection() {
        let sessionID = if case .session(let id) = selection { id } else { nil as UUID? }
        preferences.set(sessionID?.uuidString, forKey: "selectedSessionID")
        let workspaceID = if case .workspace(let id) = selection { id } else { nil as UUID? }
        preferences.set(workspaceID?.uuidString, forKey: "selectedWorkspaceID")
        savedProjectID = selectedProjectID
    }
}

// A project just added to a workspace, kept so the add can be taken back.
package struct AddedToWorkspace: Identifiable, Equatable {
    package let id = UUID()
    package let projectID: UUID
    // The workspace as it stood before the add, which is what an undo puts back.
    package let before: ProjectWorkspace

    package init(projectID: UUID, before: ProjectWorkspace) {
        self.projectID = projectID
        self.before = before
    }
}
