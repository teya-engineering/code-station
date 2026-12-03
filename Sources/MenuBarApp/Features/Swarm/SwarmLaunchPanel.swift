import AppKit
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

    // The verifier in two words. One on the workers' own agent is no independent check.
    var verifierCaption: String {
        if !verifies { return "off" }
        return verifierAgent == agent ? "same as workers" : "fresh eyes"
    }

    var verifierRepeatsWorkers: Bool { verifies && verifierAgent == agent }

    // The worker tiles are the count: the slot picked is the last worker. The first slot
    // gives the smallest team, since a team of one is not offered.
    mutating func pickSlot(_ slot: Int) {
        let choices = Swarm.TeamHints.workerChoices
        workers = min(max(slot, choices.lowerBound), choices.upperBound)
    }

    // One step along the slots with an arrow key. A step down from the smallest team
    // hands the count back to the coordinator, and a step up takes it from there.
    mutating func stepWorkers(_ by: Int) {
        let choices = Swarm.TeamHints.workerChoices
        switch workers {
        case nil: if by > 0 { workers = choices.lowerBound }
        case let count? where count + by < choices.lowerBound: workers = nil
        case let count?: workers = min(count + by, choices.upperBound)
        }
    }

    // Auto hands the count to the coordinator, and turned off it leaves a middling team
    // to adjust from.
    mutating func toggleAuto() {
        workers = workers == nil ? 3 : nil
    }
}

// The panel a swarm is started from, hung under the Swarm seat. It reads as one thing:
// say the task, shape the team, start. The task comes first, and a wire runs from it into
// the coordinator at the head of the team card, where each choice sits on the tile it
// changes, so the cost is seen before it is paid.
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
    // Starts the swarm and says whether it started. A refusal is left in the draft.
    let start: () -> Bool
    let close: () -> Void

    private enum Phase {
        case idle, briefing, started
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(DialogPresenter.self) private var dialogs
    @Environment(MenuPresenter.self) private var menus
    @State private var taskFocused = false
    @State private var dropTargeted = false
    @State private var showsWhy = false
    @State private var washes = 0
    @State private var replays = 0
    @State private var phase = Phase.idle
    @State private var run = SwarmLaunchRun()

    private var blocked: String? {
        if let nonGitProject { return "Run git init in \(nonGitProject), then start again." }
        if draft.task.isBlank { return "Say what the team should do." }
        return draft.refusal
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            head
                .arrivesInTurn(0)
                // The explanation hangs from the head over the task field.
                .zIndex(1)
            VStack(alignment: .leading, spacing: Space.lg) {
                if let nonGitProject {
                    (Text("\(nonGitProject) is not a Git repository. ").fontWeight(.semibold)
                        + Text("Every worker needs its own worktree of each project in this session."))
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .warningCard()
                }
                taskField
                    .arrivesInTurn(1)
                SwarmLaunchTeam(draft: $draft, lead: lead, installed: installed, baseBranch: baseBranch,
                                hasTask: !draft.task.isBlank, run: run)
                    .arrivesInTurn(2)
            }
            .padding(.horizontal, Space.pane)
            .padding(.bottom, Space.xl)
            // Once the swarm has started the choices are made, so the run plays over a still form.
            .allowsHitTesting(phase == .idle)
            footer
                .arrivesInTurn(3)
                .motion(Motion.reveal, value: replays)
                .motion(Motion.reveal, value: blocked)
                .motion(Motion.reveal, value: phase)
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
        .task(id: phase == .idle) {
            guard phase != .idle else { return }
            await playBriefing()
            phase = .started
            if !reduceMotion { await pause(Motion.doneHold) }
            guard !Task.isCancelled else { return }
            close()
        }
    }

    // MARK: - Starting

    // The swarm is started first and the run plays over it, so the run never holds the
    // team up.
    private func begin() {
        guard phase == .idle else { return }
        showsWhy = false
        guard start() else { return }
        phase = .briefing
    }

    // The task drops down its wire, the coordinator takes it, the briefs fan out, each
    // worker starts as its brief lands, and the verifier hears from them last.
    private func playBriefing() async {
        guard !reduceMotion else { return }
        let team = draft.workers ?? SwarmMetrics.launchSlots
        washes += 1
        run.drops += 1
        await pause(Motion.wireRunDuration)
        run.leadRings += 1
        await pause(Motion.hoverDuration)
        run.briefs += 1
        await pause(Motion.wireRunDuration)
        for reached in 1...team {
            run.briefed = reached
            await pause(Motion.wireStep)
        }
        if draft.verifies {
            run.reports += 1
            await pause(Motion.wireRunDuration + Double(team) * Motion.wireStep)
            run.checkerRings += 1
        }
        await pause(Motion.hoverDuration)
    }

    private func pause(_ seconds: TimeInterval) async {
        try? await Task.sleep(for: .seconds(seconds))
    }

    // Escape puts the explanation away before it closes the panel.
    private func dismiss() {
        if showsWhy {
            showsWhy = false
        } else {
            close()
        }
    }

    // The footer says why the swarm cannot start yet. A click on the dead button plays
    // the sentence again, flashes the field and puts the caret where the answer goes.
    private var footer: some View {
        let title = switch phase {
        case .idle: queued ? "Start when this turn ends" : "Start swarm"
        case .briefing: "Briefing the team"
        case .started: "Swarm started"
        }
        return SheetFooter(
            primary: SheetAction(title: title,
                                 icon: phase == .started ? "checkmark" : nil,
                                 enabled: blocked == nil,
                                 shortcut: KeyboardShortcut(.return, modifiers: .command),
                                 hint: phase == .idle ? "⌘↩" : nil,
                                 blockedReason: blocked,
                                 onBlockedClick: {
                                     replays += 1
                                     taskFocused = true
                                 },
                                 action: begin),
            dismissTone: .outlined,
            primaryLast: true,
            dismiss: dismiss) {
                if let blocked {
                    Text(blocked)
                        .font(Typography.caption)
                        .foregroundStyle(Theme.attentionText)
                        .fixedSize(horizontal: false, vertical: true)
                        .id(replays)
                        .transition(.fadeIn)
                }
            }
    }

    // MARK: - Head

    private var head: some View {
        HStack(spacing: Space.lg) {
            RailGlyph(tool: .swarm, colour: RailTool.swarm.mark, playing: true)
                .frame(width: ControlHeight.lg, height: ControlHeight.lg)
                .surface(RailTool.swarm.tint.wash, cornerRadius: Radius.control, border: RailTool.swarm.tint.edge)
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text("Start a swarm")
                    .font(Typography.title)
                    .accessibilityAddTraits(.isHeader)
                Text("This session leads. A team does the work.")
                    .font(Typography.detail)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: Space.md)
            WhyButton(label: "How a swarm works", isOpen: $showsWhy) { explanation }
        }
        .padding(.horizontal, Space.pane)
        .padding(.top, Space.xl)
        .padding(.bottom, Space.lg)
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
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text("A swarm spends as much as all its sessions together.")
                Text("Best for broad work.")
            }
            .font(Typography.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.top, Space.xs)
    }

    // MARK: - Task

    // A text area rather than a plain editor, so a screenshot or file pasted or dropped
    // here joins the task the way it would in the composer. The tray under the words
    // holds what was attached, or says that files are welcome.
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
                    Text("What should the team do?")
                        .font(Typography.body)
                        .foregroundStyle(.tertiary)
                        .padding(Space.md)
                        .allowsHitTesting(false)
                }
            }
            .frame(maxHeight: .infinity)
            tray
        }
        .frame(height: SwarmMetrics.launchTaskHeight)
        .fieldSurface(cornerRadius: Radius.card)
        .overlay(RoundedRectangle(cornerRadius: Radius.card)
            .strokeBorder(Theme.accent, lineWidth: dropTargeted ? 2 : 0))
        .washes(on: washes, cornerRadius: Radius.card, outset: 0)
        .washes(on: replays, colour: Theme.attention, strength: 0.3, cornerRadius: Radius.card, outset: 0)
        .motion(Motion.reveal, value: draft.attachments.map(\.id))
        .motion(Motion.hover, value: dropTargeted)
        .dropDestination(for: URL.self) { urls, _ in
            attach(Attachments.fromDrop(urls))
            return true
        } isTargeted: { dropTargeted = $0 }
        .pasteAttachments(enabled: taskFocused) { attach($0) }
        .onChange(of: draft.task) { draft.refusal = nil }
    }

    private var tray: some View {
        HStack(spacing: Space.sm) {
            if draft.attachments.isEmpty {
                Text("Paste or drop files here")
                    .font(Typography.caption)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .transition(.fadeIn)
                Spacer(minLength: 0)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: Space.sm) {
                        ForEach(draft.attachments) { attachment in
                            AttachmentChip(url: attachment.url) {
                                draft.attachments.removeAll { $0.id == attachment.id }
                            }
                            .transition(.fold)
                        }
                    }
                }
                .transition(.fadeIn)
            }
            GlyphButton(icon: "paperclip", side: ControlHeight.sm, action: chooseFiles)
                .appTooltip("Attach files")
                .accessibilityLabel("Attach files")
        }
        .padding(.leading, Space.md)
        .padding(.trailing, Space.sm)
        .padding(.bottom, Space.sm)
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
        for item in found where !draft.attachments.contains(where: { $0.url == item.url }) {
            draft.attachments.append(item)
        }
        taskFocused = true
    }
}
