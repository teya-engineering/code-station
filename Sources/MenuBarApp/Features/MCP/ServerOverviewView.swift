import SwiftUI
import StationCore

// Every server by agent in one grid, so an agent still holding an older copy shows
// without opening servers one at a time. One button brings every older copy up to date.
// Under it are the servers only the agents hold, which Code Station lists but does not
// run or change.
struct ServerOverviewView: View {
    let heldServers: [AgentConfiguredServer]
    let openServer: (Server.ID) -> Void
    let openHeld: (AgentConfiguredServer, AgentKind) -> Void

    @Environment(ConfigStore.self) private var store
    @Environment(ProcessManager.self) private var processes
    @Environment(ClaudeCodeManager.self) private var claude
    @Environment(CodexCodeManager.self) private var codex
    @Environment(CopilotCodeManager.self) private var copilot
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var arrived = false

    private var registries: AgentRegistries {
        AgentRegistries(claude: claude, codex: codex, copilot: copilot)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                header
                    .rises(arrived, step: 0, reduceMotion: reduceMotion)
                coverageCard
                    .rises(arrived, step: 1, reduceMotion: reduceMotion)
                if !heldServers.isEmpty {
                    heldCard
                        .rises(arrived, step: 2, reduceMotion: reduceMotion)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.never)
        .onAppear { arrived = true }
    }

    private var header: some View {
        let outOfDate = registries.outOfDateCount(store.servers)
        return HStack(spacing: Space.lg) {
            Image(systemName: "square.stack.3d.up")
                .font(Typography.title.weight(.regular))
                .foregroundStyle(Theme.accent)
                .frame(width: OverviewMetrics.tile, height: OverviewMetrics.tile)
                .surface(Theme.field, cornerRadius: Radius.floating, border: Theme.hairline)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text("All servers")
                    .font(Typography.display)
                    .accessibilityAddTraits(.isHeader)
                Text("\(store.servers.count) of your own, \(heldServers.count) more held only by your agents")
                    .font(Typography.detail)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: Space.lg)
            ActionButton(title: outOfDate > 0
                            ? (outOfDate == 1 ? "Update 1 agent copy" : "Update \(outOfDate) agent copies")
                            : "All up to date",
                         tone: .green, height: ControlHeight.md, size: Typography.Size.body,
                         icon: outOfDate > 0 ? "arrow.triangle.2.circlepath" : "checkmark") {
                registries.updateEveryCopy(store.servers)
            }
            .disabled(outOfDate == 0)
            .motion(Motion.control, value: outOfDate)
        }
    }

    private var coverageCard: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text("Who can use each server").font(Typography.title)
                Text("A server works in an agent once that agent holds an up-to-date copy.")
                    .font(Typography.detail)
                    .foregroundStyle(.secondary)
            }
            if store.servers.isEmpty {
                Text("No servers of your own yet.")
                    .font(Typography.detail)
                    .foregroundStyle(.secondary)
            } else {
                Grid(alignment: .leading, horizontalSpacing: Space.xl, verticalSpacing: Space.md) {
                    GridRow {
                        columnHeading("Server")
                        HStack(spacing: Space.xs) {
                            AppMark().frame(width: Space.xl, height: Space.xl)
                            columnHeading("Code Station")
                        }
                        ForEach(registries.all, id: \.kind) { entry in
                            HStack(spacing: Space.xs) {
                                Circle().fill(entry.kind.tint).frame(width: Space.md, height: Space.md)
                                columnHeading(entry.kind.title)
                            }
                        }
                    }
                    ForEach(store.servers) { server in
                        Hairline().gridCellUnsizedAxes(.horizontal)
                        serverRow(server)
                    }
                }
                AgentMarkLegend()
                    .padding(.top, Space.xs)
            }
        }
        .padding(Space.xl)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface(cornerRadius: Radius.floating)
    }

    private func columnHeading(_ title: String) -> some View {
        Text(title)
            .font(Typography.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .accessibilityAddTraits(.isHeader)
    }

    private func serverRow(_ server: Server) -> some View {
        let reading = ServerRunReading(server: server, state: processes.state(server.id),
                                       claudeStatus: claude.registration(of: server.name)?.status)
        return GridRow {
            Button { openServer(server.id) } label: {
                HStack(spacing: Space.md) {
                    Image(systemName: server.tileSymbol)
                        .font(Typography.detail)
                        .foregroundStyle(Theme.accent)
                        .frame(width: ControlHeight.md, height: ControlHeight.md)
                        .surface(Theme.field, cornerRadius: Radius.control, border: Theme.hairline)
                    VStack(alignment: .leading, spacing: Space.xxs) {
                        Text(server.name)
                            .font(Typography.body.weight(.semibold))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text(server.deployEnvironment.map { "\(server.transport), \(ServerEnvironmentChoice.title(for: $0))" }
                             ?? server.transport)
                            .font(Typography.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .hoverLift()
            .accessibilityLabel("Open \(server.name)")
            .frame(minWidth: OverviewMetrics.nameColumn, maxWidth: .infinity, alignment: .leading)

            HStack(spacing: Space.sm) {
                Circle().fill(reading.colour).frame(width: Space.sm, height: Space.sm)
                Text(server.isRemote ? "Remote" : reading.word)
                    .font(Typography.caption.weight(.medium))
                    .foregroundStyle(server.isRemote ? Theme.secondaryText : reading.ink)
                    .contentTransition(.opacity)
            }
            .motion(Motion.control, value: reading.word)
            .accessibilityElement(children: .combine)

            ForEach(registries.all, id: \.kind) { entry in
                coverageCell(server, kind: entry.kind, registry: entry.registry)
            }
        }
    }

    private func coverageCell(_ server: Server, kind: AgentKind,
                              registry: any AgentServerRegistry) -> some View {
        let copy = registry.copy(of: server)
        let action: (() -> Void)? = switch copy {
        case .outOfDate: { registry.reregister(server) }
        case .notAdded: { registry.add(server) }
        case .upToDate, .unsupported, .unavailable: nil
        }
        return CoverageCell(copy: copy, busy: registry.isBusy(server.name),
                            reason: reason(copy, kind: kind, server: server, registry: registry),
                            action: action)
            .accessibilityLabel("\(kind.title), \(server.name): \(copy.word)")
    }

    private func reason(_ copy: AgentCopy, kind: AgentKind, server: Server,
                        registry: any AgentServerRegistry) -> String? {
        switch copy {
        case .outOfDate: "What is set here differs from the copy \(kind.title) holds."
        case .unsupported: server.hasValidName ? registry.unsupportedMessage(server)
            : "Rename this server before \(kind.title) can hold it."
        case .unavailable: "\(kind.title) CLI not found on PATH."
        case .upToDate, .notAdded: nil
        }
    }

    private var heldCard: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text("Held only by your agents").font(Typography.title)
                Text("Code Station does not run or change these. They live in each agent's own settings.")
                    .font(Typography.detail)
                    .foregroundStyle(.secondary)
            }
            HeldServerList(servers: heldServers, open: openHeld)
        }
        .padding(Space.xl)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface(cornerRadius: Radius.floating)
    }
}

// The servers an agent holds that Code Station does not, one row per agent that holds
// each, with a way to open it.
struct HeldServerList: View {
    let servers: [AgentConfiguredServer]
    let open: (AgentConfiguredServer, AgentKind) -> Void

    private var rows: [(server: AgentConfiguredServer, registration: AgentConfiguredServer.Registration)] {
        servers.flatMap { server in server.registrations.map { (server, $0) } }
    }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                if index > 0 { Hairline() }
                HStack(spacing: Space.md) {
                    Circle().fill(row.registration.source.tint)
                        .frame(width: Space.md, height: Space.md)
                        .accessibilityHidden(true)
                    Text(row.server.name)
                        .font(Typography.body.weight(.semibold))
                        .lineLimit(1)
                    Text("from \(row.registration.source.title), \(row.registration.transport)")
                        .font(Typography.detail)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: Space.md)
                    Text(row.registration.status.word.prefix(1).uppercased() + row.registration.status.word.dropFirst())
                        .font(Typography.detail.weight(.medium))
                        .foregroundStyle(row.registration.status.tint)
                    ActionButton(title: "Open", tone: .outlined, height: ControlHeight.sm,
                                 size: Typography.Size.detail) {
                        open(row.server, row.registration.source)
                    }
                }
                .padding(.vertical, Space.md)
                .accessibilityElement(children: .contain)
            }
        }
    }
}

private enum OverviewMetrics {
    static let tile = ControlHeight.xl + Space.md
    static let nameColumn = ControlHeight.xl * 5
}

extension View {
    // A card in a pane that has just opened rises a few points into place, a beat after
    // the one above it. Under Reduce Motion it is simply there.
    func rises(_ arrived: Bool, step: Int, reduceMotion: Bool) -> some View {
        opacity(arrived || reduceMotion ? 1 : 0)
            .offset(y: arrived || reduceMotion ? 0 : Space.md)
            .motion(Motion.reveal.delay(Double(step) * Motion.stagger), value: arrived)
    }
}
