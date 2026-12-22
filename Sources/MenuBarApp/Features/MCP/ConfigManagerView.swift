import SwiftUI
import StationCore

// The MCP servers the app runs and the ones each agent holds. From the Tools library it
// is a page in the window; from inside a session it opens as a sheet, so a quick look
// does not take the person away from their work.
struct ConfigManagerView: View {
    var presentation: ToolForm = .sheet

    @Environment(ConfigStore.self) private var store
    @Environment(ProcessManager.self) private var processes
    @Environment(ClaudeCodeManager.self) private var claude
    @Environment(CodexCodeManager.self) private var codex
    @Environment(CopilotCodeManager.self) private var copilot
    @Environment(\.dismiss) private var dismiss
    @State private var showingAddJSON = false
    @State private var grafanaExpanded = false
    @State private var otherExpanded = true
    @State private var expandedAgents: Set<AgentKind> = []
    // A server two agents hold has a row under each, so the pick names the agent too.
    @State private var selectedAgentConfigured: AgentConfiguredSelection?
    @State private var filter = ""
    @State private var note = TransientNote()

    var body: some View {
        Group {
            switch presentation {
            case .sheet: sheetLayout
            case .page: pageLayout
            }
        }
        .background(Theme.background)
        .headerNote(note, top: Theme.headerHeight + 8, trailing: Space.xxl)
        .sheet(isPresented: $showingAddJSON) { AddJSONServerView() }
        // The file is read again each time this view appears, as a sheet or as the
        // Servers tab, so a change made outside the app shows here and an edit made here
        // is not saved over it from a stale copy.
        .onAppear {
            store.load()
            refreshIntegrations()
        }
        .onChange(of: filter) {
            if !filter.isBlank {
                grafanaExpanded = true
                expandedAgents = Set(AgentKind.allCases)
            }
        }
        .onChange(of: agentConfiguredServers.map(\.name)) {
            guard let selectedAgentConfigured,
                  !agentConfiguredServers.contains(where: {
                      $0.name == selectedAgentConfigured.name
                          && $0.registration(from: selectedAgentConfigured.source) != nil
                  }) else { return }
            self.selectedAgentConfigured = nil
        }
    }

    private var sheetLayout: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(Theme.hairline)
            persistenceWarning
            HStack(spacing: 0) {
                sidebar
                Divider().overlay(Theme.hairline)
                animatedDetail
            }
            .disabled(store.loadError != nil)
            SheetFooter { dismiss() }
        }
        .frame(width: 940, height: 640)
    }

    // The page sets the list and the open server side by side as two cards under the
    // banner, the way the other tool pages read.
    private var pageLayout: some View {
        VStack(spacing: 0) {
            ToolPageHeader(title: "MCP servers") {
                GlyphButton(icon: "arrow.clockwise", tint: Theme.accent, action: reload)
                    .appTooltip("Reload from disk")
                    .accessibilityLabel("Reload from disk")
                GlyphButton(icon: "ellipsis")
                    .appMenu { configFileMenuEntries }
                    .accessibilityLabel("Config file")
            }
            VStack(spacing: Space.xl) {
                ToolBanner(scene: .mcp, title: "MCP servers",
                           subtitle: "Manage connections and agent registrations.")
                persistenceWarning
                HStack(alignment: .top, spacing: Space.xl) {
                    sidebar
                        .clipShape(RoundedRectangle(cornerRadius: Radius.floating))
                        .overlay(RoundedRectangle(cornerRadius: Radius.floating).stroke(Theme.border))
                    animatedDetail
                }
                .disabled(store.loadError != nil)
            }
            .padding(Space.xxxl)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder private var persistenceWarning: some View {
        if let persistenceError = store.loadError ?? store.saveError {
            WarningStrip(persistenceError) {
                Button(store.loadError == nil ? "Retry" : "Reload") {
                    if store.loadError == nil {
                        store.flushPendingSave()
                    } else {
                        store.load()
                    }
                }
                .buttonStyle(.plain)
                .hoverLift()
                .underline()
            }
        }
    }

    private var animatedDetail: some View {
        detail
            .motion(Motion.reveal, value: selectedAgentConfigured)
            .motion(Motion.reveal, value: store.selectedID)
    }

    private func reload() {
        store.load()
        refreshIntegrations()
        showNote("Reloaded from disk", icon: "arrow.clockwise")
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: Space.lg) {
            Button {
                store.load()
                refreshIntegrations()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 15, weight: .medium))
            }
            .buttonStyle(.plain)
            .hoverLift(amount: Motion.smallLift)
            .appTooltip("Reload from disk")

            HStack(spacing: Space.sm) {
                Text("MCP Servers")
                    .font(Typography.title)
                Image(systemName: "chevron.down")
                    .font(Typography.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .appMenu { configFileMenuEntries }

            Spacer()
        }
        .padding(.horizontal, Space.xxl)
        .padding(.vertical, Space.lg)
        .background(Theme.card)
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            sidebarHeading
            .padding(.horizontal, Space.xxl)
            .padding(.top, Space.xl)
            .padding(.bottom, Space.lg)

            HStack(spacing: Space.sm) {
                Image(systemName: "magnifyingglass")
                    .font(Typography.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                TextField("Filter servers", text: $filter)
                    .textFieldStyle(.plain)
                    .font(Typography.body)
            }
            .padding(.horizontal, Space.md)
            .padding(.vertical, Space.sm)
            .fieldSurface(cornerRadius: Radius.card)
            .padding(.horizontal, Space.xl)
            .padding(.bottom, Space.lg)

            ScrollView {
                VStack(spacing: Space.xs) {
                    // Grafana needs one process per instance, so the rows cannot merge.
                    // Grouping them at least keeps it to a single control.
                    if !grafanaServers.isEmpty {
                        GrafanaGroupHeader(
                            running: processes.runningCount(among: grafanaServers.map(\.id)),
                            total: grafanaServers.count,
                            page: presentation == .page,
                            expanded: $grafanaExpanded,
                            toggleAll: toggleAllGrafana)
                        if grafanaExpanded || !filter.isBlank {
                            VStack(spacing: Space.xs) {
                                ForEach(grafanaServers) { row(for: $0) }
                            }
                            .transition(.fadeIn)
                        }
                    }
                    if presentation == .page, !otherServers.isEmpty, store.servers.contains(where: \.isGrafana) {
                        PageGroupHeader(title: "Other", total: otherServers.count, expanded: $otherExpanded)
                    } else if !otherServers.isEmpty, store.servers.contains(where: \.isGrafana) {
                        HStack {
                            Text("OTHER")
                                .font(Typography.caption.weight(.semibold))
                                .kerning(0.6)
                                .foregroundStyle(.secondary)
                            Spacer()
                        }
                        .padding(.horizontal, Space.lg)
                        .padding(.top, Space.md)
                        .padding(.bottom, Space.xxs)
                    }
                    if presentation == .sheet || otherExpanded || !filter.isBlank
                        || !store.servers.contains(where: \.isGrafana) {
                        VStack(spacing: Space.xs) {
                            ForEach(otherServers) { row(for: $0) }
                        }
                        .transition(.fadeIn)
                    }
                    // Grouped by agent, so who owns a server is read before its name.
                    ForEach(AgentKind.allCases) { source in
                        let held = filteredAgentConfiguredServers.filter {
                            $0.registration(from: source) != nil
                        }
                        if !held.isEmpty {
                            AgentConfiguredGroupHeader(
                                source: source,
                                total: held.count,
                                needingLook: held.count {
                                    $0.registration(from: source)?.status.needsLook == true
                                },
                                page: presentation == .page,
                                expanded: expandedBinding(source))
                            if expandedAgents.contains(source) || !filter.isBlank {
                                VStack(spacing: Space.xs) {
                                    ForEach(held) { row(for: $0, from: source) }
                                }
                                .transition(.fadeIn)
                            }
                        }
                    }
                    if grafanaServers.isEmpty && otherServers.isEmpty
                        && filteredAgentConfiguredServers.isEmpty && !filter.isBlank {
                        Text("No servers match.")
                            .font(Typography.detail)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(Space.lg)
                    }
                }
                .smoothlyResizes(when: grafanaExpanded)
                .smoothlyResizes(when: expandedAgents)
                .smoothlyResizes(when: otherExpanded)
                .padding(.horizontal, Space.lg)
            }

            Spacer(minLength: 0)

            VStack(spacing: Space.md) {
                syncButton(for: claude)
                syncButton(for: codex)
                syncButton(for: copilot)

                // On the page, the config file lives in the header.
                if presentation == .page {
                    ActionButton(title: "Add server", tone: .green, icon: "plus", fills: true) {
                        showingAddJSON = true
                    }
                } else {
                    Text("+ Add server")
                        .font(Typography.body.weight(.semibold))
                        .foregroundStyle(Theme.onFill)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, Space.lg)
                        .background(RoundedRectangle(cornerRadius: Radius.card).fill(Color.black.opacity(0.88)))
                        .addServerTrigger { showingAddJSON = true }

                    HStack(spacing: Space.sm) {
                        Text("Config file")
                        Image(systemName: "chevron.down").font(Typography.micro)
                    }
                    .font(Typography.body.weight(.medium))
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Space.md)
                    .surface(Theme.card, cornerRadius: Radius.card, border: Theme.hairline)
                    .appMenu { configFileMenuEntries }
                }

                Text(collapsedPath)
                    .font(Typography.data)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .padding(Space.xl)
        }
        .frame(width: 292)
        .background(presentation == .page ? Theme.card : Theme.sidebar)
    }

    @ViewBuilder private var sidebarHeading: some View {
        let running = processes.runningCount(among: store.servers.map(\.id))
        switch presentation {
        case .sheet:
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text("Servers").font(Typography.display)
                Text("\(running) of \(store.servers.count) Code Station servers running")
                    .font(Typography.detail)
                    .foregroundStyle(.secondary)
            }
        case .page:
            HStack(spacing: Space.md) {
                Text("Servers").font(Typography.display)
                Spacer(minLength: Space.md)
                Text("\(running) running")
                    .font(Typography.micro)
                    .foregroundStyle(running > 0 ? Theme.accent : Theme.secondaryText)
                    .padding(.horizontal, Space.sm)
                    .padding(.vertical, Space.xxs)
                    .background(running > 0 ? Theme.accent.opacity(0.12) : Theme.field, in: Capsule())
                    .contentTransition(.numericText())
                    .motion(Motion.pop, value: running)
                    .accessibilityLabel("\(running) of \(store.servers.count) Code Station servers running")
            }
        }
    }

    // Offered only while an agent has something to catch up on, so the sidebar stays
    // quiet once both are in step with the app's own list.
    @ViewBuilder private func syncButton(for registry: any AgentServerRegistry) -> some View {
        let needing = registry.available ? registry.serversNeedingSync(store.servers).count : 0
        let busy = registry.bulkBusy
        if needing > 0 {
            Button { registry.syncAll(store.servers) } label: {
                Text(busy ? "Syncing…" : "Sync \(needing) to \(registry.agentTitle)")
                    .font(Typography.body.weight(.semibold))
                    .foregroundStyle(Theme.accent)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Space.md)
                    .surface(Theme.accent.opacity(0.10), cornerRadius: Radius.card,
                             border: Theme.accent.opacity(0.35))
                    .contentShape(RoundedRectangle(cornerRadius: Radius.card))
            }
            .buttonStyle(.plain)
            .hoverLift()
            .disabled(busy)
        }
    }

    private var configFileMenuEntries: [MenuEntry] {
        [.item("Reload from disk") {
            store.load()
            refreshIntegrations()
         },
         .item("Reveal config in Finder") {
             NSWorkspace.shared.activateFileViewerSelecting([store.configURL])
             showNote("Revealed the config in Finder", icon: "folder")
         }]
    }

    private func showNote(_ text: String, icon: String) {
        note.show(text, icon: icon)
    }

    private func matches(_ name: String) -> Bool {
        let term = filter.trimmed
        return term.isEmpty || name.localizedCaseInsensitiveContains(term)
    }

    private var grafanaServers: [Server] {
        store.servers.filter { $0.isGrafana && matches($0.name) }
    }

    private var otherServers: [Server] {
        store.servers.filter { !$0.isGrafana && matches($0.name) }
    }

    private var agentConfiguredServers: [AgentConfiguredServer] {
        AgentConfiguredServer.outsideCodeStation(
            managedServers: store.servers,
            claudeEntries: claude.entries,
            codexEntries: codex.entries,
            copilotEntries: copilot.entries,
            claudeHealth: claude.health,
            work: { source, name in
                switch source {
                case .claudeCode: claude.work(on: name)
                case .codex: codex.work(on: name)
                case .copilot: copilot.work(on: name)
                // The app does not read Kiro's or OpenCode's own MCP configuration, so it
                // lists none of theirs.
                case .kiro, .opencode: nil
                }
            })
    }

    private func expandedBinding(_ source: AgentKind) -> Binding<Bool> {
        Binding {
            expandedAgents.contains(source)
        } set: { expanded in
            if expanded { expandedAgents.insert(source) } else { expandedAgents.remove(source) }
        }
    }

    private var filteredAgentConfiguredServers: [AgentConfiguredServer] {
        agentConfiguredServers.filter { matches($0.name) }
    }

    private func row(for server: Server) -> some View {
        let selected = selectedAgentConfigured == nil && server.id == store.selectedID
        return Button {
            selectedAgentConfigured = nil
            store.selectedID = server.id
        } label: {
            ServerRow(server: server,
                      selected: selected,
                      state: processes.state(server.id),
                      claudeStatus: claude.registration(of: server.name)?.status,
                      page: presentation == .page)
                .contentShape(Rectangle())
                .motion(Motion.control, value: selected)
        }
        .buttonStyle(.plain)
        .hoverFill(cornerRadius: Radius.card)
    }

    private func row(for server: AgentConfiguredServer,
                     from source: AgentKind) -> some View {
        let selection = AgentConfiguredSelection(name: server.name, source: source)
        let selected = selectedAgentConfigured == selection
        return Button {
            selectedAgentConfigured = selection
        } label: {
            AgentConfiguredServerRow(server: server, source: source, selected: selected,
                                     page: presentation == .page)
                .contentShape(Rectangle())
                .motion(Motion.control, value: selected)
        }
        .buttonStyle(.plain)
        .hoverFill(cornerRadius: Radius.card)
    }

    private func toggleAllGrafana() {
        let ids = grafanaServers.map(\.id)
        if processes.runningCount(among: ids) == ids.count {
            processes.stopAll(ids)
        } else {
            processes.startAll(grafanaServers)
        }
    }

    private var collapsedPath: String { store.configURL.path.abbreviatedPath }

    private func refreshIntegrations() {
        claude.refresh()
        claude.checkHealth()
        codex.refresh(store.servers)
        copilot.refresh(store.servers)
    }

    // MARK: - Detail

    // On the page a server of the app's own draws its header and cards straight on the
    // canvas, while the others keep a single card around them.
    @ViewBuilder private var detail: some View {
        if let selection = selectedAgentConfigured,
           let server = agentConfiguredServers.first(where: { $0.name == selection.name }) {
            AgentConfiguredServerDetailView(server: server, leading: selection.source)
                .id(server.id)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .pageCard(presentation)
                .transition(.fadeIn)
        } else if let server = store.selected {
            ServerDetailView(serverID: server.id, presentation: presentation)
                .id(server.id)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .transition(.fadeIn)
        } else {
            EmptyDetail(hasServers: !store.servers.isEmpty || !agentConfiguredServers.isEmpty,
                        addServer: { showingAddJSON = true })
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .pageCard(presentation)
                .transition(.fadeIn)
        }
    }
}

private struct AgentConfiguredSelection: Equatable {
    let name: String
    let source: AgentKind
}

private struct AgentConfiguredGroupHeader: View {
    let source: AgentKind
    let total: Int
    let needingLook: Int
    var page = false
    @Binding var expanded: Bool

    private var lookPhrase: String {
        needingLook == 1 ? "1 needs a look" : "\(needingLook) need a look"
    }

    var body: some View {
        Button {
            expanded.toggle()
        } label: {
            HStack(spacing: Space.sm) {
                if page {
                    DisclosureChevron(expanded: expanded)
                        .foregroundStyle(.secondary)
                    Text("From \(source.title)")
                        .font(Typography.body.weight(.medium))
                        .foregroundStyle(.secondary)
                    CountBadge(count: total)
                } else {
                    Image(systemName: "chevron.right")
                        .font(Typography.micro)
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                        .motion(Motion.reveal, value: expanded)
                    Image(systemName: source.symbol)
                        .font(Typography.caption.weight(.medium))
                        .foregroundStyle(.primary)
                    Text("FROM \(source.title.uppercased())")
                        .font(Typography.caption.weight(.semibold))
                        .kerning(0.6)
                        .foregroundStyle(.secondary)
                    Text("\(total)")
                        .font(Typography.data)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if needingLook > 0 {
                    HStack(spacing: Space.xs) {
                        Circle().fill(Theme.attention).frame(width: 7, height: 7)
                        Text("\(needingLook)")
                            .font(Typography.data.weight(.semibold))
                            .foregroundStyle(Theme.attentionText)
                    }
                    .appTooltip(lookPhrase)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverFill(cornerRadius: Radius.control)
        .accessibilityLabel("From \(source.title), \(counted(total, "server"))"
            + (needingLook > 0 ? ", \(lookPhrase)" : ""))
        .accessibilityValue(expanded ? "expanded" : "collapsed")
        .padding(.horizontal, Space.lg)
        .padding(.top, Space.md)
        .padding(.bottom, Space.xxs)
    }
}

// A group on the page: a disclosure, the group's name, how many it holds, and an
// optional link that acts on the whole group.
private struct PageGroupHeader<Trailing: View>: View {
    let title: String
    let total: Int
    @Binding var expanded: Bool
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: Space.md) {
            Button {
                expanded.toggle()
            } label: {
                HStack(spacing: Space.sm) {
                    DisclosureChevron(expanded: expanded)
                        .foregroundStyle(.secondary)
                    Text(title)
                        .font(Typography.body.weight(.medium))
                        .foregroundStyle(.secondary)
                    CountBadge(count: total)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .hoverFill(cornerRadius: Radius.control)
            .accessibilityLabel("\(title), \(counted(total, "server"))")
            .accessibilityValue(expanded ? "expanded" : "collapsed")
            trailing()
        }
        .padding(.horizontal, Space.lg)
        .padding(.top, Space.md)
        .padding(.bottom, Space.xxs)
    }
}

extension PageGroupHeader where Trailing == EmptyView {
    init(title: String, total: Int, expanded: Binding<Bool>) {
        self.init(title: title, total: total, expanded: expanded) { EmptyView() }
    }
}

private struct GrafanaGroupHeader: View {
    let running: Int
    let total: Int
    var page = false
    @Binding var expanded: Bool
    let toggleAll: () -> Void

    private var allRunning: Bool { running == total }

    var body: some View {
        if page {
            PageGroupHeader(title: "Grafana", total: total, expanded: $expanded) {
                InlineLink(title: allRunning ? "Stop all" : "Start all", size: Typography.Size.body,
                           tint: allRunning ? Theme.secondaryText : Theme.accent, action: toggleAll)
                    .contentTransition(.interpolate)
                    .motion(Motion.control, value: allRunning)
                    .accessibilityHint("\(running) of \(total) running")
            }
        } else {
            sheetHeader
        }
    }

    private var sheetHeader: some View {
        HStack(spacing: Space.md) {
            Button {
                expanded.toggle()
            } label: {
                HStack(spacing: Space.sm) {
                    Image(systemName: "chevron.right")
                        .font(Typography.micro)
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                        .motion(Motion.reveal, value: expanded)
                    Image(systemName: "chart.xyaxis.line")
                        .font(Typography.caption.weight(.medium))
                        .foregroundStyle(.primary)
                    Text("GRAFANA")
                        .font(Typography.caption.weight(.semibold))
                        .kerning(0.6)
                        .foregroundStyle(.secondary)
                    Text("\(running)/\(total)")
                        .font(Typography.data)
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .hoverFill(cornerRadius: Radius.control)

            Spacer()

            Button(action: toggleAll) {
                Text(allRunning ? "Stop all" : "Start all")
                    .font(Typography.caption.weight(.semibold))
                    .foregroundStyle(allRunning ? Color.secondary : Theme.accent)
                    .contentTransition(.interpolate)
                    .padding(.horizontal, Space.md)
                    .padding(.vertical, Space.xxs)
                    .background(Capsule().fill(Theme.field))
                    .motion(Motion.reveal, value: allRunning)
            }
            .buttonStyle(.plain)
            .hoverLift()
        }
        .padding(.horizontal, Space.lg)
        .padding(.top, Space.sm)
        .padding(.bottom, Space.xxs)
    }
}

// The picked row on the page sits on a wash of the accent, so it reads as the one the
// detail beside it belongs to.
private let pickedWash = Theme.wash(Theme.accentNSColor, light: 0.12, dark: 0.22)

private struct ServerRow: View {
    let server: Server
    let selected: Bool
    let state: RunState
    let claudeStatus: AgentConfiguredServer.Status?
    var page = false

    private var running: Bool { state.isActive }

    // In words as well as colour, so the state reads without telling green from grey.
    private var stateWord: String {
        if server.isRemote { return claudeStatus?.word ?? "Remote" }
        switch state {
        case .running: return "Running"
        case .stopped: return "Stopped"
        case .failed: return "Failed"
        }
    }

    private var dotColour: Color {
        switch state {
        case .running: Theme.dotOn
        case .stopped: Theme.dotOff
        case .failed: Theme.deletion
        }
    }

    var body: some View {
        if page { pageRow } else { sheetRow }
    }

    private var pageRow: some View {
        HStack(spacing: Space.md) {
            if server.isRemote, let claudeStatus {
                AgentStatusDot(status: claudeStatus)
            } else {
                Circle()
                    .fill(dotColour)
                    .frame(width: Space.md, height: Space.md)
                    .motion(Motion.control, value: state)
            }
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(server.name)
                    .font(Typography.body.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.tail)
                HStack(spacing: Space.xs) {
                    Text(server.isRemote ? server.transport.uppercased() : server.transport)
                    Text("·").foregroundStyle(.tertiary)
                    Text(stateWord)
                        .foregroundStyle(claudeStatus?.needsLook == true && server.isRemote
                                         ? claudeStatus?.tint ?? Theme.secondaryText : Theme.secondaryText)
                        .contentTransition(.opacity)
                        .motion(Motion.control, value: stateWord)
                }
                .font(Typography.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            Spacer(minLength: Space.sm)
            if let claudeStatus, claudeStatus.needsLook, !server.isRemote {
                Text(claudeStatus.word)
                    .font(Typography.caption.weight(.semibold))
                    .foregroundStyle(claudeStatus.tint)
                    .lineLimit(1)
                    .fixedSize()
                    .appTooltip("What Claude Code says about this server")
            }
            if let environment = server.deployEnvironment {
                Text(environment)
                    .font(Typography.data)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, Space.md)
                    .padding(.vertical, Space.xxs)
                    .background(Capsule().fill(Theme.field))
            }
        }
        .padding(.horizontal, Space.lg)
        .padding(.vertical, Space.md)
        .background(RoundedRectangle(cornerRadius: Radius.card).fill(selected ? pickedWash : .clear))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(server.name), \(server.transport), \(stateWord)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var sheetRow: some View {
        HStack(spacing: Space.md) {
            // A remote server has no process here, so the only state worth a dot is
            // whether Claude Code can reach it.
            if server.isRemote, let claudeStatus {
                AgentStatusDot(status: claudeStatus)
            } else {
                Circle()
                    .fill(running ? Theme.dotOn : Theme.dotOff)
                    .frame(width: 8, height: 8)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(server.name)
                    .font(Typography.body.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(server.transport).font(Typography.data).foregroundStyle(.secondary)
            }
            Spacer()
            if let claudeStatus, claudeStatus.needsLook {
                Text(claudeStatus.word)
                    .font(Typography.caption.weight(.semibold))
                    .foregroundStyle(claudeStatus.tint)
                    .lineLimit(1)
                    .fixedSize()
                    .appTooltip("What Claude Code says about this server")
            }
            if let environment = server.deployEnvironment {
                Text(environment)
                    .font(Typography.data)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, Space.md)
                    .padding(.vertical, Space.xxs)
                    .background(Capsule().fill(Theme.field))
            }
        }
        .padding(.horizontal, Space.lg)
        .padding(.vertical, Space.md)
        .background(RoundedRectangle(cornerRadius: Radius.card).fill(selected ? Theme.field : .clear))
    }
}

private struct AgentConfiguredServerRow: View {
    let server: AgentConfiguredServer
    let source: AgentKind
    let selected: Bool
    var page = false

    private var registration: AgentConfiguredServer.Registration? {
        server.registration(from: source)
    }

    private var subtitle: String {
        let others = server.registrations.filter { $0.source != source }.map(\.source.title)
        let transport = registration?.transport ?? ""
        guard !others.isEmpty else { return transport }
        return "\(transport), also in \(others.joined(separator: " and "))"
    }

    var body: some View {
        let status = registration?.status ?? .on
        HStack(spacing: Space.md) {
            AgentStatusDot(status: status)
            VStack(alignment: .leading, spacing: page ? Space.xxs : 1) {
                Text(server.name)
                    .font(Typography.body.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(page ? "\(subtitle) · \(status.word)" : subtitle)
                    .font(page ? Typography.caption : Typography.data)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 6)
            if status.showsWordInSidebar && !page {
                Text(status.word)
                    .font(Typography.caption.weight(.semibold))
                    .foregroundStyle(status.tint)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .padding(.horizontal, Space.lg)
        .padding(.vertical, Space.md)
        .background(RoundedRectangle(cornerRadius: Radius.card)
            .fill(selected ? (page ? pickedWash : Theme.field) : .clear))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(server.name), \(subtitle), \(status.word)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct EmptyDetail: View {
    let hasServers: Bool
    let addServer: () -> Void

    var body: some View {
        VStack(spacing: Space.lg) {
            Image(systemName: "server.rack")
                .font(.system(size: 40))
                .foregroundStyle(.tertiary)
            Text(hasServers ? "Select a server" : "No servers configured yet")
                .font(Typography.display)
            if !hasServers {
                Text("Add an MCP server")
                    .font(Typography.body.weight(.semibold))
                    .foregroundStyle(Theme.onFill)
                    .padding(.horizontal, Space.xl)
                    .padding(.vertical, Space.md)
                    .background(RoundedRectangle(cornerRadius: Radius.card).fill(Color.black.opacity(0.88)))
                    .addServerTrigger(addServer)
            }
        }
    }
}

private extension View {
    // A detail that has no cards of its own sits in one on the page, beside the list.
    @ViewBuilder func pageCard(_ presentation: ToolForm) -> some View {
        switch presentation {
        case .sheet: self
        case .page:
            clipShape(RoundedRectangle(cornerRadius: Radius.floating))
                .overlay(RoundedRectangle(cornerRadius: Radius.floating).stroke(Theme.border))
        }
    }

    func addServerTrigger(_ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverLift()
    }
}
