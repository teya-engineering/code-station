import SwiftUI
import StationCore

// The first step of a case: the problem in the person's own words on one side, and the
// kit the agent takes with it on the other. Under the problem the brief is read back as
// the instructions it turns into, so nothing about the run is found out after it starts.
//
// The half-written brief is the runner's, not this view's: the pane keeps only the tab on
// show, so anything held here would go the moment another tab is looked at.
struct TroubleshootBriefPage: View {
    @Environment(ProjectStore.self) private var store
    @Environment(SessionRunner.self) private var runner
    @Environment(ClaudeCodeManager.self) private var claude
    @Environment(CodexCodeManager.self) private var codex
    @Environment(CopilotCodeManager.self) private var copilot
    @Environment(ConfigStore.self) private var configs
    @Environment(DialogPresenter.self) private var dialogs
    @Environment(SkillsManager.self) private var skills
    @Environment(Dictation.self) private var dictation: Dictation?

    let session: ChatSession
    // Called once the brief has gone, so the case can move on to the board.
    let started: () -> Void

    @State private var kit = TroubleshootKit()
    @State private var kitLoaded = false
    @State private var isStarting = false
    @State private var showingSkills = false
    @State private var showingServers = false
    @State private var dictationID = UUID()
    @State private var problemFocused = false
    @State private var width: CGFloat = 0

    private var sessionID: UUID { session.id }
    private var brief: SessionComposerStore.TroubleshootBrief { runner.composer.brief(sessionID) }

    private func entry<Value>(
        _ field: WritableKeyPath<SessionComposerStore.TroubleshootBrief, Value>
    ) -> Binding<Value> {
        Binding(get: { runner.composer.brief(sessionID)[keyPath: field] },
                set: { value in runner.composer.editBrief(sessionID) { $0[keyPath: field] = value } })
    }

    // Everything the page draws that is worked out from the brief and the kit, read once
    // a pass so the card, the told lines and the start all agree.
    private struct Reading {
        let place: TroubleshootBriefReading
        // Every server on the card, the ones the person left out among them.
        let sources: [TroubleshootSource]
        let taken: [TroubleshootSource]
        let leftOut: [TroubleshootSource]
        let skills: [String]
        let told: [TroubleshootTold.Line]
        let readiness: TroubleshootReadiness
    }

    private var reading: Reading {
        let brief = brief
        let place = TroubleshootBriefReading(brief: brief, kit: kit, environments: TroubleshootEnvironment.all)
        let sources = TroubleshootSource.all(for: session.agent, servers: configs.servers,
                                             claude: claude, codex: codex, copilot: copilot)
        let off = Set(kit.leftOutServers)
        let taken = sources.filter { !off.contains($0.name) }
        let leftOut = sources.filter { off.contains($0.name) }
        let chosen = TroubleshootSkills.chosen(skills, for: session.agent, selected: Set(kit.skills))
        let told = TroubleshootTold.lines(
            environment: place.environment, timeWindow: place.timeWindow, problem: brief.problem,
            skills: chosen, sources: taken, hasManagedServers: !configs.servers.isEmpty,
            mcpServersEnabled: brief.mcpServersEnabled, agent: session.agent)
        let dictating = dictation?.isListening(dictationID) == true || dictation?.isPreparing(dictationID) == true
        let readiness = TroubleshootReadiness(.init(
            agent: session.agent, agentAvailable: runner.catalog.isAvailable(session.agent),
            dictating: dictating, hasProblem: !brief.problem.isBlank || !brief.attachments.isEmpty,
            starting: isStarting, busy: runner.state(sessionID).isBusy,
            mcpServersEnabled: brief.mcpServersEnabled, sources: taken))
        return Reading(place: place, sources: sources, taken: taken, leftOut: leftOut,
                       skills: chosen, told: told, readiness: readiness)
    }

    var body: some View {
        let reading = reading
        ScrollView {
            Group {
                if width >= CaseMetrics.columns {
                    HStack(alignment: .top, spacing: Space.xxl) {
                        problemColumn(reading)
                        kitColumn(reading).frame(width: CaseMetrics.kitWidth)
                    }
                } else {
                    VStack(alignment: .leading, spacing: Space.xl) {
                        problemColumn(reading)
                        kitColumn(reading)
                    }
                }
            }
            .frame(maxWidth: CaseMetrics.briefWidth, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(Space.xxxl)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .onAppear {
            loadKit()
            refreshSources()
            problemFocused = true
        }
        .task { await skills.refresh() }
        .onChange(of: kit) { _, kit in
            guard kitLoaded else { return }
            Preferences.setTroubleshootKit(kit, for: session.projectID)
            Preferences.setTroubleshootSkills(Set(kit.skills))
        }
        .onChange(of: reading.readiness.text) { _, message in
            guard let window = NSApp?.keyWindow else { return }
            VoiceOver.announce(message, priority: .low, from: window)
        }
        .sheet(isPresented: $showingSkills, onDismiss: { problemFocused = true }) {
            SkillsView(manager: skills).appOverlays()
        }
        .sheet(isPresented: $showingServers, onDismiss: {
            refreshSources()
            problemFocused = true
        }) {
            ConfigManagerView().appOverlays()
        }
    }

    // MARK: - The problem

    private func problemColumn(_ reading: Reading) -> some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            VStack(alignment: .leading, spacing: Space.md) {
                Text("What’s going wrong?").font(Typography.display)
                Text("Say it the way you would to a colleague. A project, an environment, a time, a version or a trace id in the text is picked up, and the agent starts there.")
                    .font(Typography.body)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.bottom, Space.sm)
            let projects = projectNames
            TroubleshootProblemEditor(
                problem: entry(\.problem),
                attachments: entry(\.attachments),
                focused: $problemFocused,
                dictationID: dictationID,
                dictationDraft: runner.composer.problemBinding(sessionID),
                roots: store.workingDirectories(for: session),
                vocabulary: projects + [session.title] + [session.worktreeBranch].compactMap { $0 },
                projects: projects,
                environments: TroubleshootEnvironment.all)
                .disabled(isStarting)
            toldCard(reading.told)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var projectNames: [String] {
        store.checkoutProjects(for: session).compactMap { store.project($0.projectID)?.name }
    }

    // The instructions the kit turns into, in plain words. Each line stands for something
    // the agent really is told, so the card changes as the kit does.
    private func toldCard(_ lines: [TroubleshootTold.Line]) -> some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            HStack(alignment: .firstTextBaseline, spacing: Space.md) {
                Text("What the agent is told").font(Typography.title)
                Text("Built from the kit. It goes with your words.")
                    .font(Typography.detail)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            VStack(alignment: .leading, spacing: Space.md) {
                ForEach(lines) { line in
                    HStack(alignment: .firstTextBaseline, spacing: Space.md) {
                        Image(systemName: line.icon)
                            .font(Typography.detail)
                            .foregroundStyle(Self.ink(line.tone))
                            .frame(width: Typography.Size.title)
                            .accessibilityHidden(true)
                        Text(Self.marked(line.text))
                            .font(Typography.body)
                            .foregroundStyle(line.tone == .attention ? AnyShapeStyle(Theme.attentionText) : AnyShapeStyle(.primary))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .transition(.fadeIn)
                }
            }
            .motion(Motion.reveal, value: lines)
        }
        .padding(Space.card)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("What the agent is told")
    }

    private static func ink(_ tone: TroubleshootTold.Tone) -> Color {
        switch tone {
        case .plain: Theme.secondaryText
        case .readOnly: Theme.plan
        case .attention: Theme.attentionText
        }
    }

    // A line names skills, servers and trace ids in backticks, which read as code.
    static func marked(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text,
                               options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
    }

    // MARK: - The kit

    private func kitColumn(_ reading: Reading) -> some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            TroubleshootKitCard(
                session: session, reading: reading.place, environments: TroubleshootEnvironment.all,
                sources: reading.sources, hasManagedServers: !configs.servers.isEmpty,
                keptFor: store.project(session.projectID)?.name, kit: $kit,
                signIn: signIn,
                manageServers: { showingServers = true },
                manageSkills: { showingSkills = true },
                refocus: { problemFocused = true })
                .disabled(isStarting)
            readinessLine(reading.readiness)
            ActionButton(title: isStarting ? "Preparing diagnosis" : "Start diagnosis",
                         tone: .green, height: ControlHeight.xl, size: Typography.Size.body, shortcut: "⌘↩",
                         fills: true,
                         keyboardShortcut: KeyboardShortcut(.return, modifiers: .command)) {
                startDiagnosis(reading)
            }
            .disabled(!reading.readiness.canStart)
            .accessibilityHint(reading.readiness.text)
        }
    }

    // The one place the page says whether the brief can go. Every reason it cannot go yet
    // is this line's text, not a notice of its own.
    private func readinessLine(_ readiness: TroubleshootReadiness) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.md) {
            Group {
                switch readiness.mood {
                case .ready:
                    Image(systemName: "checkmark.circle").foregroundStyle(Theme.plan)
                case .waiting:
                    Image(systemName: "text.cursor").foregroundStyle(.tertiary)
                case .working:
                    LoopSpinner(size: Typography.Size.detail)
                case .attention, .blocked:
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.attentionText)
                }
            }
            .font(Typography.label)
            .frame(width: Typography.Size.title)
            Text(readiness.text)
                .font(Typography.detail)
                .foregroundStyle(readiness.mood == .blocked ? AnyShapeStyle(Theme.attentionText) : AnyShapeStyle(.secondary))
                .fixedSize(horizontal: false, vertical: true)
                .contentTransition(.opacity)
        }
        .padding(.horizontal, Space.xs)
        .motion(Motion.reveal, value: readiness)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(readiness.text)
        .accessibilityAddTraits(.updatesFrequently)
    }

    // A project opens with the kit it was last diagnosed with. One never diagnosed takes
    // the skills picked last anywhere, so the first brief there is not an empty one.
    private func loadKit() {
        guard !kitLoaded else { return }
        if let kept = Preferences.troubleshootKit(for: session.projectID) {
            kit = kept
            runner.composer.editBrief(sessionID) { $0.mcpServersEnabled = kept.mcpServersEnabled }
        } else {
            kit = TroubleshootKit(skills: Preferences.troubleshootSkills().sorted(),
                                  mcpServersEnabled: brief.mcpServersEnabled)
        }
        kitLoaded = true
    }

    private static let healthKeptFor: TimeInterval = 120

    // Claude Code is the only agent that says whether a server answers, and only when it
    // is asked. The answer is kept, so it is asked for again only once it is stale.
    private func refreshSources() {
        claude.refresh()
        codex.refresh(configs.servers)
        copilot.refresh(configs.servers)
        let stale = claude.checkedAt.map { Date.now.timeIntervalSince($0) > Self.healthKeptFor } ?? true
        if session.agent == .claudeCode, stale, !configs.servers.isEmpty { claude.checkHealth() }
    }

    private func signIn(_ source: TroubleshootSource) {
        switch session.agent {
        case .claudeCode: claude.signIn(source.name)
        case .codex: codex.signIn(source.name, servers: configs.servers)
        case .copilot, .kiro, .opencode: break
        }
    }

    // MARK: - Starting

    // Three steps, each of which can stop the start: work out which servers to hide, save
    // that onto the session, then send the brief. The session already exists, so a
    // failure here leaves the page as it was rather than a half-made case.
    private func startDiagnosis(_ reading: Reading) {
        guard reading.readiness.canStart else { return }
        isStarting = true
        let sent = brief
        let place = reading.place
        let enableMCPServers = sent.mcpServersEnabled
        let projects = store.checkoutProjects(for: session).compactMap { store.project($0.projectID) }
        let directory = store.workingDirectories(for: session).first
        // A server that is not ready is left behind rather than stopping the rest.
        let going = enableMCPServers ? reading.taken.filter(\.goes).map(\.name) : []
        let leftBehind = enableMCPServers ? reading.taken.filter { !$0.goes }.map(\.name) : []
        let leftOut = enableMCPServers ? reading.leftOut : []
        // A server the agent does not have needs no switching off, and Codex refuses a
        // switch for a server it has no entry for.
        let switchedOff = Set(leftOut.filter { $0.state != .notAdded }.map(\.name))
        let leftOutServers = configs.servers.filter { switchedOff.contains($0.name) }.map { server in
            DisabledMCPServer(name: server.name, transport: server.isRemote ? .streamableHTTP : .stdio)
        }

        Task {
            defer { isStarting = false }
            var disabledServers = leftOutServers
            // Kiro and OpenCode are only handed the servers the session allows, so with MCP
            // off they get none of the app's. Servers in their own configuration still load:
            // neither has a way to switch those off for one session.
            if [.codex, .copilot].contains(session.agent), let directory, !enableMCPServers {
                do {
                    disabledServers = try await session.agent == .copilot
                        ? copilot.enabledServers(in: directory)
                        : codex.enabledServers(in: directory)
                } catch {
                    dialogs.show(.notice("Could not filter MCP servers",
                                         message: error.localizedDescription))
                    return
                }
            }

            // Claude is told about the servers added to it by hand as well, since it loads
            // them alongside the app's and they may also be deferred.
            let managedNames = Set(configs.servers.map(\.name))
            let ownServerNames = session.agent == .claudeCode && enableMCPServers
                ? claude.entries.keys.filter { !managedNames.contains($0) }.sorted()
                : []

            var settings = store.session(sessionID)?.settings ?? SessionSettings()
            settings.mcpServersEnabled = enableMCPServers
            settings.disabledMCPServers = disabledServers.isEmpty ? nil : disabledServers
            settings.disabledMCPServerNames = nil
            store.setSettings(settings, for: sessionID)
            store.markTroubleshooting(
                sessionID, environment: place.environment?.name, timeWindow: place.timeWindow,
                brief: TroubleshootSentBrief(
                    problem: sent.problem.trimmed, sentAt: .now, timeWindow: place.timeWindow.nilIfBlank,
                    skills: reading.skills, sources: going, sourcesLeftBehind: leftBehind,
                    sourcesLeftOut: leftOut.map(\.name),
                    mcpServersEnabled: enableMCPServers, attachments: sent.attachments.map(\.name),
                    told: reading.told.map(\.text)))

            let request = TroubleshootRequest(
                problem: sent.problem,
                incidentTime: place.timeWindow,
                environment: place.environment,
                projects: projects.map(\.name),
                skills: reading.skills,
                mcpServersEnabled: enableMCPServers,
                mcpServerNames: going + ownServerNames,
                mcpServersLeftBehind: leftBehind,
                agent: session.agent)
            runner.send(request.userInput,
                        attachments: sent.attachments,
                        customInstructions: request.customInstructions,
                        dictated: sent.dictated,
                        sessionID: sessionID)
            // The form is left behind rather than kept: what it said is now the sent
            // brief, and a second question about the case goes to the conversation.
            runner.composer.clearBrief(sessionID)
            dictation?.sent(dictationID)
            started()
        }
    }
}

// The brief once it has gone: the words, the kit and the instructions as they were when
// the agent started. Nothing here can be changed, since the agent already has it.
struct TroubleshootSentBriefPage: View {
    @Environment(ProjectStore.self) private var store
    @Environment(ConfigStore.self) private var configs
    @Environment(ClaudeCodeManager.self) private var claude
    @Environment(CodexCodeManager.self) private var codex
    @Environment(CopilotCodeManager.self) private var copilot

    let session: ChatSession
    let diagnosed: Bool
    let back: () -> Void

    @State private var width: CGFloat = 0

    private var sent: TroubleshootSentBrief? { session.troubleshootBrief }

    // A diagnosis from before briefs were kept still has its first prompt, which is the
    // problem as it was written.
    private var problem: String {
        sent?.problem.nilIfBlank
            ?? store.messages(of: session.id).first { $0.role == .user }?.text
            ?? ""
    }

    private var sentAt: Date? {
        sent?.sentAt ?? store.messages(of: session.id).first { $0.role == .user }?.date
    }

    var body: some View {
        ScrollView {
            Group {
                if width >= CaseMetrics.columns {
                    HStack(alignment: .top, spacing: Space.xxl) {
                        words
                        kit.frame(width: CaseMetrics.kitWidth)
                    }
                } else {
                    VStack(alignment: .leading, spacing: Space.xl) {
                        words
                        kit
                    }
                }
            }
            .frame(maxWidth: CaseMetrics.briefWidth, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(Space.xxxl)
            .padding(.bottom, FloatingConversationLayout.minimizedListGutter)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            VStack(alignment: .leading, spacing: Space.md) {
                Text("The brief").font(Typography.display)
                Text(sentAt.map { "Sent at \(TroubleshootClock.time($0)). This is what the agent started from." }
                     ?? "This is what the agent started from.")
                    .font(Typography.body)
                    .foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: Space.md) {
                Text(problem.isBlank ? "The problem was in the attached files." : problem)
                    .font(Typography.body)
                    .foregroundStyle(problem.isBlank ? .secondary : .primary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                if let attachments = sent?.attachments, !attachments.isEmpty {
                    FlowRow(spacing: Space.sm) {
                        ForEach(attachments, id: \.self) { name in
                            MonoChip(text: name, size: Typography.Size.caption, truncates: true)
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Attached: " + attachments.joined(separator: ", "))
                }
            }
            .padding(Space.card)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardSurface()
            if let told = sent?.told, !told.isEmpty {
                VStack(alignment: .leading, spacing: Space.lg) {
                    Text("What the agent was told").font(Typography.title)
                    VStack(alignment: .leading, spacing: Space.md) {
                        ForEach(told, id: \.self) { line in
                            HStack(alignment: .firstTextBaseline, spacing: Space.md) {
                                Circle().fill(Theme.dotOff)
                                    .frame(width: Space.xs, height: Space.xs)
                                    .accessibilityHidden(true)
                                Text(TroubleshootBriefPage.marked(line))
                                    .font(Typography.body)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
                .padding(Space.card)
                .frame(maxWidth: .infinity, alignment: .leading)
                .cardSurface()
            }
            ActionButton(title: diagnosed ? "Back to the diagnosis" : "Back to the investigation",
                         tone: .outlined, icon: "arrow.right", action: back)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var kit: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            HStack(alignment: .firstTextBaseline, spacing: Space.md) {
                Text("Kit").font(Typography.title)
                Text("What the agent took with it")
                    .font(Typography.detail)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            TroubleshootSentKit(
                session: session, sent: sent,
                sources: TroubleshootSource.all(for: session.agent, servers: configs.servers,
                                                claude: claude, codex: codex, copilot: copilot))
        }
        .padding(Space.card)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
    }
}
