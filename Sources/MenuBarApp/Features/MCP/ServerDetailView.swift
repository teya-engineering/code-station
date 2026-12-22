import SwiftUI
import StationCore

// The detail is ranked around what breaks: the credential first, then where the server
// is registered, then how it connects. Run controls sit in a fixed header so they stay
// at hand while the rest scrolls.
struct ServerDetailView: View {
    @Environment(ConfigStore.self) private var store
    @Environment(ProcessManager.self) private var processes
    @Environment(ProjectStore.self) private var projects
    @Environment(ClaudeCodeManager.self) private var claude
    @Environment(CodexCodeManager.self) private var codex
    @Environment(CopilotCodeManager.self) private var copilot
    @Environment(DialogPresenter.self) private var dialogs
    let serverID: Server.ID
    var presentation: ToolForm = .sheet

    @State private var showingRawJSON = false
    // The connection while it is edited. None of it reaches the file until the edit is
    // finished.
    @State private var draft: ConnectionDraft?
    @State private var editError: String?
    // The name while it is changed. A name the agents refuse opens this on its own, with
    // the nearest one that holds filled in.
    @State private var newName: String?
    @State private var renameError: String?
    // Whether Output is open, once the person has chosen. Until then it opens on its own
    // after a failed start, since that is when the output is worth reading.
    @State private var outputOpen: Bool?
    // Agents whose copy was changed from this page, so their row can say how a running
    // agent picks the change up.
    @State private var changed: Set<AgentKind> = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var arrived = false

    private var editing: Bool { draft != nil }

    private var server: Server? { store.servers.first { $0.id == serverID } }

    var body: some View {
        if let server {
            Group {
                switch presentation {
                case .sheet: sheetBody(server)
                case .page: pageBody(server)
                }
            }
            .sheet(isPresented: $showingRawJSON) { RawJSONView() }
            .onAppear { claude.checkHealthIfIdle(of: server.name) }
            .onDisappear(perform: saveDraftOnLeave)
        }
    }

    private func sheetBody(_ server: Server) -> some View {
        VStack(spacing: 0) {
            header(server)
            ScrollView {
                VStack(alignment: .leading, spacing: Space.xxxl) {
                    nameSection(server)
                    credentialSection(server)
                    registeredSection(server)
                    connectionSection(server)
                    outputSection
                    Divider().overlay(Theme.hairline)
                    footer(server)
                }
                .padding(Space.xxxl)
                .motion(Motion.reveal, value: editing)
                .motion(Motion.reveal, value: newName != nil || !server.hasValidName)
                .frame(maxWidth: 820, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    // MARK: - Page

    // On the Tools page the server reads as a header on the canvas over a stack of cards:
    // where it is registered, how it connects, and what it printed. Anything the cards
    // have no room for, such as a rename, keeps its sheet form between them.
    private func pageBody(_ server: Server) -> some View {
        VStack(alignment: .leading, spacing: Space.xl) {
            pageHeader(server)
                .rises(arrived, step: 0, reduceMotion: reduceMotion)
            ScrollView {
                VStack(alignment: .leading, spacing: Space.xl) {
                    failedStrip(server)
                    nameSection(server)
                    registeredCard(server)
                        .rises(arrived, step: 1, reduceMotion: reduceMotion)
                    Group {
                        if editing {
                            VStack(alignment: .leading, spacing: Space.xl) {
                                credentialSection(server)
                                connectionSection(server)
                                Text("Agents that hold this server will need an update once you finish.")
                                    .font(Typography.detail)
                                    .foregroundStyle(.secondary)
                            }
                            .transition(.fadeIn)
                        } else {
                            connectionCard(server)
                                .transition(.fadeIn)
                        }
                    }
                    .rises(arrived, step: 2, reduceMotion: reduceMotion)
                    outputCard(server)
                        .rises(arrived, step: 3, reduceMotion: reduceMotion)
                    if let modified = store.lastModified {
                        Text("Last changed \(modified.formatted(.relative(presentation: .named))). Saved in \(store.configURL.path.abbreviatedPath)")
                            .font(Typography.detail)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                .motion(Motion.reveal, value: editing)
                .motion(Motion.reveal, value: newName != nil || !server.hasValidName)
                .motion(Motion.reveal, value: processes.state(serverID))
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.never)
        }
        .onAppear { arrived = true }
    }

    private func pageHeader(_ server: Server) -> some View {
        let state = processes.state(serverID)
        return HStack(spacing: Space.lg) {
            Image(systemName: server.tileSymbol)
                .font(Typography.title.weight(.regular))
                .foregroundStyle(Theme.accent)
                .frame(width: DetailMetrics.tile, height: DetailMetrics.tile)
                .surface(Theme.field, cornerRadius: Radius.floating, border: Theme.hairline)
                .overlay(alignment: .bottomTrailing) {
                    Circle()
                        .fill(headerReading(server, state: state).colour)
                        .overlay(Circle().strokeBorder(Theme.card, lineWidth: WeaveMetrics.route))
                        .frame(width: DetailMetrics.liveDot, height: DetailMetrics.liveDot)
                        .offset(x: Space.xxs, y: Space.xxs)
                        .motion(Motion.control, value: state)
                }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(server.name)
                    .font(Typography.display)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .contentTransition(.opacity)
                    .motion(Motion.reveal, value: server.name)
                HStack(spacing: Space.md) {
                    Text(server.reachWords)
                        .font(Typography.detail)
                        .foregroundStyle(.secondary)
                        .fixedSize()
                    environmentPill(server)
                    if !server.description.isBlank {
                        Text(server.description)
                            .font(Typography.detail)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                }
            }
            Spacer(minLength: Space.lg)
            if server.isRemote {
                // A remote server has no process here, so its state is what Claude
                // Code last saw when it reached for it.
                if let status = claude.registration(of: server.name)?.status {
                    PageStatePill(word: headerReading(server, state: state).word, colour: status.tint)
                        .appTooltip("What Claude Code last saw when it reached for this server")
                }
            } else {
                PageStatePill(state: state, since: processes.startedAt[serverID])
                ActionButton(title: runTitle(state), tone: state.isActive ? .outlined : .green,
                             height: ControlHeight.md, size: Typography.Size.body,
                             icon: state.isActive ? "stop" : "play") {
                    if case .failed = state { outputOpen = nil }
                    processes.toggle(server)
                }
                .contentTransition(.interpolate)
                .motion(Motion.control, value: state)
            }
            GlyphButton(icon: "ellipsis")
                .appMenu {
                    [.item("Rename server") { startRename(server) },
                     .item("View raw JSON") { showingRawJSON = true },
                     .item("Delete server", kind: .destructive) { confirmDelete(server) }]
                }
                .appTooltip("More actions")
                .accessibilityLabel("More actions for \(server.name)")
        }
    }

    private func runTitle(_ state: RunState) -> String {
        switch state {
        case .running: "Stop"
        case .stopped: "Start"
        case .failed: "Start again"
        }
    }

    private func headerReading(_ server: Server, state: RunState) -> ServerRunReading {
        ServerRunReading(server: server, state: state,
                         claudeStatus: claude.registration(of: server.name)?.status)
    }

    // A start that failed says why in words, quotes the line of output that names the
    // fault, and leads straight to the connection, where it is fixed.
    @ViewBuilder private func failedStrip(_ server: Server) -> some View {
        if !server.isRemote, case let .failed(message) = processes.state(serverID) {
            let quote = ServerOutput.faultLine(in: processes.logs[serverID] ?? "")
            HStack(alignment: .top, spacing: Space.md) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(Typography.body)
                    .foregroundStyle(ConcernTone.failed.ink)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Space.sm) {
                    Text("\(server.name) failed to start")
                        .font(Typography.body.weight(.semibold))
                        .foregroundStyle(ConcernTone.failed.ink)
                    Text(message)
                        .font(Typography.body)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let quote {
                        Text(quote)
                            .font(Typography.data)
                            .foregroundStyle(Theme.terminalText)
                            .lineLimit(2)
                            .textSelection(.enabled)
                            .padding(.horizontal, Space.md)
                            .padding(.vertical, Space.sm)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: Radius.control).fill(Theme.terminal))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if !editing {
                    ActionButton(title: "Edit connection", tone: .outlined, height: ControlHeight.md,
                                 size: Typography.Size.body, icon: "pencil") {
                        toggleEditing(server)
                    }
                }
            }
            .padding(Space.lg)
            .background(RoundedRectangle(cornerRadius: Radius.floating).fill(ConcernTone.failed.wash))
            .overlay(RoundedRectangle(cornerRadius: Radius.floating).strokeBorder(ConcernTone.failed.edge))
            .transition(.fadeIn)
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isStaticText)
        }
    }

    private func pageCard(_ title: String, subtitle: String? = nil,
                          @ViewBuilder trailing: () -> some View,
                          @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            HStack(alignment: .firstTextBaseline, spacing: Space.md) {
                VStack(alignment: .leading, spacing: Space.xxs) {
                    Text(title).font(Typography.title)
                    if let subtitle {
                        Text(subtitle)
                            .font(Typography.detail)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: Space.md)
                trailing()
            }
            content()
        }
        .padding(Space.xl)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface(cornerRadius: Radius.floating)
    }

    // The app's own list sits on the left and each agent on the right, joined by a wire:
    // solid where the agent holds the server as it is here, dashed where it lags or does
    // not hold it at all.
    private func registeredCard(_ server: Server) -> some View {
        let standings = [claudeStanding(server), codexStanding(server), copilotStanding(server)]
        let behind = standings.count { $0.tone == .outOfSync && !$0.busy }
        return pageCard("Registered with",
                        subtitle: "Each agent keeps its own copy of this server. Solid lines match what is set here.") {
            if behind > 0 {
                InlineLink(title: behind == 1 ? "Update 1 agent" : "Update \(behind) agents",
                           size: Typography.Size.body, icon: "arrow.triangle.2.circlepath") {
                    updateAll(server)
                }
                .transition(.fadeIn)
            }
        } content: {
            HStack(alignment: .center, spacing: 0) {
                VStack(spacing: Space.sm) {
                    AppMark()
                        .frame(width: DetailMetrics.tile, height: DetailMetrics.tile)
                        .anchorPreference(key: WireEnds.self, value: .trailing) { [WireEnds.hub: $0] }
                    Text("Code Station")
                        .font(Typography.caption.weight(.semibold))
                        .foregroundStyle(Theme.accent)
                        .lineLimit(1)
                        .fixedSize()
                }
                .frame(width: DetailMetrics.hubWidth)
                .accessibilityElement(children: .combine)
                Color.clear.frame(width: DetailMetrics.wireRun, height: 1)
                VStack(spacing: 0) {
                    ForEach(Array(standings.enumerated()), id: \.offset) { index, standing in
                        if index > 0 { Hairline() }
                        AgentWireRow(standing: standing, index: index)
                    }
                }
            }
            .overlayPreferenceValue(WireEnds.self) { ends in
                GeometryReader { proxy in
                    if let hub = ends[WireEnds.hub] {
                        let start = CGPoint(x: proxy[hub].x + Space.lg, y: proxy[hub].y)
                        ForEach(Array(standings.enumerated()), id: \.offset) { index, standing in
                            if let node = ends[index] {
                                let end = proxy[node]
                                let middle = CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)
                                WeaveStroke(line: WeaveLine(kind: .branch(through: middle, width: 0),
                                                            from: start, to: end),
                                            colour: standing.stateColour,
                                            pending: standing.tone != .inSync,
                                            opacity: standing.tone == .unsupported ? 0.5 : 1,
                                            delay: Double(index) * Motion.wireStep)
                            }
                        }
                    }
                }
            }
        }
        .motion(Motion.reveal, value: behind)
    }

    private func connectionCard(_ server: Server) -> some View {
        let variables = server.isRemote ? server.headers : server.env
        let secrets = variables.filter(\.isSecret)
        return pageCard("Connection") {
            editLink(server)
        } content: {
            VStack(alignment: .leading, spacing: Space.md) {
                if let command = server.command {
                    pageRow("Command") { monoValue(([command] + server.args).joined(separator: " ")) }
                } else if let url = server.url {
                    pageRow("URL") { monoValue(url) }
                }
                if let oauth = server.oauth {
                    if let clientId = oauth.clientId {
                        pageRow("Client ID") { monoValue(clientId) }
                    }
                    if let port = oauth.callbackPort {
                        pageRow("Callback port") { monoValue(String(port)) }
                    }
                }
                ForEach(secrets) { secret in
                    pageRow(secrets.count == 1 ? "Credential" : secret.key) {
                        SecretValue(key: secret.key, value: secret.value)
                    }
                }
                ForEach(variables.filter { !$0.isSecret }) { variable in
                    pageRow(variable.key.isEmpty ? "Key" : variable.key) {
                        monoValue(variable.value).foregroundStyle(.secondary)
                    }
                }
                if let endpoint = processes.endpoint(for: serverID) {
                    pageRow("Serving at") { monoValue(endpoint).foregroundStyle(Theme.accent) }
                }
            }
        }
    }

    private func updateAll(_ server: Server) {
        for (kind, registry) in [(AgentKind.claudeCode, claude as any AgentServerRegistry),
                                 (.codex, codex), (.copilot, copilot)]
        where registry.copy(of: server) == .outOfDate && !registry.isBusy(server.name) {
            changed.insert(kind)
            registry.reregister(server)
        }
    }

    private func pageRow(_ label: String, @ViewBuilder content: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.lg) {
            Text(label)
                .font(Typography.body)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(width: DetailMetrics.labelWidth, alignment: .leading)
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // A command or address reads best whole, so it stays on one line, cut in the middle
    // when the card is narrower than it, and can be selected to copy.
    private func monoValue(_ text: String) -> some View {
        Text(text)
            .font(Font.mono(Typography.Size.body))
            .lineLimit(1)
            .truncationMode(.middle)
            .textSelection(.enabled)
            .appTooltip(text)
    }

    // What the server prints while Code Station runs it. It folds to one row with the last
    // line printed, and opens on its own after a failed start, since that is when it is
    // worth reading. A remote server has no process to print anything, so it gets the
    // card only once something has been written to its log.
    @ViewBuilder private func outputCard(_ server: Server) -> some View {
        let log = processes.logs[serverID] ?? ""
        if !server.isRemote || !log.isEmpty {
            let failed = if case .failed = processes.state(serverID) { true } else { false }
            let open = outputOpen ?? failed
            let last = ServerOutput.lastLine(in: log)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: Space.md) {
                    Button {
                        outputOpen = !open
                    } label: {
                        HStack(spacing: Space.md) {
                            DisclosureChevron(expanded: open)
                                .foregroundStyle(.secondary)
                            Text("Output").font(Typography.title)
                            Text(last ?? "Nothing yet. What it prints shows here once it starts.")
                                .font(Typography.data)
                                .foregroundStyle(last == nil ? Theme.secondaryText : Theme.accent)
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .contentTransition(.opacity)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .opacity(open ? 0 : 1)
                            Text(open ? "Hide" : "Show")
                                .font(Typography.body.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .contentTransition(.interpolate)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Output")
                    .accessibilityValue(open ? "expanded" : "collapsed")
                    .accessibilityHint(last ?? "")
                    if open && !log.isEmpty {
                        InlineLink(title: "Clear", size: Typography.Size.body) { processes.clearLog(serverID) }
                            .transition(.fadeIn)
                    }
                }
                .padding(Space.xl)
                if open {
                    VStack(alignment: .leading, spacing: Space.md) {
                        Text("What \(server.name) prints while Code Station runs it. Your agents start their own copies, so their tool calls do not show here.")
                            .font(Typography.detail)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Group {
                            if log.isEmpty {
                                Text("Nothing yet. What the server prints shows here once it starts.")
                                    .font(Typography.data)
                                    .foregroundStyle(Theme.terminalDim)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(Space.lg)
                            } else {
                                // A short log sits in a block its own height; a long one scrolls
                                // and stays at its newest line.
                                ViewThatFits(in: .vertical) {
                                    logText(log)
                                    ScrollViewReader { scroller in
                                        ScrollView {
                                            logText(log)
                                            Color.clear.frame(height: 1).id(DetailMetrics.outputBottom)
                                        }
                                        .onAppear { scroller.scrollTo(DetailMetrics.outputBottom, anchor: .bottom) }
                                        .onChange(of: log) { scroller.scrollTo(DetailMetrics.outputBottom, anchor: .bottom) }
                                    }
                                }
                                .frame(maxHeight: DetailMetrics.outputHeight)
                            }
                        }
                        .background(RoundedRectangle(cornerRadius: Radius.card).fill(Theme.terminal))
                    }
                    .padding([.horizontal, .bottom], Space.xl)
                    .transition(.fold)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardSurface(cornerRadius: Radius.floating)
            .motion(open ? Motion.reveal : Motion.leave, value: open)
            .motion(Motion.reveal, value: log.isEmpty)
        }
    }

    private func logText(_ log: String) -> some View {
        Text(log)
            .font(Typography.data)
            .foregroundStyle(Theme.terminalText)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Space.lg)
    }

    // MARK: - Header

    private func header(_ server: Server) -> some View {
        let state = processes.state(serverID)
        return VStack(alignment: .leading, spacing: Space.md) {
            HStack(spacing: Space.lg) {
                VStack(alignment: .leading, spacing: Space.xxs) {
                    Text(server.name)
                        .font(Typography.display)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .contentTransition(.opacity)
                        .motion(Motion.reveal, value: server.name)
                    HStack(spacing: Space.md) {
                        Text(server.transport)
                            .font(Typography.code)
                            .foregroundStyle(.secondary)
                        Text("·")
                            .font(Typography.detail)
                            .foregroundStyle(.tertiary)
                        Text(server.description)
                            .font(Typography.body)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        environmentPill(server)
                    }
                }
                Spacer(minLength: 12)
                // Remote servers are reached over a URL, so there is no local process
                // to run.
                if !server.isRemote {
                    StatePill(state: state)
                    ActionButton(title: state.isActive ? "Stop" : "Start",
                                 tone: state.isActive ? .danger : .green, size: Typography.Size.body,
                                 icon: state.isActive ? "stop.fill" : "play.fill") {
                        processes.toggle(server)
                    }
                    .contentTransition(.interpolate)
                    .motion(Motion.reveal, value: state.isActive)
                }
                GlyphButton(icon: "ellipsis")
                    .appMenu {
                        [.item("Rename server") { startRename(server) },
                         .item("View raw JSON") { showingRawJSON = true },
                         .item("Delete server", kind: .destructive) { confirmDelete(server) }]
                    }
            }
            if case let .failed(message) = state {
                Text(message)
                    .font(Typography.body)
                    .foregroundStyle(Theme.deletion)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, Space.xxxl)
        .padding(.vertical, Space.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card)
        .overlay(alignment: .bottom) {
            Hairline()
        }
    }

    // Which diagnoses offer this server. It sits by the name because it decides where the
    // server turns up rather than how it connects, and it is one click from anywhere in
    // the page since the header does not scroll away.
    private func environmentPill(_ server: Server) -> some View {
        let title = ServerEnvironmentChoice.title(for: server.environmentTag)
        return HStack(spacing: Space.xs) {
            Text(title).font(Typography.data)
            Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
        }
        .foregroundStyle(.secondary)
        .fixedSize()
        .padding(.horizontal, Space.md)
        .padding(.vertical, Space.xxs)
        .background(Capsule().fill(Theme.field))
        .contentShape(Capsule())
        .appMenu {
            ServerEnvironmentChoice.menu(selected: server.environmentTag) { tag in
                store.setEnvironment(tag, for: serverID)
            }
        }
        .appTooltip("The environment a diagnosis offers this server for")
    }

    // MARK: - Name

    @ViewBuilder private func nameSection(_ server: Server) -> some View {
        if newName != nil || !server.hasValidName {
            let blocked = renameBlock(server)
            VStack(alignment: .leading, spacing: Space.lg) {
                SectionLabel("NAME")
                VStack(alignment: .leading, spacing: Space.md) {
                    if !server.hasValidName {
                        Text("The agents can't register this name. \(ServerName.rule)")
                            .font(Typography.body)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    HStack(spacing: Space.md) {
                        TextField(suggestedName(for: server), text: nameBinding(server))
                            .font(Font.mono(Typography.Size.body))
                            .appTextField()
                            .onSubmit { rename(server) }
                        if server.hasValidName {
                            InlineLink(title: "Cancel", size: Typography.Size.body) {
                                newName = nil
                                renameError = nil
                            }
                        }
                        ActionButton(title: "Rename", tone: .green, size: Typography.Size.body) {
                            rename(server)
                        }
                        .disabled(blocked != nil)
                        .opacity(blocked != nil ? 0.4 : 1)
                    }
                    if let blocked {
                        Text(blocked)
                            .font(Typography.detail)
                            .foregroundStyle(.secondary)
                            .contentTransition(.opacity)
                            .transition(.fadeIn)
                    }
                    if let renameError {
                        Text(renameError)
                            .font(Typography.detail)
                            .foregroundStyle(Theme.deletion)
                            .fixedSize(horizontal: false, vertical: true)
                            .transition(.fadeIn)
                    }
                }
                .padding(Space.card)
                .frame(maxWidth: .infinity, alignment: .leading)
                .cardSurface(cornerRadius: Radius.floating)
                .motion(Motion.reveal, value: renameError)
                .motion(Motion.reveal, value: blocked)
            }
            .transition(.fadeIn)
        }
    }

    private func nameBinding(_ server: Server) -> Binding<String> {
        Binding(
            get: { newName ?? suggestedName(for: server) },
            set: { newName = $0; renameError = nil })
    }

    private func startRename(_ server: Server) {
        newName = server.hasValidName ? server.name : suggestedName(for: server)
        renameError = nil
    }

    private func suggestedName(for server: Server) -> String {
        ServerName.suggestion(for: server.name, avoiding: store.servers.map(\.name))
    }

    // Why the server cannot be renamed right now, or nil when it can. Each of these is
    // kept by name or by this page, and a rename under it would leave it behind: a
    // running process, an agent still adding or removing the old name, and a connection
    // edit that the renamed page would open without.
    private func renameBlock(_ server: Server) -> String? {
        if processes.state(serverID).isActive { return "Stop the server before renaming it." }
        if registries.contains(where: { $0.isBusy(server.name) }) {
            return "Wait for the agents to finish with this server before renaming it."
        }
        if editing { return "Save or cancel the connection changes before renaming." }
        return nil
    }

    // The agents that had the old name are moved over to the new one, so the server is
    // not left registered twice or dropped from one of them.
    private func rename(_ server: Server) {
        // Return in the field comes here as well as the button, so the check is made here.
        guard renameBlock(server) == nil else { return }
        let oldName = server.name
        let name = (newName ?? suggestedName(for: server)).trimmed
        guard name != oldName else {
            newName = nil
            renameError = nil
            return
        }
        do {
            try store.rename(serverID, to: name)
        } catch {
            renameError = error.localizedDescription
            return
        }
        newName = nil
        renameError = nil
        guard let renamed = store.servers.first(where: { $0.name == name }) else { return }
        processes.rename(oldName, to: renamed.id)
        projects.renameMCPServer(oldName, to: name)
        for registry in registries { registry.rename(oldName, to: renamed) }
    }

    // MARK: - Credential

    private func secrets(_ server: Server) -> [EnvVar] {
        (server.isRemote ? server.headers : server.env).filter(\.isSecret)
    }

    @ViewBuilder private func credentialSection(_ server: Server) -> some View {
        let secrets = draft.map { $0.rows.filter(\.secret).map(\.variable) } ?? secrets(server)
        if !secrets.isEmpty {
            VStack(alignment: .leading, spacing: Space.lg) {
                HStack {
                    SectionLabel(secrets.count == 1 ? "CREDENTIAL" : "CREDENTIALS")
                    Spacer()
                    editLink(server)
                }
                ForEach(secrets) { secret in
                    CredentialCard(key: editing ? draftField(secret.id, \.key) : .constant(secret.key),
                                   value: editing ? draftField(secret.id, \.value) : .constant(secret.value),
                                   editable: editing,
                                   onDelete: editing ? { confirmRemove(secret, from: server) } : nil)
                }
            }
            .transition(.fadeIn)
            .motion(Motion.reveal, value: secrets.map(\.id))
        }
    }

    // A credential is gone for good once removed, so it is asked about and then written
    // at once rather than waiting for the rest of the edit.
    private func confirmRemove(_ secret: EnvVar, from server: Server) {
        let name = secret.key.isEmpty ? "This credential" : secret.key
        dialogs.show(.impact("Remove \(name)?",
                             rows: [.init(title: name,
                                          detail: "Removed from \(store.configURL.path.abbreviatedPath)."),
                                    .init(title: server.name,
                                          detail: "The server and its other settings stay.", kept: true)],
                             warning: "The value is not kept anywhere else, so it cannot be restored.",
                             action: "Remove") {
            draft?.rows.removeAll { $0.id == secret.id }
            store.removeVar(secret.id, from: serverID)
        })
    }

    // MARK: - Registered with

    private func registeredSection(_ server: Server) -> some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            HStack {
                SectionLabel("REGISTERED WITH")
                Spacer()
                if registries.count(where: { needsSync(server, in: $0) }) > 1 {
                    InlineLink(title: "Sync all", size: Typography.Size.body) {
                        syncAll(server)
                    }
                }
            }
            // Stacked rather than side by side: three cards in a row leave each too
            // narrow for its buttons, which then push the whole sheet wider than it is.
            VStack(spacing: Space.md) {
                AgentCard(standing: claudeStanding(server))
                AgentCard(standing: codexStanding(server))
                AgentCard(standing: copilotStanding(server))
            }
        }
    }

    private var registries: [any AgentServerRegistry] { [claude, codex, copilot] }

    private func needsSync(_ server: Server, in registry: any AgentServerRegistry) -> Bool {
        server.hasValidName && registry.available && registry.supports(server)
            && (!registry.isRegistered(server.name) || registry.isOutOfSync(server))
    }

    private func syncAll(_ server: Server) {
        for registry in registries where needsSync(server, in: registry) {
            if registry.isRegistered(server.name) {
                registry.reregister(server)
            } else {
                registry.add(server)
            }
        }
    }

    // What every agent's card says. An agent with more to say, such as whether it can
    // reach the server, adds that to what comes back.
    private func standing(_ server: Server, in registry: any AgentServerRegistry, kind: AgentKind,
                          unsupported: String?, registeredCaption: String,
                          reloadNote: String) -> AgentStanding {
        AgentStanding(
            title: registry.agentTitle,
            kind: kind,
            available: registry.available,
            registered: registry.isRegistered(server.name),
            outOfSync: registry.isOutOfSync(server),
            busy: registry.isBusy(server.name),
            error: registry.errors[server.name],
            unsupported: nameCaption(server, for: registry.agentTitle) ?? unsupported,
            renameFirst: !server.hasValidName,
            registeredCaption: registeredCaption,
            reloadNote: reloadNote,
            justChanged: changed.contains(kind),
            toggle: {
                if registry.isRegistered(server.name) {
                    changed.remove(kind)
                    registry.remove(server.name)
                } else {
                    changed.insert(kind)
                    registry.add(server)
                }
            },
            update: {
                changed.insert(kind)
                registry.reregister(server)
            },
            command: { registry.addCommand(for: server) })
    }

    private func claudeStanding(_ server: Server) -> AgentStanding {
        var card = standing(server, in: claude, kind: .claudeCode, unsupported: nil,
                            registeredCaption: "Registered as a user-scope MCP server.",
                            reloadNote: "Restart your Claude Code session to load the change.")
        card.error = card.error ?? claude.serverWork.errors[server.name]
        card.reach = claude.registration(of: server.name)
        card.signIn = { claude.signIn(server.name) }
        card.cancelSignIn = { claude.serverWork.cancel(server.name) }
        card.checkAgain = { claude.checkHealth(of: server.name) }
        if let held = claude.clientOnlyInClaude(server) {
            let what = held.clientId.map { "OAuth client ID \($0)" }
                ?? held.callbackPort.map { "OAuth callback port \($0)" } ?? "an OAuth client"
            card.outOfSyncCaption = "Claude Code holds \(what), which is not set here. "
                + "Updating removes it, so enter it in the connection below to keep it."
        }
        return card
    }

    private func codexStanding(_ server: Server) -> AgentStanding {
        standing(server, in: codex, kind: .codex,
                 unsupported: codex.supports(server) ? nil : codexSupportCaption(server),
                 registeredCaption: "Registered in Codex's MCP configuration.",
                 reloadNote: "The next Codex turn loads the change.")
    }

    private func copilotStanding(_ server: Server) -> AgentStanding {
        standing(server, in: copilot, kind: .copilot,
                 unsupported: copilot.supports(server) ? nil : copilotSupportCaption(server),
                 registeredCaption: "Registered in Copilot's user MCP configuration.",
                 reloadNote: "The next Copilot turn loads the change.")
    }

    private func nameCaption(_ server: Server, for agent: String) -> String? {
        server.hasValidName ? nil : "Rename this server above before \(agent) can register it."
    }

    private func copilotSupportCaption(_ server: Server) -> String {
        if server.isRemote, !["http", "sse"].contains(server.transport) {
            return "Copilot supports streamable HTTP and SSE, not \(server.transport.uppercased())."
        }
        if server.oauth != nil { return OAuthClient.unsupportedMessage(agent: "Copilot") }
        return "A command or URL is needed before Copilot can register this server."
    }

    private func codexSupportCaption(_ server: Server) -> String {
        if server.isRemote, server.transport != "http" {
            return "Codex supports streamable HTTP, not \(server.transport.uppercased())."
        }
        if server.isRemote, server.headers.contains(where: { !$0.key.isEmpty }) {
            return "Codex can't register remote servers with custom HTTP headers."
        }
        if server.oauth != nil { return OAuthClient.unsupportedMessage(agent: "Codex") }
        return "A command or URL is needed before Codex can register this server."
    }

    // MARK: - Connection

    private func connectionSection(_ server: Server) -> some View {
        let plain = draft.map { $0.rows.filter { !$0.secret }.map(\.variable) }
            ?? (server.isRemote ? server.headers : server.env).filter { !$0.isSecret }
        return VStack(alignment: .leading, spacing: Space.lg) {
            HStack {
                SectionLabel("CONNECTION")
                Spacer()
                editLink(server)
            }
            VStack(alignment: .leading, spacing: Space.xs) {
                // An address is long and the label column is sized for variable names, so
                // while it is edited the label sits above and the field takes the whole row.
                if editing && server.isRemote {
                    LabeledField("URL") { urlField(server) }
                        .padding(.horizontal, Space.xl)
                        .padding(.vertical, Space.md)
                } else {
                    connectionRow(server.isRemote ? "URL" : "COMMAND") {
                        if let command = server.command {
                            CommandChips(parts: [command] + server.args)
                        } else if let url = server.url {
                            Text(url)
                                .font(Font.mono(Typography.Size.body))
                                .textSelection(.enabled)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                }
                editErrorText
                    .padding(.horizontal, Space.xl)
                if server.isRemote { oauthRows(server) }
                ForEach(plain) { variable in
                    if editing {
                        editableVarRow(variable.id)
                    } else {
                        connectionRow(variable.key.isEmpty ? "KEY" : variable.key) {
                            Text(variable.value)
                                .font(Font.mono(Typography.Size.body))
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                }
                if let endpoint = processes.endpoint(for: serverID) {
                    connectionRow("SERVING AT") {
                        Text(endpoint)
                            .font(Font.mono(Typography.Size.body))
                            .foregroundStyle(Theme.accent)
                            .textSelection(.enabled)
                    }
                }
                if editing {
                    InlineLink(title: server.isRemote ? "+ Add header" : "+ Add variable",
                               size: Typography.Size.body) {
                        draft?.rows.append(.init(variable: EnvVar(key: "", value: ""), secret: false))
                    }
                    .padding(.horizontal, Space.xl)
                    .padding(.vertical, Space.md)
                    .transition(.fadeIn)
                }
            }
            .padding(.vertical, Space.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardSurface(cornerRadius: Radius.floating)
            .motion(Motion.control, value: editing)
            .motion(Motion.reveal, value: editError)
        }
    }

    private func editLink(_ server: Server) -> some View {
        InlineLink(title: editing ? "Done" : "Edit", size: Typography.Size.body) {
            toggleEditing(server)
        }
        .contentTransition(.interpolate)
    }

    // Finishing an edit writes it in one go. An address that does not hold up, or a write
    // that fails, keeps the edit open with the reason shown, rather than saving it or
    // throwing it away.
    private func toggleEditing(_ server: Server) {
        guard let draft else {
            editError = nil
            self.draft = ConnectionDraft(server)
            return
        }
        do {
            try store.setConnection(url: draft.url, variables: draft.variables,
                                    oauth: draft.oauth, for: serverID)
        } catch {
            editError = error.localizedDescription
            return
        }
        editError = nil
        self.draft = nil
    }

    // Leaving the page finishes the edit, so what was typed is not lost. An address that
    // does not hold up is left out, since there is nowhere left to show why.
    private func saveDraftOnLeave() {
        guard let draft else { return }
        let url = try? ConfigStore.remoteURL(from: draft.url)
        // The client ID and port belong together, so a port that does not read keeps the
        // whole saved client rather than pairing the new ID with the old port.
        let portReads = draft.callbackPort.trimmed.isEmpty
            || (try? OAuthClient.make(clientId: "", callbackPort: draft.callbackPort)) != nil
        try? store.setConnection(url: url, variables: draft.variables,
                                 oauth: portReads ? draft.oauth : nil, for: serverID)
    }

    // The OAuth client of a server whose provider has no dynamic client registration, as
    // Slack's does. Shown when the server has one, and offered while editing so it can be
    // set or cleared without leaving the app.
    @ViewBuilder private func oauthRows(_ server: Server) -> some View {
        if editing {
            LabeledField("CLIENT ID",
                         note: "For a server that does not register clients itself. Claude Code only. A client secret is not stored here.") {
                TextField("Optional", text: Binding(
                    get: { draft?.clientId ?? "" },
                    set: { draft?.clientId = $0; editError = nil }))
                    .font(Font.mono(Typography.Size.body))
                    .appTextField()
                    .onSubmit { toggleEditing(server) }
            }
            .padding(.horizontal, Space.xl)
            .padding(.vertical, Space.md)
            .transition(.fadeIn)
            LabeledField("CALLBACK PORT") {
                TextField("Optional", text: Binding(
                    get: { draft?.callbackPort ?? "" },
                    set: { draft?.callbackPort = $0; editError = nil }))
                    .font(Font.mono(Typography.Size.body))
                    .appTextField()
                    .onSubmit { toggleEditing(server) }
            }
            .padding(.horizontal, Space.xl)
            .padding(.vertical, Space.md)
            .transition(.fadeIn)
        } else if let oauth = server.oauth {
            if let clientId = oauth.clientId {
                connectionRow("CLIENT ID") { oauthValue(clientId) }
            }
            if let port = oauth.callbackPort {
                connectionRow("CALLBACK PORT") { oauthValue(String(port)) }
            }
        }
    }

    private func oauthValue(_ text: String) -> some View {
        Text(text)
            .font(Font.mono(Typography.Size.body))
            .textSelection(.enabled)
            .lineLimit(1)
            .truncationMode(.middle)
    }

    private func urlField(_ server: Server) -> some View {
        TextField("https://example.com/mcp", text: Binding(
            get: { draft?.url ?? "" },
            set: { draft?.url = $0; editError = nil }))
            .font(Font.mono(Typography.Size.body))
            .appTextField()
            .onSubmit { toggleEditing(server) }
    }

    @ViewBuilder private var editErrorText: some View {
        if let editError {
            Text(editError)
                .font(Typography.detail)
                .foregroundStyle(Theme.deletion)
                .fixedSize(horizontal: false, vertical: true)
                .transition(.fadeIn)
        }
    }

    // Each row keeps the section it started the edit in, so typing a key such as
    // "Authorization" does not move its field to the credentials mid-word.
    private func draftField(_ id: EnvVar.ID, _ field: WritableKeyPath<EnvVar, String>) -> Binding<String> {
        Binding(
            get: { draft?.rows.first { $0.id == id }?.variable[keyPath: field] ?? "" },
            set: { newValue in
                guard let i = draft?.rows.firstIndex(where: { $0.id == id }) else { return }
                draft?.rows[i].variable[keyPath: field] = newValue
                editError = nil
            })
    }

    private func connectionRow(_ label: String,
                               @ViewBuilder content: () -> some View) -> some View {
        LabeledRow(label, width: 180, content: content)
            .padding(.horizontal, Space.xl)
            .padding(.vertical, Space.md)
    }

    private func editableVarRow(_ id: EnvVar.ID) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.xl) {
            TextField("KEY", text: draftField(id, \.key))
                .textFieldStyle(.plain)
                .font(Typography.data.weight(.semibold))
                .frame(width: 180, alignment: .leading)
            TextField("value", text: draftField(id, \.value))
                .textFieldStyle(.plain)
                .font(Font.mono(Typography.Size.body))
            Button {
                draft?.rows.removeAll { $0.id == id }
            } label: {
                Image(systemName: "trash").font(Typography.detail)
            }
            .buttonStyle(.plain)
            .hoverLift(amount: Motion.smallLift)
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, Space.xl)
        .padding(.vertical, Space.md)
    }

    // MARK: - Output

    @ViewBuilder private var outputSection: some View {
        let log = processes.logs[serverID] ?? ""
        if !log.isEmpty {
            VStack(alignment: .leading, spacing: Space.lg) {
                HStack {
                    SectionLabel("OUTPUT")
                    Spacer()
                    InlineLink(title: "Clear", size: Typography.Size.body) { processes.clearLog(serverID) }
                }
                ScrollView {
                    Text(log)
                        .font(Typography.data)
                        .foregroundStyle(Theme.terminalText)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(Space.lg)
                }
                .frame(height: 160)
                .background(RoundedRectangle(cornerRadius: Radius.floating).fill(Theme.terminal))
            }
        }
    }

    // MARK: - Footer

    private func confirmDelete(_ server: Server) {
        dialogs.show(.impact("Delete \(server.name)?",
                             rows: [.init(title: "Server entry",
                                          detail: "Removed from \(store.configURL.path.abbreviatedPath).")],
                             action: "Delete server") { store.remove(serverID) })
    }

    private func footer(_ server: Server) -> some View {
        HStack(spacing: Space.xxl) {
            InlineLink(title: "View raw JSON", size: Typography.Size.body) { showingRawJSON = true }
            InlineLink(title: "Delete server", size: Typography.Size.body, tint: .red.opacity(0.85)) {
                confirmDelete(server)
            }
            Spacer()
            if let modified = store.lastModified {
                Text("Last modified \(modified.formatted(.relative(presentation: .named)))")
                    .font(Typography.detail).foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Connection draft

private struct ConnectionDraft {
    struct Row: Identifiable {
        var variable: EnvVar
        // Fixed when the row joins the edit, not read from its key as it is typed.
        let secret: Bool

        var id: EnvVar.ID { variable.id }
    }

    var url: String
    var rows: [Row]
    // The OAuth client as typed, where blank means none.
    var clientId: String
    var callbackPort: String

    init(_ server: Server) {
        url = server.url ?? ""
        clientId = server.oauth?.clientId ?? ""
        callbackPort = server.oauth?.callbackPort.map(String.init) ?? ""
        rows = (server.isRemote ? server.headers : server.env)
            .map { Row(variable: $0, secret: $0.isSecret) }
    }

    var variables: [EnvVar] { rows.map(\.variable) }
    var oauth: (clientId: String, callbackPort: String) { (clientId, callbackPort) }
}

// MARK: - Credential card

private struct CredentialCard: View {
    @Binding var key: String
    @Binding var value: String
    let editable: Bool
    let onDelete: (() -> Void)?

    @State private var revealed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Space.md) {
                if editable {
                    TextField("KEY", text: $key)
                        .textFieldStyle(.plain)
                        .font(Font.mono(Typography.Size.body, .semibold))
                        .fixedSize()
                } else {
                    Text(key).font(Font.mono(Typography.Size.body, .semibold))
                }
                MonoChip(text: "SECRET", size: Typography.Size.micro, tint: Theme.secret, mono: false)
                Spacer(minLength: 16)
                if let onDelete {
                    Button(action: onDelete) {
                        Image(systemName: "trash").font(Typography.detail)
                    }
                    .buttonStyle(.plain)
                    .hoverLift(amount: Motion.smallLift)
                    .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, Space.xl)
            .padding(.vertical, Space.lg)

            Divider().overlay(Theme.hairline)

            HStack(spacing: Space.lg) {
                if revealed {
                    if editable {
                        TextField("value", text: $value)
                            .textFieldStyle(.plain)
                            .font(Font.mono(Typography.Size.body))
                    } else {
                        Text(value)
                            .font(Font.mono(Typography.Size.body))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                    }
                    InlineLink(title: "Hide", size: Typography.Size.body) { revealed = false }
                } else {
                    Text(String(repeating: "•", count: 18))
                        .font(Font.mono(Typography.Size.body))
                        .foregroundStyle(.secondary)
                    InlineLink(title: "Reveal", size: Typography.Size.body) { revealed = true }
                }
                Spacer(minLength: 16)
                Text("Stored in the config file - treat it like a password.")
                    .font(Typography.detail)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
            .padding(.horizontal, Space.xl)
            .padding(.vertical, Space.lg)
        }
        .background(RoundedRectangle(cornerRadius: Radius.floating).fill(Theme.card))
        .overlay(RoundedRectangle(cornerRadius: Radius.floating)
            .stroke(Theme.secret.opacity(0.4), lineWidth: 1.2))
    }
}

// MARK: - Agent card

// What one agent says about this server, read from its manager.
private struct AgentStanding {
    let title: String
    let kind: AgentKind
    let available: Bool
    let registered: Bool
    let outOfSync: Bool
    let busy: Bool
    var error: String?
    // Why the agent cannot take this server, or nil when it can.
    let unsupported: String?
    // The name is what stops the agent, and renaming carries the entry over, so the card
    // asks for that rather than for the entry to go.
    let renameFirst: Bool
    let registeredCaption: String
    // How a change reaches a running agent, since each picks it up differently.
    let reloadNote: String
    // The copy was changed from this page, so the row says how a running agent loads it.
    var justChanged = false
    // What differs, when the agent can say more than that something does.
    var outOfSyncCaption: String? = nil
    let toggle: () -> Void
    let update: () -> Void
    let command: () -> String?
    // What the agent last said about reaching the server. Only Claude Code checks, so
    // the others leave it out and show the config match alone.
    var reach: AgentConfiguredServer.Registration? = nil
    var signIn: () -> Void = {}
    var cancelSignIn: () -> Void = {}
    var checkAgain: () -> Void = {}
}

// What an agent's standing comes to, shared by the sheet's cards and the page's rows.
private extension AgentStanding {
    enum Tone { case inSync, outOfSync, notRegistered, unsupported }

    struct Note: Identifiable {
        let text: String
        var tint: Color? = nil
        var mono = false

        var id: String { text }
    }

    var tone: Tone {
        if unsupported != nil { return .unsupported }
        if !registered { return .notRegistered }
        return outOfSync ? .outOfSync : .inSync
    }

    // A matching config is not enough when the agent cannot reach the server, so once
    // the entry is in sync the card speaks for what the agent last saw. A plain "on"
    // says nothing new, so the card stays on "in sync".
    var reachStatus: AgentConfiguredServer.Status? {
        guard tone == .inSync, let status = reach?.status, status != .on else { return nil }
        return status
    }

    var caption: String {
        switch tone {
        case .unsupported where stranded:
            (unsupported ?? "") + " The entry \(title) already holds can't be updated, so remove it."
        case .unsupported: unsupported ?? ""
        case .notRegistered: "Not registered - \(title) can't see this server yet."
        case .outOfSync:
            outOfSyncCaption ?? "What is set here differs from the entry \(title) holds."
        case .inSync: reachCaption ?? registeredCaption
        }
    }

    var reachCaption: String? {
        switch reachStatus {
        case .needsSignIn: "\(title) can't use this server until you sign in."
        case .cantConnect: "\(title) could not reach this server. Check the connection below."
        case .working(.signingIn):
            "Finish signing in in your browser. This card updates when \(title) hears back."
        default: nil
        }
    }

    // A server the agent cannot take is still removable when the agent holds an entry for
    // it, so a registration made before, say, a client ID was set is not left stranded.
    var stranded: Bool { tone == .unsupported && registered && !renameFirst }

    var enabled: Bool {
        (tone != .unsupported || stranded) && available && !busy
    }

    var notes: [Note] {
        var notes: [Note] = []
        if registered {
            notes.append(Note(text: reloadNote))
        }
        if !available {
            notes.append(Note(text: "\(title) CLI not found on PATH.", tint: Theme.deletion))
        }
        if let error {
            notes.append(Note(text: error, tint: Theme.deletion, mono: true))
        }
        return notes
    }

    // The colour of the agent's state: green when its entry matches, amber when it lags.
    var stateColour: Color {
        switch tone {
        case .inSync: Theme.dotOn
        case .outOfSync: Theme.attention
        case .notRegistered, .unsupported: Theme.dotOff
        }
    }

    var stateTint: Color {
        switch tone {
        case .inSync: Theme.accent
        case .outOfSync: Theme.attentionText
        case .notRegistered, .unsupported: .secondary
        }
    }
}

// The step an agent's reach asks for: cancel a sign-in under way, sign in, or check
// again after a failed connection.
private struct AgentReachAction: View {
    let standing: AgentStanding

    var body: some View {
        switch standing.reachStatus {
        case .working(.signingIn):
            InlineLink(title: "Cancel", action: standing.cancelSignIn)
        case .needsSignIn where standing.reach?.offersSignIn == true:
            ActionButton(title: "Sign in", tone: .green, height: ControlHeight.md, size: Typography.Size.detail,
                         action: standing.signIn)
        case .cantConnect:
            ActionButton(title: "Check again", tone: .outlined, height: ControlHeight.md, size: Typography.Size.detail,
                         action: standing.checkAgain)
        default:
            EmptyView()
        }
    }
}

// One agent the server can be registered with.
private struct AgentCard: View {
    let standing: AgentStanding

    private var stateText: String {
        switch standing.tone {
        case .inSync: "in sync"
        case .outOfSync: "out of sync"
        case .notRegistered: "not registered"
        case .unsupported: "unsupported"
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: Space.xl) {
            VStack(alignment: .leading, spacing: Space.sm) {
                HStack(spacing: Space.md) {
                    if let reachStatus = standing.reachStatus {
                        AgentStatusDot(status: reachStatus)
                    } else {
                        Circle().fill(standing.stateColour).frame(width: 8, height: 8)
                    }
                    Text(standing.title).font(Typography.body.weight(.semibold))
                    Text(standing.reachStatus?.word ?? stateText)
                        .font(Typography.label)
                        .foregroundStyle(standing.reachStatus?.tint ?? standing.stateTint)
                    if standing.busy { LoopSpinner(size: 14) }
                }

                Text(standing.caption)
                    .font(Typography.body)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                ForEach(standing.notes) { note in
                    Text(note.text)
                        .font(note.mono ? Typography.data : Typography.detail)
                        .foregroundStyle(note.tint ?? Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if standing.stranded {
                ActionButton(title: "Remove", tone: .danger, height: ControlHeight.md,
                             size: Typography.Size.detail, action: standing.toggle)
                    .fixedSize()
                    .disabled(!standing.enabled)
                    .opacity(standing.enabled ? 1 : 0.4)
                    .transition(.fadeIn)
            } else if standing.tone != .unsupported {
                HStack(spacing: Space.md) {
                    AgentReachAction(standing: standing)
                    if let command = standing.command() {
                        CopyButton("Copy", size: Typography.Size.body) { command }
                            .appTooltip("Copy the \(standing.title) command for this server")
                    }
                    if standing.tone == .outOfSync {
                        ActionButton(title: "Update", tone: .attention, height: ControlHeight.md, size: Typography.Size.detail,
                                     action: standing.update)
                    }
                    ActionButton(title: standing.registered ? "Remove" : "Add",
                                 tone: standing.registered ? .danger : .green,
                                 height: ControlHeight.md, size: Typography.Size.detail, action: standing.toggle)
                }
                .fixedSize()
                .disabled(!standing.enabled)
                .opacity(standing.enabled ? 1 : 0.4)
            }
        }
        .padding(Space.xl)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface(cornerRadius: Radius.floating)
        .motion(Motion.control, value: standing.stranded)
    }
}

// MARK: - Page pieces

private enum DetailMetrics {
    static let tile = ControlHeight.xl + Space.md
    static let hubWidth = ControlHeight.xl * 3
    static let wireRun = ControlHeight.xl * 4
    static let labelWidth = ControlHeight.xl * 3
    static let nameWidth = ControlHeight.xl * 3
    static let node = Space.md
    static let liveDot = Space.lg
    static let outputHeight = ControlHeight.lg * 5
    static let outputBottom = "output-bottom"
}

// Where each wire of the Registered with card starts and ends: the app's tile, and the
// node at the head of each agent's row, keyed by the row's place.
private struct WireEnds: PreferenceKey {
    static let hub = -1
    static let defaultValue: [Int: Anchor<CGPoint>] = [:]

    static func reduce(value: inout [Int: Anchor<CGPoint>], nextValue: () -> [Int: Anchor<CGPoint>]) {
        value.merge(nextValue()) { $1 }
    }
}

// One agent on the page: the node its wire lands on, its name in its own colour, what
// its entry comes to in words, and the one step that would change that.
private struct AgentWireRow: View {
    let standing: AgentStanding
    let index: Int

    private var word: String {
        if let reach = standing.reachStatus { return reach.word }
        switch standing.tone {
        case .inSync: return "Up to date"
        case .outOfSync: return "Update available"
        case .notRegistered: return "Not added"
        case .unsupported: return "Not supported"
        }
    }

    // What the row says beneath itself. A plain state needs no more than its word, so
    // this is only for a reason, a step to take, or something that went wrong.
    private var explanation: String? {
        if standing.reachCaption != nil { return standing.reachCaption }
        switch standing.tone {
        case .unsupported, .outOfSync: return standing.caption
        case .inSync where standing.justChanged && !standing.busy: return standing.reloadNote
        default: return nil
        }
    }

    private var problems: [AgentStanding.Note] {
        standing.notes.filter { $0.tint != nil }
    }

    // The quiet detail behind the word, such as where the entry lives and how a running
    // agent picks up a change.
    private var detail: String {
        ([standing.caption] + standing.notes.filter { $0.tint == nil }.map(\.text)).joined(separator: " ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            HStack(spacing: Space.md) {
                Circle()
                    .fill(Theme.card)
                    .overlay(Circle().strokeBorder(standing.stateColour, lineWidth: WeaveMetrics.route))
                    .frame(width: DetailMetrics.node, height: DetailMetrics.node)
                    .anchorPreference(key: WireEnds.self, value: .leading) { [index: $0] }
                    .motion(Motion.control, value: standing.tone)
                    .accessibilityHidden(true)
                Circle()
                    .fill(standing.kind.tint)
                    .frame(width: DetailMetrics.node, height: DetailMetrics.node)
                    .accessibilityHidden(true)
                Text(standing.title)
                    .font(Typography.body.weight(.semibold))
                    .lineLimit(1)
                    .frame(width: DetailMetrics.nameWidth, alignment: .leading)
                HStack(spacing: Space.sm) {
                    Text(word)
                        .font(Typography.detail)
                        .foregroundStyle(standing.reachStatus?.tint ?? standing.stateTint)
                        .contentTransition(.opacity)
                        .appTooltip(detail)
                    if standing.busy {
                        LoopSpinner(size: Typography.Size.detail)
                            .transition(.fadeIn)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .motion(Motion.control, value: word)
                .motion(Motion.reveal, value: standing.busy)
                actions
                    .fixedSize()
                    .disabled(!standing.enabled)
                    .opacity(standing.enabled ? 1 : 0.4)
            }
            .frame(minHeight: ControlHeight.lg)
            if let explanation {
                note(explanation, tint: nil, mono: false)
            }
            ForEach(problems) { problem in
                note(problem.text, tint: problem.tint, mono: problem.mono)
            }
        }
        .padding(.vertical, Space.md)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(standing.title), \(word)")
    }

    // Lined up under the name, past the node and the colour dot.
    private func note(_ text: String, tint: Color?, mono: Bool) -> some View {
        Text(text)
            .font(mono ? Typography.data : Typography.detail)
            .foregroundStyle(tint ?? Color.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, (DetailMetrics.node + Space.md) * 2)
            .transition(.fadeIn)
    }

    @ViewBuilder private var actions: some View {
        HStack(spacing: Space.md) {
            if standing.stranded {
                InlineLink(title: "Remove", size: Typography.Size.body, tint: Theme.deletion,
                           action: standing.toggle)
            } else if standing.tone != .unsupported {
                AgentReachAction(standing: standing)
                if let command = standing.command() {
                    CopyButton(size: Typography.Size.body) { command }
                        .appTooltip("Copy the \(standing.title) command for this server")
                        .accessibilityLabel("Copy the \(standing.title) command")
                }
                if standing.tone == .outOfSync {
                    ActionButton(title: "Update", tone: .attention, height: ControlHeight.md,
                                 size: Typography.Size.body, action: standing.update)
                }
                if standing.registered {
                    InlineLink(title: "Remove", size: Typography.Size.body, tint: Theme.secondaryText,
                               action: standing.toggle)
                } else {
                    ActionButton(title: "Add", tone: .outlined, height: ControlHeight.md,
                                 size: Typography.Size.body, action: standing.toggle)
                }
            }
        }
        .motion(Motion.control, value: standing.tone)
    }
}

// A credential on the page, hidden until asked for.
private struct SecretValue: View {
    let key: String
    let value: String

    @State private var revealed = false

    var body: some View {
        HStack(spacing: Space.lg) {
            Text(revealed ? value : String(repeating: "•", count: 16))
                .font(Font.mono(Typography.Size.body))
                .foregroundStyle(revealed ? Color.primary : Color.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .contentTransition(.opacity)
                .appTooltip("\(key) is stored in the config file - treat it like a password.")
            InlineLink(title: revealed ? "Hide" : "Reveal", size: Typography.Size.body) {
                revealed.toggle()
            }
            .contentTransition(.interpolate)
        }
        .motion(Motion.control, value: revealed)
    }
}

// The run state beside the page header's Stop and Start, in words as well as colour.
private struct PageStatePill: View {
    let word: String
    let colour: Color
    // When a running server started, so the pill can say for how long.
    var since: Date? = nil

    init(word: String, colour: Color) {
        self.word = word
        self.colour = colour
    }

    init(state: RunState, since: Date?) {
        switch state {
        case .stopped: self.init(word: "Stopped", colour: Theme.dotOff)
        case .running: self.init(word: "Running", colour: Theme.dotOn)
        case .failed: self.init(word: "Failed", colour: Theme.deletion)
        }
        if state.isActive { self.since = since }
    }

    var body: some View {
        HStack(spacing: Space.sm) {
            Circle().fill(colour).frame(width: DetailMetrics.node, height: DetailMetrics.node)
            Text(word)
                .font(Typography.detail.weight(.medium))
                .foregroundStyle(colour == Theme.dotOff ? Theme.secondaryText : colour)
                .contentTransition(.opacity)
            if let since {
                TickingReading(since: since, reading: { ServerOutput.uptime(from: $0, to: $1) }) { text in
                    Text(text)
                        .font(Typography.detail)
                        .foregroundStyle(Theme.secondaryText)
                        .monospacedDigit()
                }
                .transition(.fadeIn)
            }
        }
        .padding(.horizontal, Space.md)
        .padding(.vertical, Space.xs)
        .background(Capsule().fill(colour.opacity(0.12)))
        .motion(Motion.control, value: word)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Small pieces

private struct StatePill: View {
    let state: RunState

    private var label: String {
        switch state {
        case .stopped: "stopped"
        case .running: "running"
        case .failed: "failed"
        }
    }

    private var color: Color {
        switch state {
        case .stopped: Theme.dotOff
        case .running: Theme.dotOn
        case .failed: Theme.deletion
        }
    }

    var body: some View {
        HStack(spacing: Space.sm) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(label)
                .font(Typography.body.weight(.medium))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, Space.lg).padding(.vertical, Space.md)
        .background(Capsule().fill(Theme.sunken))
    }
}
