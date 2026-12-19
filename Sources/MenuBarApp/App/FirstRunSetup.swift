import Foundation
import Observation
import StationCore

@MainActor
@Observable
final class FirstRunSetup {
    enum Step: Int, CaseIterable {
        case agent, project

        var title: String {
            switch self {
            case .agent: "Connect an agent"
            case .project: "Open a project"
            }
        }
    }

    var step = Step.agent
    var selectedAgent: AgentKind
    var projectURL: URL?
    var projectFailure: String?
    private(set) var agentWasDeferred = false

    init(initialAgent: AgentKind) {
        selectedAgent = initialAgent
    }

    func continueFromAgent(readiness: AgentReadiness, deferSetup: Bool = false) {
        guard readiness == .connected || deferSetup else { return }
        agentWasDeferred = deferSetup
        step = .project
    }

    @discardableResult
    func finish(in store: ProjectStore, openProject: Bool) -> Bool {
        projectFailure = nil
        guard openProject else {
            store.selectHome()
            return true
        }
        guard let url = projectURL,
              (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else {
            projectFailure = "The project folder is no longer available. Choose a folder to continue."
            return false
        }

        let added = store.addProject(at: url)
        guard let id = added?.id ?? store.selectedProjectID, store.save() else {
            projectFailure = store.saveError ?? "The project could not be saved. Try again."
            return false
        }
        store.selectProject(id, revealingInSidebar: true)
        return true
    }
}
