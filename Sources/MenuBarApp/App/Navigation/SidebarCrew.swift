import SwiftUI
import StationCore

// The members of a swarm, as a strip in the foot of their coordinator's card. A member is
// a session like any other, but it is one part of the coordinator's piece of work, so it
// is one tile on that card rather than a card of its own beside it. The strip keeps one
// height however large the team is, so the sessions under it stay where they are. Its
// trailing end always says where the run stands, so two swarms in one project can be told
// apart at a glance however crowded their strips are.
struct SidebarCrew: View {
    struct Row: Identifiable, Equatable {
        let id: UUID
        var name: String
        var agent: AgentKind
        var role: Swarm.Role
        var standing: Swarm.Standing
        var selected: Bool

        var detail: String { "\(role.rawValue.capitalized) on \(agent.title)" }
    }

    // How the strip divides its width among a team.
    struct Plan: Equatable {
        // How many members stand as a tile of their own.
        var tiles: Int
        // How many more wait behind the last place.
        var rest: Int
        var step: CGFloat
    }

    // Where the run stands, in the few words at the end of the strip.
    struct Status: Equatable {
        enum Tone: Equatable { case quiet, working, needsYou, finished }

        var text: String
        var tone: Tone
    }

    // The solid colour of the strip on a card that is lifted, and on one that is at rest
    // on the sidebar. A tile cuts the ring round its dot from it.
    static let liftedSurface = Theme.solid(Theme.sunken, on: Theme.card)
    static let restingSurface = Theme.solid(Theme.sunken, Theme.sunken, on: Theme.sidebar)

    let rows: [Row]
    // Set once the team has done its work and gone, which leaves the strip with no tiles.
    var finished: Finished? = nil
    // The coordinator's card is drawn on the lifted card colour, as a selected one is.
    var lifted = false
    // The newest post on the swarm's board, which runs along the wire once when it lands.
    var pulse: FormationPulse? = nil
    // What a member is doing right now, asked for only when its hint is shown.
    var doing: (UUID) -> String? = { _ in nil }
    let open: (UUID) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var wired = false
    @State private var flights: [Landing] = []
    @State private var flying: Set<UUID> = []
    @State private var rings: [UUID: Int] = [:]
    @State private var runs: [WirePulse.Run] = []
    @State private var pulses = 0
    @State private var arrivals: Task<Void, Never>?
    @State private var reaching: Task<Void, Never>?

    struct Finished: Equatable {
        var merged: Int
    }

    private struct Landing: Identifiable {
        let id: UUID
        let flight: Flight
    }

    // Where things stand in the strip, from its top leading corner.
    private enum Place {
        static let edge = Space.md + Space.xxs
        static let middle = SwarmMetrics.crewStrip / 2
        static let mark = CGRect(x: edge, y: middle - SwarmMetrics.crewMark / 2,
                                 width: SwarmMetrics.crewMark, height: SwarmMetrics.crewMark)
        static let first = mark.maxX + edge
        static let tileTop = middle - SwarmMetrics.postTile / 2

        static func tile(_ index: Int, step: CGFloat) -> CGRect {
            CGRect(x: first + CGFloat(index) * step, y: tileTop,
                   width: SwarmMetrics.postTile, height: SwarmMetrics.postTile)
        }
    }

    private var surface: Color { lifted ? Self.liftedSurface : Self.restingSurface }
    private var tint: Theme.RailTint { RailTool.swarm.tint }

    var body: some View {
        VStack(spacing: 0) {
            Divider().overlay(Theme.hairline)
            GeometryReader { geometry in
                strip(Self.plan(count: rows.count, width: geometry.size.width), width: geometry.size.width)
            }
            .frame(height: SwarmMetrics.crewStrip)
        }
        .background(Theme.sunken)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(finished == nil
                            ? "Swarm, \(rows.count) \(rows.count == 1 ? "member" : "members"), \(status.text.lowercased())"
                            : "Swarm, \(status.text.lowercased())")
        .onAppear { wired = true }
        .onDisappear {
            arrivals?.cancel()
            reaching?.cancel()
        }
    }

    private func strip(_ plan: Plan, width: CGFloat) -> some View {
        let places = plan.tiles + (plan.rest > 0 ? 1 : 0)
        let last = Place.tile(max(places - 1, 0), step: plan.step)
        return ZStack(alignment: .topLeading) {
            if places > 0 {
                WireLine(wire: Wire(from: CGPoint(x: Place.mark.maxX - Space.xxs, y: Place.middle),
                                    to: CGPoint(x: last.midX, y: Place.middle)),
                         look: wired ? .solid : .hidden, colour: tint.edge)
                    .transition(.opacity)
            }
            SwarmMark(colour: RailTool.swarm.mark, side: SwarmMetrics.crewMark)
                .offset(x: Place.mark.minX, y: Place.mark.minY)
            ForEach(Array(rows.prefix(plan.tiles).enumerated()), id: \.element.id) { index, row in
                CrewTile(row: row, turn: index, surface: surface, landed: rings[row.id],
                         doing: { doing(row.id) }, open: { open(row.id) })
                    .opacity(flying.contains(row.id) ? 0 : 1)
                    .offset(x: Place.tile(index, step: plan.step).minX, y: Place.tileTop)
                    .transition(.opacity)
            }
            if plan.rest > 0 {
                CrewRest(rows: Array(rows.dropFirst(plan.tiles)), surface: surface, open: open)
                    .offset(x: last.minX, y: Place.tileTop)
                    .transition(.opacity)
            }
            WirePulse(trigger: pulses, runs: runs)
            ForEach(flights) { landing in
                FlightView(flight: landing.flight, onLanded: { land(landing.id) }) {
                    if let row = rows.first(where: { $0.id == landing.id }) {
                        MemberTile(colour: row.agent.tint, role: row.role.tile, name: row.name,
                                   side: SwarmMetrics.crewMark)
                    }
                }
            }
            statusLine
                .frame(width: width - Place.edge, height: SwarmMetrics.crewStrip, alignment: .trailing)
        }
        .frame(width: width, height: SwarmMetrics.crewStrip, alignment: .topLeading)
        .motion(Motion.control, value: rows.map(\.id))
        .motion(Motion.reveal, value: finished)
        .onChange(of: rows.map(\.id)) { old, new in
            fly(new.filter { !old.contains($0) }, plan: Self.plan(count: new.count, width: width))
        }
        .onChange(of: pulse?.id) { _, _ in send(pulse, plan: plan) }
    }

    private var status: Status { Self.status(of: rows, finished: finished) }

    private var statusLine: some View {
        let status = self.status
        return HStack(spacing: Space.xs) {
            if status.tone == .needsYou {
                Circle()
                    .fill(Theme.attention)
                    .frame(width: SwarmMetrics.stateDot, height: SwarmMetrics.stateDot)
                    .transition(.opacity)
            } else if status.tone == .finished {
                Image(systemName: "checkmark")
                    .font(Typography.micro.weight(.bold))
                    .foregroundStyle(Theme.secondaryText)
                    .transition(.opacity)
            }
            Text(status.text)
                .font(status.tone == .needsYou ? Typography.caption.weight(.semibold) : Typography.caption)
                .foregroundStyle(status.tone == .needsYou ? Theme.attentionText : Theme.secondaryText)
                .lineLimit(1)
                .contentTransition(.numericText())
        }
        .fixedSize()
        .motion(Motion.control, value: status)
        .accessibilityHidden(true)
    }

    // MARK: Places

    // The run's state keeps its room at the end of the strip, since it is what tells one
    // swarm from another at a glance. Tiles have the rest: they keep their full gap while
    // there is room, then close up evenly, never onto each other. A team with more members
    // than fit ends in a tile that counts the others.
    static func plan(count: Int, width: CGFloat) -> Plan {
        let tile = SwarmMetrics.postTile
        let room = width - Place.first - Place.edge - SwarmMetrics.crewCountRoom
        let fits = room > tile ? Int((room - tile) / (tile + Space.xs)) + 1 : 1
        let places = min(count, SwarmMetrics.crewPlaces, fits)
        let rest = count > places ? count - (places - 1) : 0
        let gaps = CGFloat(max(places - 1, 0))
        let step = gaps > 0 ? max(0, min(SwarmMetrics.crewStep, (room - tile) / gaps)) : SwarmMetrics.crewStep
        return Plan(tiles: count - rest, rest: rest, step: step)
    }

    // The run in a few words. A member that waits on the person outranks the ones at work,
    // and a team that has finished has nobody left to count.
    static func status(of rows: [Row], finished: Finished? = nil) -> Status {
        if let finished {
            return Status(text: finished.merged > 0 ? "Finished, \(finished.merged) merged" : "Finished",
                          tone: .finished)
        }
        let asking = rows.count { $0.standing == .needsYou }
        if asking > 0 { return Status(text: "\(asking) \(asking == 1 ? "needs" : "need") you", tone: .needsYou) }
        let working = rows.count { $0.standing == .working }
        if working > 0 { return Status(text: "\(working) working", tone: .working) }
        return Status(text: "Standing by", tone: .quiet)
    }

    // A member's place on the wire. The coordinator is the swarm mark, and a member with
    // no tile of its own stands behind the last place.
    private func point(of name: String, plan: Plan) -> CGPoint {
        guard let index = rows.firstIndex(where: { $0.name == name }) else {
            return CGPoint(x: Place.mark.midX, y: Place.middle)
        }
        return CGPoint(x: Place.tile(min(index, plan.tiles), step: plan.step).midX, y: Place.middle)
    }

    // MARK: Motion

    // A member that has just joined flies out from the swarm mark to its place. Members
    // that join together take turns.
    private func fly(_ joined: [UUID], plan: Plan) {
        guard !reduceMotion else { return }
        let landings = joined.compactMap { id -> Landing? in
            guard let index = rows.firstIndex(where: { $0.id == id }), index < plan.tiles else { return nil }
            return Landing(id: id, flight: Flight(from: Place.mark, to: Place.tile(index, step: plan.step)))
        }
        guard !landings.isEmpty else { return }
        flying.formUnion(landings.map(\.id))
        let waiting = arrivals
        arrivals = Task {
            await waiting?.value
            for landing in landings {
                flights.append(landing)
                try? await Task.sleep(for: .seconds(Motion.wireStep))
            }
        }
    }

    private func land(_ id: UUID) {
        flights.removeAll { $0.id == id }
        flying.remove(id)
        rings[id, default: 0] += 1
    }

    // A post runs down the wire from its sender to each member it reached, once, and
    // each of them rings as it lands.
    private func send(_ pulse: FormationPulse?, plan: Plan) {
        guard let pulse, !reduceMotion else { return }
        let from = point(of: pulse.from, plan: plan)
        let reached = pulse.to.filter { $0 != pulse.from }
        let colour = tint.colour ?? Theme.accent
        runs = reached.enumerated().map { turn, name in
            WirePulse.Run(id: turn, wire: Wire(from: from, to: point(of: name, plan: plan)), colour: colour,
                          delay: Double(turn) * Motion.wireStep)
        }
        pulses += 1
        let landed = reached.compactMap { name in rows.prefix(plan.tiles).first { $0.name == name }?.id }
        reaching?.cancel()
        reaching = Task {
            try? await Task.sleep(for: .seconds(Motion.wireRunDuration))
            for id in landed {
                guard !Task.isCancelled else { return }
                rings[id, default: 0] += 1
                try? await Task.sleep(for: .seconds(Motion.wireStep))
            }
        }
    }
}

private extension Swarm.Standing {
    var tile: MemberTile.Standing {
        switch self {
        case .needsYou: .needsYou
        case .working: .working
        case .standingBy: .waiting
        case .stoodDown: .gone(merged: false)
        }
    }
}

// One member as a button. The face rises under the pointer rather than the whole button,
// which carries a tooltip. It moves by an offset, never a scale, since a working tile
// breathes in a view AppKit draws.
private struct CrewTile: View {
    let row: SidebarCrew.Row
    // The tile's place in the row, which sets how far behind the first it breathes.
    let turn: Int
    let surface: Color
    let landed: Int?
    let doing: () -> String?
    let open: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false
    @State private var asks = 0
    @FocusState private var focused: Bool

    private var raised: Bool { hovering || focused }

    var body: some View {
        let role = row.role.tile
        let side = SwarmMetrics.postTile
        let corner = role == .checker ? side / 2 : Radius.inset
        Button(action: open) {
            MemberTile(colour: row.agent.tint, role: role, name: row.name, standing: row.standing.tile,
                       side: side, surface: surface, breathDelay: Double(turn) * Motion.ghostStep * 2)
                // A rim of the strip's own colour keeps the wire off a faint tile and
                // parts tiles that have closed up.
                .background(MemberTile.shape(for: role, side: side).fill(surface).padding(-Space.xxs))
                .landingRings(landed, colour: row.agent.tint, cornerRadius: corner, reach: 1.5)
                .landingRings(asks > 0 ? asks : nil, colour: Theme.attention, cornerRadius: corner, reach: 1.5)
                .overlay {
                    if row.selected {
                        MemberPick(role: role, side: side)
                            .transition(.opacity)
                    }
                }
                .offset(y: raised && !reduceMotion ? -Space.xxs : 0)
                .contentShape(Rectangle())
                .motion(Motion.control, value: row.selected)
        }
        .buttonStyle(.plain)
        .focused($focused)
        .focusEffectDisabled()
        .overlay(FocusRingStroke(focused: focused, cornerRadius: corner + Space.xxs))
        .onPointerHover { hovering = $0 }
        .motion(Motion.hover, value: raised)
        .onChange(of: row.standing) { _, standing in
            if standing == .needsYou { asks += 1 }
        }
        .appTooltip(delay: .zero, isFocused: focused) {
            Tooltip(title: "@\(row.name)", subtitle: row.detail, note: doing(),
                    rows: [Tooltip.Row(label: "State", value: row.standing.title)],
                    tint: row.agent.tint, glides: true)
        }
        .accessibilityLabel("@\(row.name), \(row.standing.title.lowercased()), on \(row.agent.title)")
        .accessibilityHint("Opens its session")
        .accessibilityAddTraits(row.selected ? .isSelected : [])
        .accessibilityIdentifier("sidebar-crew-\(row.name)")
    }
}

// The last place of a team too large for the strip: a tile that counts the members behind
// it and opens a menu of them.
private struct CrewRest: View {
    let rows: [SidebarCrew.Row]
    let surface: Color
    let open: (UUID) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    private var asking: Bool { rows.contains { $0.standing == .needsYou } }

    var body: some View {
        let side = SwarmMetrics.postTile
        Text("+\(rows.count)")
            .font(Typography.caps)
            .foregroundStyle(Theme.secondaryText)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(width: side, height: side)
            .background(RoundedRectangle(cornerRadius: Radius.inset).fill(Theme.field))
            .overlay(RoundedRectangle(cornerRadius: Radius.inset).stroke(Theme.border, lineWidth: 1))
            .background(RoundedRectangle(cornerRadius: Radius.inset).fill(surface).padding(-Space.xxs))
            // The members behind this tile have no dot of their own, so one that waits on
            // the person shows here.
            .overlay(alignment: .bottomTrailing) {
                if asking {
                    Circle()
                        .fill(Theme.attention)
                        .frame(width: SwarmMetrics.stateDot + Space.xxs, height: SwarmMetrics.stateDot + Space.xxs)
                        .background(Circle().fill(surface).padding(-Space.xxs))
                        .offset(x: Space.xs - 1, y: Space.xs - 1)
                        .transition(.opacity)
                }
            }
            .offset(y: hovering && !reduceMotion ? -Space.xxs : 0)
            .appMenu(edge: .top, showsFocusRing: true) {
                rows.map { row in
                    .item("@\(row.name)", iconTint: row.agent.tint, checked: row.selected,
                          subtitle: row.detail, detail: row.standing.title,
                          detailColour: row.standing == .needsYou ? Theme.attentionText : nil) { open(row.id) }
                }
            }
            .onPointerHover { hovering = $0 }
            .motion(Motion.hover, value: hovering)
            .motion(Motion.control, value: asking)
            .appTooltip(delay: .zero) {
                Tooltip(title: "\(rows.count) more \(rows.count == 1 ? "member" : "members")",
                        subtitle: asking ? "One of them needs you." : nil, glides: true)
            }
            .accessibilityLabel("\(rows.count) more \(rows.count == 1 ? "member" : "members")\(asking ? ", one needs you" : "")")
            .accessibilityIdentifier("sidebar-crew-rest")
    }
}

// How many swarms a project or workspace has running, and how many of them wait on the
// person, for the heading over its cards. A finished swarm is not counted: it has nothing
// left to do.
struct SidebarSwarmTally: Equatable {
    var live = 0
    var asking = 0

    static let none = SidebarSwarmTally()

    var text: String {
        let runs = "\(live) \(live == 1 ? "swarm" : "swarms") running"
        guard asking > 0 else { return runs }
        return runs + ", \(asking) waiting for you"
    }
}

// The heading's mark for the swarms under it: the swarm mark and how many are running. It
// turns to the attention colour while one of them waits on the person, so a folded
// heading still says which run needs them.
struct SidebarSwarmChip: View {
    let tally: SidebarSwarmTally

    var body: some View {
        let asking = tally.asking > 0
        let shape = RoundedRectangle(cornerRadius: Radius.inset)
        HStack(spacing: Space.xxs) {
            SwarmMark(colour: asking ? Theme.attention : RailTool.swarm.mark, side: SwarmMetrics.crewMark - Space.xxs)
            Text(verbatim: "\(tally.live)")
                .font(Typography.caps)
                .foregroundStyle(asking ? Theme.attentionText : Theme.secondaryText)
                .contentTransition(.numericText())
        }
        .padding(.horizontal, Space.xs)
        .frame(minHeight: 16)
        .background(shape.fill(asking ? Theme.attentionWash : Theme.sunken))
        .overlay(shape.strokeBorder(asking ? Theme.attentionEdge : Theme.border, lineWidth: 1))
        .fixedSize()
        .hoverLift()
        .motion(Motion.pop, value: tally)
        .appTooltip(tally.text)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tally.text)
        .accessibilityIdentifier("sidebar-swarm-chip")
    }
}
