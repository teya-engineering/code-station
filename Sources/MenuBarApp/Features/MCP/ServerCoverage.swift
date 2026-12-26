import SwiftUI
import StationCore

// The agents Code Station keeps a copy of each server in, in the order their marks show
// on a row, in the overview grid and on the detail's wires.
@MainActor
struct AgentRegistries {
    let claude: ClaudeCodeManager
    let codex: CodexCodeManager
    let copilot: CopilotCodeManager

    var all: [(kind: AgentKind, registry: any AgentServerRegistry)] {
        [(.claudeCode, claude), (.codex, codex), (.copilot, copilot)]
    }

    func copies(of server: Server) -> [(kind: AgentKind, copy: AgentCopy)] {
        all.map { ($0.kind, $0.registry.copy(of: server)) }
    }

    func outOfDateCount(_ servers: [Server]) -> Int {
        servers.reduce(0) { total, server in
            total + all.count { $0.registry.copy(of: server) == .outOfDate }
        }
    }

    // Brings every older copy up to date. A missing copy is left alone: adding a server
    // to an agent is a choice, while an older copy is only ever a step behind.
    func updateEveryCopy(_ servers: [Server]) {
        for server in servers {
            for (_, registry) in all where registry.copy(of: server) == .outOfDate
                && !registry.isBusy(server.name) {
                registry.reregister(server)
            }
        }
    }

    func isBusy(_ server: Server) -> Bool {
        all.contains { $0.registry.isBusy(server.name) }
    }

    // An agent that cannot hold the server is skipped, and its row on the page says why.
    func giveCopies(of server: Server, to kinds: Set<AgentKind>) {
        for (kind, registry) in all where kinds.contains(kind) {
            switch registry.copy(of: server) {
            case .notAdded: registry.add(server)
            case .outOfDate: registry.reregister(server)
            case .upToDate, .unsupported, .unavailable: break
            }
        }
    }
}

// The agents that also get a copy of each new server, picked in an Add sheet.
struct AlsoAddToPicker: View {
    let registries: AgentRegistries
    @Binding var selection: Set<AgentKind>

    var body: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            SectionLabel("ALSO ADD TO")
            HStack(spacing: Space.xl) {
                ForEach(registries.all, id: \.kind) { entry in
                    Toggle(isOn: binding(entry.kind)) {
                        HStack(spacing: Space.xs) {
                            Circle().fill(entry.kind.tint)
                                .frame(width: Space.md, height: Space.md)
                                .accessibilityHidden(true)
                            Text(entry.kind.title).font(Typography.body)
                        }
                    }
                    .toggleStyle(.appCheckbox)
                    .disabled(!entry.registry.available)
                    .appTooltip(entry.registry.available
                                ? "Give \(entry.kind.title) its own copy of each new server"
                                : "\(entry.kind.title) CLI not found on PATH")
                }
            }
        }
    }

    private func binding(_ kind: AgentKind) -> Binding<Bool> {
        Binding {
            selection.contains(kind)
        } set: { on in
            if on { selection.insert(kind) } else { selection.remove(kind) }
        }
    }
}

// The run state of one of Code Station's own servers, in words and a colour. A remote
// server has no process here, so its state is what Claude Code last saw when it reached
// for it.
struct ServerRunReading {
    let word: String
    let colour: Color
    let needsLook: Bool

    @MainActor
    init(server: Server, state: RunState, claudeStatus: AgentConfiguredServer.Status?) {
        if server.isRemote {
            word = claudeStatus.map { $0.word.prefix(1).uppercased() + $0.word.dropFirst() } ?? "Remote"
            colour = claudeStatus?.tint ?? Theme.secondaryText
            needsLook = claudeStatus?.needsLook == true
            return
        }
        switch state {
        case .running: (word, colour, needsLook) = ("Running", Theme.dotOn, false)
        case .stopped: (word, colour, needsLook) = ("Stopped", Theme.dotOff, false)
        case .failed: (word, colour, needsLook) = ("Failed", Theme.deletion, true)
        }
    }

    // The words take the colour only when they say something worth noticing.
    var ink: Color { colour == Theme.dotOff ? Theme.secondaryText : colour }
}

extension Server {
    // How the server is reached, as the page says it: run here over stdio, or called at
    // a URL.
    var reachWords: String {
        isRemote ? "Remote, \(transport.uppercased())" : "Local, \(transport)"
    }

    var tileSymbol: String {
        if isGrafana { return "chart.xyaxis.line" }
        return isRemote ? "globe" : "server.rack"
    }
}
