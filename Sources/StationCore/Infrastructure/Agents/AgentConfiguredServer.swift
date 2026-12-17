import Foundation

// A server owned by an agent's configuration rather than Code Station's config file.
// Keeping it separate from Server prevents agent-owned servers from entering save,
// process, environment and bulk-sync paths that only apply to app-managed servers.
package struct AgentConfiguredServer: Identifiable, Equatable {
    // What an agent last said about reaching the server. Only Claude Code checks.
    package enum Health: Equatable {
        case connected
        case needsSignIn
        case failed
    }

    package enum Auth: Equatable {
        // The server asks for no sign-in, or the agent cannot sign in to it.
        case none
        case signedIn
        case signedOut
    }

    // Work in flight for one server in one agent.
    package enum Work: Equatable {
        case checking
        case signingIn
        case turningOn
        case turningOff
    }

    package enum Status: Equatable {
        case connected
        case on
        case needsSignIn
        case cantConnect
        case off
        case working(Work)

        package var word: String {
            switch self {
            case .connected: "connected"
            case .on: "on"
            case .needsSignIn: "needs sign-in"
            case .cantConnect: "can't connect"
            case .off: "off"
            case .working(.checking): "checking…"
            case .working(.signingIn): "signing in…"
            case .working(.turningOn): "turning on…"
            case .working(.turningOff): "turning off…"
            }
        }

        // Higher is worse, so the detail header can show the one that matters most.
        package var rank: Int {
            switch self {
            case .off: 1
            case .connected, .on: 2
            case .working: 3
            case .needsSignIn: 4
            case .cantConnect: 5
            }
        }

        package var needsLook: Bool { rank >= 4 }

        // The sidebar names a status only when it asks for something or differs from
        // the quiet normal, so a list of healthy servers stays calm.
        package var showsWordInSidebar: Bool {
            switch self {
            case .connected, .on: false
            case .needsSignIn, .cantConnect, .off, .working: true
            }
        }

        package static func worst(_ statuses: [Status]) -> Status? {
            statuses.max { $0.rank < $1.rank }
        }
    }

    package struct Registration: Identifiable, Equatable {
        package let source: AgentKind
        package var command: String?
        package var args: [String]
        package var env: [String: String]
        package var url: String?
        package var type: String?
        package var headers: [String: String]
        package var enabled: Bool
        package var auth: Auth = .none
        package var health: Health?
        package var work: Work?

        package init(source: AgentKind, command: String? = nil, args: [String], env: [String: String], url: String? = nil, type: String? = nil, headers: [String: String], enabled: Bool, auth: Auth = .none, health: Health? = nil, work: Work? = nil) {
            self.source = source
            self.command = command
            self.args = args
            self.env = env
            self.url = url
            self.type = type
            self.headers = headers
            self.enabled = enabled
            self.auth = auth
            self.health = health
            self.work = work
        }

        package var id: AgentKind { source }

        package var transport: String {
            if command != nil { return "stdio" }
            guard let type, !type.isEmpty else { return url == nil ? "stdio" : "http" }
            return type == "streamable_http" ? "http" : type
        }

        package var isRemote: Bool { transport != "stdio" }

        package var status: Status {
            if let work { return .working(work) }
            if !enabled { return .off }
            if auth == .signedOut || health == .needsSignIn { return .needsSignIn }
            switch health {
            case .failed: return .cantConnect
            case .connected: return .connected
            case .needsSignIn, nil: return .on
            }
        }

        // Claude Code signs in to any remote server; Codex says per server whether it
        // can; Copilot has no sign-in command.
        package var offersSignIn: Bool {
            switch source {
            case .claudeCode: isRemote
            case .codex: auth != .none
            case .copilot, .kiro, .opencode: false
            }
        }

        package var signedIn: Bool {
            switch source {
            case .claudeCode: isRemote && health == .connected
            case .codex, .copilot: auth == .signedIn
            case .kiro, .opencode: false
            }
        }

        // Claude Code has no per-server switch outside a session, so its registrations
        // are always on.
        package static func claudeCode(_ entry: ClaudeCodeManager.Entry, health: Health?,
                               work: Work?) -> Self {
            Registration(source: .claudeCode,
                         command: entry.command,
                         args: entry.args,
                         env: entry.env,
                         url: entry.url,
                         type: entry.type,
                         headers: entry.headers,
                         enabled: true,
                         health: health,
                         work: work)
        }

        fileprivate var connection: Connection {
            Connection(command: command, args: args, env: env, url: url,
                       type: transport, headers: headers)
        }
    }

    fileprivate struct Connection: Equatable {
        package var command: String?
        package var args: [String]
        package var env: [String: String]
        package var url: String?
        package var type: String
        package var headers: [String: String]
    }

    package let name: String
    package let registrations: [Registration]

    package init(name: String, registrations: [Registration]) {
        self.name = name
        self.registrations = registrations
    }

    package var id: String { name }

    package var hasDifferentConfigurations: Bool {
        guard let first = registrations.first?.connection else { return false }
        return registrations.dropFirst().contains { $0.connection != first }
    }

    package func registration(from source: AgentKind) -> Registration? {
        registrations.first { $0.source == source }
    }

    package var worstStatus: Status? { Status.worst(registrations.map(\.status)) }

    package static func outsideCodeStation(
        managedServers: [Server],
        claudeEntries: [String: ClaudeCodeManager.Entry],
        codexEntries: [String: CodexCodeManager.Entry],
        copilotEntries: [String: CopilotCodeManager.Entry] = [:],
        claudeHealth: [String: Health] = [:],
        work: (AgentKind, String) -> Work? = { _, _ in nil }
    ) -> [Self] {
        let managedNames = Set(managedServers.map(\.name))
        let discoveredNames = Set(claudeEntries.keys)
            .union(codexEntries.keys)
            .union(copilotEntries.keys)
            .subtracting(managedNames)

        return discoveredNames.sorted().map { name in
            var registrations: [Registration] = []
            if let entry = claudeEntries[name] {
                registrations.append(.claudeCode(entry, health: claudeHealth[name],
                                                 work: work(.claudeCode, name)))
            }
            if let entry = codexEntries[name] {
                registrations.append(Registration(
                    source: .codex,
                    command: entry.command,
                    args: entry.args,
                    env: entry.env,
                    url: entry.url,
                    type: entry.type,
                    headers: [:],
                    enabled: entry.enabled,
                    auth: CodexCodeManager.auth(fromStatus: entry.authStatus),
                    work: work(.codex, name)))
            }
            if let entry = copilotEntries[name] {
                registrations.append(Registration(
                    source: .copilot,
                    command: entry.command,
                    args: entry.args,
                    env: entry.env,
                    url: entry.url,
                    type: entry.type,
                    headers: entry.headers,
                    enabled: entry.enabled,
                    work: work(.copilot, name)))
            }
            return Self(name: name, registrations: registrations)
        }
    }
}

extension AgentKind {
    // Claude Code keeps on and off per project, with no command to change it, so
    // only Codex and Copilot get a switch.
    package var canSwitch: Bool { self != .claudeCode }

    package var reloadNote: String {
        switch self {
        case .claudeCode: "Restart your Claude Code session to load the change."
        case .codex: "The next Codex turn loads the change."
        case .copilot: "The next Copilot turn loads the change."
        case .kiro: "The next Kiro session loads the change."
        case .opencode: "The next OpenCode session loads the change."
        }
    }
}
