import SwiftUI

// The settings for the next turn are shared by Chat and Design. Both surfaces use this
// view so a choice has the same meaning and follows the same app default in either mode.
//
// Each control shows its own state rather than only its name: the agent by its tile, the
// model by name with the advisor it consults beside it, the effort as a meter, and how much the agent asks before it acts as a
// shield coloured by how far it is trusted. Design adds how far the look is pushed, which
// means nothing to a Chat turn and so is only shown there.
//
// The agent, model, effort and advisor only change between turns, so a turn never runs on mixed
// settings. While one runs they are locked: a click opens a note on why and when they
// unlock, with a way to stop the turn or have the menu open once it ends.
struct SessionRunSettingsControls: View {
    @Environment(ProjectStore.self) private var store
    @Environment(SessionRunner.self) private var runner
    @Environment(DialogPresenter.self) private var dialogs
    @Environment(AppSettings.self) private var appSettings
    @Environment(\.keyBindings) private var keyBindings

    let sessionID: UUID
    var wraps = false
    var showsDesignAmbition = false
    // Only one composer on screen answers the keys that open these menus.
    var takesShortcuts = false

    enum Locked: Hashable { case agent, model, effort }

    @State private var opens: [Locked: Int] = [:]
    @State private var unlockWave = 0
    @State private var flashes: [Locked: Int] = [:]

    var body: some View {
        if let session = store.session(sessionID) {
            let agent = session.agent
            let locked = runner.state(sessionID).isBusy
            let layout = wraps ? AnyLayout(FlowRow(spacing: Space.md)) : AnyLayout(HStackLayout(spacing: Space.md))
            layout {
                agentControl(session, locked: locked)
                    .unlockWave(unlockWave, index: 0)
                modelControl(session, lastRan: session.usage?.model(for: agent), locked: locked)
                    .unlockWave(unlockWave, index: 1)
                if agent.choosesEffort {
                    effortControl(session, locked: locked)
                        .unlockWave(unlockWave, index: 2)
                }
                switch agent {
                case .claudeCode, .kiro, .opencode: permissionsControl(agent: agent)
                case .codex: codexAccessControl(agent: agent)
                case .copilot: copilotAccessControl(agent: agent)
                }
                if showsDesignAmbition { ambitionControl }
            }
            .background { if takesShortcuts { shortcutKeys } }
            .task(id: agent) { await runner.catalog.discoverModels(for: agent) }
            .onChange(of: locked) { wasLocked, nowLocked in
                guard wasLocked, !nowLocked else { return }
                unlockWave += 1
            }
            .onChange(of: agent) { _, _ in
                flashes[.agent, default: 0] += 1
            }
        }
    }

    private var shortcutKeys: some View {
        ZStack {
            Button("") { opens[.agent, default: 0] += 1 }.appShortcut(.switchAgent)
            Button("") { opens[.model, default: 0] += 1 }.appShortcut(.changeModel)
            Button("") { opens[.effort, default: 0] += 1 }.appShortcut(.changeEffort)
        }
        .buttonStyle(.plain)
        .opacity(0)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }

    private var sessionSettings: SessionSettings {
        store.session(sessionID)?.settings ?? SessionSettings()
    }

    private func changeSettings(_ edit: (inout SessionSettings) -> Void) {
        var updated = sessionSettings
        edit(&updated)
        store.setSettings(updated, for: sessionID)
    }

    // MARK: - Agent

    // Design and diagnosis turns are written for the agent they started on, so only a
    // plain Chat session can move to another agent.
    private func canSwitchAgent(_ session: ChatSession) -> Bool {
        session.mode == .chat && !session.isDesignSession && !session.isTroubleshooting
    }

    @ViewBuilder private func agentControl(_ session: ChatSession, locked: Bool) -> some View {
        let agent = session.agent
        if canSwitchAgent(session) {
            AgentChip(agent: agent, locked: locked)
                .landingRings(flashes[.agent], colour: agent.tint, cornerRadius: ControlHeight.md, reach: 1.25)
                .appMenu(edge: .top, opens: opens[.agent] ?? 0) {
                    runner.state(sessionID).isBusy ? waitEntries() : agentEntries()
                }
                .appTooltip(locked ? lockedHelp("agent")
                                   : keyBindings.tooltip("Switch agent", for: .switchAgent))
                .accessibilityLabel("Agent: \(agent.title)\(agent.isBeta ? ", beta" : "")")
                .accessibilityHint(locked ? lockedHelp("agent") : "Opens the agents this session can continue in.")
        } else {
            AgentPill(agent: agent)
                .appTooltip(["This session always runs on \(agent.title).", agent.betaNote]
                    .compactMap { $0 }.joined(separator: " "))
                .accessibilityLabel("Agent: \(agent.title)\(agent.isBeta ? ", beta" : "")")
        }
    }

    private func agentEntries() -> [MenuEntry] {
        guard let session = store.session(sessionID) else { return [] }
        let agent = session.agent
        let used = session.agentsUsed
        let others = AgentKind.allCases.filter { $0 != agent && runner.catalog.isAvailable($0) }
        guard !others.isEmpty else {
            return [.note("No other agent is installed, so this session can only run on \(agent.title).")]
        }
        var entries: [MenuEntry] = [.heading("Continue this session in")]
        for other in others {
            let returning = used.contains(other)
            entries.append(.item(
                other.title, icon: other.symbol, iconTint: other.tint,
                badge: returning ? "BACK" : other.isBeta ? "BETA" : nil, badgeTint: other.tint,
                subtitle: AgentSwitch.blurb(for: other, returning: returning)) {
                    AgentSwitchDialog.open(other, in: sessionID, store: store, runner: runner,
                                           dialogs: dialogs)
                })
        }
        return entries
    }

    // MARK: - Waiting for the turn

    private func lockedHelp(_ word: String) -> String {
        "You can change the \(word) when this turn ends."
    }

    private func waitEntries() -> [MenuEntry] {
        guard let session = store.session(sessionID) else { return [] }
        return [
            .note("\(AgentSwitch.shortName(of: session.agent)) is still working."),
            .item("Stop the turn", kind: .destructive, icon: "stop.fill") {
                runner.stop(sessionID)
            },
        ]
    }

    // MARK: - Model

    private func modelControl(_ session: ChatSession, lastRan: String?, locked: Bool) -> some View {
        let agent = session.agent
        let catalog = runner.catalog
        let model = catalog.validModel(sessionSettings.model, for: agent)
        let choose = { (id: String?) in chooseModel(id, for: session) }
        let title = model.map { catalog.modelTitle($0) }
            ?? lastRan.map { ModelChoice.shortName(of: $0) }
            ?? "Default"
        // Claude Code's advisor is a second model, so it is chosen in the same menu and
        // named on the same pill.
        let advisor = agent.takesAdvisor ? advisorState(session) : nil
        let help = ["The model this session will use for its next turn.",
                    // A badge with a reason after it is explained by `problem` instead.
                    advisor?.problem == nil ? advisor?.badge.map { "\($0) is its advisor." } : nil]
            .compactMap { $0 }.joined(separator: " ")
        let overridden = model != nil || advisor?.override != nil
        let fullHelp = [help, overridden ? "Overridden for this session." : nil, advisor?.problem]
            .compactMap { $0 }.joined(separator: " ")

        return ModelPill(title: title, advisor: advisor?.badge, advisorRollsOn: advisor?.rollsOn,
                         locked: locked)
            .landingRings(flashes[.model], colour: Theme.brand, cornerRadius: ControlHeight.md, reach: 1.25)
            .appMenu(edge: .top, opens: opens[.model] ?? 0) {
                if runner.state(sessionID).isBusy { return waitEntries() }
                var entries: [MenuEntry] = [
                    .heading("\(agent.title) model"),
                    .item("Use \(agent.title) default", checked: model == nil) { choose(nil) },
                    .separator,
                ]
                entries += catalog.modelOptions(for: agent).compactMap { option in
                    option.id.map { id in
                        MenuEntry.item(option.title, checked: model == id,
                                       subtitle: option.detail) { choose(id) }
                    }
                }
                let modelNote = "Used from your next prompt. The conversation carries on as it is, though a different model may not reuse the cached context."
                if let advisor {
                    entries.append(.separator)
                    entries += advisorEntries(session, advisor)
                    // Set apart from the rows, so it does not read as one more choice.
                    entries += [.separator,
                                .note("\(modelNote) The advisor is a stronger model this one may consult when a step is worth a second opinion; a simple turn may never consult it. Each consultation is billed at the advisor's own rates.")]
                } else {
                    entries.append(.note(modelNote))
                }
                return entries
            }
            // Read when the pill first shows for this folder, so it can name the advisor
            // Claude Code's own setting picks.
            .task(id: advisor?.place) {
                if let place = advisor?.place { await catalog.readClaudeAdvisor(at: place) }
            }
            // Resting on the pill while the advisor is greyed out checks again, in case
            // Claude Code has been updated since.
            .onPointerHover { inside in
                guard inside, advisor?.tooOld != nil else { return }
                Task { await catalog.readVersion(of: agent) }
            }
            .appTooltip(locked ? lockedHelp("model") : keyBindings.tooltip(fullHelp, for: .changeModel))
            .accessibilityLabel("Model: \(title)\(advisor?.badge.map { ", advisor \($0)" } ?? "")")
            .accessibilityHint(locked ? lockedHelp("model") : "")
    }

    private func chooseModel(_ model: String?, for session: ChatSession) {
        let current = runner.catalog.validModel(sessionSettings.model, for: session.agent)
        guard model != current, !runner.state(sessionID).isBusy else { return }
        setModel(model, for: session.agent)
        flashes[.model, default: 0] += 1
        let title = model.map { runner.catalog.modelTitle($0) } ?? "the \(session.agent.title) default"
        mark(.model, value: model.map { runner.catalog.modelTitle($0) } ?? "\(session.agent.title) default",
             text: "Model changed to \(title).")
    }

    private func setModel(_ model: String?, for agent: AgentKind) {
        changeSettings {
            $0.model = model
            if let effort = $0.effort,
               runner.catalog.validEffort(effort, for: agent, model: model) == nil {
                $0.effort = nil
            }
        }
    }

    // A change made between turns is marked where the next turn will start, so the
    // transcript says which settings each turn ran on. A session with nothing in it yet has
    // no turn to set the change against.
    private func mark(_ kind: SettingsMarker.Kind, value: String, text: String) {
        guard let session = store.session(sessionID),
              !store.transcript(of: sessionID).isEmpty else { return }
        var message = ChatMessage(role: .system, text: text)
        message.marker = SettingsMarker(kind: kind, agent: session.agent, value: value)
        store.append(message, to: sessionID)
    }

    // MARK: - Effort

    @ViewBuilder private func effortControl(_ session: ChatSession, locked: Bool) -> some View {
        let agent = session.agent
        let settings = sessionSettings
        let model = runner.catalog.validModel(settings.model, for: agent)
        let levels = runner.catalog.effortOptions(for: agent, model: model).compactMap(\.id)
        // An agent with no effort setting gets no control for one, rather than one that
        // can only ever say Default.
        if !levels.isEmpty {
            let override = runner.catalog.validEffort(settings.effort, for: agent, model: model)
            let appDefault = runner.catalog.validEffort(runner.catalog.defaults(for: agent).effort,
                                                        for: agent, model: model)
            let chosen = override ?? appDefault
            let title = chosen.map { runner.catalog.effortTitle($0, for: agent, model: model) } ?? "Default"
            let inheritedEffort = appDefault.map { runner.catalog.effortTitle($0, for: agent, model: model) }
                ?? "\(agent.title) settings"
            let help = "How long the model thinks before it answers. Inherit Code Station's default, or choose a level for this run."

            EffortPill(title: title, lit: EffortMeter.lit(for: chosen, among: levels), locked: locked)
                .landingRings(flashes[.effort], colour: Theme.brand, cornerRadius: ControlHeight.md, reach: 1.25)
                .appMenu(edge: .top, opens: opens[.effort] ?? 0) {
                    if runner.state(sessionID).isBusy { return waitEntries() }
                    var entries: [MenuEntry] = [
                        .heading("Effort"),
                        .item("Use Code Station default (\(inheritedEffort))",
                              meter: EffortMeter.lit(for: appDefault, among: levels),
                              checked: override == nil) {
                            chooseEffort(nil, agent: agent, model: model, appDefault: appDefault)
                        },
                        .separator,
                    ]
                    entries += levels.map { level in
                        MenuEntry.item(runner.catalog.effortTitle(level, for: agent, model: model),
                                       meter: EffortMeter.lit(for: level, among: levels),
                                       checked: override == level) {
                            chooseEffort(level, agent: agent, model: model, appDefault: appDefault)
                        }
                    }
                    entries.append(.note("Used from your next prompt."))
                    return entries
                }
                .appTooltip(locked ? lockedHelp("effort")
                            : keyBindings.tooltip(override != nil ? "\(help) Overridden for this session." : help,
                                                  for: .changeEffort))
                .accessibilityLabel("Effort: \(title)")
                .accessibilityHint(locked ? lockedHelp("effort") : "")
        }
    }

    private func chooseEffort(_ level: String?, agent: AgentKind, model: String?, appDefault: String?) {
        let override = runner.catalog.validEffort(sessionSettings.effort, for: agent, model: model)
        guard level != override, !runner.state(sessionID).isBusy else { return }
        let before = override ?? appDefault
        changeSettings { $0.effort = level }
        let after = level ?? appDefault
        guard before != after else { return }
        flashes[.effort, default: 0] += 1
        let title = after.map { runner.catalog.effortTitle($0, for: agent, model: model) } ?? "the default"
        mark(.effort, value: title, text: "Effort changed to \(title).")
    }

    // MARK: - Advisor

    // What the model pill needs to say about a Claude Code session's advisor.
    private struct AdvisorState {
        var override: String?
        var appDefault: String?
        var saved: AdvisorChoice.Saved
        var place: AgentCatalog.ClaudeSettingsPlace?
        // Set when the installed Claude Code is too old to take an advisor.
        var tooOld: String?
        // The advisor named on the pill, nil when none would run.
        var badge: String?
        // What the person picked, so only a new pick or model rolls the name.
        var rollsOn: AnyHashable
        // Why the advisor that was asked for does not run, for the tooltip.
        var problem: String?
    }

    private func advisorState(_ session: ChatSession) -> AdvisorState {
        let agent = session.agent
        let catalog = runner.catalog
        let override = AdvisorChoice.valid(sessionSettings.advisorModel)
        let appDefault = catalog.defaults(for: agent).advisorModel
        let chosen = AdvisorChoice.resolved(session: override, appDefault: appDefault, agent: agent)
        let refusal = chosen.model.flatMap { runner.advisorRefusal($0, in: session) }
        let tooOld = catalog.advisorTooOldNote(for: agent)
        let saved = runner.claudeSavedAdvisor(for: session)
        // The advisor the launch would name, picked here or saved in Claude's settings, and
        // whether it ranks below the session's model, which Claude Code leaves it out for.
        let advisor = chosen.model ?? (chosen == .claudeSetting ? saved.model : nil)
        let model = sessionSettings.model
        let unused = advisor.map { AdvisorChoice.isNeverAttached(advisor: $0, to: model) } ?? false
        let problem: String?
        if let tooOld {
            // Said only when an advisor was asked for, so the model's own tooltip is not
            // taken over by a setting the person never touched.
            problem = chosen.model != nil ? tooOld : nil
        } else if chosen.model != nil && saved == .disabled {
            // Claude's own settings can switch the advisor off in a way no flag overrides.
            problem = Self.switchedOffHelp(agent: agent)
        } else if refusal == .mainModel {
            problem = "This model does not take an advisor, so turns run without one. Pick another model, or pick the advisor again to try once more."
        } else if refusal != nil {
            problem = "\(AdvisorChoice.title(of: chosen)) was refused as an advisor by \(agent.title), so turns run without it. Pick it again to try once more."
        } else if unused {
            problem = Self.unusedHelp(advisor: advisor ?? "", model: model ?? "", agent: agent)
        } else {
            problem = nil
        }
        return AdvisorState(
            override: override, appDefault: appDefault, saved: saved,
            place: runner.claudeSettingsPlace(for: session), tooOld: tooOld,
            badge: tooOld != nil ? nil : Self.advisorBadge(chosen, saved: saved, unused: unused),
            rollsOn: AnyHashable([override ?? appDefault ?? "", model ?? ""]),
            problem: problem)
    }

    // The advisor's name on the model pill, beside the advisor glyph, or nil when no
    // advisor would run. Following Claude Code's setting names what that setting picks
    // once it is read. A pick that ranks below the session's model, or that Claude's
    // settings switch off, is still the pick, so it stays named with what stops it.
    nonisolated static func advisorBadge(_ choice: AdvisorChoice.Resolved,
                                         saved: AdvisorChoice.Saved = .unknown,
                                         unused: Bool = false) -> String? {
        switch choice {
        case .off:
            return nil
        case .claudeSetting:
            guard let id = saved.model else { return nil }
            return ModelChoice.shortName(of: id) + (unused ? " · unused" : "")
        case .model(let id):
            let name = ModelChoice.shortName(of: id)
            return saved == .disabled ? "\(name) · off" : unused ? "\(name) · unused" : name
        }
    }

    // Why a picked advisor does not run when Claude's own settings switch it off.
    nonisolated static func switchedOffHelp(agent: AgentKind) -> String {
        "\(agent.title)'s settings set \(AdvisorChoice.disablingVariable) in their env, which switches the advisor off whatever is picked here, so turns run without it. Take it out of those settings to use an advisor."
    }

    nonisolated static func unusedHelp(advisor: String, model: String, agent: AgentKind) -> String {
        "\(AdvisorChoice.cannotAdvise(advisor, model)): an advisor has to be at least as capable as the session's model, so \(agent.title) runs without it. Pick a stronger advisor, or a lighter model to use this one."
    }

    // What following Claude Code's setting does, as far as the setting has been read.
    nonisolated static func claudeSettingSubtitle(_ saved: AdvisorChoice.Saved, agent: AgentKind) -> String {
        switch saved {
        case .unknown:
            "Whatever /advisor last saved in \(agent.title)'s settings."
        case .none:
            "\(agent.title)'s settings name no advisor, so none is consulted."
        case .disabled:
            "\(agent.title)'s settings switch the advisor off, so none is consulted."
        case .model(let id):
            "\(agent.title)'s settings name \(ModelChoice.title(of: id))."
        }
    }

    private func advisorEntries(_ session: ChatSession, _ state: AdvisorState) -> [MenuEntry] {
        let agent = session.agent
        if let tooOld = state.tooOld { return [.heading("Advisor"), .note(tooOld)] }
        let override = state.override
        let saved = state.saved
        let appDefault = state.appDefault
        // What Claude's setting names goes under the row rather than inside its brackets,
        // which would otherwise hold brackets of their own.
        let inherited = AdvisorChoice.resolved(appDefault)
        var entries: [MenuEntry] = [
            .heading("Advisor"),
            .item("Use Code Station default (\(AdvisorChoice.title(of: inherited)))", checked: override == nil,
                  subtitle: inherited == .claudeSetting ? Self.claudeSettingSubtitle(saved, agent: agent) : nil) {
                chooseAdvisor(nil)
            },
            .separator,
            .item(AdvisorChoice.title(of: .claudeSetting),
                  checked: override == AdvisorChoice.claudeSetting,
                  subtitle: Self.claudeSettingSubtitle(saved, agent: agent)) {
                chooseAdvisor(AdvisorChoice.claudeSetting)
            },
            .item(AdvisorChoice.title(of: .off), checked: override == AdvisorChoice.off,
                  subtitle: "No second model is consulted.") {
                chooseAdvisor(AdvisorChoice.off)
            },
        ]
        let model = sessionSettings.model
        for option in AdvisorChoice.models {
            guard let id = option.id else { continue }
            // One that ranks below the session's model cannot be picked: Claude Code would
            // start without it. A pick made before the model changed stays checked.
            let ranksBelow = AdvisorChoice.isNeverAttached(advisor: id, to: model)
            let subtitle = ranksBelow
                ? "\(AdvisorChoice.cannotAdvise(id, model ?? "")), which outranks it."
                : runner.advisorRefusal(id, in: session) == .advisor
                ? "\(agent.title) refused this advisor earlier. Pick it to try again."
                : option.detail
            entries.append(.item(option.title, checked: override == id, subtitle: subtitle,
                                 disabled: ranksBelow,
                                 help: ranksBelow ? Self.unusedHelp(advisor: id, model: model ?? "", agent: agent) : nil) {
                chooseAdvisor(id)
            })
        }
        return entries
    }

    // Every pick goes to the runner, the one already set included: picking it again is
    // how an advisor Claude Code refused gets another try, and the pill answers that too.
    private func chooseAdvisor(_ value: String?) {
        guard !runner.state(sessionID).isBusy else { return }
        let retries = runner.catalog.hasAdvisorRefusals
        if runner.setAdvisor(value, sessionID: sessionID) || retries {
            flashes[.model, default: 0] += 1
        }
    }

    // MARK: - Design ambition

    private var ambitionControl: some View {
        let override = sessionSettings.designAmbition
        let appDefault = appSettings.designAmbition
        let selected = override ?? appDefault
        let help = "How far the design pushes the look. Takes effect from the next turn."

        return AmbitionPill(ambition: selected)
            .appMenu(edge: .top) {
                var entries: [MenuEntry] = [
                    .item("Use Code Station default (\(appDefault.title))",
                          icon: "paintbrush.pointed", iconTint: appDefault.tint,
                          checked: override == nil) {
                        changeSettings { $0.designAmbition = nil }
                    },
                    .separator,
                ]
                entries += DesignAmbition.allCases.map { ambition in
                    MenuEntry.item(ambition.title, icon: "paintbrush.pointed",
                                   iconTint: ambition.tint,
                                   checked: override == ambition,
                                   subtitle: ambition.detail) {
                        changeSettings { $0.designAmbition = ambition }
                    }
                }
                return entries
            }
            .appTooltip(override != nil ? "\(help) Overridden for this session." : help)
            .accessibilityLabel("Design ambition: \(selected.title)")
    }

    // MARK: - Asks before

    private func permissionsControl(agent: AgentKind) -> some View {
        let settings = sessionSettings
        let defaults = runner.catalog.defaults(for: agent)
        let selected = (settings.permissionMode ?? defaults.permissionMode ?? .fallback)
        let appDefault = (defaults.permissionMode ?? .fallback)
        return shieldControl(
            tone: TrustTone(selected),
            title: selected.shortTitle,
            overridden: settings.permissionMode != nil,
            help: "How much the agent asks before it acts.",
            defaultEntry: (title: defaultTitle(appDefault.shortTitle), tone: TrustTone(appDefault)),
            options: PermissionMode.choices(for: agent).map {
                ShieldOption(id: $0, title: $0.shortTitle, detail: $0.title,
                             tone: TrustTone($0))
            },
            selection: Binding(get: { settings.permissionMode },
                               set: { mode in changeSettings { $0.permissionMode = mode } }))
    }

    private func codexAccessControl(agent: AgentKind) -> some View {
        let settings = sessionSettings
        let override = settings.codexSandboxMode
        let appDefault = (runner.catalog.defaults(for: agent).codexSandboxMode ?? .workspaceWrite)
        let selected = override ?? appDefault
        return shieldControl(
            tone: TrustTone(selected),
            title: selected.summary,
            overridden: override != nil,
            help: selected.detail,
            defaultEntry: (title: defaultTitle(appDefault.title), tone: TrustTone(appDefault)),
            options: CodexSandboxMode.allCases.map {
                ShieldOption(id: $0, title: $0.title,
                             detail: $0 == .fullAccess ? Self.unrestricted : nil,
                             tone: TrustTone($0))
            },
            selection: Binding(get: { override },
                               set: { value in changeSettings { $0.codexSandboxMode = value } }))
    }

    private func copilotAccessControl(agent: AgentKind) -> some View {
        let settings = sessionSettings
        let override = settings.copilotAccessMode
        let appDefault = (runner.catalog.defaults(for: agent).copilotAccessMode ?? .workspace)
        let selected = override ?? appDefault
        return shieldControl(
            tone: TrustTone(selected),
            title: selected.summary,
            overridden: override != nil,
            help: selected.detail,
            defaultEntry: (title: defaultTitle(appDefault.title), tone: TrustTone(appDefault)),
            options: CopilotAccessMode.allCases.map {
                ShieldOption(id: $0, title: $0.title,
                             detail: $0 == .fullAccess ? Self.unrestricted : nil,
                             tone: TrustTone($0))
            },
            selection: Binding(get: { override },
                               set: { value in changeSettings { $0.copilotAccessMode = value } }))
    }

    private static let unrestricted = "No file, service, or network restrictions."

    private struct ShieldOption<Choice: Hashable> {
        let id: Choice
        let title: String
        let detail: String?
        let tone: TrustTone
    }

    private func defaultTitle(_ resolved: String?) -> String {
        resolved.map { "Use the default (\($0))" } ?? "Use the default"
    }

    private func shieldControl<Choice: Hashable>(tone: TrustTone, title: String, overridden: Bool, help: String,
                               defaultEntry: (title: String, tone: TrustTone),
                               options: [ShieldOption<Choice>],
                               selection: Binding<Choice?>) -> some View {
        ShieldPill(tone: tone, title: title)
            .appMenu(edge: .top) {
                var entries: [MenuEntry] = [
                    .item(defaultEntry.title, icon: "shield", iconTint: defaultEntry.tone.ink,
                          checked: selection.wrappedValue == nil) {
                        selection.wrappedValue = nil
                    },
                    .separator,
                ]
                entries += options.map { option in
                    MenuEntry.item(option.title,
                                   kind: option.tone == .unrestricted ? .destructive : .plain,
                                   icon: "shield", iconTint: option.tone.ink,
                                   checked: selection.wrappedValue == option.id,
                                   subtitle: option.detail) {
                        selection.wrappedValue = option.id
                    }
                }
                return entries
            }
            .appTooltip(overridden ? "\(help) Overridden for this session." : help)
            .accessibilityLabel("Asks before: \(title)")
    }
}

// MARK: - Agent

// A session that cannot change its agent shows it on the same capsule as the controls
// beside it, but drawn as an outline, with no chevron and no answer to the pointer.
private struct AgentPill: View {
    let agent: AgentKind

    var body: some View {
        HStack(spacing: Space.sm) {
            Image(systemName: agent.symbol)
                .font(Typography.label)
                .foregroundStyle(.secondary)
            Text(agent.title)
                .font(Typography.label)
                .foregroundStyle(.secondary)
            if agent.isBeta { BetaChip() }
        }
        .lineLimit(1)
        .padding(.horizontal, Space.md)
        .frame(height: ControlHeight.md)
        .overlay(Capsule().strokeBorder(Theme.border))
        .contentShape(Capsule())
        .fixedSize()
        .accessibilityElement(children: .ignore)
    }
}

// The agent on its own tile and colour. Locked, the tile greys out and the words go quiet.
private struct AgentChip: View {
    let agent: AgentKind
    let locked: Bool

    var body: some View {
        BarPill {
            HStack(spacing: Space.sm) {
                ReviewAvatar(agent: agent, size: ControlHeight.xs - Space.xs, muted: locked)
                RollingText(agent.title, font: Typography.label)
                    .foregroundStyle(locked ? .secondary : .primary)
                if agent.isBeta { BetaChip() }
                LockChevron(locked: locked)
            }
        }
        .motion(Motion.reveal, value: locked)
    }
}

// MARK: - Design ambition

// Each level has its own colour, quiet to loud like the shield: Restrained stays plain,
// Balanced takes the house green, and All out turns violet, so a session set to go big
// shows it at a glance.
extension DesignAmbition {
    var tint: Color {
        switch self {
        case .restrained: Color(nsColor: .secondaryLabelColor)
        case .balanced: Theme.accent
        case .allOut: Theme.showcase
        }
    }

    var pillFill: Color {
        switch self {
        case .restrained: Theme.field
        case .balanced: Theme.accent.opacity(0.14)
        case .allOut: Theme.showcase.opacity(0.14)
        }
    }

    // The words on the pill. A plain pill keeps them in the body colour, since grey text
    // would read as a control that is switched off.
    var pillInk: Color {
        self == .restrained ? Color(nsColor: .labelColor) : tint
    }
}

private struct AmbitionPill: View {
    let ambition: DesignAmbition

    // The level as it was before this change, so the word rolls up as the ambition rises
    // and down as it falls.
    @State private var previous: DesignAmbition?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        BarPill(fill: ambition.pillFill) {
            HStack(spacing: Space.sm) {
                Image(systemName: "paintbrush.pointed")
                    .font(Typography.label)
                    .foregroundStyle(ambition.tint)
                    // On the glyph rather than the pill, for the same reason as the shield.
                    .keyframeAnimator(initialValue: 1.0, trigger: reduceMotion ? nil : ambition) { glyph, scale in
                        glyph.scaleEffect(scale)
                    } keyframes: { _ in
                        SpringKeyframe(1.25, duration: 0.15)
                        SpringKeyframe(1.0, duration: 0.23, spring: .bouncy)
                    }
                RollingText(ambition.title, rising: rank(ambition) >= rank(previous ?? ambition),
                            font: Typography.label)
                    .foregroundStyle(ambition.pillInk)
                MenuChevron(size: 8, tint: ambition == .restrained ? .secondary : ambition.tint.opacity(0.7))
            }
        }
        .motion(Motion.pop, value: ambition)
        .onChange(of: ambition, initial: true) { _, now in previous = now }
    }

    private func rank(_ ambition: DesignAmbition) -> Int {
        DesignAmbition.allCases.firstIndex(of: ambition) ?? 0
    }
}
