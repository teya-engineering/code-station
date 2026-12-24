import Foundation
import StationCore

// The parts of a brief that are worked out rather than typed: where and when it looks,
// what state each source is in, why a skill is suggested, and the lines the agent is told.
// Everything here is plain values, so the Brief step only has to draw it.

// Where and when the diagnosis looks. Both follow the words of the problem until the
// person picks one themselves, and Where falls back on the place this project was last
// diagnosed in.
struct TroubleshootBriefReading: Equatable {
    let environment: TroubleshootEnvironment?
    let environmentFromText: Bool
    let timeWindow: String
    let timeFromText: Bool

    init(brief: SessionComposerStore.TroubleshootBrief, kit: TroubleshootKit?,
         environments: [TroubleshootEnvironment]) {
        let named = TroubleshootRecognised.environment(in: brief.problem, environments: environments)?.environment
        if brief.environmentSetByHand {
            environment = brief.environment
            environmentFromText = false
        } else if let named {
            environment = named
            environmentFromText = true
        } else {
            environment = kit?.environment.flatMap { name in environments.first { $0.name == name } }
            environmentFromText = false
        }

        let found = TroubleshootRecognised.timeWindow(in: brief.problem)
        if brief.timeSetByHand {
            timeWindow = brief.incidentTime.trimmed
            timeFromText = false
        } else {
            timeWindow = found ?? ""
            timeFromText = found != nil
        }
    }
}

// MARK: - Sources

// One MCP server as the agent that will run the diagnosis sees it. The state is said in
// words on the kit, so a server that will be left behind is seen before the start.
struct TroubleshootSource: Identifiable, Equatable {
    enum State: Equatable {
        // The agent reached it when it last checked.
        case ready
        // The agent has it. Whether it answers is only known to agents that check.
        case configured
        case checking
        case needsSignIn
        case signingIn
        case cantConnect
        // Switched off in the agent's own configuration.
        case off
        // The agent does not have it at all.
        case notAdded
    }

    let name: String
    let state: State
    // Whether the app can start the sign-in for this agent.
    let canSignIn: Bool

    var id: String { name }

    // Whether the agent is told it has this server. One that is still being checked or
    // signed in to goes along, since it joins as soon as it answers.
    var goes: Bool {
        switch state {
        case .ready, .configured, .checking, .signingIn: true
        case .needsSignIn, .cantConnect, .off, .notAdded: false
        }
    }

    var answers: Bool { state == .ready || state == .configured }

    func word(for agent: AgentKind) -> String {
        switch state {
        case .ready: "Ready"
        case .configured: "Configured"
        case .checking: "Checking…"
        case .needsSignIn: "Needs sign-in"
        case .signingIn: "Signing in…"
        case .cantConnect: "Can’t connect"
        case .off: "Off in \(agent.title)"
        case .notAdded: "Not added to \(agent.title)"
        }
    }

    // How an agent's own word for a server reads on the kit.
    init(name: String, registration: AgentConfiguredServer.Registration?) {
        self.name = name
        guard let registration else {
            state = .notAdded
            canSignIn = false
            return
        }
        state = switch registration.status {
        case .connected: .ready
        case .on: .configured
        case .needsSignIn: .needsSignIn
        case .cantConnect: .cantConnect
        case .off, .working(.turningOff): .off
        case .working(.signingIn): .signingIn
        case .working(.checking), .working(.turningOn): .checking
        }
        canSignIn = registration.offersSignIn && state == .needsSignIn
    }

    init(name: String, state: State, canSignIn: Bool = false) {
        self.name = name
        self.state = state
        self.canSignIn = canSignIn
    }

    // Every server the app manages, as this agent holds it. Claude Code is the only one
    // that says whether a server answers. Codex says whether it is signed in, Copilot
    // only whether it is on, and an ACP agent is handed the servers when a session opens.
    @MainActor
    static func all(for agent: AgentKind, servers: [Server], claude: ClaudeCodeManager,
                    codex: CodexCodeManager, copilot: CopilotCodeManager) -> [TroubleshootSource] {
        servers.map { server in
            let name = server.name
            switch agent {
            case .claudeCode:
                // Until the first full check answers, a server Claude holds is not known
                // to be ready or not.
                if claude.isRegistered(name), claude.health[name] == nil, claude.work(on: name) == nil,
                   claude.isCheckingAll {
                    return TroubleshootSource(name: name, state: .checking)
                }
                return TroubleshootSource(name: name, registration: claude.registration(of: name))
            case .codex:
                let registration = codex.entries[name].map { entry in
                    AgentConfiguredServer.Registration(
                        source: .codex, command: entry.command, args: entry.args, env: entry.env,
                        url: entry.url, type: entry.type, headers: [:], enabled: entry.enabled,
                        auth: CodexCodeManager.auth(fromStatus: entry.authStatus),
                        work: codex.work(on: name))
                }
                return TroubleshootSource(name: name, registration: registration)
            case .copilot:
                let registration = copilot.entries[name].map { entry in
                    AgentConfiguredServer.Registration(
                        source: .copilot, command: entry.command, args: entry.args, env: entry.env,
                        url: entry.url, type: entry.type, headers: entry.headers, enabled: entry.enabled,
                        work: copilot.work(on: name))
                }
                return TroubleshootSource(name: name, registration: registration)
            case .kiro, .opencode:
                if server.disabled { return TroubleshootSource(name: name, state: .off) }
                let handed = ACPMCPServer(server, agent: agent, resolve: { _ in nil }) != nil
                return TroubleshootSource(name: name, state: handed ? .configured : .notAdded)
            }
        }
    }
}

// MARK: - Skills

enum TroubleshootSkillHint {
    // Words too common in skill names to say anything about a problem.
    private static let plainWords: Set<String> = [
        "specialist", "skill", "skills", "backend", "frontend", "helper", "tools", "tool", "code", "coding",
    ]

    // Why a skill is worth taking on this problem, in a few words, or nil when nothing
    // in the brief points at it. It only suggests: the person still ticks the box.
    static func reason(for skill: String, description: String?, problem: String,
                                   sources: [String]) -> String? {
        let words = skill.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map(String.init).filter { $0.count > 3 && !plainWords.contains($0) }
        if let word = words.first(where: { problem.localizedCaseInsensitiveContains($0) }) {
            return "Your text names \(word)"
        }
        let about = (skill + " " + (description ?? "")).lowercased()
        if !TraceInput.traceIDs(in: problem).isEmpty,
           ["trace", "tempo", "grafana", "observab"].contains(where: about.contains) {
            return "Your text has a trace id"
        }
        if let word = words.first(where: { word in sources.contains { $0.lowercased().contains(word) } }) {
            return "Matches your \(word) servers"
        }
        return nil
    }
}

// MARK: - What the agent is told

// The brief's instructions, read back in plain words before it is sent. Each line stands
// for something the agent really is told, so the list is built from the same choices the
// request is.
enum TroubleshootTold {
    enum Tone: Equatable { case plain, readOnly, attention }

    struct Line: Identifiable, Equatable {
        let icon: String
        // May hold `code` in backticks.
        let text: String
        var tone: Tone = .plain

        var id: String { text }
    }

    static func lines(environment: TroubleshootEnvironment?, timeWindow: String, problem: String,
                      skills: [String], sources: [TroubleshootSource], hasManagedServers: Bool,
                      mcpServersEnabled: Bool, agent: AgentKind) -> [Line] {
        var lines: [Line] = []

        let readOnly = switch environment {
        case .some(let place) where place.isDangerous: "Only read. Change nothing in \(place.title)."
        case .some(let place): "Only read. Propose a fix and wait before changing anything in \(place.title)."
        case .none: "Only read. Work out which environment this is from the text and the evidence."
        }
        lines.append(Line(icon: "shield", text: readOnly, tone: .readOnly))

        let window = timeWindow.trimmed
        let when = window.isEmpty ? "" : window.prefix(1).lowercased() + window.dropFirst()
        switch (environment, window.isEmpty) {
        case (.some(let place), false): lines.append(Line(icon: "globe", text: "Look in \(place.title) first, \(when)."))
        case (.some(let place), true): lines.append(Line(icon: "globe", text: "Look in \(place.title) first."))
        case (.none, false): lines.append(Line(icon: "clock", text: "Keep to this time window: \(when)."))
        case (.none, true): break
        }

        let traces = TraceInput.traceIDs(in: problem).map { "`\(TroubleshootRecognised.shortened($0))`" }
        if !traces.isEmpty {
            lines.append(Line(icon: "link", text: "Start from \(traces.count == 1 ? "trace" : "traces") \(listed(traces))."))
        }
        if let version = TroubleshootRecognised.version(in: problem) {
            lines.append(Line(icon: "tag", text: "Compare `\(version)` with the release before it."))
        }

        if skills.isEmpty {
            lines.append(Line(icon: "sparkles", text: "No skills to load. Use what you already know."))
        } else {
            let names = skills.sorted().map { "`\($0)`" }
            lines.append(Line(icon: "sparkles",
                              text: "Load \(listed(names)) before the first step \(names.count == 1 ? "it" : "each") covers."))
        }

        if !mcpServersEnabled {
            lines.append(Line(icon: "server.rack", text: "Use no MCP servers. Work from what is pasted here."))
        } else if !hasManagedServers {
            lines.append(Line(icon: "server.rack", text: "Use the MCP servers \(agent.title) already has."))
        } else {
            let going = sources.filter(\.goes)
            let behind = sources.filter { !$0.goes }.map { "`\($0.name)`" }
            var text = sources.isEmpty ? "Use no MCP servers."
                : going.isEmpty ? "No MCP server is ready."
                : "Use \(counted(going.count, "MCP server"))."
            if !behind.isEmpty { text += " Leave \(listed(behind)) behind until \(behind.count == 1 ? "it is" : "they are") ready." }
            lines.append(Line(icon: "server.rack", text: text, tone: behind.isEmpty ? .plain : .attention))
        }

        lines.append(Line(icon: "list.bullet.rectangle",
                          text: "Write each suspicion down as a lead, and file the evidence under it."))
        return lines
    }

    // "a", "a and b", "a, b and c".
    static func listed(_ names: [String]) -> String {
        guard names.count > 1 else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
    }
}

// MARK: - Readiness

// The one sentence under the kit that says whether the brief can go, and what to add when
// it cannot. A source that is not ready never stops the start: the sentence names it and
// the diagnosis goes without it.
struct TroubleshootReadiness: Equatable {
    enum Mood: Equatable { case ready, waiting, working, attention, blocked }

    let mood: Mood
    let text: String
    let canStart: Bool

    struct Inputs: Equatable {
        var agent: AgentKind
        var agentAvailable = true
        var dictating = false
        var hasProblem = false
        var starting = false
        var busy = false
        var mcpServersEnabled = true
        var sources: [TroubleshootSource] = []
    }

    init(_ inputs: Inputs) {
        let agent = inputs.agent.title
        if inputs.starting {
            self.init(mood: .working, text: "Preparing the diagnosis…", canStart: false)
        } else if inputs.dictating {
            self.init(mood: .blocked, text: "Stop dictating before starting the diagnosis.", canStart: false)
        } else if !inputs.agentAvailable {
            self.init(mood: .blocked, canStart: false,
                      text: "\(agent) CLI was not found on PATH. Sessions cannot run until it is installed.")
        } else if !inputs.hasProblem {
            self.init(mood: .waiting, text: "Describe the problem, or attach the evidence for it.", canStart: false)
        } else {
            let queued = inputs.busy ? " The brief joins the queue after the running turn." : ""
            let sources = inputs.mcpServersEnabled ? inputs.sources : []
            if let signingIn = sources.first(where: { $0.state == .signingIn }) {
                self.init(mood: .working,
                          text: "Signing in to \(signingIn.name). You can start now and it joins when it is ready." + queued)
            } else if let behind = sources.first(where: { !$0.goes }) {
                let others = sources.filter { !$0.goes }.count - 1
                let named = others > 0 ? "\(behind.name) and \(others) more are not ready." : Self.reason(behind, agent: inputs.agent)
                self.init(mood: .attention,
                          text: named + " Start anyway and the agent works without \(others > 0 ? "them" : "it")." + queued)
            } else {
                self.init(mood: .ready, text: "Ready. Findings land on the board as the agent works." + queued)
            }
        }
    }

    private init(mood: Mood, canStart: Bool = true, text: String) {
        self.mood = mood
        self.text = text
        self.canStart = canStart
    }

    private init(mood: Mood, text: String, canStart: Bool) {
        self.init(mood: mood, canStart: canStart, text: text)
    }

    private static func reason(_ source: TroubleshootSource, agent: AgentKind) -> String {
        switch source.state {
        case .needsSignIn: "\(source.name) needs sign-in."
        case .cantConnect: "\(agent.title) can’t connect to \(source.name)."
        case .off: "\(source.name) is off in \(agent.title)."
        case .notAdded: "\(source.name) is not added to \(agent.title)."
        case .ready, .configured, .checking, .signingIn: "\(source.name) is not ready."
        }
    }
}
