import SwiftUI

// How far the run that plays when a swarm starts has got. Each count going up plays one
// step once: the task dropping into the coordinator, the briefs going out, and the
// verifier hearing back.
struct SwarmLaunchRun: Equatable {
    var drops = 0
    var leadRings = 0
    var briefs = 0
    // How many worker slots their brief has reached.
    var briefed = 0
    var reports = 0
    var checkerRings = 0
}

// The team as it would stand, and the place it is shaped. Each role is one row: its name,
// its tiles and its agent. The worker tiles are the count: the slot clicked is the last
// worker, and Auto hands the count back to the coordinator. Wires tie the tiles together,
// and a dot runs down them once each time the team changes.
struct SwarmLaunchTeam: View {
    @Binding var draft: SwarmLaunchDraft
    let lead: AgentKind
    let installed: [AgentKind]
    let baseBranch: String?
    // There is a task to hand over, which draws the wire from its field to the coordinator.
    let hasTask: Bool
    let run: SwarmLaunchRun

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var slotsFocused: Bool
    // The team has taken its places, a beat after the panel opened.
    @State private var landed = false
    @State private var hoveredSlot: Int?
    @State private var pulses = 0
    @State private var verifierRings = 0

    // Where things stand in the diagram, from its top leading corner.
    private enum Place {
        static let centre = SwarmMetrics.launchDiagram / 2
        static let height = row(2) + SwarmMetrics.launchRow / 2
        static let lead = CGPoint(x: centre, y: row(0))
        static let checker = CGPoint(x: centre, y: row(2))
        static let slots = 1...SwarmMetrics.launchSlots
        static let slotsWidth = SwarmMetrics.launchSlotStep * CGFloat(SwarmMetrics.launchSlots)

        static func row(_ index: Int) -> CGFloat {
            CGFloat(index) * SwarmMetrics.launchRowStep + SwarmMetrics.launchRow / 2
        }

        static func slot(_ number: Int) -> CGPoint {
            let fromMiddle = CGFloat(number) - CGFloat(SwarmMetrics.launchSlots + 1) / 2
            return CGPoint(x: centre + fromMiddle * SwarmMetrics.launchSlotStep, y: row(1))
        }

        static func brief(to number: Int) -> Wire {
            let slot = slot(number)
            return Wire(from: CGPoint(x: lead.x, y: lead.y + SwarmMetrics.leadTile / 2),
                        to: CGPoint(x: slot.x, y: slot.y - SwarmMetrics.tile / 2))
        }

        static func report(from number: Int) -> Wire {
            let slot = slot(number)
            return Wire(from: CGPoint(x: slot.x, y: slot.y + SwarmMetrics.tile / 2),
                        to: CGPoint(x: checker.x, y: checker.y - SwarmMetrics.tile / 2))
        }

        // The wire the task comes down, from the field above the card to the coordinator.
        static let feedX = Space.xl + SwarmMetrics.launchNameLane + Space.lg + centre
        static let feed = Wire(from: CGPoint(x: feedX, y: -Space.lg),
                               to: CGPoint(x: feedX, y: Space.lg + lead.y - SwarmMetrics.leadTile / 2))
    }

    private var isIdle: Bool { run == SwarmLaunchRun() }
    // The slots that stand for a worker: the ones asked for, or all of them while the
    // coordinator decides.
    private var staffed: ClosedRange<Int> { 1...(draft.workers ?? SwarmMetrics.launchSlots) }
    // The count a click on the slot under the pointer would give.
    private var aim: Int? {
        guard isIdle, let hoveredSlot else { return nil }
        return max(hoveredSlot, Swarm.TeamHints.workerChoices.lowerBound)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            HStack(alignment: .top, spacing: Space.lg) {
                names
                    .frame(width: SwarmMetrics.launchNameLane, alignment: .leading)
                diagram
                agents
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            strip
        }
        .padding(.horizontal, Space.xl)
        .padding(.top, Space.lg)
        .padding(.bottom, Space.md)
        .surface(Theme.sunken, cornerRadius: Radius.card, border: Theme.hairline)
        .overlay(alignment: .topLeading) { feed }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Team")
        .task {
            // The tiles land after the panel's sections have risen into place.
            if !reduceMotion { try? await Task.sleep(for: .seconds(Motion.revealDuration)) }
            landed = true
            pulses += 1
        }
        .onChange(of: draft.hints) { pulses += 1 }
    }

    // MARK: - Names

    private var names: some View {
        rows {
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text("Coordinator").font(Typography.label)
                Text("this session")
                    .font(Typography.caption)
                    .foregroundStyle(.secondary)
            }
        } workers: {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text("Workers").font(Typography.label)
                ChoicePill(title: "Auto", selected: draft.workers == nil, icon: "sparkle") {
                    draft.toggleAuto()
                }
                .accessibilityLabel("Let the coordinator pick how many workers")
            }
        } verifier: {
            VStack(alignment: .leading, spacing: Space.xxs) {
                HStack(spacing: Space.md) {
                    Text("Verifier").font(Typography.label)
                    // The word beside the switch names it, so it draws no label.
                    Toggle(isOn: $draft.verifies) { EmptyView() }
                        .toggleStyle(.appSwitch)
                        .fixedSize()
                        .accessibilityLabel("Add a verifier")
                }
                Text(draft.verifierCaption)
                    .font(Typography.caption)
                    .foregroundStyle(draft.verifierRepeatsWorkers
                                     ? AnyShapeStyle(Theme.attentionText) : AnyShapeStyle(.secondary))
                    .lineLimit(1)
                    .contentTransition(.opacity)
                    .motion(Motion.reveal, value: draft.verifierCaption)
            }
        }
    }

    // MARK: - Agents

    private var agents: some View {
        rows {
            // The coordinator keeps the agent this session runs on, so there is nothing to pick.
            HStack(spacing: Space.sm + 1) {
                AgentSquare(colour: lead.tint)
                Text(lead.title)
                    .font(Typography.label)
                    .lineLimit(1)
            }
            .padding(.leading, Space.md + Space.xxs)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("The coordinator runs on \(lead.title)")
        } workers: {
            AgentPickPill(agent: draft.agent, installed: installed, label: "Pick the agent the workers run on") {
                draft.agent = $0
                draft.refusal = nil
            }
        } verifier: {
            AgentPickPill(agent: draft.verifierAgent, installed: installed,
                          label: "Pick the agent the verifier runs on") {
                draft.verifierAgent = $0
                draft.refusal = nil
            }
            .disabled(!draft.verifies)
            .opacity(draft.verifies ? 1 : 0.38)
            .motion(Motion.control, value: draft.verifies)
        }
    }

    // One lane of the card: a row for each role, level with that role's tiles.
    private func rows(@ViewBuilder coordinator: () -> some View, @ViewBuilder workers: () -> some View,
                      @ViewBuilder verifier: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: SwarmMetrics.launchRowStep - SwarmMetrics.launchRow) {
            coordinator().frame(height: SwarmMetrics.launchRow)
            workers().frame(height: SwarmMetrics.launchRow)
            verifier().frame(height: SwarmMetrics.launchRow)
        }
    }

    // MARK: - Diagram

    private var diagram: some View {
        ZStack(alignment: .topLeading) {
            ForEach(Place.slots, id: \.self) { number in
                WireLine(wire: Place.brief(to: number), look: wireLook(number), delay: turn(number))
                WireLine(wire: Place.report(from: number), look: draft.verifies ? wireLook(number) : .hidden,
                         delay: turn(number))
            }
            WirePulse(trigger: pulses, runs: isIdle ? teamRuns(after: Motion.controlDuration) : [])
            WirePulse(trigger: run.briefs, runs: briefRuns(after: 0))
            WirePulse(trigger: run.reports, runs: reportRuns(after: 0))

            leadTile.position(Place.lead)
            slots.position(x: Place.centre, y: Place.row(1))
            checkerTile.position(Place.checker)
        }
        .frame(width: SwarmMetrics.launchDiagram, height: Place.height)
    }

    private func wireLook(_ number: Int) -> WireLine.Look {
        guard landed else { return .hidden }
        guard let workers = draft.workers else { return .dotted }
        return number <= workers ? .solid : .hidden
    }

    // Tiles and wires that arrive together take turns, left to right.
    private func turn(_ number: Int) -> TimeInterval {
        Double(number - 1) * Motion.wireStep
    }

    private func briefRuns(after wait: TimeInterval) -> [WirePulse.Run] {
        staffed.map {
            WirePulse.Run(id: $0, wire: Place.brief(to: $0), colour: draft.agent.tint, delay: wait + turn($0))
        }
    }

    private func reportRuns(after wait: TimeInterval) -> [WirePulse.Run] {
        guard draft.verifies else { return [] }
        return staffed.map {
            WirePulse.Run(id: -$0, wire: Place.report(from: $0), colour: draft.verifierAgent.tint,
                          delay: wait + turn($0))
        }
    }

    // A change to the team runs once down every wire: out to the workers, then on to the
    // verifier.
    private func teamRuns(after wait: TimeInterval) -> [WirePulse.Run] {
        briefRuns(after: wait) + reportRuns(after: wait + Motion.wireRunDuration)
    }

    private var leadTile: some View {
        MemberTile(colour: lead.tint, role: .lead)
            .scaleEffect(landed ? 1 : 0.5)
            .opacity(landed ? 1 : 0)
            .motion(Motion.pop, value: landed)
            .landingRings(run.leadRings > 0 ? run.leadRings : nil, colour: lead.tint,
                          cornerRadius: Radius.card, reach: 2.1)
    }

    // The worker slots are one control: click a slot, or move along them with the arrow
    // keys. Left from the smallest team goes back to Auto.
    private var slots: some View {
        HStack(spacing: 0) {
            ForEach(Place.slots, id: \.self) { number in
                WorkerSlot(number: number, tint: draft.agent.tint, look: slotLook(number),
                           working: draft.workers != nil && run.briefed >= number,
                           briefed: run.briefed >= number,
                           breathes: landed && isIdle,
                           turn: turn(number)) {
                    draft.pickSlot(number)
                }
                .onPointerHover { inside in
                    if inside { hoveredSlot = number } else if hoveredSlot == number { hoveredSlot = nil }
                }
            }
        }
        .frame(width: Place.slotsWidth, height: SwarmMetrics.launchRow)
        .opacity(landed ? 1 : 0)
        .motion(Motion.reveal, value: landed)
        .motion(Motion.hover, value: hoveredSlot)
        .overlay { FocusRingStroke(focused: slotsFocused, cornerRadius: Radius.control) }
        .focusable()
        .focused($slotsFocused)
        .focusEffectDisabled()
        .onKeyPress(.rightArrow) { step(1) }
        .onKeyPress(.upArrow) { step(1) }
        .onKeyPress(.leftArrow) { step(-1) }
        .onKeyPress(.downArrow) { step(-1) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Number of workers")
        .accessibilityValue(draft.workers.map { "\($0) workers" } ?? "The coordinator decides")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: _ = step(1)
            case .decrement: _ = step(-1)
            @unknown default: break
            }
        }
    }

    private func slotLook(_ number: Int) -> WorkerSlot.Look {
        let filled = landed && number <= (draft.workers ?? 0)
        if let aim {
            if filled { return number > aim ? .dimmed : .filled }
            if number <= aim { return .previewed }
        }
        if filled { return .filled }
        return draft.workers == nil ? .undecided : .open
    }

    private func step(_ by: Int) -> KeyPress.Result {
        draft.stepWorkers(by)
        return .handled
    }

    // The verifier's tile is a second way to flip its switch. The switch is the one that
    // carries the name and the keyboard, so the tile stays out of both.
    private var checkerTile: some View {
        let shown = landed && draft.verifies
        let rings = verifierRings + run.checkerRings
        return CheckerSlot(tint: draft.verifierAgent.tint, shown: shown) {
            draft.verifies.toggle()
        }
        .opacity(landed ? 1 : 0)
        .motion(Motion.reveal, value: landed)
        .landingRings(rings > 0 ? rings : nil, colour: draft.verifierAgent.tint,
                      cornerRadius: SwarmMetrics.tile / 2, reach: 2.1)
        .onChange(of: draft.verifies) { _, verifies in
            if verifies { verifierRings += 1 }
        }
    }

    // MARK: - The task's wire

    private var feed: some View {
        let fed = landed && hasTask
        return ZStack(alignment: .topLeading) {
            WireLine(wire: Place.feed, look: fed ? .solid : .hidden)
            WirePulse(trigger: run.drops, runs: [WirePulse.Run(id: 0, wire: Place.feed, colour: lead.tint)])
        }
    }

    // MARK: - Strip

    // The two facts worth knowing before the team exists: where each worker's worktree
    // forks from, and what the team costs.
    private var strip: some View {
        let sessions = draft.hints.sessions
        return VStack(spacing: Space.md) {
            Divider().overlay(Theme.hairline)
            HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
                Image(systemName: "arrow.triangle.branch")
                    .font(Typography.caption)
                    .foregroundStyle(.tertiary)
                Text(baseBranch == nil ? "Each worker forks this session's checkout" : "Each worker forks")
                    .font(Typography.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize()
                if let baseBranch {
                    Text(baseBranch)
                        .font(Typography.data)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: Space.md)
                HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
                    if let sessions {
                        Text("\(sessions)")
                            .font(Typography.title)
                            .contentTransition(.numericText(value: Double(sessions)))
                            .transition(.fadeIn)
                    }
                    Text(sessions == nil ? "One session per member" : "sessions at once")
                        .font(Typography.caption)
                        .foregroundStyle(.secondary)
                        .contentTransition(.opacity)
                }
                .fixedSize()
                .motion(Motion.control, value: sessions)
                .accessibilityElement(children: .combine)
            }
            // The figure is taller than the words it replaces, and the card must not grow for it.
            .frame(height: ControlHeight.sm)
        }
    }
}

// One worker slot. Empty, it is a dashed place a worker could stand in. Filled, it is
// that worker's tile, numbered. Under the pointer, the slots up to it show the team a
// click would give, and the tiles past it dim.
private struct WorkerSlot: View {
    enum Look: Equatable {
        // Empty while the count is picked by hand, or while the coordinator picks it.
        case open, undecided
        // Empty, and inside the team a click would give.
        case previewed
        case filled
        // Filled, and outside the team a click would give.
        case dimmed
    }

    let number: Int
    let tint: Color
    let look: Look
    // The worker has its brief and has started, which puts the working dot on its tile.
    let working: Bool
    let briefed: Bool
    let breathes: Bool
    let turn: TimeInterval
    let pick: () -> Void

    @State private var hovering = false

    private var filled: Bool { look == .filled || look == .dimmed }

    var body: some View {
        Button(action: pick) {
            ZStack {
                ghost
                    .opacity(filled ? 0 : 1)
                // The tile holds a working dot that AppKit draws, so it rises into place
                // and is never scaled.
                MemberTile(colour: tint, role: .worker, mark: "\(number)", standing: working ? .working : nil)
                    .opacity(look == .filled ? 1 : look == .dimmed ? 0.3 : 0)
                    .offset(y: filled ? (hovering ? -Space.xxs : 0) : Space.xs)
            }
            .keyframeAnimator(initialValue: CGFloat(0), trigger: briefed) { tile, lift in
                tile.offset(y: lift)
            } keyframes: { _ in
                SpringKeyframe(-SwarmMetrics.launchHop, duration: Motion.popDuration * 0.4)
                SpringKeyframe(0, duration: Motion.popDuration * 0.6)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onPointerHover { hovering = $0 }
        .motion(filled ? Motion.pop.delay(turn) : Motion.leave, value: filled)
        .motion(Motion.hover, value: look)
        .motion(Motion.hover, value: hovering)
        // A change of agent runs along the tiles, one a step after the other.
        .motion(Motion.control.delay(Double(number - 1) * Motion.stagger), value: tint)
        .accessibilityLabel("\(max(number, Swarm.TeamHints.workerChoices.lowerBound)) workers")
        .accessibilityAddTraits(look == .filled ? .isSelected : [])
        // The first slot gives the same team as the second, so it is not read out twice.
        .accessibilityHidden(number < Swarm.TeamHints.workerChoices.lowerBound)
    }

    @ViewBuilder private var ghost: some View {
        switch look {
        case .previewed:
            face("\(number)", ink: tint)
                .dashedSlot(tint, filled: true)
        case .undecided:
            // The open slots breathe in a wave while the coordinator has the count.
            Breathing(active: breathes, delay: Double(number - 1) * Motion.ghostStep * 2) {
                face("?", ink: tint)
                    .dashedSlot(tint.opacity(0.6))
            }
        case .open, .filled, .dimmed:
            face("+", ink: Color.secondary)
                .dashedSlot(Theme.settingsBorder)
        }
    }

    private func face(_ mark: String, ink: Color) -> some View {
        Text(mark)
            .font(.mono(Typography.Size.micro, .semibold))
            .foregroundStyle(ink)
            .frame(width: SwarmMetrics.tile, height: SwarmMetrics.tile)
    }
}

// The verifier's place in the diagram: its round tile while there is one, and a dashed
// ring with a tick while there is not.
private struct CheckerSlot: View {
    let tint: Color
    let shown: Bool
    let toggle: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: toggle) {
            ZStack {
                Image(systemName: "checkmark")
                    .font(Typography.micro)
                    .foregroundStyle(hovering ? tint : Color.secondary)
                    .frame(width: SwarmMetrics.tile, height: SwarmMetrics.tile)
                    .dashedSlot(hovering ? tint : Theme.settingsBorder, cornerRadius: SwarmMetrics.tile / 2,
                                filled: hovering)
                    .opacity(shown ? 0 : 1)
                MemberTile(colour: tint, role: .checker)
                    .scaleEffect(shown ? 1 : 0.5)
                    .opacity(shown ? 1 : 0)
            }
            .hoverLift(hovering, amount: Motion.smallLift)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onPointerHover { hovering = $0 }
        .motion(shown ? Motion.pop : Motion.leave, value: shown)
        .motion(Motion.hover, value: hovering)
        .motion(Motion.control, value: tint)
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
