import SwiftUI

struct SwarmMapMember: Identifiable {
    let head: SwarmHeads.Head
    let activity: String
    var changes: String?
    var id: String { head.member.name }
}

struct SwarmMapPulse: Hashable {
    var from: String
    var to: [String]
    var serial: Int
    var postNumber: Int? = nil
}

// Geometry is shared by the accessible cards and the paths behind them. Large teams
// become rows, so adding a member never puts one card on top of another.
struct SwarmMapLayout: Equatable {
    let width: CGFloat
    let count: Int

    var spatial: Bool { width >= SwarmMetrics.mapWideWidth && count <= SwarmMetrics.mapSpatialLimit }
    var columns: Int { width < SwarmMetrics.mapCardWidth * 2 + Space.xxxl * 2 ? 1 : 2 }
    var rows: Int { max(1, (count + (spatial ? 1 : columns - 1)) / (spatial ? 2 : columns)) }
    var cardWidth: CGFloat {
        spatial ? SwarmMetrics.mapCardWidth : max(0, (width - Space.xl * CGFloat(columns + 1)) / CGFloat(columns))
    }
    var height: CGFloat {
        if spatial {
            return max(SwarmMetrics.mapHeight, CGFloat(rows) * (SwarmMetrics.mapCardHeight + SwarmMetrics.mapRowGap))
        }
        return SwarmMetrics.mapCompactCoreRoom + CGFloat(rows) * (SwarmMetrics.mapCardHeight + Space.lg) + Space.xl
    }
    var core: CGPoint {
        CGPoint(x: width / 2, y: spatial ? height / 2 : SwarmMetrics.mapCompactCoreRoom / 2)
    }
    func member(_ index: Int) -> CGPoint {
        if spatial {
            let row = index / 2
            let usedHeight = CGFloat(rows) * SwarmMetrics.mapCardHeight + CGFloat(rows - 1) * SwarmMetrics.mapRowGap
            return CGPoint(x: index.isMultiple(of: 2) ? SwarmMetrics.mapEdge + cardWidth / 2
                : width - SwarmMetrics.mapEdge - cardWidth / 2,
                           y: (height - usedHeight) / 2 + SwarmMetrics.mapCardHeight / 2
                + CGFloat(row) * (SwarmMetrics.mapCardHeight + SwarmMetrics.mapRowGap))
        }
        return CGPoint(x: Space.xl + cardWidth / 2 + CGFloat(index % columns) * (cardWidth + Space.xl),
                       y: SwarmMetrics.mapCompactCoreRoom + SwarmMetrics.mapCardHeight / 2
            + CGFloat(index / columns) * (SwarmMetrics.mapCardHeight + Space.lg))
    }
}

struct SwarmCoordinationMap: View {
    let members: [SwarmMapMember]
    @Binding var selected: String?
    let moving: Bool
    var working = true
    let pulse: SwarmMapPulse?
    var entrance = 0
    var reducedMotion = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var motionOff: Bool { reduceMotion || reducedMotion }
    @State private var width = SwarmMetrics.mapWideWidth
    @State private var arrived = false
    @State private var pointer: CGPoint?
    @FocusState private var coordinatorFocused: Bool

    private var team: [SwarmMapMember] { members.filter { $0.head.member.role != .coordinator } }

    var body: some View {
        let layout = SwarmMapLayout(width: width, count: team.count)
        ZStack(alignment: .topLeading) {
            if layout.spatial {
                SwarmCoordinationRoutes(layout: layout, members: team, selected: selected,
                                        pulse: pulse, moving: moving && !motionOff, entrance: entrance)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            if let lead = members.first(where: { $0.head.member.role == .coordinator }) {
                coordinator(lead)
                    .offset(x: motionOff || !moving ? 0 : depth(in: layout).width,
                            y: motionOff || !moving ? 0 : depth(in: layout).height)
                    .position(layout.core)
            }
            ForEach(Array(team.enumerated()), id: \.element.id) { index, member in
                SwarmMapCard(member: member, selected: selected == member.id,
                             plays: pulse.map { $0.from == member.id || $0.to.contains(member.id) ? $0.serial : 0 } ?? 0) {
                    selected = selected == member.id ? nil : member.id
                }
                .frame(width: layout.cardWidth, height: SwarmMetrics.mapCardHeight)
                .opacity(selected == nil || selected == member.id ? 1 : SwarmMetrics.mapMutedOpacity)
                .offset(y: arrived || motionOff || !moving ? 0 : Space.lg)
                .opacity(arrived || motionOff || !moving ? 1 : 0)
                .motion(Motion.arrive.delay(Motion.stagger * Double(min(index, Arrivals.limit))), value: arrived)
                .position(layout.member(index))
            }
        }
        .frame(height: layout.height)
        .frame(maxWidth: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .task(id: entrance) {
            guard !motionOff, moving else { arrived = true; return }
            arrived = false
            await Task.yield()
            guard !Task.isCancelled else { return }
            arrived = true
        }
        .onChange(of: moving) { _, moving in if !moving { arrived = true } }
        .onPointerMove { pointer = $0 }
        .motion(Motion.hover, value: pointer == nil)
        .motion(Motion.hover, value: selected)
        .environment(\._accessibilityReduceMotion, motionOff || !moving)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Team map")
    }

    private func depth(in layout: SwarmMapLayout) -> CGSize {
        guard let pointer, width > 0, layout.height > 0 else { return .zero }
        return CGSize(width: (pointer.x / width - 0.5) * Space.sm,
                      height: (pointer.y / layout.height - 0.5) * Space.sm)
    }

    private func coordinator(_ member: SwarmMapMember) -> some View {
        VStack(spacing: Space.md) {
            Label("Team lead", systemImage: "crown")
                .font(Typography.caption).foregroundStyle(.secondary)
            ZStack {
                SwarmCoordinationCore(moving: moving && working && !motionOff, animates: moving && !motionOff,
                                      pulse: pulse?.serial ?? 0, entrance: entrance)
                    .frame(width: SwarmMetrics.mapCore, height: SwarmMetrics.mapCore)
                    .allowsHitTesting(false).accessibilityHidden(true)
                Button { selected = selected == member.id ? nil : member.id } label: {
                    SwarmMark(colour: Theme.accent)
                        .padding(Space.lg)
                        .frame(width: SwarmMetrics.mapCoreMark, height: SwarmMetrics.mapCoreMark)
                        .surface(Theme.card, cornerRadius: Radius.floating,
                                 border: selected == member.id ? Theme.accent : Theme.border)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focused($coordinatorFocused)
                .overlay(FocusRingStroke(focused: coordinatorFocused, cornerRadius: Radius.floating))
                .hoverLift()
                .accessibilityLabel("Inspect coordinator, \(member.head.standing.title)")
                .accessibilityAddTraits(selected == member.id ? .isSelected : [])
                .accessibilityIdentifier("swarm-map-coordinator")
            }
            VStack(spacing: Space.xs) {
                Text(member.id).font(Typography.label)
                Text(member.head.standing.title).font(Typography.caption).foregroundStyle(member.head.stateInk)
            }
        }
        .frame(width: SwarmMetrics.mapCore)
    }
}

private struct SwarmMapCard: View {
    let member: SwarmMapMember
    let selected: Bool
    let plays: Int
    let pick: () -> Void
    @State private var hovering = false
    @State private var hops = 0
    @State private var pointer: CGPoint?
    @State private var size = CGSize.zero
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focused: Bool

    var body: some View {
        let head = member.head
        Button(action: pick) {
            VStack(alignment: .leading, spacing: Space.md) {
                HStack(spacing: Space.md) {
                    BobbleHead(image: head.face.image, colour: head.face.colour, role: head.face.role,
                               standing: head.tileStanding, width: SwarmMetrics.postHead)
                        .headActs(hops: hops, drops: false)
                    VStack(alignment: .leading, spacing: Space.xxs) {
                        Text(member.id).font(Typography.label).lineLimit(1).truncationMode(.middle)
                        Text("\(head.member.role.rawValue.capitalized) / \(head.member.agent.title)")
                            .font(Typography.micro).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                Text(member.activity).font(Typography.caption).foregroundStyle(.secondary)
                    .lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: Space.xs) {
                    Circle().fill(head.stateInk).frame(width: SwarmMetrics.stateDot, height: SwarmMetrics.stateDot)
                    Text(head.standing.title).font(Typography.micro).foregroundStyle(head.stateInk)
                    Spacer(minLength: 0)
                    if let changes = member.changes { Text(changes).font(Typography.data).foregroundStyle(.secondary) }
                }
                .lineLimit(1)
                .contentTransition(.numericText())
            }
            .padding(Space.card)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .surface(head.standing == .needsYou ? Theme.warningBackground : Theme.card, cornerRadius: Radius.card,
                     border: selected ? Theme.accent : head.standing == .needsYou ? Theme.attention : Theme.border)
            .overlay {
                if let pointer, !reduceMotion, size.width > 0, size.height > 0 {
                    RoundedRectangle(cornerRadius: Radius.card)
                        .fill(RadialGradient(colors: [Theme.accent.opacity(SwarmMetrics.mapHighlightOpacity), .clear],
                            center: UnitPoint(x: pointer.x / size.width, y: pointer.y / size.height),
                            startRadius: 0, endRadius: SwarmMetrics.mapCardWidth))
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .overlay(FocusRingStroke(focused: focused, cornerRadius: Radius.card))
            .contentShape(RoundedRectangle(cornerRadius: Radius.card))
        }
        .buttonStyle(.plain)
        .focused($focused)
        .rotation3DEffect(.degrees(tilt.height), axis: (x: 1, y: 0, z: 0))
        .rotation3DEffect(.degrees(tilt.width), axis: (x: 0, y: 1, z: 0))
        .hoverLift(hovering)
        .onPointerHover { hovering = $0 }
        .onPointerMove { pointer = $0 }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
        .motion(Motion.hover, value: pointer == nil)
        .motion(Motion.control, value: head.standing)
        .onChange(of: selected) { _, selected in if selected { hops += 1 } }
        .onChange(of: plays) { _, plays in if plays > 0 { hops += 1 } }
        .accessibilityLabel("\(member.id), \(head.member.role.rawValue), \(head.member.agent.title), \(head.standing.title). \(member.activity)")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("swarm-map-\(member.id)")
    }

    private var tilt: CGSize {
        guard !reduceMotion, let pointer, size.width > 0, size.height > 0 else { return .zero }
        return CGSize(width: (pointer.x / size.width - 0.5) * SwarmMetrics.mapTilt,
                      height: (0.5 - pointer.y / size.height) * SwarmMetrics.mapTilt)
    }
}
