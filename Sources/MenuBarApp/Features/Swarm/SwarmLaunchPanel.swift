import SwiftUI

// What the person has picked in the launch panel so far.
struct SwarmLaunchDraft: Equatable {
    var task = ""
    // Screenshots and files that go to the coordinator with the task.
    var attachments: [Attachment] = []
    // Nil leaves the number of workers to the coordinator.
    var workers: Int?
    var agent: AgentKind
    var verifies = true
    var verifierAgent: AgentKind
    // The task was taken from the composer, so starting takes it out of there.
    var carried = false
    // Why the last try to start was refused.
    var refusal: String?

    // Opens on the composer's draft when there is one, since a task half typed there is
    // most likely the task meant. The verifier starts on another agent where one is
    // installed, which is what makes its check an independent one.
    init(lead: AgentKind, installed: [AgentKind], composer: SessionComposerStore.Draft) {
        let text = composer.text.trimmed
        task = text
        attachments = composer.attachments
        carried = !text.isEmpty || !composer.attachments.isEmpty
        agent = lead
        verifierAgent = installed.first { $0 != lead && !$0.isBeta } ?? installed.first { $0 != lead } ?? lead
    }

    var hints: Swarm.TeamHints {
        Swarm.TeamHints(workers: workers, workerAgent: agent, verifierAgent: verifies ? verifierAgent : nil)
    }

    var verifierNote: String {
        if !verifies { return "Workers report straight to the coordinator." }
        return verifierAgent == agent
            ? "Same agent as the workers. Pick another for an independent check."
            : "A different agent checks the work with a fresh context."
    }
}

// The panel a swarm is started from, hung under the Swarm seat. It asks for the task and
// offers the three things worth choosing before the team exists: how many workers, which
// agent they run on, and whether another agent checks them. The team at its head is
// redrawn as the choices change, so the cost is seen before it is paid.
struct SwarmLaunchPanel: View {
    @Binding var draft: SwarmLaunchDraft
    // The agent this session runs on, which the coordinator keeps.
    let lead: AgentKind
    let installed: [AgentKind]
    // The branch each worker's worktree is forked from, where the session has one.
    let baseBranch: String?
    // A project in the session that is not a Git repository, which blocks the start.
    let nonGitProject: String?
    // A turn is running, so the swarm starts once it ends.
    let queued: Bool
    let start: () -> Void
    let close: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(DialogPresenter.self) private var dialogs
    @Environment(MenuPresenter.self) private var menus
    @State private var taskFocused = false
    @State private var dropTargeted = false
    @Namespace private var track
    @State private var washes = 0
    @State private var replays = 0

    private var blocked: String? {
        if let nonGitProject { return "Run git init in \(nonGitProject), then start again." }
        if draft.task.isBlank { return "Say what the team should do." }
        return draft.refusal
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            head
            stage
            if let nonGitProject {
                (Text("\(nonGitProject) is not a Git repository. ").fontWeight(.semibold)
                    + Text("Every worker needs its own worktree of each project in this session."))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .warningCard()
                    .padding(.horizontal, Space.xl)
                    .padding(.top, Space.lg)
            }
            fields
            facts
            footer
                .motion(Motion.reveal, value: replays)
                .motion(Motion.reveal, value: blocked)
        }
        .frame(width: SwarmMetrics.launchWidth)
        .clipShape(RoundedRectangle(cornerRadius: Radius.floating))
        .floatingCard(cornerRadius: Radius.floating)
        .focusBoundary(active: dialogs.current == nil && menus.entries.isEmpty)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Start a swarm")
        .onAppear {
            taskFocused = true
            // The words carried over from the composer are marked where they landed.
            if draft.carried, !reduceMotion { washes += 1 }
        }
    }

    // The footer says why the swarm cannot start yet, and a click on the dead button
    // plays the sentence again and puts the caret where the answer goes.
    private var footer: some View {
        var footer = SheetFooter(
            primary: SheetAction(title: queued ? "Start when this turn ends" : "Start swarm",
                                 enabled: blocked == nil,
                                 shortcut: KeyboardShortcut(.return, modifiers: .command),
                                 hint: "⌘↩",
                                 blockedReason: blocked,
                                 onBlockedClick: {
                                     replays += 1
                                     taskFocused = true
                                 },
                                 action: start),
            dismissTone: .outlined,
            primaryLast: true,
            dismiss: close) {
                if let blocked {
                    Text(blocked)
                        .font(Typography.caption)
                        .foregroundStyle(Theme.attentionText)
                        .fixedSize(horizontal: false, vertical: true)
                        .id(replays)
                        .transition(.fadeIn)
                }
            }
        footer.horizontalInset = Space.xl
        return footer
    }

    // MARK: - Head

    private var head: some View {
        HStack(alignment: .top, spacing: Space.md + Space.xxs) {
            RailGlyph(tool: .swarm, colour: RailTool.swarm.mark, playing: true)
                .frame(width: ControlHeight.lg, height: ControlHeight.lg)
                .surface(RailTool.swarm.tint.wash, cornerRadius: Radius.control, border: RailTool.swarm.tint.edge)
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text("Start a swarm")
                    .font(Typography.title)
                    .accessibilityAddTraits(.isHeader)
                Text("This session becomes the coordinator. It splits the task, briefs a team on one shared board, and merges what they finish.")
                    .font(Typography.detail)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, Space.xl)
        .padding(.top, Space.lg + Space.xxs)
        .padding(.bottom, Space.lg)
    }

    // MARK: - The team

    // The team as it would stand: the coordinator, then a tile for each worker asked
    // for, or three open slots while the coordinator decides, then the verifier.
    private var stage: some View {
        let hints = draft.hints
        return HStack(spacing: 0) {
            MemberTile(colour: lead.tint, role: .lead, surface: Theme.sunken)
            if let workers = hints.workers {
                ForEach(0..<workers, id: \.self) { index in
                    wire
                    MemberTile(colour: hints.workerAgent.tint, role: .worker, mark: "\(index + 1)")
                        .transition(arrival)
                }
            } else {
                ForEach(0..<3, id: \.self) { _ in
                    wire
                    Text("?")
                        .font(.mono(Typography.Size.micro, .semibold))
                        .foregroundStyle(hints.workerAgent.tint)
                        .frame(width: SwarmMetrics.tile, height: SwarmMetrics.tile)
                        .dashedSlot(hints.workerAgent.tint.opacity(0.6))
                        .transition(arrival)
                }
            }
            if let checker = hints.verifierAgent {
                wire
                MemberTile(colour: checker.tint, role: .checker)
                    .transition(arrival)
            }
            Spacer(minLength: Space.md)
            VStack(alignment: .trailing, spacing: 0) {
                Text(hints.sessions.map(String.init) ?? "Auto")
                    .font(Typography.title)
                    .contentTransition(.numericText())
                Text(hints.sessions == nil ? "team size" : "sessions at once")
                    .font(Typography.caption)
                    .foregroundStyle(.secondary)
            }
            .fixedSize()
        }
        .padding(.horizontal, Space.lg + Space.xxs)
        .frame(height: SwarmMetrics.launchStageHeight)
        .surface(Theme.sunken, cornerRadius: Radius.card, border: Theme.hairline)
        .padding(.horizontal, Space.xl)
        .motion(Motion.pop, value: hints)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(teamSummary(hints))
    }

    private var wire: some View {
        Rectangle()
            .fill(Theme.border)
            .frame(minWidth: Space.md, maxWidth: Space.xxxl + Space.xxs)
            .frame(height: 1)
    }

    private var arrival: AnyTransition {
        reduceMotion ? .opacity : .scale(scale: 0.5).combined(with: .opacity)
    }

    private func teamSummary(_ hints: Swarm.TeamHints) -> String {
        let workers = hints.workers.map { "\($0) workers" } ?? "as many workers as the coordinator decides"
        let checker = hints.verifierAgent.map { " and a verifier on \($0.title)" } ?? " and no verifier"
        return "The team: a coordinator, \(workers) on \(hints.workerAgent.title)\(checker)."
    }

    // MARK: - Fields

    private var fields: some View {
        VStack(alignment: .leading, spacing: Space.md + Space.xxs) {
            taskField

            FormRow {
                rowLabel("Workers")
                HStack(spacing: Space.xxs) {
                    ChoicePill(title: "Coordinator decides", selected: draft.workers == nil, thumb: track) {
                        draft.workers = nil
                    }
                    ForEach(Array(Swarm.TeamHints.workerChoices), id: \.self) { count in
                        ChoicePill(title: "\(count)", selected: draft.workers == count, thumb: track) {
                            draft.workers = count
                        }
                        .accessibilityLabel("\(count) workers")
                    }
                }
                .padding(Space.xxs)
                .surface(Theme.field, cornerRadius: Radius.control, border: .clear)
                .fixedSize()
                .motion(Motion.control, value: draft.workers)
            }

            FormRow {
                rowLabel("Run on")
                HStack(spacing: Space.md) {
                    AgentPickPill(agent: draft.agent, installed: installed, label: "Pick the agent the workers run on") {
                        draft.agent = $0
                        draft.refusal = nil
                    }
                    Text(draft.agent == lead ? "Same agent as this session" : draft.agent.vendor)
                        .font(Typography.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            FormRow {
                rowLabel("Verifier")
                VStack(alignment: .leading, spacing: Space.sm) {
                    HStack(spacing: Space.md) {
                        // The row's own label names the switch, so it draws none.
                        Toggle(isOn: $draft.verifies) { EmptyView() }
                            .toggleStyle(.appSwitch)
                            .fixedSize()
                            .accessibilityLabel("Add a verifier")
                        AgentPickPill(agent: draft.verifierAgent, installed: installed,
                                      label: "Pick the agent the verifier runs on") {
                            draft.verifierAgent = $0
                            draft.refusal = nil
                        }
                        .disabled(!draft.verifies)
                        .opacity(draft.verifies ? 1 : 0.38)
                    }
                    Text(draft.verifierNote)
                        .font(Typography.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .contentTransition(.opacity)
                }
                .motion(Motion.control, value: draft.verifies)
                .motion(Motion.reveal, value: draft.verifierNote)
            }
        }
        .padding(.horizontal, Space.xl)
        .padding(.top, Space.lg)
        .padding(.bottom, Space.xs)
    }

    // A text area rather than a plain editor, so a screenshot or file pasted or dropped
    // here joins the task the way it would in the composer.
    private var taskField: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .topLeading) {
                TextArea(text: $draft.task,
                         isFocused: $taskFocused,
                         isEnabled: true,
                         font: .systemFont(ofSize: Typography.Size.body),
                         onSubmit: {},
                         onOversizedPaste: { text in
                             if let attachment = Attachments.fromPastedText(text) { attach([attachment]) }
                         },
                         onRecallUp: nil, onRecallDown: nil,
                         highlightsKeyword: false,
                         onSuggestionKey: nil, onCommandKey: nil,
                         onDropFiles: { attach(Attachments.fromDrop($0)) },
                         onFileDragTargeted: { dropTargeted = $0 },
                         onPasteAttachments: { attach($0) },
                         submitsOnReturn: false,
                         accessibilityLabel: "Task",
                         animatesKeyword: false,
                         onHeightChange: { _ in })
                    .padding(Space.md)
                if draft.task.isEmpty {
                    Text("What should the team do? Paste or drop screenshots and files too.")
                        .font(Typography.body)
                        .foregroundStyle(.tertiary)
                        .padding(Space.md)
                        .allowsHitTesting(false)
                }
            }
            .frame(maxHeight: .infinity)
            if !draft.attachments.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: Space.sm) {
                        ForEach(draft.attachments) { attachment in
                            AttachmentChip(url: attachment.url) {
                                draft.attachments.removeAll { $0.id == attachment.id }
                            }
                            .transition(.fold)
                        }
                    }
                    .padding(.horizontal, Space.md)
                    .padding(.bottom, Space.md)
                }
                .transition(.fadeIn)
            }
        }
        .frame(height: SwarmMetrics.launchTaskHeight)
        .fieldSurface(cornerRadius: Radius.card)
        .overlay(RoundedRectangle(cornerRadius: Radius.card)
            .strokeBorder(Theme.accent, lineWidth: dropTargeted ? 2 : 0))
        .washes(on: washes, cornerRadius: Radius.card, outset: 0)
        .motion(Motion.reveal, value: draft.attachments.map(\.id))
        .motion(Motion.hover, value: dropTargeted)
        .dropDestination(for: URL.self) { urls, _ in
            attach(Attachments.fromDrop(urls))
            return true
        } isTargeted: { dropTargeted = $0 }
        .pasteAttachments(enabled: taskFocused) { attach($0) }
        .onChange(of: draft.task) { draft.refusal = nil }
    }

    private func attach(_ found: [Attachment]) {
        for item in found where !draft.attachments.contains(where: { $0.url == item.url }) {
            draft.attachments.append(item)
        }
        taskFocused = true
    }

    private func rowLabel(_ text: String) -> some View {
        Text(text)
            .font(Typography.detail)
            .foregroundStyle(.secondary)
            .frame(height: ControlHeight.md)
    }

    // MARK: - Facts

    private var facts: some View {
        let sessions = draft.hints.sessions
        return VStack(alignment: .leading, spacing: Space.xs + 1) {
            Divider().overlay(Theme.hairline)
                .padding(.bottom, Space.xs)
            fact("arrow.triangle.branch", baseBranch.map {
                Text("A worktree per worker, forked from ") + Text($0).font(Typography.data).foregroundStyle(.primary)
            } ?? Text("A worktree per worker, forked from this session's checkout"))
            fact("circle.hexagongrid",
                 Text(sessions.map { "Spends about as much as \($0) sessions running side by side." }
                      ?? "Every member spends like a session of its own. Best for broad work."))
        }
        .padding(.horizontal, Space.xl)
        .padding(.top, Space.sm)
        .padding(.bottom, Space.lg)
    }

    private func fact(_ icon: String, _ text: Text) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.sm + 1) {
            Image(systemName: icon)
                .font(Typography.caption)
                .foregroundStyle(.tertiary)
                .frame(width: Space.lg)
            text
                .font(Typography.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// A dropdown of the installed agents, led by a square in the agent's own colour.
private struct AgentPickPill: View {
    let agent: AgentKind
    let installed: [AgentKind]
    let label: String
    let pick: (AgentKind) -> Void

    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    var body: some View {
        HStack(spacing: Space.sm + 1) {
            RoundedRectangle(cornerRadius: Radius.tag - 1)
                .fill(agent.tint)
                .frame(width: Space.md, height: Space.md)
            Text(agent.title)
                .font(Typography.label)
                .lineLimit(1)
            MenuChevron()
        }
        .padding(.leading, Space.md + Space.xxs)
        .padding(.trailing, Space.md)
        .frame(height: ControlHeight.md)
        .surface(hovering && isEnabled ? Theme.field : Theme.card, cornerRadius: Radius.control)
        .contentShape(RoundedRectangle(cornerRadius: Radius.control))
        .hoverLift(hovering && isEnabled)
        .onPointerHover { hovering = $0 }
        .motion(Motion.hover, value: hovering)
        .appMenu {
            installed.map { choice in
                .item(choice.title, iconTint: choice.tint, checked: choice == agent,
                      badge: choice.isBeta ? "BETA" : nil, detail: choice.vendor) {
                    pick(choice)
                }
            }
        }
        .accessibilityLabel(label)
        .accessibilityValue(agent.title)
    }
}
