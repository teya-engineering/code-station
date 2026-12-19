import SwiftUI
import StationCore

struct SwarmHandoverMap: View {
    let data: SwarmRunData
    let short: Bool
    let show: (SwarmEvidence) -> Void
    let chat: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focused: String?
    @State private var pointed: String?
    @State private var replay = 0
    @State private var arrival = 0

    private typealias M = HandoverMetrics
    private var swarm: Swarm { data.swarm }
    private var delivered: Bool { swarm.handedBackAt != nil }

    var body: some View {
        let seats = data.seats.filter { $0.role == .worker } + data.seats.filter { $0.role != .worker }
        let height = (short ? M.shortMap : M.map) + CGFloat(max(0, seats.count - 3)) * M.spacing
        GeometryReader { geo in
            let width = geo.size.width
            let compact = width < M.compact
            let small = width < M.small
            let hasMerge = !compact && swarm.mergedTotal != nil
            let centre = height / 2 - Space.xs
            let source = CGPoint(x: max(ControlHeight.xl, width * M.source), y: centre)
            let target = CGPoint(x: width - source.x, y: centre)
            let merge = CGPoint(x: width * M.merge, y: centre)
            let team = hasMerge ? width * M.team : width / 2
            let pill = small ? M.smallPill : width < M.columns ? M.shortPill : min(M.pill, width / 4)
            let left = (team - pill / 2 - source.x) * M.junction
            let split = CGPoint(x: source.x + left, y: centre)
            let join = CGPoint(x: (hasMerge ? merge.x : target.x) - left, y: centre)
            let last = WeaveLine(kind: .lane, from: hasMerge ? merge : join, to: target)
            let step = min(M.spacing, (height - ControlHeight.lg * 2) / CGFloat(max(1, seats.count - 1)))
            ZStack(alignment: .topTrailing) {
                WeaveGrid()
                Group {
                    WeaveStroke(line: .init(kind: .lane, from: source, to: split),
                                colour: Theme.RailTint.coordinator.ink, width: WeaveMetrics.lane)
                    ForEach(Array(seats.enumerated()), id: \.element.id) { index, seat in
                        let y = centre + (CGFloat(index) - CGFloat(seats.count - 1) / 2) * step
                        let line = WeaveLine(kind: .branch(through: CGPoint(x: team, y: y), width: pill),
                                             from: split, to: join)
                        let lit = (pointed ?? focused) == seat.id
                        WeaveStroke(line: line, colour: seat.colour, width: WeaveMetrics.lane, lit: lit,
                                    opacity: lit || pointed == nil ? 1 : WeaveMetrics.laneOpacity)
                        if replay > 0 || lit {
                            SwarmHandoff(line: line, colour: seat.colour).id(replay)
                        }
                    }
                    if hasMerge {
                        WeaveStroke(line: .init(kind: .lane, from: join, to: merge),
                                    colour: Theme.RailTint.coordinator.ink, width: WeaveMetrics.lane)
                        Image(systemName: "chevron.right").font(Typography.label)
                            .foregroundStyle(Theme.dotOnText)
                            .position(x: (merge.x + target.x) / 2, y: centre)
                    }
                    WeaveStroke(line: last, colour: Theme.dotOnText, width: WeaveMetrics.lane, pending: !delivered)
                    if delivered, arrival > 0 {
                        SwarmHandoff(line: last, colour: Theme.dotOn).id(arrival)
                    }
                    if !compact {
                        WeaveBead(colour: Theme.dotOn, filled: true).position(split)
                        WeaveBead(colour: Theme.dotOn, filled: true).position(join)
                    }
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                hub(swarm.label, at: source, compact: compact, action: { show(.brief) }) {
                    SwarmMark(colour: Theme.RailTint.swarm.ink, side: ControlHeight.md)
                        .frame(width: M.node, height: M.node)
                        .background(Theme.swarmPlate, in: Circle())
                        .overlay(Circle().stroke(Theme.swarmEdge))
                } detail: {
                    Text("Started \(swarm.createdAt, format: .dateTime.hour().minute())")
                }
                ForEach(Array(seats.enumerated()), id: \.element.id) { index, seat in
                    member(seat, width: pill)
                        .position(x: team, y: centre + (CGFloat(index) - CGFloat(seats.count - 1) / 2) * step)
                }
                if hasMerge, let total = swarm.mergedTotal {
                    hub("Swarm merge", at: merge, compact: false, action: { show(.diff()) }) {
                        Image(systemName: "arrow.triangle.merge").font(Typography.title)
                            .foregroundStyle(Theme.accent)
                            .frame(width: M.member, height: M.member)
                            .background(Theme.card, in: Circle())
                            .overlay(Circle().stroke(Theme.RailTint.coordinator.edge))
                    } detail: {
                        DiffPair(added: total.added, removed: total.removed, size: Typography.Size.detail)
                    }
                }
                hub("Session chat", at: target, compact: compact, action: chat) {
                    Image(systemName: "bubble.left.and.bubble.right").font(Typography.display)
                        .foregroundStyle(delivered ? Theme.onFill : Theme.accent)
                        .frame(width: M.node, height: M.node)
                        .background(delivered ? Theme.accentFill : Theme.card, in: Circle())
                        .overlay {
                            if !delivered {
                                Circle().stroke(Theme.accent, style: StrokeStyle(lineWidth: WeaveMetrics.route,
                                                                                dash: WeaveMetrics.dash))
                            }
                        }
                        .overlay(alignment: .bottomTrailing) {
                            if delivered {
                                Image(systemName: "checkmark").font(Typography.micro)
                                    .foregroundStyle(Theme.onFill)
                                    .frame(width: ControlHeight.xs, height: ControlHeight.xs)
                                    .background(Theme.dotOn, in: Circle())
                                    .overlay(Circle().stroke(Theme.card, lineWidth: Space.xxs))
                                    .offset(x: Space.xs, y: Space.xxs)
                                    .transition(.fadeIn)
                            }
                        }
                } detail: {
                    if let date = swarm.handedBackAt {
                        Text("Received \(date, format: .dateTime.hour().minute())")
                    } else {
                        Text("Pending")
                    }
                }
                .accessibilityValue(delivered ? "Handed back" : "Pending")
                HStack(spacing: Space.xs) {
                    if !compact, let end = data.log.events.last?.date {
                        Label(SwarmActivity.span(end.timeIntervalSince(swarm.createdAt)), systemImage: "clock")
                            .font(Typography.caption).foregroundStyle(.secondary)
                    }
                    GlyphButton(icon: "arrow.counterclockwise", side: ControlHeight.sm) {
                        if reduceMotion {
                            VoiceOver.announce(delivered ? "Handed back to chat" : "Handover pending")
                        } else {
                            replay += 1
                        }
                    }
                    .controlFocusRing()
                    .appTooltip("Replay handover").accessibilityLabel("Replay handover")
                }
                .padding(Space.md)
            }
            .background {
                LinearGradient(colors: [Theme.RailTint.swarm.wash, .clear, Theme.RailTint.coordinator.wash],
                               startPoint: .leading, endPoint: .trailing)
            }
            .clipShape(RoundedRectangle(cornerRadius: Radius.floating))
            .cardSurface(cornerRadius: Radius.floating)
            .motion(Motion.control, value: delivered)
            .onChange(of: delivered) { _, done in
                if done && !reduceMotion { arrival += 1 }
            }
            .task(id: replay) {
                guard replay > 0, delivered, !reduceMotion else { return }
                try? await Task.sleep(for: .seconds(Motion.postFlightDuration(over: join.x - split.x)))
                if !Task.isCancelled { arrival += 1 }
            }
        }
        .frame(height: height)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("How \(swarm.label) reaches the session")
    }

    private func hub(_ title: String, at point: CGPoint, compact: Bool, action: @escaping () -> Void,
                     @ViewBuilder mark: () -> some View, @ViewBuilder detail: () -> some View) -> some View {
        Button(action: action) {
            mark()
                .padding(Space.xs)
                .background(Theme.field, in: Circle())
                .overlay(alignment: .top) {
                    VStack(spacing: Space.xxs) {
                        Text(title).font(compact ? Typography.caption.weight(.semibold) : Typography.body.weight(.semibold))
                        if !compact { detail().font(Typography.caption).foregroundStyle(.secondary) }
                    }
                    .lineLimit(1)
                    .frame(width: compact ? ControlHeight.xl * 2 : M.label)
                    .offset(y: Theme.headerHeight + Space.xs)
                }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .controlFocusRing(M.node)
        .hoverLift()
        .position(point)
    }

    private func member(_ seat: SwarmCanvasSeat, width: CGFloat) -> some View {
        let verdict = swarm.verdict(from: seat.id)
        let merge = swarm.member(named: seat.id)?.merged
        let status = switch seat.role {
        case .coordinator: swarm.report == nil ? "No report" : "Report"
        case .verifier: verdict?.kind == .signOff ? "Signed off" : verdict == nil ? "No verdict" : "Problem"
        case .worker: merge.map { counted($0.commits, "commit") } ?? "Stood down"
        }
        let small = width <= M.smallPill
        let compact = width <= M.shortPill
        let lit = pointed == seat.id || focused == seat.id
        return Button {
            if seat.role == .coordinator, swarm.report != nil { show(.report) }
            else { show(.member(seat)) }
        } label: {
            HStack(spacing: compact ? Space.xs : Space.md) {
                BobbleHead(image: seat.image, colour: seat.colour, role: seat.role.tile,
                           standing: nil, width: compact ? ControlHeight.sm : ControlHeight.lg)
                    .accessibilityHidden(true)
                let layout = small ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
                    : AnyLayout(HStackLayout(spacing: Space.xs))
                layout {
                    Text(seat.name).font(compact ? Typography.label : Typography.body.weight(.semibold))
                    if !small { Spacer(minLength: 0) }
                    HStack(spacing: Space.xs) {
                        if !compact {
                            Image(systemName: seat.role == .coordinator ? "doc.text" :
                                    seat.role == .worker ? "point.topleft.down.to.point.bottomright.curvepath" :
                                    verdict?.kind == .signOff ? "checkmark" : "shield")
                        }
                        Text(status)
                    }
                    .font(compact ? Typography.caption : Typography.detail)
                    .foregroundStyle(seat.tint.ink)
                    .fixedSize()
                }
            }
            .lineLimit(1)
            .padding(.leading, Space.xs)
            .padding(.trailing, compact ? Space.md : Space.lg)
            .frame(width: width, height: M.member)
            .background(Theme.card, in: Capsule())
            .overlay(Capsule().stroke(lit ? seat.colour : seat.tint.edge))
            .contentShape(Capsule())
            .motion(Motion.hover, value: lit)
        }
        .buttonStyle(.plain)
        .focused($focused, equals: seat.id)
        .overlay(FocusRingStroke(focused: focused == seat.id, cornerRadius: M.member))
        .onPointerHover { inside in
            if inside { pointed = seat.id } else if pointed == seat.id { pointed = nil }
        }
        .hoverLift()
        .accessibilityLabel("\(seat.name), \(seat.role.rawValue), \(status)")
    }
}
