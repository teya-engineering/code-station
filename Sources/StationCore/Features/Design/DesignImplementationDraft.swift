import Foundation
import Observation

package struct DesignImplementationSettings: Equatable {
    package var agent: AgentKind
    package var settings: SessionSettings

    package init(agent: AgentKind, settings: SessionSettings) {
        self.agent = agent
        self.settings = settings
    }

    package func applying(to original: SessionSettings?) -> SessionSettings {
        var result = original ?? SessionSettings()
        result.model = settings.model
        result.effort = settings.effort
        result.permissionMode = agent.asksPermissions ? settings.permissionMode : nil
        result.codexSandboxMode = agent == .codex ? settings.codexSandboxMode : nil
        result.copilotAccessMode = agent == .copilot ? settings.copilotAccessMode : nil
        return result
    }
}

@MainActor
@Observable
package final class DesignImplementationDraft {
    package let catalog: AgentCatalog
    package let inherited: DesignImplementationSettings
    package private(set) var agent: AgentKind
    private var drafts: [AgentKind: SessionSettings]
    private var followsDefaultModel: Set<AgentKind> = []
    package var text = ""
    package var isExpanded = false
    package private(set) var isStarting = false
    package private(set) var failure: DesignHandoffLifecycle.Failure?
    package private(set) var effortAdjustment: String?

    package init(session: ChatSession, catalog: AgentCatalog) {
        self.catalog = catalog
        agent = session.agent
        let settings = session.settings ?? SessionSettings()
        inherited = DesignImplementationSettings(agent: session.agent, settings: settings)
        drafts = [session.agent: settings]
    }

    package var settings: SessionSettings { drafts[agent] ?? SessionSettings() }
    package var isInherited: Bool {
        agent == inherited.agent && !followsDefaultModel.contains(agent)
            && DesignImplementationSettings(agent: agent, settings: settings).applying(to: nil)
                == inherited.applying(to: nil)
    }
    package var hasAgents: Bool { !catalog.availableAgents.isEmpty }
    package var canStart: Bool { !isStarting && catalog.isAvailable(agent) }
    package var usesDefaultModel: Bool { followsDefaultModel.contains(agent) }
    package var model: String? {
        catalog.validModel(usesDefaultModel ? catalog.defaults(for: agent).model : settings.model, for: agent)
    }
    package var effort: String? {
        catalog.validEffort(settings.effort, for: agent, model: model) ?? defaultEffort
    }
    package var defaultEffort: String? {
        catalog.validEffort(catalog.defaults(for: agent).effort, for: agent, model: model)
    }
    package var effortLevels: [String] { catalog.effortOptions(for: agent, model: model).compactMap(\.id) }
    package var effortTitle: String {
        effort.map { catalog.effortTitle($0, for: agent, model: model) } ?? "Default"
    }
    package var modelTitle: String { catalog.modelTitle(model) }
    package var permission: PermissionMode { settings.permissionMode ?? catalog.defaults(for: agent).permissionMode ?? .fallback }
    package var codexAccess: CodexSandboxMode { settings.codexSandboxMode ?? catalog.defaults(for: agent).codexSandboxMode ?? .workspaceWrite }
    package var copilotAccess: CopilotAccessMode { settings.copilotAccessMode ?? catalog.defaults(for: agent).copilotAccessMode ?? .workspace }
    package var permissionTitle: String {
        switch agent {
        case .claudeCode, .kiro, .opencode: permission.shortTitle
        case .codex: codexAccess.summary
        case .copilot: copilotAccess.summary
        }
    }
    package var permissionDetail: String {
        switch agent {
        case .claudeCode, .kiro, .opencode: permission.detail(for: agent)
        case .codex: codexAccess.detail
        case .copilot: copilotAccess.detail
        }
    }
    package var summaryTitle: String {
        if !hasAgents { return "No agents available" }
        if !catalog.isAvailable(agent) { return "\(agent.title) is unavailable" }
        if isInherited { return "Same agent as the design session" }
        return agent == inherited.agent ? "\(agent.title) with custom settings" : "Implement with \(agent.title)"
    }
    package var summaryDetail: String {
        if !hasAgents { return "Install an agent in Settings to implement." }
        if !catalog.isAvailable(agent) { return "Choose another agent or install \(agent.title) in Settings." }
        if isInherited { return "\(agent.title), with the same model, effort and permissions." }
        return "\(modelTitle), \(effortTitle.lowercased()) effort, \(permissionTitle)."
    }

    package func reopen() {
        guard !isStarting else { return }
        isExpanded = false
        failure = nil
        catalog.refreshAvailableAgents()
    }

    package func chooseAgent(_ agent: AgentKind) {
        guard !isStarting, catalog.isAvailable(agent) else { return }
        if drafts[agent] == nil {
            drafts[agent] = SessionSettings()
            followsDefaultModel.insert(agent)
        }
        self.agent = agent
        effortAdjustment = nil
        validateEffort()
    }

    package func chooseModel(_ model: String?, useDefault: Bool = false) {
        guard !isStarting else { return }
        if useDefault { followsDefaultModel.insert(agent) }
        else { followsDefaultModel.remove(agent) }
        edit { $0.model = model }
        validateEffort()
    }

    package func edit(_ change: (inout SessionSettings) -> Void) {
        guard !isStarting else { return }
        var updated = settings
        change(&updated)
        drafts[agent] = updated
        effortAdjustment = nil
    }

    package func validateEffort() {
        guard !isStarting, let explicit = settings.effort,
              catalog.validEffort(explicit, for: agent, model: model) == nil else { return }
        edit { $0.effort = nil }
        effortAdjustment = "Effort reset to Default. \(modelTitle) does not support \(EffortChoice.summary(of: explicit, agent: agent).lowercased()) effort."
    }

    package func reset() {
        guard !isStarting else { return }
        agent = inherited.agent
        drafts[agent] = inherited.settings
        followsDefaultModel.remove(agent)
        effortAdjustment = nil
        isExpanded = false
    }

    package func start() -> DesignImplementationSettings? {
        guard canStart else { return nil }
        validateEffort()
        var resolved = settings
        resolved.model = model
        resolved.effort = effort
        resolved.permissionMode = agent.asksPermissions ? permission : nil
        resolved.codexSandboxMode = agent == .codex ? codexAccess : nil
        resolved.copilotAccessMode = agent == .copilot ? copilotAccess : nil
        isStarting = true
        failure = nil
        return DesignImplementationSettings(agent: agent, settings: resolved)
    }

    package func finish(_ failure: DesignHandoffLifecycle.Failure? = nil) {
        isStarting = false
        self.failure = failure
    }
}
