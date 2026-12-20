import SwiftUI
import StationCore

// A role and its place in join order identify the same seat across the plan and
// both live views. A removed member keeps its place.
struct SwarmCanvasSeat: Identifiable {
    let id: String
    let name: String
    let role: Swarm.Role
    let agent: AgentKind
    let image: NSImage
    let index: Int
    var standing: MemberTile.Standing?
    var status: String
    // When its lane starts, and where it bends back into the trunk or ends.
    var joined: Date? = nil
    var merged: Date? = nil
    var left: Date? = nil
    // The line under its name on its lane: the step a worker's branch has reached, or
    // what a coordinator or verifier is doing.
    var stage: SwarmActivity.Stage? = nil
    var doing = ""
    // What outranks that line while it is true: it waits on the person, or was stopped.
    var hold: String? = nil
    var matchID: String { "\(role.rawValue)-\(index)" }
    var tint: Theme.RailTint {
        switch role {
        case .coordinator: .coordinator
        case .verifier: .verifier
        case .worker: Theme.RailTint.workers[index % Theme.RailTint.workers.count]
        }
    }
    var colour: Color { tint.colour ?? tint.ink }

    @MainActor
    static func team(_ swarm: Swarm, members: SwarmBandMembers, log: SwarmActivity,
                     cursor: String?) -> [Self] {
        var counts: [Swarm.Role: Int] = [:]
        let date = cursor.map { log.events[log.index(of: $0)].date }
        return swarm.seats.compactMap { seat in
            guard let name = seat.member, let head = members.heads[name] else { return nil }
            let member = head.member
            let index = counts[member.role, default: 0]
            counts[member.role] = index + 1
            var state = head.tileStanding
            var status = SwarmSeatState(head, finished: swarm.isFinished).rawValue
            if let date {
                state = .waiting
                status = "Waiting"
                if member.role != .coordinator && member.joinedAt > date {
                    status = "Not joined"
                } else if let merge = member.merged, merge.date <= date {
                    state = .merged
                    status = "Merged"
                } else if let end = member.removedAt, end <= date {
                    state = .gone(merged: false)
                    status = "Stood down"
                } else if log.work.contains(where: { event in
                    guard event.from == name, case .tool(let tool, _) = event.content,
                          let start = tool.startedAt, let end = tool.finishedAt else { return false }
                    return start <= date && date < end
                }) {
                    state = .working
                    status = "Working"
                }
            } else if head.standing == .needsYou {
                status = members.question(for: name)?.request.isQuestion == true ? "Needs you" : "Needs approval"
            } else if head.standing == .working,
                      let latest = log.work.last(where: { $0.from == name }),
                      case .tool(let tool, _) = latest.content, tool.isRunning {
                status = latest.label
            } else if member.stoppedAt != nil && !member.removed {
                status = "Stopped"
            }
            let through = log.index(of: cursor)
            let live = date == nil && !member.removed
            return Self(id: name, name: name.prefix(1).uppercased() + name.dropFirst(),
                        role: member.role, agent: member.agent, image: head.face.image,
                        index: index, standing: state, status: status,
                        joined: member.role == .coordinator ? swarm.createdAt : member.joinedAt,
                        merged: member.merged?.date, left: member.removedAt,
                        stage: member.role == .worker ? log.stage(of: member, through: through) : nil,
                        doing: log.doing(of: member, through: through, finished: swarm.isFinished),
                        hold: live && head.standing == .needsYou ? status
                            : live && member.stoppedAt != nil ? "Stopped" : nil)
        }
    }

    @MainActor
    func head(_ side: CGFloat) -> some View {
        BobbleHead(image: image, colour: colour, role: role.tile, standing: standing, width: side)
            .accessibilityHidden(true)
    }

    // The line under the member's name on its lane.
    @MainActor
    @ViewBuilder var lane: some View {
        if let hold {
            Text(hold).font(Typography.caption).lineLimit(1)
                .foregroundStyle(standing == .needsYou ? Theme.attentionText : Theme.secondaryText)
                .contentTransition(.numericText())
        } else if let stage {
            BranchTracker(stage: stage.title, reached: stage.rawValue, tint: tint)
        } else {
            Text(doing).font(Typography.caption).foregroundStyle(.secondary).lineLimit(1)
                .contentTransition(.numericText())
        }
    }

    @MainActor
    var detail: some View {
        HStack(spacing: Space.xs) {
            switch standing {
            case .working: PulsingDot(colour: Theme.accent, size: SwarmMetrics.stateDot)
            case .needsYou: Image(systemName: "exclamationmark.shield")
            case .merged, .gone(merged: true): Image(systemName: "checkmark.circle")
            case .waiting, .gone(merged: false): Circle().fill(Theme.dotOff).frame(width: Space.sm, height: Space.sm)
            case nil: EmptyView()
            }
            Text(status).lineLimit(1).truncationMode(.tail).contentTransition(.opacity)
        }
        .foregroundStyle(standing == .needsYou ? Theme.attentionText :
                            standing == .working || standing == .merged || standing == .gone(merged: true)
                            ? Theme.accent : Color.secondary)
        .font(Typography.caption)
        .motion(Motion.control, value: standing)
    }
}

struct SwarmSeatPortrait: View {
    let seat: SwarmCanvasSeat
    let size: CGFloat
    let namespace: Namespace.ID
    var picked = false
    var hovering = false
    // Changes each time a post sets off from this member or lands on it.
    var act: UUID? = nil
    // The post that landed was a problem, which shakes the head instead of hopping it.
    var shaken = false
    // The member has just joined, so its head falls onto its lane.
    var drops = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hops = 0
    @State private var shakes = 0

    var body: some View {
        Group {
            if reduceMotion {
                seat.head(size)
            } else {
                seat.head(size)
                    .matchedGeometryEffect(id: seat.matchID, in: namespace)
                    .headActs(hops: hops, shakes: shakes, drops: drops)
                    .landingRings(picked ? hops : nil, colour: seat.colour, cornerRadius: size / 2,
                                  reach: SwarmMetrics.headRingReach)
                    .offset(y: hovering || picked ? -Space.xxs : 0)
            }
        }
        .motion(Motion.hover, value: hovering)
        .onChange(of: picked) { _, active in
            if active && !reduceMotion { hops += 1 }
        }
        .onChange(of: act) { _, flight in
            guard flight != nil, !reduceMotion else { return }
            if shaken { shakes += 1 } else { hops += 1 }
        }
    }
}

// A moment on the timeline that can be opened: a post where it leaves its author, a
// merge where it lands on the trunk, and a request or its answer on the lane of the
// member that asked. The shape says the kind, so it never rests on colour: a merge is a
// diamond, a request is larger and breathes until it is answered.
struct SwarmRouteMark: View {
    let event: SwarmActivity.Event
    let colour: Color
    let selected: Bool
    var lit = false
    var point: (Bool) -> Void = { _ in }
    let open: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focused: Bool
    @State private var hovered = false
    @State private var landed = false

    var body: some View {
        let waiting = event.request != nil
        let merge = event.merge != nil
        let side = waiting ? ControlHeight.lg : merge ? SwarmCanvasMetrics.marker + Space.md : SwarmCanvasMetrics.marker
        let ink = waiting ? Theme.attentionText :
            event.decision.map { $0.allowed ? Theme.dotOnText : Theme.deletion } ??
            (event.post?.kind == .problem ? Theme.deletion : merge ? Theme.dotOn : colour)
        let shape = merge ? AnyShape(SwarmDiamond()) : AnyShape(Circle())
        let fill = merge ? Theme.dotOn : selected ? Theme.accentFill : waiting ? Theme.attentionWash : Theme.card
        Button(action: open) {
            Image(systemName: event.decision.map { $0.allowed ? "checkmark" : "xmark" } ?? event.icon)
                .font(waiting ? Typography.body : Typography.caption.weight(.semibold))
                .foregroundStyle(merge || selected ? Theme.onFill : ink)
                .frame(width: side, height: side)
                .background(fill, in: shape)
                .background(Theme.card, in: shape)
                .overlay(shape.stroke(merge ? Theme.background : ink,
                                      lineWidth: merge ? Space.xxs : SwarmMetrics.threadLine))
                .background(shape.fill(ink.opacity(selected || hovered || lit ? 0.22 : 0)).padding(-Space.xs))
                .contentShape(Circle())
                .motion(Motion.control, value: selected)
                .motion(Motion.hover, value: hovered || lit)
        }
        .buttonStyle(.plain)
        .focused($focused)
        .overlay(FocusRingStroke(focused: focused, cornerRadius: side))
        .hoverLift(hovered)
        .onPointerHover {
            hovered = $0
            point($0)
        }
        .onChange(of: focused) { _, inside in point(inside) }
        .background {
            if waiting {
                BreathingCircle(colour: Theme.attention, restingScale: 0.6, fullScale: 1,
                                restingOpacity: 0.5, fullOpacity: 0)
                    .frame(width: side * 1.7, height: side * 1.7)
            }
        }
        .opacity(landed || reduceMotion ? 1 : 0)
        .onAppear {
            guard !landed else { return }
            withAnimation(reduceMotion ? nil : Motion.pop) { landed = true }
        }
        .accessibilityLabel(event.description)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .appTooltip(String(event.description.prefix(180)), isFocused: focused)
    }
}

// A post on its way along its route: a bead with a short comet tail, and two rings where
// it lands. Only a plain drawing travels. Changing the selected event removes it at once.
struct SwarmHandoff: View {
    let line: WeaveLine
    let colour: Color
    // The rings take the bead's colour unless the landing says something else.
    var ring: Color? = nil
    @State private var progress: CGFloat = 0
    @State private var landed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if !reduceMotion {
            let path = line.path(in: .zero)
            let start = line.from
            ZStack {
                if !landed {
                    Tweened(progress: progress) { share in
                        ZStack {
                            path.trimmedPath(from: max(0, share - PostFlightMetrics.tailShare), to: share)
                                .stroke(colour, style: StrokeStyle(lineWidth: PostFlightMetrics.comet, lineCap: .round))
                            Circle().fill(colour)
                                .frame(width: PostFlightMetrics.bead, height: PostFlightMetrics.bead)
                                .position(path.trimmedPath(from: 0, to: max(share, 0.001)).currentPoint ?? start)
                        }
                        .opacity(share > 0 ? 1 : 0)
                    }
                }
                Color.clear
                    .frame(width: PostFlightMetrics.ring, height: PostFlightMetrics.ring)
                    .landingRings(landed ? 1 : nil, colour: ring ?? colour,
                                  cornerRadius: PostFlightMetrics.ring / 2, reach: PostFlightMetrics.ringReach)
                    .position(line.to)
            }
            .onAppear {
                let distance = hypot(line.to.x - line.from.x, line.to.y - line.from.y) + WeaveMetrics.bulge * 2
                withAnimation(Motion.postFlight(over: distance)) {
                    progress = 1
                } completion: {
                    landed = true
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}
