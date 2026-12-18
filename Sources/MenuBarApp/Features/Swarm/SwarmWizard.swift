import SwiftUI
import StationCore

// The steps of the New swarm dialog, in the order they are filled in.
enum SwarmWizardStep: Int, CaseIterable {
    case brief, team, review

    var title: String {
        switch self {
        case .brief: "Brief"
        case .team: "Team"
        case .review: "Review"
        }
    }

    // Where Next leads, or nil while this step cannot be left: a team needs a brief, and
    // the last step starts the swarm instead.
    func next(for draft: SwarmDraft) -> SwarmWizardStep? {
        if self == .brief, draft.task.isBlank { return nil }
        return SwarmWizardStep(rawValue: rawValue + 1)
    }

    var previous: SwarmWizardStep? { SwarmWizardStep(rawValue: rawValue - 1) }
}

// The New swarm dialog over a session's page. It sets up the session's own first swarm,
// whose draft the store keeps, or a further swarm planned from a running one, whose
// draft the band's model keeps. Closing it keeps the draft either way.
struct SwarmWizardHost: View {
    let sessionID: UUID
    let model: SwarmBandModel

    @Environment(SwarmStore.self) private var swarms: SwarmStore?
    @Environment(ProjectStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var creating = false

    // Whether the dialog stands over this session. A draft that has just started a swarm
    // gives way to its board at once.
    static func shows(_ sessionID: UUID, swarms: SwarmStore?, model: SwarmBandModel) -> Bool {
        model.planning || (swarms?.openDraft(for: sessionID) != nil && swarms?.membership(of: sessionID) == nil)
    }

    private var shown: Bool { Self.shows(sessionID, swarms: swarms, model: model) }
    private var lead: ChatSession? { store.session(swarms?.membership(of: sessionID)?.swarm.id ?? sessionID) }

    var body: some View {
        let shown = shown
        // The backdrop and the card come and go as separate layers, the way a dialog
        // does, so the dimming fades while only the card rises into place.
        ZStack {
            if shown {
                Theme.scrim
                    .contentShape(Rectangle())
                    .transition(.dialogBackdrop(reduceMotion: reduceMotion))
                    .accessibilityHidden(true)
            }
            if shown, let swarms, let lead, let draft = binding(swarms) {
                GeometryReader { geo in
                    SwarmWizard(session: lead, draft: draft, step: Bindable(model).step,
                                separate: model.planning, creating: creating,
                                start: { start(lead, swarms: swarms) }, cancel: { cancel(swarms) })
                        .frame(width: min(SwarmCanvasMetrics.wizardWidth, max(0, geo.size.width - Space.xxxl * 2)),
                               height: min(SwarmCanvasMetrics.wizardHeight, max(0, geo.size.height - Space.xxxl * 2)))
                        .clipShape(RoundedRectangle(cornerRadius: Radius.floating))
                        .floatingCard(cornerRadius: Radius.floating)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .transition(.dialogCard(reduceMotion: reduceMotion))
            }
        }
        // A closed dialog stays in the tree while it fades, and takes no clicks meanwhile.
        .allowsHitTesting(shown)
        .onChange(of: shown) { _, shown in
            if shown { model.step = .brief }
        }
    }

    private func binding(_ swarms: SwarmStore) -> Binding<SwarmDraft>? {
        if model.planning {
            guard let draft = model.next else { return nil }
            return Binding(get: { model.next ?? draft }, set: { model.next = $0 })
        }
        guard let draft = swarms.openDraft(for: sessionID) else { return nil }
        return Binding(get: { swarms.openDraft(for: sessionID) ?? draft },
                       set: { value in swarms.editDraft(sessionID) { $0 = value } })
    }

    private func cancel(_ swarms: SwarmStore) {
        guard !creating else { return }
        if model.planning {
            model.stopPlanning()
        } else {
            swarms.closeSetup(for: sessionID)
        }
    }

    // A first swarm starts in this session. A further one needs a session of its own
    // with its own worktree, so the coordinator is made first and the draft moves to it.
    private func start(_ lead: ChatSession, swarms: SwarmStore) {
        guard !creating else { return }
        guard model.planning, let draft = model.next else {
            swarms.startDraft(sessionID)
            return
        }
        creating = true
        Task { @MainActor in
            defer { creating = false }
            switch await SwarmActions.createCoordinator(from: lead, store: store) {
            case .failure(let failure):
                model.next?.refusal = failure.message
            case .success(let created):
                model.finishPlanning()
                swarms.openSetup(for: created.id)
                swarms.editDraft(created.id) { $0 = draft }
                if swarms.startDraft(created.id) {
                    swarms.finishSetup(for: created.id)
                    swarms.pendingBoard = created.id
                }
                store.selectSession(created.id)
            }
        }
    }
}

// The card itself: a header with the step track, one step at a time in the middle, and
// Back, Next or Start and Cancel along the bottom.
struct SwarmWizard: View {
    let session: ChatSession
    @Binding var draft: SwarmDraft
    @Binding var step: SwarmWizardStep
    // A further swarm, which starts in a session of its own.
    let separate: Bool
    let creating: Bool
    let start: () -> Void
    let cancel: () -> Void

    @Environment(SwarmStore.self) private var swarms: SwarmStore?
    @Environment(SessionRunner.self) private var runner
    @Environment(AppSettings.self) private var settings
    @Environment(DialogPresenter.self) private var dialogs
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var portraits
    @State private var focused = false
    @State private var refusals = 0
    @State private var forward = true
    private typealias Metrics = SwarmCanvasMetrics

    private var installed: [AgentKind] { runner.catalog.availableAgents }
    private var blocked: String? { swarms?.nonGitProjectName(for: session.id) }
    private var locked: Bool { draft.queued || creating || draft.briefedAt != nil }
    private static let blankBrief = "Say what the team should do."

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
            let narrow = geo.size.width < Metrics.compact
            VStack(spacing: 0) {
                header
                ScrollView {
                    page(seats, narrow: narrow)
                        .padding(Space.pane)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        .id(step)
                        .transition(.stepPage(forward: forward, reduceMotion: reduceMotion))
                }
                footer
            }
        }
        .background(Theme.background)
        .focusBoundary()
        .motion(Motion.reveal, value: draft.queued)
        .motion(Motion.reveal, value: draft.refusal)
        .motion(Motion.control, value: draft.pattern)
        .motion(Motion.control, value: draft.shownWorkers)
        .motion(Motion.control, value: draft.workers == nil)
        .motion(Motion.control, value: draft.verifies)
        .onAppear { focused = step == .brief }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityLabel("New swarm")
        .accessibilityIdentifier("swarm-wizard")
    }

    private var header: some View {
        let track = StepTrack(steps: SwarmWizardStep.allCases.map(\.title), current: step.rawValue)
        let title = HStack(spacing: Space.md) {
            RailGlyph(tool: .swarm, colour: RailTool.swarm.mark)
            Text("New swarm").font(Typography.title).accessibilityAddTraits(.isHeader)
        }
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: Space.lg) {
                title
                Spacer(minLength: Space.lg)
                track
            }
            .padding(.horizontal, Space.pane)
            .headerBand()
            VStack(alignment: .leading, spacing: Space.md) {
                title
                track
            }
            .padding(Space.pane)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card)
            .overlay(alignment: .bottom) { Hairline() }
        }
    }

    @ViewBuilder private func page(_ seats: [SwarmCanvasSeat], narrow: Bool) -> some View {
        switch step {
        case .brief: briefPage
        case .team: teamPage(seats, narrow: narrow)
        case .review: reviewPage(seats, narrow: narrow)
        }
    }

    // MARK: - Steps

    private var briefPage: some View {
        VStack(alignment: .leading, spacing: Space.xl) {
            VStack(alignment: .leading, spacing: Space.sm) {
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
                                height: Metrics.wizardBrief,
                                start: advance, edit: { change in change(&draft) })
                    .modifier(BriefRefusal(refusals: refusals))
            }
            .disabled(locked)
        }
        .onAppear { focused = true }
    }

    private func teamPage(_ seats: [SwarmCanvasSeat], narrow: Bool) -> some View {
        VStack(alignment: .leading, spacing: Space.xxxl) {
            patterns(across: !narrow)
            VStack(alignment: .leading, spacing: Space.md) {
                Text("Team").font(Typography.body.weight(.semibold))
                SwarmConfiguration(draft: $draft, lead: session.agent, installed: installed, seats: seats)
                    .padding(Space.lg)
                    .cardSurface()
            }
        }
        .disabled(locked)
    }

    private func reviewPage(_ seats: [SwarmCanvasSeat], narrow: Bool) -> some View {
        VStack(alignment: .leading, spacing: Space.xl) {
            VStack(alignment: .leading, spacing: Space.sm) {
                HStack {
                    Text("Brief").font(Typography.detail).foregroundStyle(.secondary)
                    Spacer(minLength: Space.sm)
                    InlineLink(title: "Edit") { go(to: .brief) }
                        .disabled(locked)
                }
                Text(draft.task.trimmed).font(Typography.body)
                    .lineLimit(4)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                if !draft.attachments.isEmpty {
                    Label(counted(draft.attachments.count, "file") + " attached", systemImage: "paperclip")
                        .font(Typography.detail).foregroundStyle(.secondary)
                }
            }
            .padding(Space.card)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardSurface()
            outline(seats, narrow: narrow)
        }
    }

    private func patterns(across: Bool) -> some View {
        let layout = across ? AnyLayout(HStackLayout(spacing: Space.md))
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

    // What the choices on the form come to: the plan as the weave the run will draw, the
    // three numbers it costs, and what the coordinator does once it starts.
    private func outline(_ seats: [SwarmCanvasSeat], narrow: Bool) -> some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            blueprint(seats, narrow: narrow)
            facts(narrow: narrow)
            let steps = ["The coordinator reads the code and splits the task.",
                         "It briefs the team on one shared board. Nobody messages in private.",
                         "It merges what they finish. You keep talking to it in chat."]
            let layout = narrow ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.md))
                : AnyLayout(HStackLayout(alignment: .top, spacing: Space.lg))
            layout {
                ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .top, spacing: Space.md) {
                        Text("\(index + 1)").font(Typography.micro).foregroundStyle(Theme.accent)
                            .frame(width: ControlHeight.xs, height: ControlHeight.xs)
                            .background(Theme.field, in: RoundedRectangle(cornerRadius: Radius.tag))
                            .accessibilityHidden(true)
                        Text(step).font(Typography.detail).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.top, Space.md)
        }
    }

    private func facts(narrow: Bool) -> some View {
        let sessions = draft.hints.sessions
        let layout = narrow ? AnyLayout(VStackLayout(spacing: Space.md)) : AnyLayout(HStackLayout(alignment: .top, spacing: Space.md))
        return layout {
            fact("Sessions", figure: sessions.map(String.init) ?? "Auto", unit: sessions == nil ? nil : "at once",
                 note: sessions.map { "Spends about as much as \($0) sessions together." }
                    ?? "The coordinator picks the team. Usage adds up across sessions.")
            fact("Worktrees", figure: draft.workers.map(String.init) ?? "Auto", unit: nil,
                 note: "Each worker gets a branch and a worktree of its own.")
            fact("Check", figure: draft.verifies ? draft.verifierAgent.title : "Coordinator", unit: nil,
                 note: !draft.verifies ? "Workers report straight to the coordinator." :
                    draft.verifierRepeatsWorkers ? "The same agent as the workers checks each branch before merge."
                    : "A different agent checks each branch before merge.")
        }
    }

    private func fact(_ title: String, figure: String, unit: String?, note: String) -> some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            Text(title).font(Typography.detail).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: Space.md) {
                Text(figure).font(Typography.display).lineLimit(1)
                    .contentTransition(.numericText())
                if let unit { Text(unit).font(Typography.detail).foregroundStyle(.secondary) }
            }
            Text(note).font(Typography.detail).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .contentTransition(.opacity)
        }
        .padding(Space.xl)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .cardSurface()
        .accessibilityElement(children: .combine)
    }

    private func blueprint(_ seats: [SwarmCanvasSeat], narrow: Bool) -> some View {
        let key = narrow ? Metrics.planKeyNarrow : Metrics.planKey
        let sessions = draft.hints.sessions
        let stages: [(String, CGFloat)] = [("Brief", 0), (narrow ? "Work" : "Work in worktrees", Metrics.planWork)]
            + (draft.verifies ? [("Check", Metrics.planCheck)] : []) + [("Merge", Metrics.planMerge)]
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Run plan").font(Typography.title).accessibilityAddTraits(.isHeader)
                Spacer(minLength: Space.sm)
                Text(sessions.map { "\(counted($0, "session")), \(counted(draft.shownWorkers, "worktree"))" }
                        ?? "The coordinator picks the team")
                    .font(Typography.detail).foregroundStyle(.secondary).lineLimit(1)
                    .contentTransition(.opacity)
            }
            .padding(.bottom, Space.lg)
            HStack(spacing: Space.md) {
                Color.clear.frame(width: key, height: Metrics.planStages)
                GeometryReader { geo in
                    ForEach(stages, id: \.0) { stage in
                        Text(stage.0).font(Typography.caption).foregroundStyle(.secondary).lineLimit(1).fixedSize()
                            .frame(height: Metrics.planStages)
                            .offset(x: geo.size.width * stage.1 + (stage.1 > 0 ? geo.size.width * Metrics.planGap : 0))
                    }
                }
                .frame(height: Metrics.planStages)
                .overlay(alignment: .top) { Hairline() }
                .overlay(alignment: .bottom) { Hairline() }
            }
            .accessibilityHidden(true)
            HStack(alignment: .top, spacing: Space.md) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(seats) { seat in
                        let open = seat.role == .worker && draft.workers == nil
                        HStack(spacing: Space.md) {
                            if open {
                                GhostHead(colour: seat.colour, role: seat.role.tile, width: SwarmMetrics.seatHead)
                                    .accessibilityHidden(true)
                            } else {
                                SwarmSeatPortrait(seat: seat, size: SwarmMetrics.seatHead, namespace: portraits)
                            }
                            VStack(alignment: .leading, spacing: Space.xxs) {
                                Text(seat.name).font(Typography.label).lineLimit(1)
                                    .foregroundStyle(open ? Color.secondary : Color.primary)
                                if open {
                                    Text("If needed").font(Typography.caption).foregroundStyle(.secondary).lineLimit(1)
                                } else {
                                    seat.detail
                                }
                            }
                        }
                        .frame(width: key, height: Metrics.planRow, alignment: .leading)
                        .transition(.fold)
                        .accessibilityElement(children: .combine)
                    }
                }
                GeometryReader { geo in
                    weave(seats, width: geo.size.width)
                }
                .frame(height: Metrics.planRow * CGFloat(seats.count))
            }
        }
        .padding(Space.xl)
        .cardSurface()
        .motion(Motion.draw, value: draft.verifies)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Run plan")
    }

    // The plan's stages stand side by side, so a wire leaves the end of one ribbon, turns
    // in the gap between two stages and arrives at the start of the next.
    private func weave(_ seats: [SwarmCanvasSeat], width: CGFloat) -> some View {
        let gap = width * Metrics.planGap
        let work = width * Metrics.planWork, check = width * Metrics.planCheck, merge = width * Metrics.planMerge
        let rows = Array(seats.enumerated())
        let checker = seats.firstIndex { $0.role == .verifier }
        let open = draft.workers == nil
        func y(_ row: Int) -> CGFloat { (CGFloat(row) + 0.5) * Metrics.planRow }
        func wire(_ seat: SwarmCanvasSeat, turn: CGFloat, from: Int, to: Int) -> some View {
            WeaveStroke(line: WeaveLine(kind: .step(turn: turn), from: CGPoint(x: turn - gap, y: y(from)),
                                        to: CGPoint(x: turn + gap, y: y(to))),
                        colour: seat.colour, width: WeaveMetrics.lane,
                        opacity: open && seat.role == .worker ? WeaveMetrics.ghost * 2 : 1)
        }
        func ribbon(_ title: String, _ icon: String, seat: SwarmCanvasSeat, row: Int,
                    from: CGFloat, to: CGFloat) -> some View {
            WorkRibbon(title: title, icon: icon, tint: seat.tint)
                .frame(width: max(0, to - from), height: ControlHeight.md)
                .offset(x: from, y: y(row) - ControlHeight.md / 2)
        }
        return ZStack(alignment: .topLeading) {
            ForEach(rows, id: \.element.id) { row, _ in
                Hairline().offset(y: y(row))
            }
            ForEach(rows, id: \.element.id) { row, seat in
                switch seat.role {
                case .coordinator:
                    EmptyView()
                case .worker:
                    wire(seat, turn: work, from: 0, to: row)
                    if let checker {
                        wire(seat, turn: check, from: row, to: checker)
                    } else {
                        wire(seat, turn: merge, from: row, to: 0)
                    }
                case .verifier:
                    wire(seat, turn: merge, from: row, to: 0)
                }
            }
            ForEach(rows, id: \.element.id) { row, seat in
                switch seat.role {
                case .coordinator:
                    ribbon("Brief", "arrow.triangle.branch", seat: seat, row: row, from: 0, to: work - gap)
                    ribbon("Merge", "arrow.triangle.merge", seat: seat, row: row, from: merge + gap, to: width)
                case .worker:
                    ribbon(open ? "Worktree" : "Worktree \(seat.index + 1)", "chevron.left.forwardslash.chevron.right",
                           seat: seat, row: row, from: work + gap, to: (draft.verifies ? check : merge) - gap)
                        .opacity(open ? Metrics.muted : 1)
                case .verifier:
                    ribbon("Verify", "checkmark.shield", seat: seat, row: row, from: check + gap, to: merge - gap)
                }
            }
            .transition(.fold)
        }
        .frame(width: width, height: Metrics.planRow * CGFloat(seats.count), alignment: .topLeading)
        .accessibilityHidden(true)
    }

    // MARK: - Footer

    private var footer: some View {
        SheetFooter(primary: primary, secondary: back, dismissTitle: "Cancel", dismiss: cancel) {
            footnote
        }
    }

    private var back: SheetAction? {
        guard let previous = step.previous else { return nil }
        return SheetAction(title: "Back", icon: "chevron.left", enabled: !locked) { go(to: previous) }
    }

    private var primary: SheetAction {
        let shortcut = KeyboardShortcut(.return, modifiers: .command)
        guard step == .review else {
            let blank = step == .brief && draft.task.isBlank
            return SheetAction(title: "Next", icon: "chevron.right", enabled: !locked && !blank, shortcut: shortcut,
                               hint: "⌘↩", blockedReason: blank ? Self.blankBrief : nil,
                               onBlockedClick: refuse, action: advance)
        }
        let later = !separate && swarms?.startsLater(session.id) == true
        let title = creating ? "Preparing worktree" : draft.queued ? "Starts after this turn"
            : later ? "Start when this turn ends" : "Start swarm"
        return SheetAction(title: title, icon: "point.3.connected.trianglepath.dotted",
                           enabled: !locked && !draft.task.isBlank && blocked == nil, shortcut: shortcut, hint: "⌘↩",
                           blockedReason: blocked.map { "\($0) is not a Git repository." }, action: submit)
    }

    // What is in the way, or on the last step what the team will cost.
    @ViewBuilder private var footnote: some View {
        HStack(spacing: Space.md) {
            if let problem = blocked.map({ "\($0) is not a Git repository. Run git init there before starting." })
                ?? draft.refusal {
                Text(problem).font(Typography.detail).foregroundStyle(Theme.warningText)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.fadeIn)
            } else if step == .review {
                Text((draft.hints.sessions.map { "Plan for \($0) sessions." } ?? "Each member runs in a separate session.")
                     + " Usage adds up across sessions.")
                    .font(Typography.detail).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.opacity)
                    .transition(.fadeIn)
            }
            if draft.queued {
                InlineLink(title: "Don't start") { draft.queued = false }
                    .accessibilityIdentifier("swarm-unqueue")
                    .transition(.fadeIn)
            }
        }
        .accessibilityIdentifier("swarm-wizard-note")
    }

    // MARK: - Moving between steps

    private func go(to target: SwarmWizardStep) {
        guard target != step else { return }
        forward = target.rawValue > step.rawValue
        draft.refusal = nil
        step = target
    }

    // Next from the brief or the team. A brief with nothing in it is refused where the
    // answer goes: the field shakes once and takes the caret.
    private func advance() {
        guard !locked, dialogs.current == nil else { return }
        guard let next = step.next(for: draft) else {
            if step == .review { submit() } else { refuse() }
            return
        }
        go(to: next)
    }

    private func refuse() {
        draft.refusal = Self.blankBrief
        if !reduceMotion { withAnimation(Motion.shake) { refusals += 1 } }
        go(to: .brief)
        focused = true
    }

    private func submit() {
        guard !locked, dialogs.current == nil else { return }
        guard !draft.task.isBlank else { return refuse() }
        guard blocked == nil else { return }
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
