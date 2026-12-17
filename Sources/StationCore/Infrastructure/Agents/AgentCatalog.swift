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
    // What each installed CLI last said its version was. Read once the paths are found,
    // and again only while the advisor is greyed out for it, since reading starts the CLI.
    private var versions: [AgentKind: String]
    // The advisors Claude Code has refused to start with, so later launches go without
    // them instead of failing the same way. Kept for this run of the app only.
    private var refusedAdvisors: Set<AdvisorChoice.Refused> = []
    // The installed version, or the path when that is not known, of a CLI that did not
    // know the advisor flag at all.
    private var advisorUnknownTo: [AgentKind: String] = [:]
    // What Claude Code's own settings named as the advisor, for each place a picker asked
    // about. Read again when the app comes to the front, since they change outside it.
    private var claudeAdvisors: [ClaudeSettingsPlace: AdvisorChoice.Saved] = [:]
    @ObservationIgnored private let preferences: UserDefaults
    @ObservationIgnored private let discoversPaths: Bool
    @ObservationIgnored private var modelRefreshIDs: [AgentKind: UUID] = [:]
    @ObservationIgnored private var catalogsAsked: Set<AgentKind> = []
    @ObservationIgnored private var versionReadAt: [AgentKind: Date] = [:]
    @ObservationIgnored private let readsVersion: @Sendable (String, String) async -> String?
    @ObservationIgnored private let readsClaudeAdvisor: @Sendable (ClaudeSettingsPlace) -> AdvisorChoice.Saved

    package init(paths: [AgentKind: String]? = nil,
         discoveredModels: [AgentKind: [ModelChoice.Option]] = [:],
         versions: [AgentKind: String] = [:],
         preferences: UserDefaults = .standard,
         readsVersion: @escaping @Sendable (String, String) async -> String? = {
             await cliVersion(at: $0, searchPath: $1)
         },
         readsClaudeAdvisor: @escaping @Sendable (ClaudeSettingsPlace) -> AdvisorChoice.Saved = {
             AdvisorChoice.claudeSaved(configDirectory: URL(fileURLWithPath: $0.configDirectory),
                                       lead: $0.lead)
         }) {
        self.preferences = preferences
        self.readsVersion = readsVersion
        self.readsClaudeAdvisor = readsClaudeAdvisor
        self.versions = versions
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
        Task { [weak self] in await self?.readAdvisorVersions() }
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

    // MARK: - Installed versions

    package func installedVersion(of agent: AgentKind) -> String? { versions[agent] }

    // Asks the CLI for its version again. Claude Code updates itself, so a version read
    // once would leave the advisor greyed out after the update that makes it usable. A
    // read within the last few seconds is not repeated unless `force` says so.
    package func readVersion(of agent: AgentKind, force: Bool = false) async {
        guard let path = paths[agent] else { return }
        if !force, let last = versionReadAt[agent], Date().timeIntervalSince(last) < 20 { return }
        versionReadAt[agent] = Date()
        let output = await readsVersion(path, ProcessManager.searchPath)
        guard let version = output.flatMap({ AgentSwitch.versionNumber(from: $0, agent: agent) }),
              versions[agent] != version else { return }
        // A CLI that turned the flag down before its version was known was noted by its
        // path. It is the same CLI, so the note moves to the version it turns out to be.
        if versions[agent] == nil, let path = paths[agent], advisorUnknownTo[agent] == path {
            advisorUnknownTo[agent] = version
        }
        versions[agent] = version
        // What a different release refuses is not known yet.
        forgetAdvisorRefusals()
    }

    // The versions the advisor depends on, read again. Called when the paths are looked up
    // and when the app comes to the front, which is when an update is most likely to have
    // landed. `onlyGreyedOut` skips a CLI whose advisor already works, so coming to the
    // front does not start every CLI each time.
    package func readAdvisorVersions(onlyGreyedOut: Bool = false) async {
        for agent in AgentKind.allCases where agent.takesAdvisor {
            if onlyGreyedOut, versions[agent] != nil, advisorSupport(for: agent) == .supported { continue }
            await readVersion(of: agent)
        }
    }

    // MARK: - Advisor

    // The folders whose settings files Claude reads for one session: its config folder,
    // and the folder it runs in, which may hold project settings. Nil `lead` reads the
    // person's own settings alone, which is what the app default follows.
    package struct ClaudeSettingsPlace: Hashable, Sendable {
        package var configDirectory: String
        package var lead: String?

        package init(configDirectory: String, lead: String? = nil) {
            self.configDirectory = configDirectory
            self.lead = lead
        }
    }

    package func claudeSavedAdvisor(at place: ClaudeSettingsPlace) -> AdvisorChoice.Saved {
        claudeAdvisors[place] ?? .unknown
    }

    // Read at once, for a launch about to start: a few small files, and the launch must
    // not go by a reading from before the person last changed them.
    @discardableResult
    package func readClaudeAdvisorNow(at place: ClaudeSettingsPlace) -> AdvisorChoice.Saved {
        let saved = readsClaudeAdvisor(place)
        if claudeAdvisors[place] != saved { claudeAdvisors[place] = saved }
        return saved
    }

    // The files are read off the main thread, as a picker asks for them while it draws.
    package func readClaudeAdvisor(at place: ClaudeSettingsPlace) async {
        let reads = readsClaudeAdvisor
        let saved = await Task.detached { reads(place) }.value
        if claudeAdvisors[place] != saved { claudeAdvisors[place] = saved }
    }

    // Every place read so far, read again.
    package func readClaudeAdvisors() async {
        for place in claudeAdvisors.keys { await readClaudeAdvisor(at: place) }
    }

    package enum AdvisorSupport: Equatable {
        case supported
        // The installed version when it is known.
        case tooOld(installed: String?)
    }

    // A version that cannot be read counts as supported, so an unfamiliar version format
    // never takes the advisor away from a CLI that may well have it.
    package func advisorSupport(for agent: AgentKind) -> AdvisorSupport {
        guard agent.takesAdvisor else { return .tooOld(installed: nil) }
        let version = versions[agent]
        if let unknownTo = advisorUnknownTo[agent], unknownTo == version ?? paths[agent] {
            return .tooOld(installed: version)
        }
        if let version, agent.isTooOldForAdvisor(version) == true {
            return .tooOld(installed: version)
        }
        return .supported
    }

    // The sentence for a pill or a settings block that cannot offer an advisor.
    package func advisorTooOldNote(for agent: AgentKind) -> String? {
        guard case .tooOld(let installed) = advisorSupport(for: agent) else { return nil }
        let have = installed.map { " You have \($0)." } ?? ""
        return "The advisor needs \(agent.title) \(AgentKind.advisorMinimumVersion) or newer.\(have) Update \(agent.title) to use it."
    }

    // How a launch that asks for this advisor would be refused, going by what Claude Code
    // has already refused. Nil when nothing says it would be.
    package func advisorRefusal(_ advisor: String, mainModel: String?,
                        configFolder: String?) -> AdvisorChoice.Refusal? {
        if refusedAdvisors.contains(AdvisorChoice.Refused(mainModel: mainModel ?? "",
                                                          configFolder: configFolder)) {
            return .mainModel
        }
        if refusedAdvisors.contains(AdvisorChoice.Refused(advisor: advisor,
                                                          configFolder: configFolder)) {
            return .advisor
        }
        return nil
    }

    package func noteAdvisorRefused(_ refusal: AdvisorChoice.Refusal, advisor: String, mainModel: String?,
                            configFolder: String?, agent: AgentKind) {
        switch refusal {
        case .advisor:
            refusedAdvisors.insert(AdvisorChoice.Refused(advisor: advisor, configFolder: configFolder))
        case .mainModel:
            refusedAdvisors.insert(AdvisorChoice.Refused(mainModel: mainModel ?? "",
                                                         configFolder: configFolder))
        case .unknownFlag:
            // A CLI that does not know the flag refuses every advisor, so this is about
            // the CLI and lasts until its version changes.
            advisorUnknownTo[agent] = versions[agent] ?? paths[agent]
        }
    }

    // Called whenever the person picks an advisor, the one already set included: that is
    // how they say "try again" after fixing whatever caused the refusal.
    // Returns whether there was anything to forget.
    @discardableResult
    package func forgetAdvisorRefusals() -> Bool {
        guard !refusedAdvisors.isEmpty else { return false }
        refusedAdvisors = []
        return true
    }

    package var hasAdvisorRefusals: Bool { !refusedAdvisors.isEmpty }

}
