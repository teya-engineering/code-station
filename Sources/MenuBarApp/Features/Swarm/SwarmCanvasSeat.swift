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
            return Self(id: name, name: name.prefix(1).uppercased() + name.dropFirst(),
                        role: member.role, agent: member.agent, image: head.face.image,
                        index: index, standing: state, status: status)
        }
    }

    @MainActor
    func head(_ side: CGFloat) -> some View {
        BobbleHead(image: image, colour: colour, role: role.tile, standing: standing, width: side)
            .accessibilityHidden(true)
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hops = 0

    var body: some View {
        Group {
            if reduceMotion {
                seat.head(size)
            } else {
                seat.head(size)
                    .matchedGeometryEffect(id: seat.matchID, in: namespace)
                    .headActs(hops: hops)
                    .landingRings(picked ? hops : nil, colour: seat.colour, cornerRadius: size / 2,
                                  reach: SwarmMetrics.headRingReach)
                    .offset(y: hovering || picked ? -Space.xxs : 0)
            }
        }
        .motion(Motion.hover, value: hovering)
        .onChange(of: picked) { _, active in
            if active && !reduceMotion { hops += 1 }
        }
    }
}

struct SwarmRouteMark: View {
    let event: SwarmActivity.Event
    let colour: Color
    let selected: Bool
    let open: () -> Void

    @FocusState private var focused: Bool
    @State private var hovered = false

    var body: some View {
        let side = event.request == nil ? SwarmCanvasMetrics.marker : ControlHeight.lg
        let ink = event.request != nil ? Theme.attentionText :
            event.post?.kind == .problem ? Theme.deletion : colour
        Button(action: open) {
            Image(systemName: event.icon)
                .font(Typography.label)
                .foregroundStyle(selected ? Theme.onFill : ink)
                .frame(width: side, height: side)
                .background(selected ? Theme.accentFill : Theme.card, in: Circle())
                .overlay(Circle().strokeBorder(ink, lineWidth: SwarmMetrics.threadLine))
                .background(Circle().fill(ink.opacity(selected || hovered ? 0.2 : 0)).padding(-Space.xs))
                .contentShape(Circle())
                .motion(Motion.control, value: selected)
                .motion(Motion.hover, value: hovered)
        }
        .buttonStyle(.plain)
        .focused($focused)
        .overlay(FocusRingStroke(focused: focused, cornerRadius: side))
        .hoverLift(hovered)
        .onPointerHover { hovered = $0 }
        .accessibilityLabel(event.description)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .appTooltip(String(event.description.prefix(180)), isFocused: focused)
    }
}

// Only a plain drawing travels. Changing the selected event removes it immediately.
struct SwarmHandoff: View {
    let path: Path
    let colour: Color
    @State private var progress: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if !reduceMotion {
            Tweened(progress: progress) { share in
                let position = path.trimmedPath(from: 0, to: share).currentPoint
                Image(systemName: "envelope.fill")
                    .font(Typography.body)
                    .foregroundStyle(Theme.onFill)
                    .frame(width: ControlHeight.sm, height: ControlHeight.sm)
                    .background(colour, in: Circle())
                    .position(position ?? .zero)
                    .opacity(share > 0 && share < 1 ? 1 : 0)
            }
            .onAppear { withAnimation(Motion.ring) { progress = 1 } }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}
