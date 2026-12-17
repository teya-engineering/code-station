import Foundation

// The second model a Claude Code session may consult: a stronger one the main model asks
// at key moments, so a cheaper model can do the bulk of the work. Claude Code publishes
// no catalog of advisors, so the ones every account has are curated here, the way
// `ModelChoice.claude` is.
//
// A stored choice is a model, or one of two words. `off` switches the advisor off for the
// launch. `claude` leaves the launch alone, so Claude Code follows the `advisorModel` in
// its own settings files, which is what every session did before the app knew about
// advisors. Nil in a session follows the app default, and nil in the app default is the
// same as `claude`.
package enum AdvisorChoice {
    package static let off = "off"
    package static let claudeSetting = "claude"

    // Set to switch the advisor off for one launch. Claude Code then ignores both its
    // saved advisor and the flag.
    // The mark of the choice to ask no advisor, beside the models' own marks.
    package static let offSymbol = "nosign"

    package static let disablingVariable = "CLAUDE_CODE_DISABLE_ADVISOR_TOOL"

    // Haiku is left out: it can call an advisor but cannot be one for the models here.
    package static let models: [ModelChoice.Option] = [
        ModelChoice.Option(id: "opus", title: "Opus",
                           detail: "The strongest reasoning, for a Sonnet or Haiku session.",
                           caption: "Strongest second opinion"),
        ModelChoice.Option(id: "sonnet", title: "Sonnet",
                           detail: "A lighter second opinion, for a Sonnet or Haiku session.",
                           caption: "A lighter second opinion"),
        ModelChoice.Option(id: "fable", title: "Fable",
                           detail: "The only advisor a Fable session takes.",
                           caption: "The only advisor Fable takes"),
    ]

    // What one launch does about the advisor.
    package enum Resolved: Equatable, Sendable {
        // Nothing is passed, so Claude Code's own settings decide.
        case claudeSetting
        case off
        case model(String)

        package var model: String? {
            if case .model(let id) = self { return id }
            return nil
        }
    }

    package static func valid(_ id: String?) -> String? {
        guard let id, !id.isEmpty else { return nil }
        guard id == off || id == claudeSetting || models.contains(where: { $0.id == id })
                || id.hasPrefix("claude-") else { return nil }
        return id
    }

    package static func resolved(_ stored: String?) -> Resolved {
        switch valid(stored) {
        case nil, claudeSetting: .claudeSetting
        case off: .off
        case let id?: .model(id)
        }
    }

    // What a session runs with: its own choice, or the app default while it has none.
    package static func resolved(session: String?, appDefault: String?, agent: AgentKind) -> Resolved {
        guard agent.takesAdvisor else { return .claudeSetting }
        return resolved(valid(session) ?? valid(appDefault))
    }

    // How a choice reads on the pill and in a sentence.
    package static func title(of choice: Resolved) -> String {
        switch choice {
        case .claudeSetting: "Claude Code's setting"
        case .off: "Off"
        case .model(let id): ModelChoice.title(of: id)
        }
    }

    // The same, with what Claude Code's own setting names spelled out when it has been
    // read, since "Claude Code's setting" alone does not say whether any advisor runs.
    package static func title(of choice: Resolved, saved: Saved) -> String {
        guard choice == .claudeSetting else { return title(of: choice) }
        return switch saved {
        case .unknown: title(of: choice)
        case .none: "Claude Code's setting, which names no advisor"
        case .disabled: "Claude Code's setting, which switches the advisor off"
        case .model(let id): "Claude Code's setting, which names \(ModelChoice.shortName(of: id))"
        }
    }

    // What Claude Code's own settings name as the advisor, for a launch that leaves the
    // choice to them.
    package enum Saved: Equatable, Sendable {
        // Not read yet.
        case unknown
        case none
        // A file sets the disabling variable in its `env`. Claude applies it at start,
        // after the app has set up the environment, so it switches off even an advisor
        // the app names on the command line.
        case disabled
        case model(String)

        package var model: String? {
            if case .model(let id) = self { return id }
            return nil
        }
    }

    // Read the way Claude settles its settings: the nearest file that names an advisor
    // wins. A file that sets the disabling variable in its `env` switches the advisor off
    // whatever the others say, as Claude applies every file's variables, and a picked
    // advisor with it. Managed settings an organisation installs are not read, so an
    // advisor they force is not seen here.
    package nonisolated static func claudeSaved(configDirectory: URL, lead: String?) -> Saved {
        var advisor: String?
        let files = AgentCommands.claudeSettingsFiles(base: configDirectory,
                                                      lead: lead.map { URL(fileURLWithPath: $0) })
        for file in files {
            guard let data = try? Data(contentsOf: file),
                  let fields = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else { continue }
            if let value = (fields["env"] as? [String: Any])?[disablingVariable] {
                let word = "\(value)".trimmed.lowercased()
                if !["", "0", "false"].contains(word) { return .disabled }
            }
            if let named = (fields["advisorModel"] as? String)?.trimmed, !named.isEmpty {
                advisor = named
            }
        }
        return advisor.map { .model($0) } ?? .none
    }

    // The word typed after /advisor for each choice, and the stored value it stands for.
    // `default` is not a stored value: it clears the session's own choice.
    package static let commandWords = models.compactMap(\.id) + [off, claudeSetting, "default"]

    // The pairings Claude Code never attaches: an advisor has to be at least as capable
    // as the model it advises, and it says so on stderr and starts without one. A model
    // is ranked by its family, read off an alias or a full id alike. A model of no known
    // family, or a session on Claude's default model, is never judged here: the warning
    // Claude Code prints is caught after the turn instead.
    package nonisolated static func isNeverAttached(advisor: String, to model: String?) -> Bool {
        guard let model, let advisorRank = rank(of: advisor), let modelRank = rank(of: model)
        else { return false }
        return advisorRank < modelRank
    }

    private static let ranks = ["haiku", "sonnet", "opus", "fable"]

    nonisolated private static func rank(of model: String) -> Int? {
        let id = model.lowercased()
        return ranks.firstIndex { id.contains($0) }
    }

    // Strongest family first, the order both columns of the model menu share, so a model
    // sits level with the advisors that may advise it. A choice with no id stays first,
    // a model of no known family goes last, and equals keep the order they came in.
    package nonisolated static func strongestFirst(_ options: [ModelChoice.Option]) -> [ModelChoice.Option] {
        func place(_ option: ModelChoice.Option) -> Int {
            guard let id = option.id else { return -1 }
            return rank(of: id).map { ranks.count - 1 - $0 } ?? ranks.count
        }
        return options.enumerated()
            .sorted { (place($0.element), $0.offset) < (place($1.element), $1.offset) }
            .map(\.element)
    }

    // Why a pairing is never attached, in the words the menu, the pill and the
    // transcript share.
    package nonisolated static func cannotAdvise(_ advisor: String, _ model: String) -> String {
        "\(ModelChoice.shortName(of: advisor)) can't advise \(ModelChoice.shortName(of: model))"
    }

    // The advisor and model named in the warning Claude Code prints when it leaves an
    // advisor out for ranking below the session's model:
    // `"sonnet" cannot advise "claude-fable-5-2" (...)`.
    package nonisolated static func unusedPair(in stderr: String) -> (advisor: String, model: String)? {
        guard let match = stderr.firstMatch(of: /"([^"]+)" cannot advise "([^"]+)"/) else { return nil }
        return (String(match.1), String(match.2))
    }

    // How Claude Code refuses an advisor before it starts, read off what it prints as it
    // exits. Nothing has run by then, so the turn can be started again without one.
    package enum Refusal: Equatable, Sendable {
        // "The model "x" cannot be used as an advisor.": the model cannot advise at
        // all, or the account or an organisation's list does not allow it.
        case advisor
        // "The model "x" does not support the advisor tool.": the session's own model
        // takes no advisor, whichever one is asked for.
        case mainModel
        // The CLI is older than the flag.
        case unknownFlag

        package init?(in message: String) {
            if message.contains("unknown option '--advisor'") {
                self = .unknownFlag
            } else if message.contains("cannot be used as an advisor") {
                self = .advisor
            } else if message.contains("does not support the advisor tool") {
                self = .mainModel
            } else {
                return nil
            }
        }
    }

    // One refusal the app remembers, so later launches leave the flag off rather than
    // fail the same way. Refusals come from the login and the CLI, not the session, so
    // one is remembered for every session that would ask the same thing under the same
    // config folder. A refusal about the session's model is kept with that model, since
    // the same advisor is fine under another.
    package struct Refused: Hashable, Sendable {
        package var advisor: String?
        package var mainModel: String?
        package var configFolder: String?

        package init(advisor: String? = nil, mainModel: String? = nil, configFolder: String? = nil) {
            self.advisor = advisor
            self.mainModel = mainModel
            self.configFolder = configFolder
        }
    }
}
