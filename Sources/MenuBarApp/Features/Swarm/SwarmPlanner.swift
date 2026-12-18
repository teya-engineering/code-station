import SwiftUI
import StationCore

struct SwarmPlanner: View {
    let session: ChatSession
    @Binding var draft: SwarmDraft
    let map: Bool
    let namespace: Namespace.ID
    let separate: Bool
    let creating: Bool
    let start: () -> Void

    @Environment(SwarmStore.self) private var swarms: SwarmStore?
    @Environment(SessionRunner.self) private var runner
    @Environment(AppSettings.self) private var settings
    @Environment(DialogPresenter.self) private var dialogs
    @State private var focused = false
    @State private var refusals = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private typealias Metrics = SwarmCanvasMetrics

    private var installed: [AgentKind] { runner.catalog.availableAgents }
    private var blocked: String? { swarms?.nonGitProjectName(for: session.id) }
    private var locked: Bool { draft.queued || creating || draft.briefedAt != nil }

    private var preview: [SwarmCanvasSeat] {
        let avatars = settings.agentAvatars
        let bots = avatars.map { $0.url.lastPathComponent }
        func seat(_ role: Swarm.Role, _ name: String, _ index: Int, _ agent: AgentKind) -> SwarmCanvasSeat {
            let position = role == .verifier ? draft.shownWorkers : index
            let bot = role == .coordinator ? session.agentAvatarName :
                SwarmBots.deal(to: position, coordinator: session.agentAvatarName, bots: bots)
            let image = AgentAvatarSelection.avatar(named: bot, from: avatars).displayImage(for: session.id)
            return SwarmCanvasSeat(id: name, name: name, role: role, agent: agent, image: image, index: index,
                                   status: agent.title)
        }
        var seats = [seat(.coordinator, "Coordinator", 0, session.agent)]
        for i in 0..<draft.shownWorkers { seats.append(seat(.worker, "Worker \(i + 1)", i, draft.agent)) }
        if draft.verifies { seats.append(seat(.verifier, "Verifier", 0, draft.verifierAgent)) }
        return seats
    }

    var body: some View {
        let seats = preview
        GeometryReader { geo in
            let wide = geo.size.width > Metrics.stacked
            if map && wide {
                HStack(spacing: 0) {
                    teamMap(seats)
                    Hairline(axis: .vertical)
                    VStack(spacing: 0) {
                        ScrollView {
                            plan(seats, width: Metrics.side, pinned: true)
                        }
                        Hairline()
                        startBar.padding(Space.pane)
                    }
                    .frame(width: min(Metrics.side, max(Metrics.inspector, geo.size.width / 3)))
                    .background(Theme.card)
                }
                .transition(.headerPage(reduceMotion: reduceMotion))
            } else {
                ScrollView {
                    if map {
                        teamMap(seats)
                            .frame(height: max(Metrics.mapMin, CGFloat(seats.count / 2) * Metrics.mapRow + Theme.headerHeight + Space.pane * 2))
                        Hairline()
                    }
                    plan(seats, width: geo.size.width)
                        .frame(maxWidth: Metrics.planner)
                        .frame(maxWidth: .infinity)
                }
                .transition(.headerPage(reduceMotion: reduceMotion))
            }
        }
        .onAppear { focused = true }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("New swarm")
        .accessibilityIdentifier("swarm-planner")
    }

    private func teamMap(_ seats: [SwarmCanvasSeat]) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text("Team preview").font(Typography.display)
            Text(draft.workers == nil ? "The coordinator will choose the team size." :
                    "\(seats.count) members in separate sessions")
                .font(Typography.detail).foregroundStyle(.secondary)
                .contentTransition(.numericText())
            SwarmTeamMap(seats: seats, namespace: namespace)
        }
        .padding(Space.pane)
        .motion(Motion.control, value: seats.count)
    }

    private func plan(_ seats: [SwarmCanvasSeat], width: CGFloat, pinned: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: Space.xxxl) {
            VStack(alignment: .leading, spacing: Space.md) {
                Text("New swarm").font(Typography.display).accessibilityAddTraits(.isHeader)
                SwarmLocation(session: session)
                if separate {
                    Text("The coordinator will start in a new session with its own worktree.")
                        .font(Typography.detail).foregroundStyle(.secondary)
                }
            }
            VStack(spacing: Space.md) {
                HStack {
                    Text("What should the team do?").font(Typography.body.weight(.semibold))
                    Spacer(minLength: Space.sm)
                    InlineLink(title: "Use example") {
                        draft.task = "Retry failed webhooks with exponential backoff and jitter. Cap each delivery at five attempts. Cover timeouts and 429 responses with tests."
                        draft.refusal = nil
                        focused = true
                    }
                }
                SwarmBriefField(draft: draft, focused: $focused, font: .systemFont(ofSize: Typography.Size.body),
                                height: map ? Theme.headerHeight : Theme.subHeaderHeight,
                                start: submit, edit: { change in change(&draft) }, expanded: true)
                    .modifier(BriefRefusal(refusals: refusals))
            }
            .disabled(locked)
            if map {
                configuration(seats)
                    .disabled(locked)
            } else {
                patterns(width: width)
                    .disabled(locked)
                blueprint(seats, narrow: width < Metrics.compact)
            }
            if !pinned { startBar }
        }
        .padding(Space.pane)
        .motion(Motion.reveal, value: draft.queued)
        .motion(Motion.control, value: draft.pattern)
        .motion(Motion.control, value: draft.shownWorkers)
        .motion(Motion.control, value: draft.verifies)
    }

    private func patterns(width: CGFloat) -> some View {
        let layout = width > Metrics.stacked ? AnyLayout(HStackLayout(spacing: Space.md))
            : AnyLayout(VStackLayout(spacing: Space.md))
        return VStack(alignment: .leading, spacing: Space.md) {
            Text("How should the team work?").font(Typography.body.weight(.semibold))
            layout {
                ForEach(SwarmDraft.Pattern.allCases, id: \.self) { pattern in
                    let detail = switch pattern {
                    case .automatic: "Let the coordinator divide the work."
                    case .parallel: "Three workers and a verifier."
                    case .review: "One worker and a verifier."
                    }
                    let icon = switch pattern {
                    case .automatic: "sparkles"
                    case .parallel: "chart.bar.xaxis"
                    case .review: "checkmark.shield"
                    }
                    ChoicePill(title: pattern.rawValue, selected: draft.pattern == pattern,
                               detail: detail, fills: true, icon: icon, height: Theme.headerHeight) {
                        draft.choose(pattern, installed: installed)
                    }
                    .accessibilityLabel("\(pattern.rawValue). \(detail)")
                }
            }
        }
    }

    private func blueprint(_ seats: [SwarmCanvasSeat], narrow: Bool) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text("Run plan").font(Typography.title)
                Spacer(minLength: Space.sm)
                ActionButton(title: "Configure team", tone: .outlined, icon: "person.2") {
                    dialogs.show(Dialog(title: "Configure team",
                                        content: AnyView(configuration(seats)),
                                        actions: [.init(label: "Done", kind: .primary)],
                                        width: Metrics.side))
                }
                .disabled(locked)
            }
            .padding(Space.lg)
            ForEach(seats) { seat in
                Hairline()
                let worker = seat.role == .worker
                let first = seat.index == 0
                let label = worker ? draft.workers.map { counted($0, "worker") } ?? "Auto workers" : seat.name
                HStack(spacing: Space.md) {
                    HStack(spacing: Space.md) {
                        if first {
                            SwarmSeatPortrait(seat: seat, size: SwarmMetrics.seatHead, namespace: namespace)
                            VStack(alignment: .leading, spacing: Space.xxs) {
                                Text(label).font(Typography.label).contentTransition(.numericText())
                                seat.detail
                            }
                        }
                    }
                    .frame(width: narrow ? Metrics.mapSlot : Metrics.planKey, alignment: .leading)
                    GeometryReader { geo in
                        let width = geo.size.width
                        ZStack(alignment: .leading) {
                            Hairline()
                            switch seat.role {
                            case .coordinator:
                                WorkRibbon(title: "Brief", icon: "arrow.triangle.branch", tint: seat.tint)
                                    .frame(width: width * Metrics.planWork)
                                WorkRibbon(title: "Merge", icon: "arrow.triangle.merge", tint: seat.tint)
                                    .frame(width: width * (1 - Metrics.planMerge))
                                    .offset(x: width * Metrics.planMerge)
                            case .worker:
                                let end = draft.verifies ? Metrics.planCheck : Metrics.planMerge
                                WorkRibbon(title: draft.workers == nil ? "Worktree" : "Worktree \(seat.index + 1)",
                                           icon: "chevron.left.forwardslash.chevron.right", tint: seat.tint)
                                    .frame(width: width * (end - Metrics.planWork))
                                    .offset(x: width * Metrics.planWork)
                                    .opacity(draft.workers == nil && !first ? Metrics.muted : 1)
                            case .verifier:
                                WorkRibbon(title: "Verify", icon: "checkmark.shield", tint: seat.tint)
                                    .frame(width: width * (Metrics.planMerge - Metrics.planCheck))
                                    .offset(x: width * Metrics.planCheck)
                            }
                        }
                        .frame(height: ControlHeight.md)
                    }
                    .frame(height: ControlHeight.md)
                }
                .frame(height: Theme.subHeaderHeight)
                .padding(.horizontal, Space.lg)
                .transition(.fold)
                .accessibilityElement(children: .combine)
            }
        }
        .cardSurface()
        .motion(Motion.draw, value: draft.verifies)
    }

    private func configuration(_ seats: [SwarmCanvasSeat]) -> some View {
        SwarmConfiguration(draft: $draft, lead: session.agent, installed: installed,
                           seats: seats)
    }

    private var startBar: some View {
        let later = !separate && swarms?.startsLater(session.id) == true
        let text = draft.hints.sessions.map { "Plan for \($0) sessions. The coordinator can adjust the team." }
            ?? "Each member runs in a separate session."
        return VStack(alignment: .leading, spacing: Space.md) {
            if let problem = blocked.map({ "\($0) is not a Git repository. Run git init there before starting." }) ?? draft.refusal {
                Text(problem).font(Typography.detail).foregroundStyle(Theme.warningText)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.fadeIn)
            }
            let layout = map ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.lg))
                : AnyLayout(HStackLayout(spacing: Space.lg))
            layout {
                Label(text + " Usage adds up across sessions.", systemImage: "info.circle")
                    .font(Typography.detail).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentTransition(.opacity)
                if draft.queued {
                    InlineLink(title: "Don't start") { draft.queued = false }
                        .accessibilityIdentifier("swarm-unqueue")
                }
                ActionButton(title: creating ? "Preparing worktree" : draft.queued ? "Starts after this turn" :
                                later ? "Start when this turn ends" : "Start swarm",
                             tone: .green, height: ControlHeight.xl, icon: "point.3.connected.trianglepath.dotted",
                             fills: map, keyboardShortcut: KeyboardShortcut(.return, modifiers: .command),
                             action: submit)
                    .disabled(locked || draft.task.isBlank || blocked != nil)
                    .accessibilityHint(draft.task.isBlank ? "Say what the team should do." : "")
                    .accessibilityIdentifier("swarm-start")
            }
        }
    }

    private func submit() {
        guard !locked, dialogs.current == nil else { return }
        guard !draft.task.isBlank, blocked == nil else {
            if draft.task.isBlank { draft.refusal = "Say what the team should do." }
            if !reduceMotion { withAnimation(Motion.shake) { refusals += 1 } }
            focused = true
            return
        }
        start()
    }
}

private struct BriefRefusal: ViewModifier {
    let refusals: Int
    func body(content: Content) -> some View {
        Tweened(progress: CGFloat(refusals)) { value in content.offset(x: TurnMotion.shake(TurnMotion.stage(value))) }
    }
}

private struct SwarmConfiguration: View {
    @Binding var draft: SwarmDraft
    let lead: AgentKind
    let installed: [AgentKind]
    let seats: [SwarmCanvasSeat]

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xl) {
            Hairline()
            HStack(spacing: Space.md) {
                role(.coordinator, "Splits the task and merges branches.")
                Label(lead.title, systemImage: "lock").font(Typography.detail).foregroundStyle(.secondary)
            }
            Hairline()
            HStack(spacing: Space.md) {
                role(.worker, draft.workers == nil ? "The coordinator picks how many." : "Each gets a separate worktree.")
                AgentPickPill(agent: draft.agent, installed: installed, label: "Worker agent") {
                    draft.agent = $0
                    draft.refusal = nil
                }
            }
            HStack(spacing: Space.md) {
                CountStepper(value: draft.shownWorkers, range: Swarm.TeamHints.workerChoices,
                             label: "Number of workers", quiet: draft.workers == nil) { draft.stepWorkers($0) }
                ChoicePill(title: "Auto", selected: draft.workers == nil, icon: "sparkles") { draft.toggleAuto() }
                    .accessibilityLabel("Let the coordinator pick how many workers")
            }
            .padding(.leading, ControlHeight.lg + Space.md)
            Hairline()
            HStack {
                role(.verifier, !draft.verifies ? "Workers report to the coordinator." :
                        draft.verifierRepeatsWorkers ? "Uses the same agent as the workers." : "Checks each change before merge.")
                Toggle(isOn: $draft.verifies) { EmptyView() }
                    .toggleStyle(.appSwitch)
                    .accessibilityLabel("Use a verifier")
            }
            if draft.verifies {
                AgentPickPill(agent: draft.verifierAgent, installed: installed, label: "Verifier agent") {
                    draft.verifierAgent = $0
                    draft.refusal = nil
                }
                .padding(.leading, ControlHeight.lg + Space.md)
                .transition(.fold)
            }
        }
        .motion(Motion.control, value: draft.verifies)
        .motion(Motion.control, value: draft.agent)
        .motion(Motion.control, value: draft.verifierAgent)
    }

    private func role(_ role: Swarm.Role, _ note: String) -> some View {
        HStack(spacing: Space.md) {
            if let seat = seats.first(where: { $0.role == role }) {
                seat.head(ControlHeight.lg)
            } else {
                GhostHead(colour: draft.verifierAgent.tint, role: .checker, width: ControlHeight.lg)
            }
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(role == .worker ? "Workers" : role.rawValue.capitalized).font(Typography.label)
                Text(note).font(Typography.detail).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.opacity)
            }
            Spacer(minLength: 0)
        }
    }
}
