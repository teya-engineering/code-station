import SwiftUI
import StationCore

// One lane of a plan: a member the team will have, or the workers as a group while the
// coordinator is left to pick how many there are.
struct SwarmPlanLane: Identifiable, Equatable {
    let id: String
    let name: String
    let note: String
    let role: Swarm.Role
    let colour: Color
    // The size of this part of the team is still open.
    var open = false

    static func == (lhs: SwarmPlanLane, rhs: SwarmPlanLane) -> Bool {
        lhs.id == rhs.id && lhs.name == rhs.name && lhs.note == rhs.note && lhs.open == rhs.open
    }
}

// Where the parts of a plan stand along its trunk. The plan has no clock, so its stages
// stand side by side: the brief, the split, the work, the check and the merge, and then
// the same end the finished run has.
struct SwarmPlanLayout: Hashable {
    let width: CGFloat
    // How many worker lines are drawn. A team whose size is open draws a bundle of three
    // on one lane.
    let workers: Int
    let open: Bool
    let verifies: Bool

    private typealias M = SwarmCanvasMetrics
    static let bundle = 3

    init(width: CGFloat, workers: Int?, verifies: Bool) {
        self.width = width
        self.workers = workers ?? Self.bundle
        open = workers == nil
        self.verifies = verifies
    }

    // The lane a worker's line lies on, under the coordinator's.
    func lane(of worker: Int) -> Int { open ? 1 : worker + 1 }
    var verifierLane: Int { open ? 2 : workers + 1 }
    var lanes: Int { (open ? 2 : workers + 1) + (verifies ? 1 : 0) }

    var hub: CGFloat { M.planHub }
    var node: CGFloat { max(hub, width - M.ending) }
    var chat: CGFloat { max(node, width - M.endingHub) }

    private var forkStep: CGFloat { open ? M.planForkStep / 2 : M.planForkStep }

    // Merges stand a fixed step apart while there is room, and close up evenly when a
    // large team or a narrow card leaves less.
    private var mergeStep: CGFloat {
        guard workers > 1 else { return 0 }
        guard !open else { return M.planForkStep / 2 }
        let room = node - M.planMergeLead - M.planCheckLead - fork(workers) - WeaveMetrics.bend * 2
        return min(M.planMergeStep, max(0, room) / CGFloat(workers - 1))
    }

    func fork(_ worker: Int) -> CGFloat { M.planFork + CGFloat(worker) * forkStep }
    func merge(_ worker: Int) -> CGFloat {
        node - M.planMergeLead - CGFloat(workers - 1 - worker) * mergeStep
    }
    func check(_ worker: Int) -> CGFloat { merge(worker) - M.planCheckLead }
    // How far off its lane's line a worker's line lies. Only a bundle spreads, and its
    // first line lies lowest so the three never cross.
    func spread(_ worker: Int) -> CGFloat {
        open ? CGFloat(workers / 2 - worker) * M.planBundle : 0
    }
    var verifierFork: CGFloat { fork(workers) + Space.sm }
    var verifierEnd: CGFloat { node - M.planCheckEnd }

    struct Stage: Hashable {
        let word: String
        let x: CGFloat
    }

    // The words over the plan, each centred over its part.
    var stages: [Stage] {
        let forks = (0..<workers).map(fork) + (verifies ? [verifierFork] : [])
        let merges = (0..<workers).map(merge)
        let checks = (0..<workers).map(check)
        let lastFork = forks.max() ?? M.planFork
        let firstStop = verifies ? checks.min() ?? node : merges.min() ?? node
        var stages = [Stage(word: "Brief", x: hub),
                      Stage(word: "Split", x: forks.reduce(0, +) / CGFloat(max(1, forks.count))),
                      Stage(word: "Work", x: (lastFork + firstStop) / 2)]
        if verifies {
            stages.append(Stage(word: "Check", x: checks.reduce(0, +) / CGFloat(max(1, checks.count)) - Space.xs))
        }
        stages.append(Stage(word: "Merge", x: merges.reduce(0, +) / CGFloat(max(1, merges.count)) + Space.sm))
        return stages
    }
}

// The team as it will run, drawn before it runs: the same lanes, colours and end marks as
// the weave of a live swarm, with every line dashed because nothing has happened yet. It
// is drawn again when the team changes.
struct SwarmPlan<Head: View>: View {
    let lanes: [SwarmPlanLane]
    // Nil while the coordinator picks how many workers there are.
    let workers: Int?
    let verifies: Bool
    let sessions: Int?
    // The swarm is being started, so the trunk's dashes flow.
    var preparing = false
    @ViewBuilder let head: (SwarmPlanLane, CGFloat) -> Head

    private typealias M = SwarmCanvasMetrics

    var body: some View {
        GeometryReader { geo in
            let column = min(M.column, geo.size.width / 3)
            let layout = SwarmPlanLayout(width: max(0, geo.size.width - column), workers: workers, verifies: verifies)
            let shown = CGFloat(min(lanes.count, M.lanesShown))
            VStack(spacing: 0) {
                ruler(layout, column: column)
                MenuContentScrollView(maxHeight: M.planLane * shown, fade: Theme.background) {
                    HStack(alignment: .top, spacing: 0) {
                        names.frame(width: column)
                        weave(layout)
                            .frame(width: layout.width, height: M.planLane * CGFloat(lanes.count), alignment: .topLeading)
                            // The whole plan draws again when the shape of the team changes.
                            .id(layout)
                    }
                }
                .frame(height: M.planLane * shown)
            }
        }
        .frame(height: ControlHeight.lg + M.planLane * CGFloat(min(lanes.count, M.lanesShown)))
        .background(Theme.background)
        .overlay(alignment: .bottom) { Hairline() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Plan")
        .accessibilityValue(spoken)
        .accessibilityIdentifier("swarm-plan")
    }

    private var spoken: String {
        let team = lanes.map { "\($0.name), \($0.note)" }.joined(separator: ". ")
        let stages = verifies ? "Brief, split, work, check, merge, then hand back to chat"
            : "Brief, split, work, merge, then hand back to chat"
        return "\(team). \(stages)."
    }

    private func ruler(_ layout: SwarmPlanLayout, column: CGFloat) -> some View {
        HStack(spacing: 0) {
            HStack(spacing: Space.md) {
                Text("Plan").font(Typography.label)
                Text(sessions.map { counted($0, "session") } ?? "Sized by the coordinator")
                    .font(Typography.caption).foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .contentTransition(.numericText())
                Spacer(minLength: 0)
            }
            .padding(.leading, Space.xl)
            .frame(width: column)
            ZStack(alignment: .topLeading) {
                ForEach(layout.stages, id: \.word) { stage in
                    Text(stage.word).font(Typography.caption.weight(.semibold))
                        .fixedSize()
                        .position(x: stage.x, y: ControlHeight.lg / 2)
                        .transition(.fadeIn)
                }
                Text("Hand back to chat").font(Typography.caption.weight(.semibold))
                    .fixedSize()
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                    .padding(.trailing, Space.lg)
            }
            .frame(width: layout.width, height: ControlHeight.lg)
        }
        .frame(height: ControlHeight.lg)
        .overlay(alignment: .bottom) { Hairline() }
        .motion(Motion.control, value: layout)
        .motion(Motion.control, value: sessions)
    }

    private var names: some View {
        VStack(spacing: 0) {
            ForEach(lanes) { lane in
                HStack(spacing: Space.lg) {
                    head(lane, ControlHeight.md)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(lane.name).font(Typography.label).lineLimit(1)
                        Text(lane.note).font(Typography.caption).foregroundStyle(.secondary).lineLimit(1)
                            .contentTransition(.opacity)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.leading, Space.xl)
                .padding(.trailing, Space.md)
                .frame(height: M.planLane)
                .overlay(alignment: .bottom) { Hairline() }
                .transition(.fadeIn)
            }
        }
        .motion(Motion.reveal, value: lanes.map(\.id))
    }

    private func weave(_ layout: SwarmPlanLayout) -> some View {
        func y(_ lane: Int) -> CGFloat { (CGFloat(lane) + 0.5) * M.planLane }
        let trunk = y(0)
        let lead = lanes.first { $0.role == .coordinator }?.colour ?? Theme.accent
        let checker = lanes.first { $0.role == .verifier }?.colour ?? Theme.accent
        let bend = WeaveMetrics.bend
        func colour(_ worker: Int) -> Color {
            let lane = layout.lane(of: worker)
            return lanes.indices.contains(lane) ? lanes[lane].colour : Theme.accent
        }
        return ZStack(alignment: .topLeading) {
            let line = WeaveLine(kind: .lane, from: CGPoint(x: layout.hub, y: trunk),
                                 to: CGPoint(x: layout.node - M.mergeNode / 2, y: trunk))
            WeaveStroke(line: line, colour: lead, width: WeaveMetrics.lane, pending: true,
                        opacity: WeaveMetrics.trunkOpacity)
            if preparing {
                FlowingDashes(colour: lead, lineWidth: WeaveMetrics.lane, axis: .horizontal)
                    .frame(width: max(0, layout.node - layout.hub), height: WeaveMetrics.lane)
                    .offset(x: layout.hub, y: trunk - WeaveMetrics.lane / 2)
                    .transition(.opacity)
            }
            ForEach(0..<layout.workers, id: \.self) { worker in
                let level = y(layout.lane(of: worker)) + layout.spread(worker)
                let fork = layout.fork(worker), merge = layout.merge(worker)
                let delay = Double(worker) * Motion.wireStep
                let faint = layout.open && worker != layout.workers / 2 ? WeaveMetrics.laneOpacity : 1
                Group {
                    WeaveStroke(line: WeaveLine(kind: .fork, from: CGPoint(x: fork, y: trunk),
                                                to: CGPoint(x: fork + bend, y: level)),
                                colour: colour(worker), width: WeaveMetrics.lane, pending: true,
                                opacity: faint, delay: delay)
                    WeaveStroke(line: WeaveLine(kind: .lane, from: CGPoint(x: fork + bend, y: level),
                                                to: CGPoint(x: max(fork + bend, merge - bend), y: level)),
                                colour: colour(worker), width: WeaveMetrics.lane, pending: true,
                                opacity: faint, delay: delay)
                    WeaveStroke(line: WeaveLine(kind: .merge, from: CGPoint(x: max(fork + bend, merge - bend), y: level),
                                                to: CGPoint(x: merge, y: trunk)),
                                colour: colour(worker), width: WeaveMetrics.lane, pending: true,
                                opacity: faint, delay: delay)
                    if verifies {
                        let floor = y(layout.verifierLane)
                        WeaveStroke(line: WeaveLine(kind: .lane, from: CGPoint(x: layout.check(worker), y: level),
                                                    to: CGPoint(x: layout.check(worker), y: floor)),
                                    colour: checker, pending: true, opacity: WeaveMetrics.laneOpacity * faint,
                                    delay: delay)
                        Circle().fill(Theme.background)
                            .overlay(Circle().strokeBorder(checker, lineWidth: WeaveMetrics.route))
                            .frame(width: Space.md, height: Space.md)
                            .opacity(faint)
                            .position(x: layout.check(worker), y: floor)
                    }
                    SwarmDiamond().fill(Theme.background)
                        .overlay(SwarmDiamond().stroke(colour(worker), lineWidth: WeaveMetrics.lane))
                        .frame(width: Space.lg, height: Space.lg)
                        .opacity(faint)
                        .position(x: merge, y: trunk)
                }
            }
            if verifies {
                let floor = y(layout.verifierLane)
                WeaveStroke(line: WeaveLine(kind: .fork, from: CGPoint(x: layout.verifierFork, y: trunk),
                                            to: CGPoint(x: layout.verifierFork + bend, y: floor)),
                            colour: checker, width: WeaveMetrics.lane, pending: true)
                WeaveStroke(line: WeaveLine(kind: .lane, from: CGPoint(x: layout.verifierFork + bend, y: floor),
                                            to: CGPoint(x: max(layout.verifierFork + bend, layout.verifierEnd), y: floor)),
                            colour: checker, width: WeaveMetrics.lane, pending: true)
            }
            SwarmStartHub().position(x: layout.hub, y: trunk)
            SwarmEnding(node: CGPoint(x: layout.node, y: trunk), chat: CGPoint(x: layout.chat, y: trunk))
        }
        .allowsHitTesting(false)
        .motion(Motion.reveal, value: preparing)
    }
}

// Where a swarm's trunk starts: the swarm's own mark.
struct SwarmStartHub: View {
    var body: some View {
        SwarmMark(colour: Theme.RailTint.swarm.ink, side: Space.xl)
            .frame(width: ControlHeight.sm, height: ControlHeight.sm)
            .background(Theme.swarmPlate, in: Circle())
            .overlay(Circle().stroke(Theme.swarmEdge))
            .accessibilityHidden(true)
    }
}

// Where a swarm's weave ends: the merge node on the trunk, a dashed stub, and the hub of
// the session's chat. A plan and a finished run draw the same three marks, so the end
// reads the same before and after. The hub fills once the result is handed back, and each
// new `arrival` sends a dot along the stub to land on it.
struct SwarmEnding: View {
    let node: CGPoint
    let chat: CGPoint
    var delivered = false
    var arrival: Int? = nil
    // What the marks open. Left nil, they are only drawn.
    var merge: (() -> Void)? = nil
    var openChat: (() -> Void)? = nil

    private typealias M = SwarmCanvasMetrics

    var body: some View {
        let stub = WeaveLine(kind: .lane, from: CGPoint(x: node.x + M.mergeNode / 2, y: node.y),
                             to: CGPoint(x: chat.x - M.chatHub / 2, y: chat.y))
        ZStack(alignment: .topLeading) {
            WeaveStroke(line: stub, colour: Theme.dotOnText, width: WeaveMetrics.lane, pending: !delivered)
            if delivered, let arrival {
                SwarmHandoff(line: stub, colour: Theme.dotOn).id(arrival)
            }
            mark(action: merge, side: M.mergeNode, hint: "View what the swarm merged",
                 label: "Swarm merge", identifier: "swarm-end-merge") {
                Image(systemName: "arrow.triangle.merge").font(Typography.caption)
                    .foregroundStyle(Theme.accent)
                    .frame(width: M.mergeNode, height: M.mergeNode)
                    .background(Theme.card, in: Circle())
                    .overlay(Circle().stroke(Theme.RailTint.coordinator.edge))
            }
            .position(node)
            mark(action: openChat, side: M.chatHub,
                 hint: delivered ? "Show the handover in chat" : "The session's chat, where the result goes",
                 label: "Session chat", identifier: "swarm-end-chat") {
                Image(systemName: "bubble.left").font(Typography.caption)
                    .foregroundStyle(delivered ? Theme.onFill : Theme.accent)
                    .frame(width: M.chatHub, height: M.chatHub)
                    .background(delivered ? Theme.accentFill : Theme.card, in: Circle())
                    .overlay {
                        if !delivered {
                            Circle().stroke(Theme.accent, style: StrokeStyle(lineWidth: WeaveMetrics.route,
                                                                            dash: WeaveMetrics.dash))
                        }
                    }
                    .motion(Motion.control, value: delivered)
            }
            .accessibilityValue(delivered ? "Handed back" : "Pending")
            .position(chat)
        }
    }

    @ViewBuilder
    private func mark(action: (() -> Void)?, side: CGFloat, hint: String, label: String, identifier: String,
                      @ViewBuilder content: () -> some View) -> some View {
        if let action {
            Button(action: action) { content().contentShape(Circle()) }
                .buttonStyle(.plain)
                .controlFocusRing(side)
                .hoverLift()
                .appTooltip(hint)
                .accessibilityLabel(label)
                .accessibilityIdentifier(identifier)
        } else {
            content().accessibilityHidden(true)
        }
    }
}
