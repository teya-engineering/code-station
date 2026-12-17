import Foundation
import StationCore

// What the menu behind a session's model pill shows: the models down one column and, for
// an agent that takes one, the advisors down the other. It is worked out from the
// session's settings alone, so the rows and the sentences can be checked without a
// window.
struct ModelMenu {
    struct Advisor {
        // The session's own choice, nil while it follows the app default.
        var override: String?
        var appDefault: String?
        var saved: AdvisorChoice.Saved = .unknown
        // How the agent refused the picked advisor, when it did.
        var refusal: AdvisorChoice.Refusal?
        // The advisors the agent refused earlier under this login.
        var refused: Set<String> = []
        // Why the installed agent cannot take an advisor at all.
        var tooOld: String?
    }

    var agent: AgentKind
    var options: [ModelChoice.Option]
    var model: String?
    // A session with no turns has no cached context for another model to miss.
    var hasTurns = false
    var advisor: Advisor?

    static let cacheWarning = "A different model may not reuse the cached context."

    func menu(pickModel: @escaping (String?) -> Void = { _ in },
              pickAdvisor: @escaping (String?) -> Void = { _ in }) -> PairedMenu {
        let lead = PairedMenu.Column(icon: "cpu", title: "Model", role: "does the work",
                                     hint: "The model that runs every turn of this session.",
                                     rows: modelRows(pick: pickModel))
        guard let advisor else {
            return PairedMenu(lead: lead, summary: PairedMenu.Line(opening + [.plain(" does the work.")]))
        }
        var partner = PairedMenu.Column(
            icon: "person.2.wave.2", title: "Advisor", role: "weighs in",
            hint: "A stronger model the main one may ask when a step is worth a second opinion. A simple turn may never ask it.")
        if let tooOld = advisor.tooOld {
            partner.note = PairedMenu.Note(title: "Needs a newer \(agent.title)", text: tooOld)
            return PairedMenu(lead: lead, partner: partner, summary: PairedMenu.Line(
                opening + [.plain(" does the work. This \(agent.title) is too old to take an advisor.")]))
        }
        let pairing = Pairing(advisor, model: model, agent: agent)
        partner.flag = advisor.saved == .disabled ? "off in settings" : nil
        partner.rows = advisorRows(advisor, pairing, pick: pickAdvisor)
        return PairedMenu(lead: lead, partner: partner, tie: pairing.tie, summary: summary(advisor, pairing))
    }

    // MARK: - Model

    private func name(of model: String) -> String {
        options.first { $0.id == model }?.title ?? ModelChoice.shortName(of: model)
    }

    private var modelWords: String {
        model.map(name(of:)) ?? "\(agent.title)'s default model"
    }

    private var opening: [PairedMenu.Line.Span] {
        [.plain("From your next prompt, "), .strong(modelWords)]
    }

    private func modelRows(pick: @escaping (String?) -> Void) -> [PairedMenu.Row] {
        var options = options
        // A model set by its full id has no row of its own, so it gets one while picked.
        if let model, !options.contains(where: { $0.id == model }) {
            options.append(ModelChoice.Option(id: model, title: ModelChoice.shortName(of: model),
                                              detail: "A model named by its full id.",
                                              caption: "Named by its full id"))
        }
        // Rank order only means something where an advisor has to match it.
        if agent.takesAdvisor { options = AdvisorChoice.strongestFirst(options) }
        return options.map { option in
            let checked = option.id == model
            let warning = hasTurns && !checked ? " \(Self.cacheWarning)" : ""
            return PairedMenu.Row(id: option.id ?? "default", icon: ModelChoice.symbol(of: option.id),
                                  label: option.title, caption: option.caption ?? option.detail,
                                  checked: checked,
                                  hint: PairedMenu.Line(option.detail + warning)) { pick(option.id) }
        }
    }

    // MARK: - Advisor

    // How the picked advisor stands to the session's model.
    private struct Pairing {
        // What following the app default comes to.
        let inherited: AdvisorChoice.Resolved
        let chosen: AdvisorChoice.Resolved
        // The Default row is the pick. Following Claude Code's setting is the same thing
        // while the app default follows it too.
        let onDefault: Bool
        // The advisor a launch would name, picked here or saved in Claude's settings.
        let effective: String?
        let unused: Bool
        let switchedOff: Bool
        let refusal: AdvisorChoice.Refusal?

        init(_ advisor: Advisor, model: String?, agent: AgentKind) {
            inherited = AdvisorChoice.resolved(advisor.appDefault)
            chosen = AdvisorChoice.resolved(session: advisor.override, appDefault: advisor.appDefault, agent: agent)
            let override = AdvisorChoice.valid(advisor.override)
            onDefault = override == nil || (inherited == .claudeSetting && override == AdvisorChoice.claudeSetting)
            effective = chosen.model ?? (chosen == .claudeSetting ? advisor.saved.model : nil)
            unused = effective.map { AdvisorChoice.isNeverAttached(advisor: $0, to: model) } ?? false
            switchedOff = advisor.saved == .disabled
            refusal = chosen.model == nil ? nil : advisor.refusal
        }

        // The word for what stops the picked advisor, nil while it runs.
        var stopped: String? {
            guard effective != nil else { return nil }
            return switchedOff ? "off" : refusal != nil ? "refused" : unused ? "unused" : nil
        }

        var tie: PairedMenu.Tie {
            effective == nil ? .none : stopped == nil ? .live : .cut
        }
    }

    private static func followsAgent(_ agent: AgentKind) -> String { "Follows \(agent.title)" }

    private func savedTrail(_ saved: AdvisorChoice.Saved) -> String? {
        switch saved {
        case .unknown: nil
        case .none: "none"
        case .disabled: "off"
        case .model(let id): ModelChoice.shortName(of: id)
        }
    }

    private func advisorRows(_ advisor: Advisor, _ pairing: Pairing,
                             pick: @escaping (String?) -> Void) -> [PairedMenu.Row] {
        let override = AdvisorChoice.valid(advisor.override)
        let followsClaude = pairing.inherited == .claudeSetting
        let claudeHint = PairedMenu.Line(SessionRunSettingsControls.claudeSettingSubtitle(advisor.saved, agent: agent))

        // What a row that follows a setting comes to, and what stops it when it is the pick.
        func trail(_ comesTo: String?, checked: Bool) -> String? {
            guard checked, let stopped = pairing.stopped, let comesTo, comesTo != stopped else { return comesTo }
            return "\(comesTo) · \(stopped)"
        }

        let defaultTrail: String? = switch pairing.inherited {
        case .claudeSetting: savedTrail(advisor.saved)
        case .off: "off"
        case .model(let id): ModelChoice.shortName(of: id)
        }
        var rows = [PairedMenu.Row(
            id: "default", icon: ModelChoice.symbol(of: nil), label: "Default",
            caption: followsClaude ? Self.followsAgent(agent) : "Follows the Code Station default",
            trail: trail(defaultTrail, checked: pairing.onDefault),
            checked: pairing.onDefault,
            hint: followsClaude ? claudeHint
                : PairedMenu.Line("Follows the Code Station default, which is \(AdvisorChoice.title(of: pairing.inherited)).")) {
                pick(nil)
            }]

        var models = AdvisorChoice.models
        // An advisor set by its full id has no row of its own, so it gets one while picked.
        if let id = pairing.onDefault ? nil : pairing.chosen.model, !models.contains(where: { $0.id == id }) {
            models.append(ModelChoice.Option(id: id, title: ModelChoice.shortName(of: id),
                                             detail: "An advisor named by its full id.",
                                             caption: "Named by its full id"))
        }
        for option in AdvisorChoice.strongestFirst(models) {
            guard let id = option.id else { continue }
            let checked = !pairing.onDefault && override == id
            // One that ranks below the session's model cannot be picked: the agent would
            // start without it. A pick made before the model changed stays checked.
            let below = AdvisorChoice.isNeverAttached(advisor: id, to: model)
            let refused = advisor.refused.contains(id)
            let outranked = "\(AdvisorChoice.cannotAdvise(id, model ?? "")), which outranks it. Pick a lighter model to use this one."
            rows.append(PairedMenu.Row(
                id: id, icon: ModelChoice.symbol(of: id), label: option.title,
                caption: below ? "Ranks below \(modelWords)" : option.caption ?? option.detail,
                trail: checked ? pairing.stopped : refused && !below ? "refused" : nil,
                warns: refused && !checked && !below,
                checked: checked,
                dimmed: below && !checked,
                hint: PairedMenu.Line(below ? outranked
                                      : refused ? "\(agent.title) refused this advisor earlier. Pick it to try again."
                                      : option.detail),
                help: below && !checked
                    ? SessionRunSettingsControls.unusedHelp(advisor: id, model: model ?? "", agent: agent) : nil) {
                    pick(id)
                })
        }

        rows.append(PairedMenu.Row(id: AdvisorChoice.off, icon: AdvisorChoice.offSymbol,
                                   label: AdvisorChoice.title(of: .off),
                                   caption: "No second model is asked",
                                   checked: !pairing.onDefault && override == AdvisorChoice.off,
                                   hint: PairedMenu.Line("No second model is consulted.")) {
            pick(AdvisorChoice.off)
        })
        // Only a row of its own while the app default is something else. Otherwise it
        // is what Default already does.
        if !followsClaude {
            let checked = override == AdvisorChoice.claudeSetting
            rows.append(PairedMenu.Row(id: AdvisorChoice.claudeSetting,
                                       icon: ModelChoice.symbol(of: nil),
                                       label: AdvisorChoice.title(of: .claudeSetting),
                                       caption: Self.followsAgent(agent),
                                       trail: trail(savedTrail(advisor.saved), checked: checked),
                                       checked: checked, hint: claudeHint) {
                pick(AdvisorChoice.claudeSetting)
            })
        }
        return rows
    }

    // What the pair comes to, in one sentence short enough for the two lines of the foot.
    private func summary(_ advisor: Advisor, _ pairing: Pairing) -> PairedMenu.Line {
        if pairing.switchedOff, pairing.chosen != .off {
            return PairedMenu.Line([
                .warn("\(agent.title)'s settings switch the advisor off"),
                .plain(", so turns run without one. Take "), .code(AdvisorChoice.disablingVariable),
                .plain(" out of them to use one."),
            ])
        }
        guard let effective = pairing.effective else {
            if pairing.chosen == .off {
                return PairedMenu.Line(opening + [.plain(" does the work alone. No advisor is asked.")])
            }
            let settings = advisor.saved == .unknown
                ? " does the work. The advisor follows \(agent.title)'s settings."
                : " does the work. \(agent.title)'s settings name no advisor, so none is asked."
            return PairedMenu.Line(opening + [.plain(settings)])
        }
        let name = ModelChoice.shortName(of: effective)
        if pairing.refusal == .mainModel {
            return PairedMenu.Line([
                .warn("\(modelWords) does not take an advisor"),
                .plain(", so turns run without one. Pick another model, or pick the advisor again to retry."),
            ])
        }
        if pairing.refusal != nil {
            return PairedMenu.Line([
                .warn("\(agent.title) refused \(name) as an advisor"),
                .plain(", so turns run without it. Pick it again to try once more."),
            ])
        }
        if pairing.unused {
            return PairedMenu.Line([
                .warn(AdvisorChoice.cannotAdvise(effective, model ?? "")),
                .plain(", which outranks it, so turns run without an advisor. Pick a stronger advisor or a lighter model."),
            ])
        }
        if pairing.chosen == .claudeSetting {
            return PairedMenu.Line(opening + [
                .plain(" does the work and may ask "), .strong(name),
                .plain(", as \(agent.title)'s settings say, at \(name) rates."),
            ])
        }
        return PairedMenu.Line(opening + [
            .plain(" does the work and may ask "), .strong(name),
            .plain(" on a hard step. Each ask is billed at \(name) rates."),
        ])
    }
}
