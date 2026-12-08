import SwiftUI

// The Agents tab keeps the agent CLIs one click apart while their defaults and account
// details stay with the agent they belong to.
struct AgentSettingsView: View {
    @Environment(SessionRunner.self) private var runner
    @Environment(AppSettings.self) private var appSettings
    @Environment(AccountUsageMonitor.self) private var usageMonitor: AccountUsageMonitor?
    @Environment(\.settingsNote) private var settingsNote
    @State private var selectedAgent: AgentKind
    @State private var claude = ClaudeAgentInfo()
    @State private var codex = CodexAgentInfo()
    @State private var copilot = CopilotAgentInfo()
    @State private var kiro = KiroAgentInfo()
    @State private var opencode = OpenCodeAgentInfo()
    @State private var loggingIn: AgentKind?

    let requestedAgent: AgentKind?

    private var defaults: SessionSettings { runner.catalog.defaults(for: selectedAgent) }

    init(selectedAgent: AgentKind,
         requestedAgent: AgentKind? = nil) {
        _selectedAgent = State(initialValue: requestedAgent ?? selectedAgent)
        self.requestedAgent = requestedAgent
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xxl) {
            defaultAgent.id(SettingsSearchTarget.agentDefault.id)
            agentTabs.id(SettingsSearchTarget.agentConfigure.id)
            agentSection(for: selectedAgent)
                .id(selectedAgent)
                .transition(.fadeIn)
        }
        .motion(Motion.reveal, value: selectedAgent)
        .sheet(item: $loggingIn, onDismiss: { refresh() }) { agent in
            AgentLoginSheet(agent: agent).appOverlays()
        }
        .onChange(of: requestedAgent) { _, agent in
            if let agent { selectedAgent = agent }
        }
        .onAppear { refreshAgentInfo() }
    }

    private func refresh() {
        runner.catalog.refreshAvailableAgents()
        refreshAgentInfo()
        Task { await runner.catalog.refreshDiscoveredModels() }
    }

    private func refreshAgentInfo() {
        claude.refresh()
        codex.refresh()
        copilot.refresh()
        kiro.refresh()
        opencode.refresh()
    }

    // MARK: - Agent tabs

    private var defaultAgent: some View {
        ChoiceBlock("AGENT") {
            SettingsCard {
                HStack(alignment: .top, spacing: Space.lg) {
                    VStack(alignment: .leading, spacing: Space.xxs) {
                        Text("Default agent")
                            .font(Typography.body.weight(.semibold))
                        Text("New sessions use this agent unless you choose a different one when creating them.")
                            .font(Typography.detail)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    OptionMenu(value: runner.catalog.agent.title) {
                        AgentKind.allCases.map { agent in
                            .item(agent.title,
                                  checked: runner.catalog.agent == agent,
                                  subtitle: agent.blurb) {
                                runner.catalog.agent = agent
                            }
                        }
                    }
                    .fixedSize(horizontal: true, vertical: false)
                }
                .padding(.horizontal, Space.lg)
                .padding(.vertical, Space.lg)
            }
        }
    }

    private var agentTabs: some View {
        ChoiceBlock("CONFIGURE", note: "Choose which agent's account and settings to view. This does not change the default agent.") {
            SettingsCard {
                HStack(spacing: Space.xs) {
                    ForEach(AgentKind.allCases) { kind in
                        ChoicePill(title: kind.title, selected: selectedAgent == kind) {
                            selectedAgent = kind
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, Space.lg)
                .padding(.vertical, Space.lg)
            }
        }
    }

    private func change(_ edit: (inout SessionSettings) -> Void) {
        var updated = defaults
        edit(&updated)
        runner.catalog.setDefaults(updated, for: selectedAgent)
    }

    // MARK: - One agent

    // What the pane shows about an agent, read off whichever info object owns it, so
    // the screen itself is drawn once for all of them.
    private struct AgentProfile {
        let heading: String
        let path: String?
        let version: String?
        let account: String?
        // Kept apart from the account text: a check still under way has words on the
        // row but no sign-in to show for them yet.
        let signedIn: Bool
        let plan: String?
        let usage: [AccountUsageWindow]
        let usageCheckedAt: Date?
        let usageLoading: Bool
        let usageEmptyMessage: String
        let usageNote: String
        let fileTitle: String
        let configFile: String
        let refresh: () -> Void
    }

    private func profile(for agent: AgentKind) -> AgentProfile {
        switch agent {
        case .claudeCode:
            AgentProfile(
                heading: "CLAUDE CODE",
                path: claude.path,
                version: claude.version,
                account: AgentAccount.claudeCode(claude).summary,
                signedIn: claude.account != nil,
                plan: claude.account?.plan,
                usage: usageMonitor?.usage[.claudeCode]?.windows
                    ?? runner.latestRateLimit[.claudeCode].map(AccountUsageMonitor.liveWindows) ?? [],
                usageCheckedAt: usageMonitor?.usage[.claudeCode]?.checkedAt
                    ?? runner.rateLimitsUpdatedAt[.claudeCode],
                usageLoading: usageMonitor?.usage[.claudeCode] == nil
                    && usageMonitor?.refreshing.contains(.claudeCode) == true,
                usageEmptyMessage: usageMonitor?.problems[.claudeCode]
                    ?? "Sign in to Claude Code to view account usage.",
                usageNote: "The same limits Claude Code's /usage shows, read from your Claude account and moved on by each turn.",
                fileTitle: "Claude Code settings",
                configFile: ".claude/settings.json",
                refresh: {
                    claude.refresh()
                    Task { await usageMonitor?.refresh(.claudeCode) }
                })
        case .codex:
            AgentProfile(
                heading: "CODEX",
                path: codex.path,
                version: codex.version,
                account: AgentAccount.codex(codex).summary,
                signedIn: codex.account != nil,
                plan: codex.account?.plan,
                usage: codex.usage?.windows ?? usageMonitor?.usage[.codex]?.windows ?? [],
                usageCheckedAt: codex.usage?.checkedAt ?? usageMonitor?.usage[.codex]?.checkedAt,
                usageLoading: codex.isRefreshingUsage,
                usageEmptyMessage: codex.account == nil
                    ? "Sign in to Codex to view account usage."
                    : "Codex did not return account usage details.",
                usageNote: "Read directly from your Codex account when this page opens or refreshes.",
                fileTitle: "Codex config",
                configFile: ".codex/config.toml",
                refresh: {
                    codex.refresh()
                    Task { await runner.catalog.refreshDiscoveredModels() }
                })
        case .copilot:
            AgentProfile(
                heading: "COPILOT",
                path: copilot.path,
                version: copilot.version,
                account: copilot.account?.summary
                    ?? (copilot.isCheckingAccount ? "Checking…" : nil),
                signedIn: copilot.account != nil,
                plan: nil,
                usage: usageMonitor?.usage[.copilot]?.windows ?? [],
                usageCheckedAt: usageMonitor?.usage[.copilot]?.checkedAt,
                usageLoading: usageMonitor?.usage[.copilot] == nil
                    && usageMonitor?.refreshing.contains(.copilot) == true,
                usageEmptyMessage: usageMonitor?.problems[.copilot]
                    ?? "Sign in with the GitHub CLI (gh auth login) to view Copilot's allowances.",
                usageNote: "Copilot's monthly allowances, read from GitHub with the gh CLI's login.",
                fileTitle: "Copilot config",
                configFile: ".copilot/config.json",
                refresh: {
                    copilot.refresh()
                    Task { await usageMonitor?.refresh(.copilot) }
                    Task { await runner.catalog.refreshDiscoveredModels() }
                })
        case .kiro:
            AgentProfile(
                heading: "KIRO",
                path: kiro.path,
                version: kiro.version,
                account: kiro.account?.summary
                    ?? (kiro.isCheckingAccount ? "Checking…" : kiro.accountProblem),
                signedIn: kiro.account != nil,
                plan: nil,
                usage: [],
                usageCheckedAt: nil,
                usageLoading: false,
                usageEmptyMessage: "Kiro does not share its account allowance with other apps. Your plan's credits are on app.kiro.dev.",
                usageNote: "Kiro counts usage in credits from your plan.",
                fileTitle: "Kiro settings",
                configFile: ".kiro/settings/cli.json",
                refresh: {
                    kiro.refresh()
                    Task { await runner.catalog.refreshDiscoveredModels() }
                })
        case .opencode:
            AgentProfile(
                heading: "OPENCODE",
                path: opencode.path,
                version: opencode.version,
                account: opencode.account?.summary
                    ?? (opencode.isCheckingAccount ? "Checking…" : opencode.accountProblem),
                signedIn: opencode.account != nil,
                plan: nil,
                usage: [],
                usageCheckedAt: nil,
                usageLoading: false,
                usageEmptyMessage: "OpenCode does not share its providers' allowances with other apps.",
                usageNote: "OpenCode reports what each turn cost, in dollars, from its providers' prices.",
                fileTitle: "OpenCode config",
                configFile: ".config/opencode/opencode.json",
                refresh: {
                    opencode.refresh()
                    Task { await runner.catalog.refreshDiscoveredModels() }
                })
        }
    }

    private func agentSection(for agent: AgentKind) -> some View {
        let profile = profile(for: agent)
        return VStack(alignment: .leading, spacing: Space.xxl) {
            ChoiceBlock(profile.heading, note: agent.betaNote, badge: agent.isBeta ? "BETA" : nil) {
                SettingsCard {
                    statusRow(installed: profile.path != nil,
                              signedIn: profile.signedIn,
                              refresh: profile.refresh)
                        .padding(.horizontal, Space.lg)
                        .padding(.vertical, Space.lg)
                    SettingsRowDivider()
                    if profile.path == nil {
                        missingCard(agent)
                    } else {
                        details(profile, agent: agent)
                    }
                    SettingsRowDivider()
                    signInRow(agent)
                }
            }
            .id(SettingsSearchTarget.agentDetails.id)
            accountUsage(profile).id(SettingsSearchTarget.agentUsage.id)
            model(for: agent).id(SettingsSearchTarget.agentModel.id)
            if agent.takesAdvisor { advisor(for: agent).id(SettingsSearchTarget.agentAdvisor.id) }
            if agent.choosesEffort { effort(for: agent).id(SettingsSearchTarget.agentEffort.id) }
            permissions(for: agent).id(SettingsSearchTarget.agentPermissions.id)
            cost(for: agent).id(SettingsSearchTarget.agentCost.id)
            files(title: profile.fileTitle,
                  note: "The CLI's own configuration, at ~/\(profile.configFile). It belongs to \(agent.title), so the app only points at it.",
                  path: FileManager.default.homeDirectoryForCurrentUser
                      .appendingPathComponent(profile.configFile).path)
                .id(SettingsSearchTarget.agentFiles.id)
        }
    }

    private func details(_ profile: AgentProfile, agent: AgentKind) -> some View {
        Group {
            detailRow("Version", profile.version ?? "…")
            // A warning, not a block: the minimum is the app's best reading of each CLI's
            // history, and most of an older CLI may still work.
            if let version = profile.version, agent.isOutdated(version) == true {
                Text("The app needs \(agent.title) \(agent.minimumVersion) or newer. Some sessions may fail until the CLI is updated.")
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .warningCard()
                    .padding(.horizontal, Space.lg)
                    .padding(.bottom, Space.md)
            }
            SettingsRowDivider()
            detailRow("Account", profile.account ?? "Signed out.")
            if let plan = profile.plan {
                SettingsRowDivider()
                detailRow("Plan", plan)
            }
            SettingsRowDivider()
            detailRow("Path", profile.path ?? "", mono: true)
        }
    }

    private func model(for agent: AgentKind) -> some View {
        ChoiceBlock("MODEL", note: "Applies from each session's next turn on.") {
            SettingsCard {
                let choices = runner.catalog.modelOptions(for: agent)
                ForEach(choices.indices, id: \.self) { index in
                    let choice = choices[index]
                    OptionRow(
                        title: choice.title,
                        detail: choice.detail,
                        selected: runner.catalog.validModel(defaults.model, for: agent) == choice.id) {
                            change {
                                $0.model = choice.id
                                if let effort = $0.effort,
                                   runner.catalog.validEffort(effort, for: agent,
                                                      model: choice.id) == nil {
                                    $0.effort = nil
                                }
                            }
                    }
                    if index < choices.count - 1 { SettingsRowDivider() }
                }
            }
        }
        .task(id: agent) { await runner.catalog.discoverModels(for: agent) }
    }

    // The advisor every session follows until it picks its own. Picking a row, the one
    // already chosen included, also lets an advisor Claude Code refused be tried again.
    private func advisor(for agent: AgentKind) -> some View {
        let catalog = runner.catalog
        let tooOld = catalog.advisorTooOldNote(for: agent)
        let selected = AdvisorChoice.valid(defaults.advisorModel) ?? AdvisorChoice.claudeSetting
        // The person's own settings alone: a project's settings may name another advisor
        // for the sessions in it, and the composer's pill says so for each session.
        let place = AgentCatalog.ClaudeSettingsPlace(configDirectory: agent.configDirectory().path, lead: nil)
        let saved = catalog.claudeSavedAdvisor(at: place)
        let rows: [(id: String, title: String, detail: String)] = [
            (AdvisorChoice.claudeSetting, AdvisorChoice.title(of: .claudeSetting),
             SessionRunSettingsControls.claudeSettingSubtitle(saved, agent: agent)),
            (AdvisorChoice.off, AdvisorChoice.title(of: .off), "No second model is consulted."),
        ] + AdvisorChoice.models.compactMap { option in
            option.id.map { id in
                // Judged against the default model, as a session with no model of its own
                // would run on it.
                AdvisorChoice.isNeverAttached(advisor: id, to: defaults.model)
                    ? (id, option.title, "\(AdvisorChoice.cannotAdvise(id, defaults.model ?? "")), the default model, which outranks it.")
                    : (id, option.title, option.detail)
            }
        }
        return ChoiceBlock("ADVISOR", note: tooOld
                           ?? "A second, stronger model the session's model consults when it judges a step worth a second opinion, so a cheaper model can do most of the work. A simple turn may never consult it; ask in the prompt to be sure. Each consultation is billed at the advisor's own rates. A session can pick its own from the composer.") {
            SettingsCard {
                ForEach(rows.indices, id: \.self) { index in
                    let row = rows[index]
                    OptionRow(title: row.title, detail: row.detail.isEmpty ? nil : row.detail,
                              selected: selected == row.id) {
                        catalog.forgetAdvisorRefusals()
                        change { $0.advisorModel = row.id }
                    }
                    .disabled(AdvisorChoice.isNeverAttached(advisor: row.id, to: defaults.model))
                    if index < rows.count - 1 { SettingsRowDivider() }
                }
            }
            .disabled(tooOld != nil)
        }
        .task(id: agent) {
            await catalog.readVersion(of: agent)
            await catalog.readClaudeAdvisor(at: place)
        }
    }

    private func effort(for agent: AgentKind) -> some View {
        ChoiceBlock("EFFORT", note: "How long the model thinks before it answers. More effort costs more tokens and more time. Default uses \(agent.title)'s own effort settings for the selected model.") {
            SettingsCard {
                HStack(spacing: Space.xs) {
                    ForEach(runner.catalog.effortOptions(for: agent, model: defaults.model),
                            id: \.title) { choice in
                        ChoicePill(
                            title: choice.title,
                            selected: runner.catalog.validEffort(defaults.effort, for: agent,
                                                         model: defaults.model) == choice.id) {
                                change { $0.effort = choice.id }
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .padding(.horizontal, Space.lg)
                .padding(.vertical, Space.lg)
            }
        }
    }

    @ViewBuilder private func permissions(for agent: AgentKind) -> some View {
        switch agent {
        case .claudeCode, .kiro, .opencode: claudePermissions(for: agent)
        case .codex: codexPermissions
        case .copilot: copilotPermissions
        }
    }

    private func claudePermissions(for agent: AgentKind) -> some View {
        ChoiceBlock("PERMISSIONS", note: agent.speaksACP
                    ? "Used by every \(agent.title) session unless that session has its own choice. Changes apply from its next turn."
                    : nil) {
            SettingsCard {
                let modes = PermissionMode.defaultChoices(for: agent)
                ForEach(modes.indices, id: \.self) { index in
                    let choice = modes[index]
                    OptionRow(title: choice.title,
                              detail: choice.detail(for: agent),
                              selected: (defaults.permissionMode ?? .fallback) == choice) {
                        change { $0.permissionMode = choice }
                    }
                    if index < modes.count - 1 { SettingsRowDivider() }
                }
            }
        }
    }

    private var codexPermissions: some View {
        ChoiceBlock("PERMISSIONS", note: "Used by every Codex session unless that session has its own choice. Changes apply from its next turn.") {
            SettingsCard {
                ForEach(CodexSandboxMode.allCases.indices, id: \.self) { index in
                    let mode = CodexSandboxMode.allCases[index]
                    OptionRow(title: mode.title,
                              detail: mode.detail,
                              selected: (defaults.codexSandboxMode ?? .workspaceWrite) == mode,
                              warning: mode == .fullAccess) {
                        change { $0.codexSandboxMode = mode }
                    }
                    if index < CodexSandboxMode.allCases.count - 1 { SettingsRowDivider() }
                }
            }
        }
    }

    private var copilotPermissions: some View {
        ChoiceBlock("PERMISSIONS", note: "Used by every Copilot session unless that session has its own choice. Changes apply from its next turn.") {
            SettingsCard {
                ForEach(CopilotAccessMode.allCases.indices, id: \.self) { index in
                    let mode = CopilotAccessMode.allCases[index]
                    OptionRow(title: mode.title,
                              detail: mode.detail,
                              selected: (defaults.copilotAccessMode ?? .workspace) == mode,
                              warning: mode == .fullAccess) {
                        change { $0.copilotAccessMode = mode }
                    }
                    if index < CopilotAccessMode.allCases.count - 1 { SettingsRowDivider() }
                }
            }
        }
    }

    // Hiding it only takes the figure off the screen. Sessions still record what they
    // spent, so turning this back on shows the full total rather than starting again.
    private func cost(for agent: AgentKind) -> some View {
        let note: String? = switch agent {
        case .claudeCode, .opencode: nil
        case .kiro: "Kiro counts usage in plan credits, so its sessions show the credits they used rather than dollars."
        default: "\(agent.title) reports no cost of its own, so its sessions have nothing to show until it does."
        }
        return ChoiceBlock("COST", note: note) {
            SettingsCard {
                SettingsToggleRow(
                    "Show what a session has spent",
                    detail: agent == .kiro
                        ? "The credits on the session bar, and the Spent line in the hints."
                        : "The dollar figure on the session bar, and the Spent line in the hints.",
                    isOn: Binding(get: { appSettings.showsCost(for: agent) },
                                  set: { appSettings.setShowsCost($0, for: agent) }))
                    .padding(.horizontal, Space.lg)
                    .padding(.vertical, Space.lg)
            }
        }
    }

    // MARK: - Shared pieces

    private func accountUsage(_ profile: AgentProfile) -> some View {
        ChoiceBlock("CURRENT USAGE", note: profile.usageNote) {
            SettingsCard {
                if profile.usageLoading {
                    usageMessage("Checking current usage…")
                } else if profile.usage.isEmpty {
                    usageMessage(profile.usageEmptyMessage)
                } else {
                    let windows = profile.usage
                    ForEach(windows.indices, id: \.self) { index in
                        usageRow(windows[index])
                        if index < windows.count - 1 || profile.usageCheckedAt != nil {
                            SettingsRowDivider()
                        }
                    }
                    if let checkedAt = profile.usageCheckedAt {
                        Text("Updated \(checkedAt.formatted(date: .abbreviated, time: .shortened))")
                            .font(Typography.caption)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, Space.lg)
                            .padding(.vertical, Space.md)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }
            }
        }
    }

    private func usageMessage(_ text: String) -> some View {
        Text(text)
            .font(Typography.detail)
            .foregroundStyle(.secondary)
            .padding(.horizontal, Space.lg)
            .padding(.vertical, Space.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func usageRow(_ window: AccountUsageWindow) -> some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(alignment: .firstTextBaseline, spacing: Space.lg) {
                Text(window.title)
                    .font(Typography.body.weight(.semibold))
                Spacer(minLength: 0)
                Text("\(window.usedPercent)% used")
                    .font(Typography.detail.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            Meter(fraction: window.usedFraction, colour: window.colour, height: 5)
            if let resetsAt = window.resetsAt {
                Text("Resets \(resetsAt.formatted(date: .abbreviated, time: .shortened))")
                    .font(Typography.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, Space.lg)
        .padding(.vertical, Space.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func statusRow(installed: Bool, signedIn: Bool, refresh: @escaping () -> Void) -> some View {
        HStack(spacing: Space.md) {
            Circle()
                .fill(!installed ? Theme.dotOff : !signedIn ? Theme.attention : Theme.dotOn)
                .frame(width: 7, height: 7)
            Text(!installed ? "Not installed" : !signedIn ? "Not signed in" : "Connected")
                .font(Typography.body.weight(.semibold))
            Spacer(minLength: 0)
            InlineLink(title: "Refresh", action: refresh)
        }
    }

    private func missingCard(_ agent: AgentKind) -> some View {
        Text("Could not find the \"\(agent.command)\" command. Install \(agent.title) (\(agent.installHint)) and it will show up here; nothing in the app can run a session on it without that.")
            .font(Typography.detail)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, Space.lg)
            .padding(.vertical, Space.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func signInRow(_ agent: AgentKind) -> some View {
        HStack(alignment: .center, spacing: Space.lg) {
            Text("Sessions run whichever \"\(agent.command)\" is first on PATH. Signing in or out happens in the CLI itself; the button opens it right here, and Refresh picks the change up.")
                .font(Typography.detail)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            ActionButton(title: "Run \(agent.loginCommand)", tone: .outlined, icon: "terminal") {
                loggingIn = agent
            }
        }
        .padding(.horizontal, Space.lg)
        .padding(.vertical, Space.lg)
    }

    private func detailRow(_ label: String, _ value: String, mono: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.lg) {
            Text(label)
                .font(Typography.detail)
                .foregroundStyle(.secondary)
                .frame(width: 92, alignment: .leading)
            Text(value)
                .font(mono ? Typography.code : Typography.body)
                .textSelection(.enabled)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Space.lg)
        .padding(.vertical, Space.md)
    }

    private func files(title: String, note: String, path: String) -> some View {
        ChoiceBlock("FILES") {
            SettingsCard {
                HStack(alignment: .top, spacing: Space.lg) {
                    VStack(alignment: .leading, spacing: Space.xxs) {
                        Text(title)
                            .font(Typography.body.weight(.semibold))
                        Text(note)
                            .font(Typography.detail)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    InlineLink(title: "Reveal") {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                        settingsNote("Revealed \(title) in Finder", "folder")
                    }
                }
                .padding(.horizontal, Space.lg)
                .padding(.vertical, Space.lg)
            }
        }
    }
}

extension AccountUsageWindow {
    var colour: Color {
        if usedPercent >= Self.criticalPercent { return Theme.deletion }
        if usedPercent >= Self.warningPercent { return Theme.attention }
        return Theme.dotOn
    }
}
