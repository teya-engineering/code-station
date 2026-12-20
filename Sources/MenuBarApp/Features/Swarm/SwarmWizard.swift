import SwiftUI
import StationCore

// The steps of the New swarm dialog, in the order they are filled in.
enum SwarmWizardStep: Int, CaseIterable {
    case brief, team

    var title: String {
        switch self {
        case .brief: "Brief"
        case .team: "Team"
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

// The New swarm dialog over a session's page. The store keeps the draft, so closing the
// dialog keeps what was written. Starting makes the swarm a coordinator of its own, and
// the session's chat stays free.
struct SwarmWizardHost: View {
    let sessionID: UUID
    let model: SwarmBandModel

    @Environment(SwarmStore.self) private var swarms: SwarmStore?
    @Environment(ProjectStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // Whether the dialog stands over this session.
    static func shows(_ sessionID: UUID, swarms: SwarmStore?, model: SwarmBandModel) -> Bool {
        swarms?.openDraft(for: sessionID) != nil && swarms?.membership(of: sessionID) == nil
    }

    // The card in a pane: its full size while the pane has room, and the pane less a
    // margin when it has not.
    static func card(in pane: CGSize) -> CGSize {
        CGSize(width: min(SwarmCanvasMetrics.wizardWidth, max(0, pane.width - Space.xxxl * 2)),
               height: min(SwarmCanvasMetrics.wizardHeight, max(0, pane.height - Space.xxxl * 2)))
    }

    private var shown: Bool { Self.shows(sessionID, swarms: swarms, model: model) }
    private var creating: Bool { swarms?.preparing.contains(sessionID) == true }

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
            if shown, let swarms, let lead = store.session(sessionID), let draft = binding(swarms) {
                GeometryReader { geo in
                    let card = Self.card(in: geo.size)
                    SwarmWizard(session: lead, draft: draft, step: Bindable(model).step, creating: creating,
                                start: {
                                    Task {
                                        // The card then grows into the room that opens.
                                        if await swarms.startHosted(sessionID) { model.started += 1 }
                                    }
                                },
                                cancel: { if !creating { swarms.closeSetup(for: sessionID) } })
                        .frame(width: card.width, height: card.height)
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
        guard let draft = swarms.openDraft(for: sessionID) else { return nil }
        return Binding(get: { swarms.openDraft(for: sessionID) ?? draft },
                       set: { value in swarms.editDraft(sessionID) { $0 = value } })
    }
}

// The card of a dialog that has just started its swarm, growing out to the pane the room
// opens in and fading as it goes, so the room reads as what the dialog turned into. Only
// an empty card moves: the dialog's own content has already gone, and the room arrives
// under it. Under Reduce Motion nothing is drawn and the room is simply there.
struct SwarmWizardGrowth: View {
    let model: SwarmBandModel

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var grown = true

    var body: some View {
        GeometryReader { geo in
            let card = SwarmWizardHost.card(in: geo.size)
            RoundedRectangle(cornerRadius: grown ? 0 : Radius.floating)
                .fill(Theme.background)
                .overlay(RoundedRectangle(cornerRadius: grown ? 0 : Radius.floating).strokeBorder(Theme.border))
                .frame(width: grown ? geo.size.width : card.width, height: grown ? geo.size.height : card.height)
                .opacity(grown ? 0 : 1)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id: model.started) {
            guard model.started > 0, !reduceMotion else { return }
            var instant = Transaction()
            instant.disablesAnimations = true
            withTransaction(instant) { grown = false }
            // The card must be drawn at its own size once before it can grow from it.
            await Task.yield()
            withAnimation(Motion.arrive) { grown = true }
        }
    }
}

// The card itself: a header with the swarm's track and a close button, one step at a time
// in the middle, and Back, Cancel and Next or Start along the bottom. The Team step shows
// the plan under the header, drawn the way the run will be.
struct SwarmWizard: View {
    let session: ChatSession
    @Binding var draft: SwarmDraft
    @Binding var step: SwarmWizardStep
    let creating: Bool
    let start: () -> Void
    let cancel: () -> Void

    @Environment(SwarmStore.self) private var swarms: SwarmStore?
    @Environment(SessionRunner.self) private var runner
    @Environment(AppSettings.self) private var settings
    @Environment(DialogPresenter.self) private var dialogs
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var focused = false
    @State private var refusals = 0
    @State private var forward = true
    @State private var width = SwarmCanvasMetrics.wizardWidth
    // Why the session's checkout keeps the swarm from starting, read again whenever its
    // files may have changed. Start checks once more, so this only warns ahead.
    @State private var uncommitted: String?
    @State private var checked = false
    private typealias Metrics = SwarmCanvasMetrics

    private var installed: [AgentKind] { runner.catalog.availableAgents }
    private var blocked: String? { swarms?.nonGitProjectName(for: session.id) }
    private var locked: Bool { draft.drafting || creating }
    private static let blankBrief = "Say what the team should do."
    private var missing: String? { draft.task.isBlank ? Self.blankBrief : nil }
    // A blank brief was refused, which the field says itself.
    private var refused: Bool { step == .brief && draft.refusal == Self.blankBrief }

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

    // The plan's lanes: one for each member, or one for all the workers while the
    // coordinator is left to pick how many there are.
    private func lanes(_ seats: [SwarmCanvasSeat]) -> [SwarmPlanLane] {
        var lanes: [SwarmPlanLane] = []
        for seat in seats {
            if seat.role == .worker, draft.workers == nil {
                guard !lanes.contains(where: { $0.role == .worker }) else { continue }
                lanes.append(SwarmPlanLane(id: "workers", name: "Workers", note: seat.agent.title,
                                           role: .worker, colour: seat.colour, open: true))
            } else {
                lanes.append(SwarmPlanLane(id: seat.id, name: seat.name, note: seat.agent.title,
                                           role: seat.role, colour: seat.colour))
            }
        }
        return lanes
    }

    var body: some View {
        let seats = preview
        let narrow = width < Metrics.compact
        VStack(spacing: 0) {
            header
            if step == .team {
                SwarmPlan(lanes: lanes(seats), workers: draft.workers, verifies: draft.verifies,
                          sessions: draft.hints.sessions, preparing: creating) { lane, side in
                    if lane.open {
                        HStack(spacing: -side / 2) {
                            GhostHead(colour: lane.colour, role: Swarm.Role.worker.tile, width: side)
                            GhostHead(colour: lane.colour, role: Swarm.Role.worker.tile, width: side)
                        }
                    } else {
                        seats.first { $0.id == lane.id }?.head(side)
                    }
                }
                .transition(.unfold(reduceMotion: reduceMotion))
            }
            // The old step goes at once and the new one moves in from the side of travel.
            ZStack(alignment: .topLeading) {
                page(seats, narrow: narrow)
                    .id(step)
                    .transition(.stepPage(forward: forward, reduceMotion: reduceMotion))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            footer
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .background(Theme.background)
        .focusBoundary()
        .motion(step == .team ? Motion.reveal : Motion.leave, value: step)
        .motion(Motion.reveal, value: draft.refusal)
        .motion(Motion.reveal, value: uncommitted)
        .motion(Motion.reveal, value: checked)
        .motion(Motion.control, value: draft.pattern)
        .motion(Motion.control, value: draft.shownWorkers)
        .motion(Motion.control, value: draft.workers == nil)
        .motion(Motion.control, value: draft.verifies)
        .motion(Motion.control, value: creating)
        .onAppear { focused = step == .brief }
        .task(id: CheckoutCheck(onTeam: step == .team, busy: runner.isBusy(session.id))) { await checkCheckout() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await checkCheckout() }
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityLabel("New swarm")
        .accessibilityIdentifier("swarm-wizard")
    }

    private var header: some View {
        let track = StepTrack(stops: SwarmTrack.wizard(step: step, creating: creating),
                              selected: creating ? nil : step.rawValue) { index in
            guard let target = SwarmWizardStep(rawValue: index) else { return }
            open(target)
        }
        .disabled(locked)
        let title = HStack(spacing: Space.md) {
            RailGlyph(tool: .swarm, colour: RailTool.swarm.mark)
            Text("New swarm").font(Typography.title).accessibilityAddTraits(.isHeader)
        }
        let close = GlyphButton(icon: "xmark", action: cancel)
            .disabled(creating)
            .appTooltip("Close. The brief is kept.")
            .accessibilityLabel("Close")
            .accessibilityIdentifier("swarm-wizard-close")
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: Space.xl) {
                title
                track
                Spacer(minLength: Space.lg)
                close
            }
            .padding(.horizontal, Space.pane)
            .headerBand()
            VStack(alignment: .leading, spacing: Space.md) {
                HStack(spacing: Space.md) {
                    title
                    Spacer(minLength: Space.lg)
                    close
                }
                ScrollView(.horizontal, showsIndicators: false) { track }
            }
            .padding(Space.pane)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card)
            .overlay(alignment: .bottom) { Hairline() }
        }
    }

    @ViewBuilder private func page(_ seats: [SwarmCanvasSeat], narrow: Bool) -> some View {
        switch step {
        case .brief:
            briefPage
                .padding(Space.pane)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        case .team:
            ScrollView {
                teamPage(seats, narrow: narrow)
                    .padding(Space.pane)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
    }

    // MARK: - Steps

    private var briefPage: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            HStack(spacing: Space.lg) {
                Text("What should the team do?").font(Typography.body.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: Space.sm)
                if swarms?.canDraftBrief(for: session.id) == true { draftFromChat }
                InlineLink(title: "Use example") {
                    draft.task = "Retry failed webhooks with exponential backoff and jitter. Cap each delivery at five attempts. Cover timeouts and 429 responses with tests."
                    draft.refusal = nil
                    focused = true
                }
            }
            Text("The swarm gets a coordinator of its own, in its own worktree. This chat stays free.")
                .font(Typography.detail).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            SwarmBriefField(draft: draft, focused: $focused, font: .systemFont(ofSize: Typography.Size.body),
                            height: nil, hint: briefHint, warns: refused,
                            start: advance, edit: { change in change(&draft) })
                .modifier(BriefRefusal(refusals: refusals))
                // Each brief the agent writes arrives as a whole, not as a hard swap.
                .id(draft.draftsLanded)
                .transition(.fadeIn)
                .padding(.top, Space.xs)
            if let offered = draft.offeredBrief {
                offeredBrief(offered)
                    .transition(.fadeIn)
            }
        }
        .motion(Motion.reveal, value: draft.draftsLanded)
        .motion(Motion.reveal, value: draft.offeredBrief != nil)
        .disabled(locked)
        .onAppear { focused = true }
    }

    // The line at the foot of the brief: what is missing, how to start, or how much has
    // been written.
    private var briefHint: String? {
        if refused { return Self.blankBrief }
        if draft.task.isBlank {
            return swarms?.canDraftBrief(for: session.id) == true ? "Write it yourself, or draft it from chat." : nil
        }
        return counted(draft.task.split(whereSeparator: \.isWhitespace).count, "word")
    }

    // The session's agent writes the brief from the chat, in a turn of its own that the
    // chat folds into one line.
    @ViewBuilder private var draftFromChat: some View {
        Group {
            if draft.drafting {
                HStack(spacing: Space.sm) {
                    LoopSpinner(size: Typography.Size.detail)
                    Text("Drafting from chat").font(Typography.detail.weight(.semibold)).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Drafting the brief from the chat")
                .transition(.fadeIn)
            } else {
                InlineLink(title: "Draft from chat", icon: "text.bubble") {
                    swarms?.draftBrief(for: session.id)
                }
                .appTooltip("Ask \(session.agent.title) to write the brief from this chat")
                .transition(.fadeIn)
            }
        }
        .motion(Motion.reveal, value: draft.drafting)
    }

    private func offeredBrief(_ brief: String) -> some View {
        HStack(spacing: Space.lg) {
            Text("\(session.agent.title) wrote a brief while you were typing.")
                .font(Typography.detail).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: Space.sm)
            InlineLink(title: "Keep mine", tint: Theme.secondaryText) { draft.offeredBrief = nil }
            InlineLink(title: "Use the draft") { draft.takeOfferedBrief() }
                .appTooltip(String(brief.prefix(400)))
        }
    }

    private func teamPage(_ seats: [SwarmCanvasSeat], narrow: Bool) -> some View {
        VStack(alignment: .leading, spacing: Space.xl) {
            patterns(across: !narrow)
            SwarmConfiguration(draft: $draft, lead: session.agent, installed: installed, seats: seats,
                               stacked: narrow)
                .padding(.horizontal, Space.xl)
                .cardSurface()
        }
        .disabled(locked)
    }

    private func patterns(across: Bool) -> some View {
        let layout = across ? AnyLayout(HStackLayout(spacing: Space.md))
            : AnyLayout(VStackLayout(spacing: Space.md))
        return VStack(alignment: .leading, spacing: Space.md) {
            Text("How should the team work?").font(Typography.body.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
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

    // MARK: - Footer

    private var footer: some View {
        SheetFooter(primary: primary, secondary: back, dismissTitle: "Cancel", dismissTone: .outlined,
                    primaryLast: true, dismiss: cancel) {
            footnote
        }
    }

    private var back: SheetAction? {
        guard let previous = step.previous else { return nil }
        return SheetAction(title: "Back", icon: "chevron.left", enabled: !locked) { go(to: previous) }
    }

    private var primary: SheetAction {
        let shortcut = KeyboardShortcut(.return, modifiers: .command)
        guard step == .team else {
            let missing = step == .brief ? missing : nil
            return SheetAction(title: "Next", icon: "chevron.right", enabled: !locked && missing == nil,
                               shortcut: shortcut, hint: "⌘↩", blockedReason: missing,
                               onBlockedClick: refuse, action: advance)
        }
        let title = creating ? "Preparing worktree" : "Start swarm"
        return SheetAction(title: title, icon: "point.3.connected.trianglepath.dotted",
                           enabled: !locked && missing == nil && blocked == nil, shortcut: shortcut, hint: "⌘↩",
                           blockedReason: blocked.map { "\($0) is not a Git repository." }, action: submit)
    }

    // What is in the way. Otherwise the brief says what the swarm starts from, and the
    // team says what it will cost.
    @ViewBuilder private var footnote: some View {
        HStack(spacing: Space.md) {
            if let problem = blocked.map({ "\($0) is not a Git repository. Run git init there before starting." })
                ?? (refused ? nil : draft.refusal) ?? (step == .team ? uncommitted : nil) {
                Text(problem).font(Typography.detail).foregroundStyle(Theme.warningText)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.fadeIn)
            } else if step == .team {
                Text((draft.hints.sessions.map { "Plan for \($0) sessions." } ?? "Each member runs in a separate session.")
                     + " Usage adds up across sessions.")
                    .font(Typography.detail).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.opacity)
                    .transition(.fadeIn)
            } else {
                startsFrom.transition(.fadeIn)
            }
        }
        .accessibilityIdentifier("swarm-wizard-note")
    }

    // Where the swarm branches from, and whether that checkout is ready for it.
    private var startsFrom: some View {
        HStack(spacing: Space.lg) {
            Text("Starts from").font(Typography.detail).foregroundStyle(.secondary)
            SwarmLocation(session: session)
            if checked {
                let clean = uncommitted == nil
                Label(clean ? "Clean" : "Uncommitted work", systemImage: clean ? "checkmark" : "exclamationmark.triangle")
                    .font(Typography.detail)
                    .foregroundStyle(clean ? Theme.addition : Theme.warningText)
                    .lineLimit(1)
                    .appTooltip(uncommitted)
                    .transition(.fadeIn)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private struct CheckoutCheck: Equatable {
        var onTeam: Bool
        var busy: Bool
    }

    // The session's agent or a terminal may change files while the dialog is open, so the
    // check runs again when the step changes, when the session's turn ends and when the
    // app comes back to the front.
    private func checkCheckout() async {
        guard !locked, let swarms else { return }
        let found = await swarms.uncommittedWork(in: session.id)?.message
        checked = true
        guard found != uncommitted else { return }
        // A refusal that only said the checkout was dirty no longer holds once it is clean.
        if found == nil, draft.refusal == uncommitted { draft.refusal = nil }
        uncommitted = found
    }

    // MARK: - Moving between steps

    private func go(to target: SwarmWizardStep) {
        guard target != step else { return }
        forward = target.rawValue > step.rawValue
        draft.refusal = nil
        step = target
    }

    // A stop on the track asks for its step. The team cannot be reached past a blank brief.
    private func open(_ target: SwarmWizardStep) {
        guard !locked, dialogs.current == nil, target != step else { return }
        if target.rawValue > step.rawValue, step.next(for: draft) == nil { refuse() } else { go(to: target) }
    }

    // Next from the brief, or Start from the team. A brief with nothing in it is refused
    // where the answer goes: the field shakes once and takes the caret.
    private func advance() {
        guard !locked, dialogs.current == nil else { return }
        guard let next = step.next(for: draft) else {
            if step == .team { submit() } else { refuse() }
            return
        }
        go(to: next)
    }

    // A blank brief is refused where the answer goes: the field shakes once and takes
    // the caret.
    private func refuse() {
        if !reduceMotion {
            withAnimation(Motion.shake) { refusals += 1 }
        }
        go(to: .brief)
        draft.refusal = Self.blankBrief
        focused = true
    }

    private func submit() {
        guard !locked, dialogs.current == nil else { return }
        guard missing == nil else { return refuse() }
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

// The team as a roster: one row for each role, with how many there are and which agent
// they run on in the same place in every row.
private struct SwarmConfiguration: View {
    @Binding var draft: SwarmDraft
    let lead: AgentKind
    let installed: [AgentKind]
    let seats: [SwarmCanvasSeat]
    // Too little width for three columns, so each row sets its controls under its name.
    let stacked: Bool

    private typealias Metrics = SwarmCanvasMetrics
    private static let nameInset = ControlHeight.lg + Space.lg
    // A pill's words start this far in, and the coordinator's fixed agent starts with
    // them, so the colour squares line up down the column.
    private static let pillInset = Space.md + Space.xxs
    private static let leadReason = "The coordinator runs on this chat's agent"

    var body: some View {
        VStack(spacing: 0) {
            if !stacked {
                columns {
                    Text("Role").padding(.leading, Self.nameInset)
                } count: {
                    Text("How many")
                } agent: {
                    Text("Agent").padding(.leading, Self.pillInset)
                }
                .font(Typography.caption)
                .foregroundStyle(.secondary)
                .frame(height: ControlHeight.lg)
                // Every control in the roster says its own role and setting.
                .accessibilityHidden(true)
                Hairline()
            }
            row(.coordinator, "Splits the task and merges branches.") {
                Text("One").font(Typography.detail).foregroundStyle(.secondary)
                    .accessibilityLabel("One coordinator")
            } agent: {
                leadAgent
            }
            Hairline()
            row(.worker, draft.workers == nil ? "The coordinator picks how many." : "Each gets a separate worktree.") {
                ChoicePill(title: "Auto", selected: draft.workers == nil, icon: "sparkles",
                           height: ControlHeight.md) { draft.toggleAuto() }
                    .accessibilityLabel("Let the coordinator pick how many workers")
                CountStepper(value: draft.shownWorkers, range: Swarm.TeamHints.workerChoices,
                             label: "Number of workers", quiet: draft.workers == nil) { draft.stepWorkers($0) }
            } agent: {
                AgentPickPill(agent: draft.agent, installed: installed, label: "Worker agent") {
                    draft.agent = $0
                    draft.refusal = nil
                }
            }
            Hairline()
            row(.verifier, !draft.verifies ? "Workers report to the coordinator." :
                    draft.verifierRepeatsWorkers ? "Uses the same agent as the workers." : "Checks each change before merge.",
                warns: draft.verifierRepeatsWorkers) {
                Toggle(isOn: $draft.verifies) { EmptyView() }
                    .toggleStyle(.appSwitch)
                    .accessibilityLabel("Use a verifier")
                Text(draft.verifies ? "One" : "None").font(Typography.detail).foregroundStyle(.secondary)
                    .contentTransition(.opacity)
                    .accessibilityHidden(true)
            } agent: {
                // The pill keeps its place while the verifier is off, so nothing in the
                // roster moves when the switch is thrown.
                AgentPickPill(agent: draft.verifierAgent, installed: installed, label: "Verifier agent") {
                    draft.verifierAgent = $0
                    draft.refusal = nil
                }
                .disabled(!draft.verifies)
            }
        }
        .motion(Motion.control, value: draft.verifies)
        .motion(Motion.control, value: draft.agent)
        .motion(Motion.control, value: draft.verifierAgent)
    }

    private var leadAgent: some View {
        HStack(spacing: Space.sm) {
            AgentSquare(colour: lead.tint)
            Text(lead.title).font(Typography.detail.weight(.medium)).foregroundStyle(.secondary).lineLimit(1)
            Image(systemName: "lock").font(Typography.caption).foregroundStyle(.tertiary)
        }
        .padding(.leading, Self.pillInset)
        .frame(height: ControlHeight.md)
        .appTooltip(Self.leadReason)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Coordinator agent")
        .accessibilityValue(lead.title)
        .accessibilityHint(Self.leadReason)
    }

    // `warns` writes the note in the warning colour, for a choice that works but gives
    // less than it seems to.
    private func row(_ role: Swarm.Role, _ note: String, warns: Bool = false, @ViewBuilder count: () -> some View,
                     @ViewBuilder agent: () -> some View) -> some View {
        let who = HStack(spacing: Space.lg) {
            if let seat = seats.first(where: { $0.role == role }) {
                seat.head(ControlHeight.lg)
            } else {
                GhostHead(colour: draft.verifierAgent.tint, role: .checker, width: ControlHeight.lg)
            }
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(role == .worker ? "Workers" : role.rawValue.capitalized).font(Typography.label)
                    .foregroundStyle(role == .verifier && !draft.verifies ? .secondary : .primary)
                Text(note).font(Typography.detail).foregroundStyle(warns ? Theme.warningText : Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.opacity)
            }
        }
        let howMany = HStack(spacing: Space.md, content: count)
        return Group {
            if stacked {
                VStack(alignment: .leading, spacing: Space.md) {
                    who
                    HStack(spacing: Space.md) {
                        howMany
                        agent()
                    }
                    .padding(.leading, Self.nameInset)
                }
                .padding(.vertical, Space.lg)
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                columns { who } count: { howMany } agent: { agent() }
                    .padding(.vertical, Space.md)
                    .frame(minHeight: Metrics.rosterRow)
            }
        }
    }

    private func columns(@ViewBuilder role: () -> some View, @ViewBuilder count: () -> some View,
                         @ViewBuilder agent: () -> some View) -> some View {
        HStack(spacing: Space.xl) {
            role().frame(maxWidth: .infinity, alignment: .leading)
            count().frame(width: Metrics.rosterCount, alignment: .leading)
            agent().frame(width: Metrics.rosterAgent, alignment: .leading)
        }
    }
}
