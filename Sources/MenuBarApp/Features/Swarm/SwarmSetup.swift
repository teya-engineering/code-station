import AppKit
import SwiftUI

// The swarm a person is setting up in a session's band: the brief and the team.
struct SwarmDraft: Equatable {
    // The team Auto stands for until the coordinator has picked one.
    static let autoWorkers = 3
    // The longest the band holds a started draft to say its team is being briefed.
    static let briefingHold: TimeInterval = 2

    var task = ""
    // Screenshots and files that go to the coordinator with the brief.
    var attachments: [Attachment] = []
    // Nil leaves the number of workers to the coordinator.
    var workers: Int?
    var agent: AgentKind
    var verifies = true
    var verifierAgent: AgentKind
    // Start was pressed while a turn was running, so the swarm starts when that turn ends.
    var queued = false
    // Why the last try to start was refused.
    var refusal: String?
    // When the swarm started. The band holds the draft a moment longer to say the team is
    // being briefed.
    var briefedAt: Date?

    // The verifier starts on another agent where one is installed, which is what makes
    // its check an independent one.
    init(lead: AgentKind, installed: [AgentKind]) {
        agent = lead
        verifierAgent = installed.first { $0 != lead && !$0.isBeta } ?? installed.first { $0 != lead } ?? lead
    }

    var hints: Swarm.TeamHints {
        Swarm.TeamHints(workers: workers, workerAgent: agent, verifierAgent: verifies ? verifierAgent : nil)
    }

    // The number the stepper shows. While the coordinator decides, it is the team a step
    // would start from.
    var shownWorkers: Int { workers ?? Self.autoWorkers }

    // Whether the band still holds this draft to say its team is being briefed.
    func isBriefing(now: Date = Date()) -> Bool {
        briefedAt.map { now.timeIntervalSince($0) < Self.briefingHold } ?? false
    }

    var workersNote: String {
        switch workers {
        case nil: "the coordinator decides how many"
        case 1?: "one worktree"
        case let count?: "\(count) worktrees, one each"
        }
    }

    // A verifier on the workers' own agent is no independent check.
    var verifierRepeatsWorkers: Bool { verifies && verifierAgent == agent }

    var verifierNote: String {
        if !verifies { return "off" }
        return verifierRepeatsWorkers ? "same agent as the workers" : "checks before each merge"
    }

    // One step on the stepper. A step while the coordinator has the count takes it back:
    // up keeps the team shown, down takes one off it.
    mutating func stepWorkers(_ by: Int) {
        let choices = Swarm.TeamHints.workerChoices
        let next = workers.map { $0 + by } ?? (by > 0 ? Self.autoWorkers : Self.autoWorkers + by)
        workers = min(max(next, choices.lowerBound), choices.upperBound)
    }

    // Auto hands the count to the coordinator, and turned off it leaves a middling team
    // to adjust from.
    mutating func toggleAuto() {
        workers = workers == nil ? Self.autoWorkers : nil
    }
}

// The band while a swarm is set up in it. It reads top to bottom in the order it is
// filled in: the brief across the top with Start on its own line, the team in one line
// under it, and a strip that says where the workers fork from and what the team costs.
// Start turns this same band into the running one.
struct SwarmSetupBand: View {
    let sessionID: UUID
    let draft: SwarmDraft
    // The room the band and what hangs from it may take: the whole conversation page.
    let room: CGSize
    // The middle of the Swarm seat over the band, which the floor floods out from.
    let seatX: CGFloat?
    // The band has been put away and is on its way out: its rows leave, last first, and
    // its floor drains back into the seat it flooded from.
    var leaving = false
    // A kept brief is still on its way down from the seat, so its words are not written
    // out yet.
    var holdsBrief = false

    @Environment(SwarmStore.self) private var swarms: SwarmStore?
    @Environment(ProjectStore.self) private var store
    @Environment(SessionRunner.self) private var runner
    @Environment(AppSettings.self) private var appSettings
    @Environment(DialogPresenter.self) private var dialogs
    @Environment(MenuPresenter.self) private var menus
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var briefFocused = false
    @State private var briefHeight: CGFloat = 0
    @State private var dropTargeted = false
    @State private var showsWhy = false
    @State private var refusals = 0
    @State private var opened = false
    // The band has finished opening, so what hangs from it may show under it.
    @State private var settled = false

    static let teamRow = SwarmMetrics.bandSetup - SwarmMetrics.bandSetupStrip
        - Space.lg - ControlHeight.xl - Space.md

    private static let briefFont: NSFont = {
        let base = NSFont.systemFont(ofSize: Typography.Size.title, weight: .semibold)
        return base.fontDescriptor.withDesign(.serif).flatMap { NSFont(descriptor: $0, size: Typography.Size.title) }
            ?? base
    }()
    private static let briefLine = ceil(briefFont.ascender - briefFont.descender + briefFont.leading)

    // Where the coordinator's head stands, in the band's own space, so the running band
    // can carry it from here to its seat.
    static var leadHead: CGRect {
        let height = BobbleheadArt.headHeight(for: SwarmMetrics.stageHead)
        return CGRect(x: Space.pane, y: SwarmMetrics.bandSetup - SwarmMetrics.bandSetupStrip
                        - teamRow + (teamRow - height) / 2,
                      width: SwarmMetrics.stageHead, height: height)
    }

    // Where the words of the brief start, in the band's own space, which is where a kept
    // brief leaves for the seat and lands when it comes back.
    static var briefStart: CGPoint {
        CGPoint(x: Space.pane + SwarmMetrics.bandGlyph + Space.md + Space.lg, y: Space.lg + ControlHeight.xl / 2)
    }

    private var session: ChatSession? { store.session(sessionID) }
    private var lead: AgentKind { session?.agent ?? draft.agent }
    private var installed: [AgentKind] { runner.catalog.availableAgents }
    private var nonGitProject: String? { swarms?.nonGitProjectName(for: sessionID) }
    private var briefing: Bool { draft.briefedAt != nil }
    private var startsLater: Bool { swarms?.startsLater(sessionID) == true }
    private var blocked: Bool { nonGitProject != nil || draft.task.isBlank }

    private var briefText: CGFloat {
        min(max(briefHeight, Self.briefLine), Self.briefLine * CGFloat(SwarmMetrics.setupBriefLines))
    }

    private var height: CGFloat { SwarmMetrics.bandSetup + briefText - Self.briefLine }

    var body: some View {
        VStack(spacing: 0) {
            briefRow
                .stepsIn(!leaving, leavesAfter: Motion.stagger * 2)
                // The explanation hangs from the brief's row over the team and the chat.
                .zIndex(1)
            teamRow
                .disabled(briefing)
                .stepsIn(!leaving, leavesAfter: Motion.stagger)
            strip
                .stepsIn(!leaving)
        }
        .disabled(leaving)
        .accessibilityHidden(leaving)
        .frame(height: opened ? height : 0, alignment: .top)
        .frame(maxWidth: .infinity)
        .background(SwarmBandFloor(seatX: seatX, flooded: opened))
        .overlay { SwarmBandEdges(drawn: opened) }
        // While it opens the band shows only as much as it has unfolded. Once open, what
        // hangs from it is drawn over the chat under it.
        .clipShape(Rectangle().size(width: max(room.width, 0),
                                    height: settled ? height + room.height : opened ? height : 0))
        .motion(Motion.arrive, value: height)
        .motion(Motion.reveal, value: draft.queued)
        .motion(Motion.reveal, value: briefing)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Start a swarm")
        .accessibilityIdentifier("swarm-setup")
        .background {
            // Escape puts the explanation away before it closes the band.
            if dialogs.current == nil, !menus.isOpen, !briefing, !leaving {
                Button("") { dismiss() }
                    .keyboardShortcut(.escape, modifiers: [])
                    .opacity(0)
                    .accessibilityHidden(true)
            }
        }
        .onAppear {
            briefFocused = true
            guard !opened else { return }
            // A band that is already briefing was open before this view was drawn.
            guard !reduceMotion, !briefing else {
                opened = true
                settled = true
                return
            }
            // The band unfolds a beat after the seat takes its open state.
            withAnimation(Motion.arrive.delay(Motion.drawDuration / 3)) {
                opened = true
            } completion: {
                settled = opened
            }
        }
        .onChange(of: leaving) { _, leaving in
            if leaving {
                // The band shows only what is left of it while it closes.
                settled = false
                showsWhy = false
                briefFocused = false
                withAnimation(Motion.drain) { opened = false }
            } else {
                // Opened again before it had gone, so it unfolds from where it got to.
                briefFocused = true
                withAnimation(Motion.arrive) {
                    opened = true
                } completion: {
                    settled = opened
                }
            }
        }
        .task(id: briefing) {
            guard briefing else { return }
            showsWhy = false
            if !reduceMotion { try? await Task.sleep(for: .seconds(Motion.doneHold)) }
            guard !Task.isCancelled else { return }
            swarms?.finishSetup(for: sessionID)
        }
    }

    private func edit(_ change: (inout SwarmDraft) -> Void) {
        swarms?.editDraft(sessionID, change)
    }

    private func dismiss() {
        if showsWhy {
            showsWhy = false
        } else {
            swarms?.closeSetup(for: sessionID)
        }
    }

    // A start with nothing to send is refused where the answer goes: the brief shakes
    // once and takes the caret.
    private func start() {
        guard !briefing, !draft.queued else { return }
        showsWhy = false
        guard !blocked else {
            withAnimation(reduceMotion ? nil : Motion.shake) { refusals += 1 }
            briefFocused = true
            return
        }
        swarms?.startDraft(sessionID)
    }

    // MARK: - Brief

    private var briefRow: some View {
        HStack(alignment: .top, spacing: Space.md) {
            RailGlyph(tool: .swarm, colour: RailTool.swarm.mark, playing: true)
                .frame(width: SwarmMetrics.bandGlyph, height: SwarmMetrics.bandGlyph)
                .surface(Theme.card, cornerRadius: Radius.control, border: Theme.swarmEdge)
                .padding(.top, (ControlHeight.xl - SwarmMetrics.bandGlyph) / 2)
            Tweened(progress: CGFloat(refusals)) { progress in
                briefField.offset(x: TurnMotion.shake(TurnMotion.stage(progress)))
            }
            HStack(spacing: Space.xxs) {
                WhyButton(label: "How a swarm works", isOpen: $showsWhy) { explanation }
                GlyphButton(icon: "xmark") { swarms?.closeSetup(for: sessionID) }
                    .appTooltip("Put the swarm away. The brief is kept.")
                    .accessibilityLabel("Put the swarm away")
                    .accessibilityIdentifier("swarm-setup-close")
            }
            .frame(height: ControlHeight.xl)
            .disabled(briefing)
            startButton
        }
        .padding(.leading, Space.pane)
        .padding(.trailing, Space.lg)
        .padding(.top, Space.lg)
        .padding(.bottom, Space.md)
    }

    // A text area, so a screenshot or file pasted or dropped on the brief joins it the
    // way it would in the composer. Return starts and Shift-Return adds a line.
    private var briefField: some View {
        HStack(alignment: .bottom, spacing: Space.sm) {
            ZStack(alignment: .topLeading) {
                TextArea(text: Binding(get: { draft.task }, set: { text in
                             guard text != draft.task else { return }
                             edit {
                                 $0.task = text
                                 $0.refusal = nil
                             }
                         }),
                         isFocused: $briefFocused,
                         isEnabled: true,
                         font: Self.briefFont,
                         onSubmit: start,
                         onOversizedPaste: { text in
                             if let attachment = Attachments.fromPastedText(text) { attach([attachment]) }
                         },
                         onRecallUp: nil, onRecallDown: nil,
                         highlightsKeyword: false,
                         onSuggestionKey: nil, onCommandKey: nil,
                         onDropFiles: { attach(Attachments.fromDrop($0)) },
                         onFileDragTargeted: { dropTargeted = $0 },
                         onPasteAttachments: { attach($0) },
                         readOnly: draft.queued || briefing,
                         accessibilityLabel: "What should the team do?",
                         animatesKeyword: false,
                         onHeightChange: { briefHeight = $0 })
                    .frame(height: briefText)
                if draft.task.isEmpty {
                    Text("What should the team do?")
                        .font(Typography.title)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .allowsHitTesting(false)
                }
            }
            // A brief that is kept wipes away toward its first word as it leaves for the
            // seat, and is written out again once it has come back down.
            .writesOut(!(leaving && !draft.task.isBlank) && !holdsBrief)
            .padding(.vertical, (ControlHeight.xl - Self.briefLine) / 2)
            attachments
                .frame(height: ControlHeight.xl)
        }
        .padding(.leading, Space.lg)
        .padding(.trailing, Space.sm)
        .surface(dropTargeted ? RailTool.swarm.tint.wash : Theme.field, cornerRadius: Radius.control,
                 border: dropTargeted || briefFocused ? RailTool.swarm.tint.edge : Theme.border)
        // The box goes once the brief is sent, and its words stay where the band's
        // title will be.
        .opacity(briefing ? 0.5 : 1)
        .motion(Motion.hover, value: dropTargeted)
        .motion(Motion.hover, value: briefFocused)
        .motion(Motion.reveal, value: draft.attachments.map(\.id))
        .dropDestination(for: URL.self) { urls, _ in
            attach(Attachments.fromDrop(urls))
            return true
        } isTargeted: { dropTargeted = $0 }
        .pasteAttachments(enabled: briefFocused) { attach($0) }
    }

    // The files that go with the brief sit inside its trailing end, with the paperclip
    // that adds more.
    private var attachments: some View {
        HStack(spacing: Space.sm) {
            if !draft.attachments.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: Space.sm) {
                        ForEach(draft.attachments) { attachment in
                            AttachmentChip(url: attachment.url) {
                                edit { $0.attachments.removeAll { $0.id == attachment.id } }
                            }
                            .transition(.fold)
                        }
                    }
                }
                .frame(maxWidth: SwarmMetrics.bandLatest)
                .fixedSize(horizontal: true, vertical: false)
                .transition(.fadeIn)
            }
            GlyphButton(icon: "paperclip", side: ControlHeight.sm, action: chooseFiles)
                .appTooltip("Attach files")
                .accessibilityLabel("Attach files")
        }
        .disabled(draft.queued || briefing)
    }

    // The file chooser belongs to the system, so it is the one native surface here.
    private func chooseFiles() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Attach"
        guard panel.runModal() == .OK else { return }
        attach(Attachments.fromDrop(panel.urls))
    }

    private func attach(_ found: [Attachment]) {
        edit { draft in
            for item in found where !draft.attachments.contains(where: { $0.url == item.url }) {
                draft.attachments.append(item)
            }
        }
        briefFocused = true
    }

    // Start stands on the line of the words it sends. While it cannot start it stays
    // clickable, so a click still says why.
    @ViewBuilder private var startButton: some View {
        Group {
            if briefing {
                ActionButton(title: "Briefing the team", tone: .green, height: ControlHeight.xl,
                             size: Typography.Size.body, icon: "ellipsis")
                    .accessibilityAddTraits(.updatesFrequently)
            } else if draft.queued {
                ActionButton(title: "Starts when this turn ends", tone: .outlined, height: ControlHeight.xl,
                             size: Typography.Size.body, icon: "clock")
            } else {
                ActionButton(title: startsLater ? "Start when this turn ends" : "Start swarm", tone: .green,
                             height: ControlHeight.xl, size: Typography.Size.body, shortcut: "↩",
                             keyboardShortcut: KeyboardShortcut(.return, modifiers: .command), action: start)
                    .opacity(blocked ? 0.4 : 1)
                    .accessibilityHint(blocked ? status.text : "")
                    .accessibilityIdentifier("swarm-start")
            }
        }
        .motion(Motion.control, value: blocked)
    }

    private var explanation: some View {
        let steps = ["The coordinator splits the task", "It briefs the team on one shared board",
                     "It merges what they finish"]
        return VStack(alignment: .leading, spacing: Space.sm) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                HStack(spacing: Space.md) {
                    Text("\(index + 1)")
                        .font(.mono(Typography.Size.micro, .semibold))
                        .foregroundStyle(RailTool.swarm.mark)
                        .frame(width: ControlHeight.xs, height: ControlHeight.xs)
                        .background(RailTool.swarm.tint.wash, in: RoundedRectangle(cornerRadius: Radius.inset))
                    Text(step).font(Typography.detail)
                }
            }
            Divider().overlay(Theme.hairline)
            Text("This session becomes the coordinator and you keep talking to it here. The team you ask for is "
                 + "a wish: the coordinator may add or drop members once it has read the code.")
                .font(Typography.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, Space.xs)
    }

    // MARK: - Team

    // The team in one line. As the pane narrows the ghost heads give way first, then the
    // notes beside the names, and last the row scrolls.
    private var teamRow: some View {
        ViewThatFits(in: .horizontal) {
            team(heads: true, notes: true)
            team(heads: false, notes: true)
            team(heads: false, notes: false)
            ScrollView(.horizontal, showsIndicators: false) { team(heads: false, notes: false) }
        }
        .frame(height: Self.teamRow)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Team")
    }

    private func team(heads: Bool, notes: Bool) -> some View {
        HStack(spacing: Space.lg) {
            coordinator
            rule
            workers(heads: heads, notes: notes)
            Spacer(minLength: 0)
            rule
            verifier(heads: heads, notes: notes)
        }
        .padding(.leading, Space.pane)
        .padding(.trailing, Space.lg)
        .frame(height: Self.teamRow)
    }

    private var rule: some View {
        Rectangle()
            .fill(Theme.border)
            .frame(width: 1, height: ControlHeight.xl)
            .accessibilityHidden(true)
    }

    // The coordinator keeps the agent this session runs on, so there is nothing to pick.
    private var coordinator: some View {
        HStack(spacing: Space.md) {
            BobbleHead(image: leadImage, colour: lead.tint, role: .lead, width: SwarmMetrics.stageHead)
            VStack(alignment: .leading, spacing: Space.xs) {
                Text("Coordinator").font(Typography.label)
                HStack(spacing: Space.sm) {
                    AgentSquare(colour: lead.tint)
                    Text(lead.title)
                        .font(Typography.caption)
                        .foregroundStyle(Theme.secondaryTextOnWash)
                }
            }
            .lineLimit(1)
            .fixedSize()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Coordinator, this session, on \(lead.title)")
    }

    private var leadImage: NSImage {
        AgentAvatarSelection.avatar(named: session?.agentAvatarName, from: appSettings.agentAvatars)
            .displayImage(for: sessionID)
    }

    private func workers(heads: Bool, notes: Bool) -> some View {
        HStack(spacing: Space.lg) {
            VStack(alignment: .leading, spacing: Space.xs) {
                heading("Workers", note: notes ? draft.workersNote : nil)
                HStack(spacing: Space.sm) {
                    ChoicePill(title: "Auto", selected: draft.workers == nil, icon: "sparkle") {
                        edit { $0.toggleAuto() }
                    }
                    .accessibilityLabel("Let the coordinator pick how many workers")
                    CountStepper(value: draft.shownWorkers, range: Swarm.TeamHints.workerChoices,
                                 label: "Number of workers", quiet: draft.workers == nil) { by in
                        edit { $0.stepWorkers(by) }
                    }
                    AgentPickPill(agent: draft.agent, installed: installed,
                                  label: "Pick the agent the workers run on") { agent in
                        edit {
                            $0.agent = agent
                            $0.refusal = nil
                        }
                    }
                }
            }
            .fixedSize()
            if heads {
                // Room is kept for the largest team, so a new head never moves the rest
                // of the row.
                HStack(spacing: SwarmMetrics.setupHeadStep - SwarmMetrics.stageHead) {
                    ForEach(1...draft.shownWorkers, id: \.self) { number in
                        GhostHead(colour: draft.agent.tint, role: .worker, mark: draft.workers == nil ? "?" : nil)
                            .opacity(draft.workers == nil ? 1 - Double(number - 1) * 0.3 : 1)
                            .transition(reduceMotion ? .opacity
                                        : .asymmetric(insertion: .scale(scale: 0.5).combined(with: .opacity),
                                                      removal: .opacity.animation(Motion.leave)))
                    }
                }
                .frame(width: SwarmMetrics.setupHeadStep * CGFloat(Swarm.TeamHints.workerChoices.upperBound),
                       alignment: .leading)
                .motion(Motion.pop, value: draft.shownWorkers)
                .motion(Motion.control, value: draft.workers == nil)
                .motion(Motion.control, value: draft.agent)
                .accessibilityHidden(true)
            }
        }
    }

    private func verifier(heads: Bool, notes: Bool) -> some View {
        HStack(spacing: Space.md) {
            if heads {
                // The seat leaves with the switch, and its place is kept so the switch
                // does not move under the pointer.
                GhostHead(colour: draft.verifierAgent.tint, role: .checker)
                    .opacity(draft.verifies ? 1 : 0)
                    .motion(draft.verifies ? Motion.pop : Motion.leave, value: draft.verifies)
                    .motion(Motion.control, value: draft.verifierAgent)
            }
            VStack(alignment: .leading, spacing: Space.xs) {
                heading("Verifier", note: notes ? draft.verifierNote : nil,
                        warns: draft.verifierRepeatsWorkers)
                HStack(spacing: Space.md) {
                    // The word over the switch names it, so it draws no label.
                    Toggle(isOn: Binding(get: { draft.verifies }, set: { on in edit { $0.verifies = on } })) {
                        EmptyView()
                    }
                    .toggleStyle(.appSwitch)
                    .fixedSize()
                    .accessibilityLabel("Add a verifier")
                    AgentPickPill(agent: draft.verifierAgent, installed: installed,
                                  label: "Pick the agent the verifier runs on") { agent in
                        edit {
                            $0.verifierAgent = agent
                            $0.refusal = nil
                        }
                    }
                    .disabled(!draft.verifies)
                    .opacity(draft.verifies ? 1 : 0.38)
                    .motion(Motion.control, value: draft.verifies)
                }
            }
            .fixedSize()
        }
    }

    private func heading(_ name: String, note: String?, warns: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
            Text(name).font(Typography.label)
            if let note {
                Text(note)
                    .font(Typography.caption)
                    .foregroundStyle(warns ? AnyShapeStyle(Theme.attentionText) : AnyShapeStyle(Theme.secondaryTextOnWash))
                    .contentTransition(.opacity)
                    .motion(Motion.reveal, value: note)
            }
        }
        .lineLimit(1)
    }

    // MARK: - Strip

    private struct Status: Equatable {
        var text: String
        var warns = false
    }

    // The one line that says what is missing, or what the team will cost.
    private var status: Status {
        if let nonGitProject {
            return Status(text: "Run git init in \(nonGitProject), then start again.", warns: true)
        }
        if briefing { return Status(text: "") }
        if draft.queued { return Status(text: "The brief and the team are kept until then.") }
        if let refusal = draft.refusal { return Status(text: refusal, warns: true) }
        if draft.task.isBlank { return Status(text: "Say what the team should do.", warns: true) }
        if let sessions = draft.hints.sessions {
            return Status(text: "\(sessions) sessions at once. Spends about as much as \(sessions) sessions together.")
        }
        return Status(text: "One session per member. Spends as much as all of them together.")
    }

    // Where the record will be: where each worker's worktree forks from on the left, and
    // the status line on the right. A project that is not a Git repository takes the
    // whole strip, since nothing can start until it is put right.
    private var strip: some View {
        let status = status
        let baseBranch = swarms?.baseBranch(of: sessionID)
        return HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
            if let nonGitProject {
                (Text("\(nonGitProject) is not a Git repository. ").fontWeight(.semibold)
                    + Text(status.text + " Every worker needs its own worktree of each project in this session."))
                    .font(Typography.caption)
                    .foregroundStyle(Theme.warningText)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
            } else {
                Image(systemName: "arrow.triangle.branch")
                    .font(Typography.caption)
                    .foregroundStyle(.tertiary)
                Text(baseBranch == nil ? "Each worker forks this session's checkout" : "Each worker forks")
                    .font(Typography.caption)
                    .foregroundStyle(Theme.secondaryTextOnWash)
                    .fixedSize()
                if let baseBranch {
                    Text(baseBranch)
                        .font(Typography.data)
                        .truncationMode(.middle)
                }
                Spacer(minLength: Space.md)
                Text(status.text)
                    .font(Typography.caption)
                    .foregroundStyle(status.warns ? AnyShapeStyle(Theme.attentionText) : AnyShapeStyle(Theme.secondaryTextOnWash))
                    .contentTransition(.opacity)
                    .layoutPriority(1)
                if draft.queued {
                    InlineLink(title: "Don't start", size: Typography.Size.caption) {
                        edit { $0.queued = false }
                    }
                    .transition(.fadeIn)
                    .accessibilityIdentifier("swarm-unqueue")
                }
            }
        }
        .lineLimit(1)
        .padding(.leading, Space.pane)
        .padding(.trailing, Space.xl)
        .frame(height: SwarmMetrics.bandSetupStrip)
        .frame(maxWidth: .infinity)
        .background(nonGitProject == nil ? Theme.swarmStrip : Theme.warningBackground)
        .overlay(alignment: .top) { Hairline(Theme.swarmEdge) }
        .overlay(alignment: .bottom) { Hairline(Theme.swarmEdge) }
        .motion(Motion.reveal, value: status)
        .accessibilityElement(children: .combine)
    }
}

// The floor both bands lie on: the swarm's colour mixed into the card, even from edge to
// edge. A band that has just opened floods it out from under the Swarm seat, and one
// that is put away drains it back there.
struct SwarmBandFloor: View {
    // Where along the top edge the flood starts.
    let seatX: CGFloat?
    let flooded: Bool

    var body: some View {
        GeometryReader { geometry in
            let centre = seatX ?? 0
            // Far enough to pass the corner furthest from the seat.
            let reach = hypot(max(centre, geometry.size.width - centre), geometry.size.height) + Space.xs
            ZStack {
                Theme.card
                // It drains back to the same place far quicker than it flooded out.
                Theme.swarmFloor
                    .clipShape(Flood(centre: centre, radius: flooded ? reach : 0))
                    .motion(flooded ? Motion.wash : Motion.drain, value: flooded)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private struct Flood: Shape {
        let centre: CGFloat
        var radius: CGFloat

        var animatableData: CGFloat {
            get { radius }
            set { radius = newValue }
        }

        func path(in rect: CGRect) -> Path {
            Path(ellipseIn: CGRect(x: centre - radius, y: -radius, width: radius * 2, height: radius * 2))
        }
    }
}

// What marks a band as the swarm's own over everything on it: a rule along its top and a
// rail of the swarm's full colour down its leading edge, the way a post wears its author.
struct SwarmBandEdges: View {
    // False until the rail has drawn down, for a band that has just opened, and again
    // for one that is put away, whose rail pulls back up.
    var drawn = true

    var body: some View {
        ZStack(alignment: .topLeading) {
            Hairline(Theme.swarmEdge)
            GeometryReader { geometry in
                Rectangle()
                    .fill(Theme.swarmRail)
                    .frame(width: SwarmMetrics.bandRail, height: drawn ? geometry.size.height : 0)
                    .motion(drawn ? Motion.draw : Motion.leave, value: drawn)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// The square in an agent's own colour that leads its name.
private struct AgentSquare: View {
    let colour: Color

    var body: some View {
        RoundedRectangle(cornerRadius: Radius.tag - 1)
            .fill(colour)
            .frame(width: Space.md, height: Space.md)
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
            AgentSquare(colour: agent.tint)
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
        .motion(Motion.control, value: agent)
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
