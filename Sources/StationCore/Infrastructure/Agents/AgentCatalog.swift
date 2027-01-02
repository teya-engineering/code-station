import Foundation
import Observation

@MainActor
@Observable
package final class AgentCatalog {
    package let agentInfo = AgentInfoSet()

    package var agent: AgentKind {
        didSet { Preferences.agent.write(agent, in: preferences) }
    }
    private var defaultsByAgent: [AgentKind: SessionSettings]
    package private(set) var discoveredModels: [AgentKind: [ModelChoice.Option]]
    private var paths: [AgentKind: String]
    @ObservationIgnored private let preferences: UserDefaults
    @ObservationIgnored private let discoversPaths: Bool
    @ObservationIgnored private var modelRefreshIDs: [AgentKind: UUID] = [:]
    @ObservationIgnored private var catalogsAsked: Set<AgentKind> = []

    package init(paths: [AgentKind: String]? = nil,
         discoveredModels: [AgentKind: [ModelChoice.Option]] = [:],
         preferences: UserDefaults = .standard) {
        self.preferences = preferences
        agent = Preferences.agent.read(in: preferences)
        self.discoveredModels = discoveredModels
        defaultsByAgent = Dictionary(uniqueKeysWithValues: AgentKind.allCases.map {
            ($0, Preferences.sessionDefaults(for: $0, in: preferences))
        })
        discoversPaths = paths == nil
        self.paths = paths ?? [:]
        refreshAvailableAgents()
    }

    package var designAmbition: DesignAmbition { Preferences.designAmbition.read(in: preferences) }

    package var defaults: SessionSettings {
        get { defaults(for: agent) }
        set { setDefaults(newValue, for: agent) }
    }

    package func executable(for agent: AgentKind) -> String? { paths[agent] }

    package func defaults(for agent: AgentKind) -> SessionSettings {
        defaultsByAgent[agent] ?? SessionSettings()
    }

    package func setDefaults(_ defaults: SessionSettings, for agent: AgentKind) {
        defaultsByAgent[agent] = defaults
        Preferences.setSessionDefaults(defaults, for: agent, in: preferences)
    }

    package func isAvailable(_ agent: AgentKind) -> Bool { paths[agent] != nil }

    package func refreshAvailableAgents() {
        guard discoversPaths else { return }
        for kind in AgentKind.allCases {
            paths[kind] = ProcessManager.resolve(kind.command)
        }
    }

    // Reads the catalog the first time a picker for this agent is shown, and does nothing
    // on every later showing. Reading starts the agent's CLI, and that CLI may stop on a
    // system prompt for the sign-in it has stored, so the ask waits until a picker is on
    // screen and the person is already looking at that agent.
    package func discoverModels(for agent: AgentKind) async {
        guard catalogsAsked.insert(agent).inserted else { return }
        await readModels(for: [agent])
    }

    // Asks every installed CLI that publishes a catalog for its models again, for the
    // refresh button on the Agents settings pane.
    package func refreshDiscoveredModels() async {
        catalogsAsked.formUnion(AgentKind.allCases)
        await readModels(for: AgentKind.allCases)
    }

    package func refreshModels(for agent: AgentKind) async {
        catalogsAsked.insert(agent)
        await readModels(for: [agent])
    }

    // A read started while another is still asking wins: the older answer is dropped when
    // it arrives.
    private func readModels(for agents: [AgentKind]) async {
        await withTaskGroup(of: (AgentKind, [ModelChoice.Option]?, UUID).self) { group in
            for agent in agents {
                guard let path = paths[agent] else { continue }
                let id = UUID()
                modelRefreshIDs[agent] = id
                let searchPath = ProcessManager.searchPath
                group.addTask {
                    let models: [ModelChoice.Option]? = switch agent {
                    case .codex: await CodexModelReader.read(at: path, searchPath: searchPath)
                    case .copilot: await CopilotServer.models(at: path, searchPath: searchPath)
                    case .kiro: await KiroCLI.models(at: path, searchPath: searchPath)
                    case .opencode: await OpenCodeCLI.models(at: path, searchPath: searchPath)
                    case .claudeCode: nil
                    }
                    return (agent, models, id)
                }
            }
            for await (agent, models, id) in group {
                guard modelRefreshIDs[agent] == id, let models else { continue }
                discoveredModels[agent] = models
            }
        }
    }

    package func modelOptions(for agent: AgentKind) -> [ModelChoice.Option] {
        ModelChoice.options(for: agent, discovered: discoveredModels[agent])
    }

    package func validModel(_ id: String?, for agent: AgentKind) -> String? {
        ModelChoice.valid(id, for: agent, discovered: discoveredModels[agent])
    }

    package func modelTitle(_ id: String?) -> String {
        ModelChoice.title(of: id, discovered: discoveredModels.values.flatMap { $0 })
    }

    package func effortOptions(for agent: AgentKind, model: String?) -> [EffortChoice.Option] {
        EffortChoice.all(for: agent, model: model, discovered: discoveredModels[agent])
    }

    package func validEffort(_ id: String?, for agent: AgentKind, model: String?) -> String? {
        EffortChoice.valid(id, for: agent, model: model, discovered: discoveredModels[agent])
    }

    package func effortTitle(_ id: String?, for agent: AgentKind, model: String?) -> String {
        EffortChoice.summary(of: id, agent: agent, model: model,
                             discovered: discoveredModels[agent])
    }

    package var availableAgents: [AgentKind] {
        AgentKind.allCases.filter(isAvailable)
    }

    package func agentForNewSession(selected: AgentKind?) -> AgentKind? {
        if let selected, isAvailable(selected) { return selected }
        if isAvailable(agent) { return agent }
        return availableAgents.first
    }

    package var available: Bool { isAvailable(agent) }
}
