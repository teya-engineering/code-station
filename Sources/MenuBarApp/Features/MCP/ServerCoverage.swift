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
