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
                    SwarmWizard(session: lead, draft: draft, step: Bindable(model).step, creating: creating,
                                start: { Task { await swarms.startHosted(sessionID) } },
                                cancel: { if !creating { swarms.closeSetup(for: sessionID) } })
                        .frame(width: min(SwarmCanvasMetrics.wizardWidth, max(0, geo.size.width - Space.xxxl * 2)))
                        .clipShape(RoundedRectangle(cornerRadius: Radius.floating))
                        .floatingCard(cornerRadius: Radius.floating)
                        // The tallest the card may be. It takes only what its step needs and
                        // hangs from the top, so the header and its steps hold still while
                        // the card grows or shrinks under them.
                        .frame(height: min(SwarmCanvasMetrics.wizardHeight, max(0, geo.size.height - Space.xxxl * 2)),
                               alignment: .top)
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

// The card itself: a header with the step track, one step at a time in the middle, and
// Back, Next or Start and Cancel along the bottom.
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
    @State private var pageHeight: CGFloat?
    // Why the session's checkout keeps the swarm from starting, read again whenever its
    // files may have changed. Start checks once more, so this only warns ahead.
    @State private var uncommitted: String?
    private typealias Metrics = SwarmCanvasMetrics

    private var installed: [AgentKind] { runner.catalog.availableAgents }
    private var blocked: String? { swarms?.nonGitProjectName(for: session.id) }
    private var locked: Bool { draft.drafting || creating }
    private static let blankBrief = "Say what the team should do."
    private var missing: String? { draft.task.isBlank ? Self.blankBrief : nil }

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
        let narrow = width < Metrics.compact
        VStack(spacing: 0) {
            header
            ScrollView {
                // A ScrollView swaps its direct content without a transition, so the page
                // sits in a stack of its own for the step change to play.
                ZStack(alignment: .topLeading) {
                    page(seats, narrow: narrow)
                        .padding(Space.pane)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        .id(step)
                        .transition(.stepPage(forward: forward, reduceMotion: reduceMotion))
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { fit($0) }
            }
            // The card is as tall as its step, up to the height its host allows. A longer
            // step scrolls.
            .frame(maxHeight: pageHeight)
            footer
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .background(Theme.background)
        .focusBoundary()
        .motion(Motion.reveal, value: draft.refusal)
        .motion(Motion.reveal, value: uncommitted)
        .motion(Motion.control, value: draft.pattern)
        .motion(Motion.control, value: draft.shownWorkers)
        .motion(Motion.control, value: draft.workers == nil)
        .motion(Motion.control, value: draft.verifies)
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
        }
    }

    // MARK: - Steps

    private var briefPage: some View {
        VStack(alignment: .leading, spacing: Space.xl) {
            VStack(alignment: .leading, spacing: Space.sm) {
                SwarmLocation(session: session)
                Text("The swarm gets a coordinator of its own, in its own worktree. This chat stays free.")
                    .font(Typography.detail).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(spacing: Space.md) {
                HStack(spacing: Space.lg) {
                    Text("What should the team do?").font(Typography.body.weight(.semibold))
                    Spacer(minLength: Space.sm)
                    if swarms?.canDraftBrief(for: session.id) == true { draftFromChat }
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
                    // Each brief the agent writes arrives as a whole, not as a hard swap.
                    .id(draft.draftsLanded)
                    .transition(.fadeIn)
                if let offered = draft.offeredBrief {
                    offeredBrief(offered)
                        .transition(.fadeIn)
                }
            }
            .motion(Motion.reveal, value: draft.draftsLanded)
            .motion(Motion.reveal, value: draft.offeredBrief != nil)
            .disabled(locked)
        }
        .onAppear { focused = true }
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
        VStack(alignment: .leading, spacing: Space.xxxl) {
            patterns(across: !narrow)
            VStack(alignment: .leading, spacing: Space.md) {
                Text("Team").font(Typography.body.weight(.semibold))
                SwarmConfiguration(draft: $draft, lead: session.agent, installed: installed, seats: seats,
                                   stacked: narrow)
                    .padding(.horizontal, Space.xl)
                    .cardSurface()
            }
        }
        .disabled(locked)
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

    // What is in the way, or on the last step what the team will cost.
    @ViewBuilder private var footnote: some View {
        HStack(spacing: Space.md) {
            if let problem = blocked.map({ "\($0) is not a Git repository. Run git init there before starting." })
                ?? draft.refusal ?? (step == .team ? uncommitted : nil) {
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
            }
        }
        .accessibilityIdentifier("swarm-wizard-note")
    }

    private struct CheckoutCheck: Equatable {
        var onTeam: Bool
        var busy: Bool
    }

    // The session's agent or a terminal may change files while the dialog is open, so the
    // check runs again when the team step shows, when the session's turn ends and when
    // the app comes back to the front.
    private func checkCheckout() async {
        guard step == .team, !locked, let swarms else { return }
        let found = await swarms.uncommittedWork(in: session.id)?.message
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

    // The card grows or shrinks to the step it shows. Its first height is taken as it
    // is, since the card is still arriving then.
    private func fit(_ height: CGFloat) {
        guard pageHeight != nil, !reduceMotion else {
            pageHeight = height
            return
        }
        withAnimation(Motion.reveal) { pageHeight = height }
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
        draft.refusal = Self.blankBrief
        if !reduceMotion {
            withAnimation(Motion.shake) { refusals += 1 }
        }
        go(to: .brief)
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
                    draft.verifierRepeatsWorkers ? "Uses the same agent as the workers." : "Checks each change before merge.") {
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

    private func row(_ role: Swarm.Role, _ note: String, @ViewBuilder count: () -> some View,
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
                Text(note).font(Typography.detail).foregroundStyle(.secondary)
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
