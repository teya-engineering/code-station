import SwiftUI

// MARK: - The swarm mark

// The swarm's glyph as a still drawing: one core dot and three around it, each tied to
// the core by a faint spoke. `RailGlyph` draws the same mark as layers where it has to
// move; this one is plain SwiftUI, so it can sit on a tile that is scaled or flown.
struct SwarmMark: View {
    var colour: Color = Theme.onFill
    var side: CGFloat = RailGlyph.side

    var body: some View {
        ZStack {
            Spokes().stroke(colour.opacity(0.5), style: StrokeStyle(lineWidth: side / 15, lineCap: .round))
            Dots().fill(colour)
        }
        .frame(width: side, height: side)
        .accessibilityHidden(true)
    }

    private struct Spokes: Shape {
        func path(in rect: CGRect) -> Path {
            let scale = rect.width / SwarmMarkGrid.side
            var path = Path()
            for place in SwarmMarkGrid.places {
                path.move(to: CGPoint(x: SwarmMarkGrid.centre.x * scale, y: SwarmMarkGrid.centre.y * scale))
                path.addLine(to: CGPoint(x: place.x * scale, y: place.y * scale))
            }
            return path
        }
    }

    private struct Dots: Shape {
        func path(in rect: CGRect) -> Path {
            let scale = rect.width / SwarmMarkGrid.side
            var path = Path()
            func dot(_ point: CGPoint, _ radius: CGFloat) {
                path.addEllipse(in: CGRect(x: (point.x - radius) * scale, y: (point.y - radius) * scale,
                                           width: radius * 2 * scale, height: radius * 2 * scale))
            }
            dot(SwarmMarkGrid.centre, 2.9)
            SwarmMarkGrid.places.forEach { dot($0, 2.05) }
            return path
        }
    }
}

// Laid out on the 20 point grid the rail glyphs are drawn on.
private enum SwarmMarkGrid {
    static let side: CGFloat = 20
    static let centre = CGPoint(x: 10, y: 10)
    static let places = [CGPoint(x: 10, y: 3.4), CGPoint(x: 15.7, y: 13.3), CGPoint(x: 4.3, y: 13.3)]
}

// MARK: - A member's tile

// One member of a team of agents: a tile in its agent's colour, with the member's
// letters on it and a dot on the corner for what it is doing. The shape carries the role,
// so it never rests on colour: the lead is the large tile with the swarm mark, a worker
// is a square with its letters, and the one that checks the others is round with a tick.
struct MemberTile: View {
    enum Role: Equatable {
        case lead, worker, checker
    }

    enum Standing: Equatable {
        case waiting, working, needsYou, merged
        // Taken off the team. `merged` keeps its tick, since its work stayed.
        case gone(merged: Bool)

        var word: String {
            switch self {
            case .waiting: "Waiting"
            case .working: "Working"
            case .needsYou: "Needs you"
            case .merged, .gone(merged: true): "Merged"
            case .gone(merged: false): "Removed"
            }
        }

        var isGone: Bool {
            if case .gone = self { return true }
            return false
        }
    }

    let colour: Color
    let role: Role
    // The member's name, which the tile shortens to two letters.
    var name = ""
    // Drawn in place of the letters, for a worker that has no name yet.
    var mark: String? = nil
    // Nil draws the tile alone, for a preview of a member that does not exist yet.
    var standing: Standing? = nil
    var side: CGFloat? = nil
    // What the tile sits on, which the dot's ring is cut from.
    var surface: Color = Theme.card
    // How far behind the shared beat a working tile breathes, so a row of them breathes
    // in a wave.
    var breathDelay: TimeInterval = 0

    private var edge: CGFloat { side ?? (role == .lead ? SwarmMetrics.leadTile : SwarmMetrics.tile) }
    private var gone: Bool { standing?.isGone == true }
    // A tile smaller than a member's own takes the size of a session's light for its dot.
    private var dotSize: CGFloat { edge < SwarmMetrics.tile ? SwarmMetrics.stateDot : SwarmMetrics.tileDot }

    static func monogram(of name: String) -> String {
        String(name.filter(\.isLetter).prefix(2)).uppercased()
    }

    // A tile inside another surface takes a smaller corner than the one around it.
    static func shape(for role: Role, side: CGFloat) -> AnyShape {
        switch role {
        case .checker: AnyShape(Circle())
        case .lead where side > SwarmMetrics.tile: AnyShape(RoundedRectangle(cornerRadius: Radius.card))
        case .lead, .worker:
            AnyShape(RoundedRectangle(cornerRadius: side >= SwarmMetrics.tile ? Radius.control : Radius.inset))
        }
    }

    // A working tile breathes, so the team can be read at a glance from any page. The
    // dot sits outside the breath and stays solid, so the state never fades out of sight.
    var body: some View {
        Breathing(active: standing == .working, delay: breathDelay) {
            Self.shape(for: role, side: edge)
                .fill(colour)
                .frame(width: edge, height: edge)
                .overlay { face }
        }
        .saturation(gone ? 0.25 : 1)
        .opacity(gone ? 0.5 : 1)
        .overlay(alignment: .bottomTrailing) { dot }
        .motion(Motion.reveal, value: standing)
        .accessibilityHidden(true)
    }

    @ViewBuilder private var face: some View {
        switch role {
        case .lead:
            SwarmMark(side: edge * 0.5)
        case .checker:
            Image(systemName: "checkmark")
                .font(.system(size: edge * 0.4, weight: .bold))
                .foregroundStyle(Theme.onFill)
        case .worker:
            Text(mark ?? Self.monogram(of: name))
                .font(.mono(edge * 0.36, .semibold))
                .foregroundStyle(Theme.onFill)
        }
    }

    @ViewBuilder private var dot: some View {
        if let standing {
            let offset = Space.xs - 1
            switch standing {
            case .merged, .gone(merged: true):
                Circle()
                    .fill(Theme.accentFill)
                    .frame(width: SwarmMetrics.tileTick, height: SwarmMetrics.tileTick)
                    .overlay {
                        Image(systemName: "checkmark")
                            .font(.system(size: SwarmMetrics.tileTick * 0.5, weight: .heavy))
                            .foregroundStyle(Theme.onFill)
                    }
                    .background(Circle().fill(surface).padding(-Space.xxs))
                    .offset(x: offset + 2, y: offset + 2)
                    .transition(.opacity)
            case .gone(merged: false):
                EmptyView()
            case .waiting, .working, .needsYou:
                let size = dotSize + (standing == .needsYou ? Space.xxs : 0)
                Circle()
                    .fill(standing == .working ? Theme.dotOn : standing == .needsYou ? Theme.attention : Theme.dotOff)
                    .frame(width: size, height: size)
                    .background(Circle().fill(surface).padding(-Space.xxs))
                    .background {
                        if standing == .working {
                            PulsingDot(size: dotSize)
                        }
                    }
                    .offset(x: offset, y: offset)
            }
        }
    }
}

// The ring round a tile that is picked or open, in the accent, a gap away from the tile.
// Lay it over the tile.
struct MemberPick: View {
    let role: MemberTile.Role
    let side: CGFloat

    var body: some View {
        MemberTile.shape(for: role, side: side + Space.sm)
            .stroke(Theme.accent, lineWidth: 2)
            .padding(-Space.xs + 1)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

// MARK: - The formation strip

// One member as the strip draws it.
struct FormationMember: Identifiable, Equatable {
    let id: String
    var colour: Color
    var role: MemberTile.Role
    var standing: MemberTile.Standing
    // What the member is, in words, such as "Worker on Codex".
    var detail: String
}

// A post on its way from one member to others, for the strip to show along the rail.
struct FormationPulse: Equatable {
    let id: Int
    let from: String
    let to: [String]
}

// A team at a glance: the lead's tile, a rail, and one tile for each member hanging off
// it. A member that joins flies out from the lead's tile to its place. A post runs along
// the rail from its sender to everyone it reached. A tile can be picked, which is how the
// board beside the strip is narrowed to one member.
struct FormationStrip: View {
    let lead: FormationMember
    // The line under the lead's name, such as its agent and model.
    let leadDetail: String
    let members: [FormationMember]
    var selection: String? = nil
    var pulse: FormationPulse? = nil
    // The team's work is done, which sweeps the rail once.
    var finished = false
    // What the strip says while the lead has no team yet.
    var waitingNote = ""
    let select: (String?) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var flights: [Landing] = []
    @State private var flying: Set<String> = []
    @State private var rings: [String: Int] = [:]
    @State private var comets: [Comet] = []
    @State private var sweeps = 0

    private struct Landing: Identifiable {
        let id: String
        let flight: Flight
    }

    private struct Comet: Identifiable {
        let id: String
        let from: CGFloat
        let to: CGFloat
        let colour: Color
    }

    // Where things stand in the strip, from its top leading corner.
    private enum Place {
        static let leadOrigin = CGPoint(x: Space.xl, y: Space.lg)
        static let leadCentre = leadOrigin.x + SwarmMetrics.leadTile / 2
        static let rail = leadOrigin.y + SwarmMetrics.leadTile + Space.xl
        static let tileTop = rail + Space.lg
        static let first = leadCentre + Space.xxl * 2 + Space.xs
        static let trailing = Space.xxl * 2 + Space.xs
    }

    var body: some View {
        GeometryReader { geometry in
            let step = Self.step(count: members.count, width: geometry.size.width)
            ZStack(alignment: .topLeading) {
                wires(step: step)
                leadButton(width: geometry.size.width)
                if members.isEmpty {
                    ghosts
                        .transition(.opacity)
                }
                ForEach(Array(members.enumerated()), id: \.element.id) { index, member in
                    tile(member, at: Self.centre(of: index, step: step), step: step)
                }
                ForEach(comets) { comet in
                    CometLine(colour: comet.colour, reversed: comet.to < comet.from)
                        .frame(width: abs(comet.to - comet.from), height: LoadingMetrics.rule)
                        .offset(x: min(comet.from, comet.to), y: Place.rail - LoadingMetrics.rule / 2)
                        .transition(.opacity)
                }
                ForEach(flights) { landing in
                    FlightView(flight: landing.flight, onLanded: { land(landing.id) }) {
                        if let member = members.first(where: { $0.id == landing.id }) {
                            MemberTile(colour: member.colour, role: member.role, name: member.id,
                                       side: SwarmMetrics.leadTile)
                        }
                    }
                }
                if selection != nil {
                    filterChip
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .padding(.trailing, Space.lg)
                        .padding(.top, Space.lg)
                        .transition(.fadeIn)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
            .onChange(of: members.map(\.id)) { old, new in
                fly(new.filter { !old.contains($0) }, step: Self.step(count: new.count, width: geometry.size.width))
            }
            .task(id: pulse?.id) { await run(pulse, step: step) }
        }
        .frame(height: SwarmMetrics.formationHeight)
        .background(Theme.card)
        .clipped()
        .motion(Motion.arrive, value: members.count)
        .motion(Motion.control, value: selection)
        .onChange(of: finished) { _, done in
            if done, !reduceMotion { sweeps += 1 }
        }
    }

    // MARK: Places

    // Tiles keep their full gap while the strip has the room, then close up evenly so
    // the last one still stands inside it.
    static func step(count: Int, width: CGFloat) -> CGFloat {
        let room = width - Place.trailing - Place.first
        return max(0, min(SwarmMetrics.tileStep, room / CGFloat(max(count - 1, 1))))
    }

    static func centre(of index: Int, step: CGFloat) -> CGFloat {
        Place.first + CGFloat(index) * step
    }

    private func centre(of name: String, step: CGFloat) -> CGFloat? {
        if name == lead.id { return Place.leadCentre }
        return members.firstIndex { $0.id == name }.map { Self.centre(of: $0, step: step) }
    }

    // MARK: Wires

    private func wires(step: CGFloat) -> some View {
        let last = members.isEmpty ? Place.leadCentre : Self.centre(of: members.count - 1, step: step)
        let length = last - Place.leadCentre
        return ZStack(alignment: .topLeading) {
            Rectangle().fill(Theme.border)
                .frame(width: 1, height: Space.xl)
                .offset(x: Place.leadCentre, y: Place.rail - Space.xl)
            Rectangle().fill(Theme.border)
                .frame(width: max(0, length), height: 1)
                .offset(x: Place.leadCentre, y: Place.rail)
            ForEach(Array(members.enumerated()), id: \.element.id) { index, member in
                Rectangle().fill(Theme.border)
                    .frame(width: 1, height: Space.lg)
                    .offset(x: Self.centre(of: index, step: step), y: Place.rail)
                    .opacity(flying.contains(member.id) ? 0 : 1)
            }
            if sweeps > 0 {
                LandedLine(colour: Theme.dotOn)
                    .frame(width: max(0, length), height: LoadingMetrics.rule + 1)
                    .offset(x: Place.leadCentre, y: Place.rail - LoadingMetrics.rule / 2)
                    .id(sweeps)
            }
        }
        .accessibilityHidden(true)
    }

    // MARK: Tiles

    private func leadButton(width: CGFloat) -> some View {
        FormationButton(selected: selection == lead.id, dimmed: selection != nil && selection != lead.id,
                        label: "@\(lead.id), \(lead.detail), \(lead.standing.word.lowercased())",
                        tooltip: Tooltip(title: "@\(lead.id)", subtitle: "\(lead.detail). Click to see only its posts.")) {
            select(selection == lead.id ? nil : lead.id)
        } content: { selected in
            HStack(spacing: Space.md + Space.xxs) {
                MemberTile(colour: lead.colour, role: .lead, name: lead.id, standing: lead.standing)
                    .landingRings(rings[lead.id], colour: lead.colour, cornerRadius: Radius.card, reach: 2.1)
                    .overlay { pick(selected, role: .lead, side: SwarmMetrics.leadTile) }
                VStack(alignment: .leading, spacing: Space.xxs) {
                    Text("@\(lead.id)").font(Typography.label).lineLimit(1)
                    Text(leadDetail).font(Typography.data).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
        .frame(maxWidth: max(0, width - Place.leadOrigin.x * 2), alignment: .leading)
        .offset(x: Place.leadOrigin.x, y: Place.leadOrigin.y)
    }

    private func tile(_ member: FormationMember, at centre: CGFloat, step: CGFloat) -> some View {
        let selected = selection == member.id
        let room = max(SwarmMetrics.tile, step - Space.sm)
        return FormationButton(selected: selected, dimmed: selection != nil && !selected,
                               label: "@\(member.id), \(member.detail), \(member.standing.word.lowercased())",
                               tooltip: Tooltip(title: "@\(member.id)",
                                                subtitle: "\(member.detail). Click to see only its posts.")) {
            select(selected ? nil : member.id)
        } content: { selected in
            VStack(spacing: Space.xs + 1) {
                MemberTile(colour: member.colour, role: member.role, name: member.id, standing: member.standing)
                    .landingRings(rings[member.id], colour: member.colour,
                                  cornerRadius: member.role == .checker ? SwarmMetrics.tile / 2 : Radius.control,
                                  reach: 2.1)
                    .overlay { pick(selected, role: member.role, side: SwarmMetrics.tile) }
                Text("@\(member.id)")
                    .font(Typography.caption.weight(selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Color.primary : Color.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(width: room)
        }
        .opacity(flying.contains(member.id) ? 0 : 1)
        .offset(x: centre - room / 2, y: Place.tileTop)
    }

    @ViewBuilder
    private func pick(_ selected: Bool, role: MemberTile.Role, side: CGFloat) -> some View {
        if selected {
            MemberPick(role: role, side: side)
                .transition(.opacity)
        }
    }

    private var ghosts: some View {
        HStack(spacing: Space.xxl) {
            ForEach(0..<3, id: \.self) { index in
                Color.clear
                    .frame(width: SwarmMetrics.tile, height: SwarmMetrics.tile)
                    .dashedSlot(Theme.border)
                    .opacity(1 - Double(index) * 0.2)
            }
            Text(waitingNote)
                .font(Typography.detail)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .padding(.leading, -Space.sm)
        }
        .offset(x: Place.first - SwarmMetrics.tile / 2, y: Place.tileTop)
        .accessibilityElement(children: .combine)
    }

    private var filterChip: some View {
        HStack(spacing: Space.xs) {
            (Text("Posts with ").foregroundStyle(.secondary) + Text("@\(selection ?? "")").fontWeight(.semibold))
                .font(Typography.caption)
                .lineLimit(1)
            GlyphButton(icon: "xmark", side: ControlHeight.xs, circular: true) { select(nil) }
                .accessibilityLabel("Show every post")
        }
        .padding(.leading, Space.md + 1)
        .padding(.trailing, Space.xxs)
        .frame(height: ControlHeight.sm)
        .background(Theme.field, in: Capsule())
    }

    // MARK: Motion

    // A member that has just joined flies out from the lead's tile to its place.
    private func fly(_ joined: [String], step: CGFloat) {
        guard !reduceMotion, !joined.isEmpty else { return }
        let from = CGRect(x: Place.leadOrigin.x, y: Place.leadOrigin.y,
                          width: SwarmMetrics.leadTile, height: SwarmMetrics.leadTile)
        for name in joined {
            guard let index = members.firstIndex(where: { $0.id == name }) else { continue }
            let centre = Self.centre(of: index, step: step)
            let to = CGRect(x: centre - SwarmMetrics.tile / 2, y: Place.tileTop,
                            width: SwarmMetrics.tile, height: SwarmMetrics.tile)
            flying.insert(name)
            flights.append(Landing(id: name, flight: Flight(from: from, to: to)))
        }
    }

    private func land(_ name: String) {
        flights.removeAll { $0.id == name }
        flying.remove(name)
        rings[name, default: 0] += 1
    }

    // A post runs along the rail from its sender to each member it reached, once, and
    // rings where it lands.
    private func run(_ pulse: FormationPulse?, step: CGFloat) async {
        comets = []
        guard let pulse, !reduceMotion, let from = centre(of: pulse.from, step: step) else { return }
        let colour = (members + [lead]).first { $0.id == pulse.from }?.colour ?? Theme.accent
        let reached = pulse.to.compactMap { name in centre(of: name, step: step).map { (name, $0) } }
        withAnimation(Motion.reveal) {
            comets = reached.filter { $0.1 != from }
                .map { Comet(id: "\(pulse.id)-\($0.0)", from: from, to: $0.1, colour: colour) }
        }
        try? await Task.sleep(for: .seconds(CometLineView.period))
        guard !Task.isCancelled else { return }
        withAnimation(Motion.leave) { comets = [] }
        reached.forEach { rings[$0.0, default: 0] += 1 }
    }
}

// A tile in the strip as a button. The face rises under the pointer rather than the
// whole button, which carries a tooltip. It moves by an offset, never a scale, since a
// working tile breathes in a view AppKit draws.
private struct FormationButton<Content: View>: View {
    let selected: Bool
    let dimmed: Bool
    let label: String
    let tooltip: Tooltip
    let action: () -> Void
    @ViewBuilder let content: (Bool) -> Content

    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            content(selected)
                .offset(y: hovering && !reduceMotion ? -Space.xxs : 0)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(dimmed && !hovering ? 0.38 : 1)
        .onPointerHover { hovering = $0 }
        .motion(Motion.hover, value: hovering)
        .appTooltip { tooltip }
        .accessibilityLabel(label)
        .accessibilityHint(selected ? "Shows every post again" : "Shows only its posts")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
