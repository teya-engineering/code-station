import SwiftUI

// Where the lanes of one board stand. Room is kept for every member the person asked
// for, so the lanes hold still while the team joins.
struct LoomLayout: Equatable {
    let lanes: Int

    var step: CGFloat {
        lanes > SwarmMetrics.lanesBeforeTight ? SwarmMetrics.laneStepTight : SwarmMetrics.laneStep
    }

    func x(_ lane: Int) -> CGFloat { SwarmMetrics.trunk + CGFloat(lane) * step }

    // The room the lanes take beside the rows.
    var gutter: CGFloat {
        x(max(lanes, SwarmMetrics.lanesBeforeTight) - 1) + SwarmMetrics.laneRoom
    }
}

// How strongly each part of the graph is drawn: at rest, lit, and dimmed while
// something else is lit.
enum LoomInk {
    // A row that has no part in the member that is picked.
    static let row = 0.22
    // How small a mark starts before it pops to its size.
    static let seed = 0.2
    static let lane = 0.55
    static let laneLit = 0.9
    static let bend = 0.75
    static let thread = 0.85
    static let dimmed = 0.14
    static let gone = 0.35
}

// One row's stretch of the graph, drawn in the gutter beside it: the lanes that pass,
// start, bend or end there, and the row's own mark. A post is a node on its author's
// lane with a thread to a ring on every lane it reached. The thread passes under any
// lane it does not stop at.
//
// A row that lands while the pane is watched plays once: a bead runs down the lane, the
// node pops, the thread draws across and the rings pop. Under Reduce Motion it is simply
// there.
struct LoomGutter: View {
    let row: Loom.Row
    let layout: LoomLayout
    // Each lane's colour, in lane order.
    let tints: [Color]
    // Where the row's mark sits, from the top of the row. Nil puts it at mid height.
    var anchor: CGFloat? = nil
    var focus: Loom.Focus? = nil
    // Where each member stands, in lane order, for the caps of the row that closes the
    // board.
    var standings: [Swarm.Standing] = []

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var landing: Landing

    private struct Landing: Equatable {
        var bead: CGFloat = 1
        var node = true
        var thread = true
        var rings = true
        var ripple: CGFloat = 1

        static let waiting = Landing(bead: 0, node: false, thread: false, rings: false, ripple: 0)
    }

    init(row: Loom.Row, layout: LoomLayout, tints: [Color], anchor: CGFloat? = nil, focus: Loom.Focus? = nil,
         standings: [Swarm.Standing] = [], fresh: Bool = false) {
        self.row = row
        self.layout = layout
        self.tints = tints
        self.anchor = anchor
        self.focus = focus
        self.standings = standings
        _landing = State(initialValue: fresh ? .waiting : Landing())
    }

    var body: some View {
        GeometryReader { geometry in
            let y = anchor ?? geometry.size.height / 2
            ZStack(alignment: .topLeading) {
                thread(at: y)
                ForEach(row.crossed, id: \.self) { lane in
                    Rectangle()
                        .fill(Theme.background)
                        .frame(width: SwarmMetrics.threadGap.width, height: SwarmMetrics.threadGap.height)
                        .position(x: layout.x(lane), y: y)
                }
                ForEach(row.lanes, id: \.index) { lane in
                    stretch(lane, at: y)
                        .opacity(ink(lane: lane.index))
                }
                marks(at: y)
                    .opacity(rowInk)
                plays(at: y)
            }
        }
        .frame(width: layout.gutter)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .motion(Motion.hover, value: focus)
        .onAppear(perform: land)
    }

    private func tint(_ lane: Int) -> Color {
        tints.indices.contains(lane) ? tints[lane] : Theme.dotOff
    }

    private func ink(lane: Int) -> Double {
        guard let focus else { return LoomInk.lane }
        return focus.lanes.contains(lane) ? LoomInk.laneLit : LoomInk.dimmed
    }

    private var isLit: Bool { focus?.rows.contains(row.id) == true }

    private var rowInk: Double {
        focus == nil || isLit ? 1 : LoomInk.dimmed
    }

    private func land() {
        guard landing != Landing() else { return }
        guard !reduceMotion else { return landing = Landing() }
        let step = Motion.wireRunDuration
        withAnimation(Motion.wireRun) { landing.bead = 1 }
        withAnimation(Motion.pop.delay(step)) { landing.node = true }
        withAnimation(Motion.draw.delay(step)) { landing.thread = true }
        withAnimation(Motion.pop.delay(step * 2)) { landing.rings = true }
        withAnimation(Motion.ring.delay(step * 2)) { landing.ripple = 1 }
    }

    // MARK: - Lanes

    @ViewBuilder
    private func stretch(_ lane: Loom.Lane, at y: CGFloat) -> some View {
        let x = layout.x(lane.index)
        let colour = tint(lane.index)
        LaneStretch(lane: lane, line: .solid, x: x, anchor: y)
            .stroke(colour, style: StrokeStyle(lineWidth: SwarmMetrics.laneLine, lineCap: .round))
        LaneStretch(lane: lane, line: .dotted, x: x, anchor: y)
            .stroke(colour, style: StrokeStyle(lineWidth: SwarmMetrics.tailLine, lineCap: .round, dash: [0.5, 5]))
        if lane.forks || lane.merges {
            bend(lane, at: y)
                .trim(from: 0, to: landing.thread ? 1 : 0)
                .stroke(colour, style: StrokeStyle(lineWidth: SwarmMetrics.laneLine, lineCap: .round))
                .opacity(LoomInk.bend / LoomInk.lane)
        }
    }

    // The curve a lane takes out of the trunk where its member joined, or back into it
    // where its work was merged.
    private func bend(_ lane: Loom.Lane, at y: CGFloat) -> Wire {
        let above = y - SwarmMetrics.laneBend
        return lane.forks
            ? Wire(from: CGPoint(x: layout.x(0), y: above), to: CGPoint(x: layout.x(lane.index), y: y))
            : Wire(from: CGPoint(x: layout.x(lane.index), y: above), to: CGPoint(x: layout.x(0), y: y))
    }

    // MARK: - Thread

    @ViewBuilder
    private func thread(at y: CGFloat) -> some View {
        if let from = row.from {
            let reach = row.to + [from]
            ForEach([reach.min() ?? from, reach.max() ?? from].filter { $0 != from }, id: \.self) { end in
                Path { path in
                    path.move(to: CGPoint(x: layout.x(from), y: y))
                    path.addLine(to: CGPoint(x: layout.x(end), y: y))
                }
                .trim(from: 0, to: landing.thread ? 1 : 0)
                .stroke(tint(from), lineWidth: isLit ? SwarmMetrics.threadLit : SwarmMetrics.threadLine)
                .opacity(focus == nil ? LoomInk.thread : rowInk)
            }
        }
    }

    // MARK: - Marks

    @ViewBuilder
    private func marks(at y: CGFloat) -> some View {
        switch row.content {
        case .post(let post):
            if let from = row.from {
                ForEach(row.to, id: \.self) { lane in
                    ring(tint(from))
                        .scaleEffect(landing.rings ? 1 : LoomInk.seed)
                        .opacity(landing.rings ? 1 : 0)
                        .position(x: layout.x(lane), y: y)
                }
                node(post.kind, colour: tint(from))
                    .scaleEffect(landing.node ? 1 : LoomInk.seed)
                    .opacity(landing.node ? 1 : 0)
                    .position(x: layout.x(from), y: y)
            }
        case .event(let event):
            if let lane = row.lane {
                switch event.kind {
                case .joined:
                    Circle().fill(tint(lane))
                        .frame(width: SwarmMetrics.joinDot, height: SwarmMetrics.joinDot)
                        .scaleEffect(landing.node ? 1 : LoomInk.seed)
                        .position(x: layout.x(lane), y: y)
                case .merged:
                    glyphMark(Theme.dotOn) { SwarmTick().stroke(Theme.onFill, style: Self.glyphStroke) }
                        .scaleEffect(landing.node ? 1 : LoomInk.seed)
                        .opacity(landing.node ? 1 : 0)
                        .position(x: layout.x(0), y: y)
                case .removed:
                    cap.position(x: layout.x(lane), y: y)
                }
            }
        case .now:
            ForEach(row.lanes, id: \.index) { lane in
                liveCap(lane, at: y)
            }
        case .receipt:
            Path { path in
                path.move(to: CGPoint(x: layout.x(0), y: y))
                path.addLine(to: CGPoint(x: layout.x(0) + Space.xl, y: y))
            }
            .stroke(Theme.accent, lineWidth: SwarmMetrics.laneLine)
            Circle().fill(Theme.accentFill)
                .frame(width: SwarmMetrics.mark - Space.xxs, height: SwarmMetrics.mark - Space.xxs)
                .background(Circle().fill(Theme.background).padding(-Space.xxs))
                .position(x: layout.x(0), y: y)
        }
    }

    private static let glyphStroke = StrokeStyle(lineWidth: SwarmMetrics.tailLine, lineCap: .round, lineJoin: .round)

    // The shape says what a post is for, so it never rests on colour: a diamond for a
    // brief, a red mark for a problem, a green tick for a sign-off, a dot for the rest.
    @ViewBuilder
    private func node(_ kind: Swarm.Post.Kind?, colour: Color) -> some View {
        switch kind {
        case .problem:
            glyphMark(Theme.deletion) { ProblemGlyph().stroke(Theme.onFill, style: Self.glyphStroke) }
        case .signOff:
            glyphMark(Theme.dotOn) { SwarmTick().stroke(Theme.onFill, style: Self.glyphStroke) }
        case .brief:
            RoundedRectangle(cornerRadius: Space.xxs)
                .fill(colour)
                .frame(width: SwarmMetrics.node - 1, height: SwarmMetrics.node - 1)
                .rotationEffect(.degrees(45))
                .background(Circle().fill(Theme.background).padding(-Space.xs))
        case nil:
            Circle().fill(colour)
                .frame(width: SwarmMetrics.node, height: SwarmMetrics.node)
                .background(Circle().fill(Theme.background).padding(-Space.xxs))
        }
    }

    private func glyphMark(_ colour: Color, @ViewBuilder glyph: () -> some View) -> some View {
        Circle().fill(colour)
            .frame(width: SwarmMetrics.mark, height: SwarmMetrics.mark)
            .overlay { glyph().padding(Space.xs) }
            .background(Circle().fill(Theme.background).padding(-Space.xxs))
    }

    private func ring(_ colour: Color) -> some View {
        Circle()
            .fill(Theme.background)
            .overlay(Circle().strokeBorder(colour, lineWidth: SwarmMetrics.tailLine))
            .frame(width: SwarmMetrics.ring, height: SwarmMetrics.ring)
    }

    private var cap: some View {
        Capsule().fill(Theme.dotOff)
            .frame(width: SwarmMetrics.laneCap, height: SwarmMetrics.laneLine)
    }

    // How a lane that is still open ends at the present moment: a beating cap under
    // running dashes while its member works, an amber mark while it waits for the
    // person, a ring while it stands by.
    @ViewBuilder
    private func liveCap(_ lane: Loom.Lane, at y: CGFloat) -> some View {
        let x = layout.x(lane.index)
        let standing = standings.indices.contains(lane.index) ? standings[lane.index] : .stoodDown
        let dim = focus == nil || focus?.lanes.contains(lane.index) == true ? 1 : LoomInk.dimmed
        // The dashes stay on the lane's own stretch: a lane that has only just forked is
        // shorter than their full reach.
        let reach = lane.index == 0 ? SwarmMetrics.flowReach
            : min(SwarmMetrics.flowReach, y + CGFloat(lane.since) * SwarmMetrics.eventRow)
        Group {
            switch standing {
            case .working:
                FlowingDashes(colour: tint(lane.index))
                    .frame(width: SwarmMetrics.threadGap.width, height: reach)
                    .position(x: x, y: y - reach / 2)
                PulsingDot(colour: tint(lane.index), size: SwarmMetrics.workingCap)
                    .position(x: x, y: y)
            case .needsYou:
                FlowingDashes(colour: Theme.attention)
                    .frame(width: SwarmMetrics.threadGap.width, height: reach)
                    .position(x: x, y: y - reach / 2)
                glyphMark(Theme.attention) {
                    Text(verbatim: "?").font(Typography.micro).foregroundStyle(Theme.onFill)
                        .padding(-Space.xs)
                }
                .position(x: x, y: y)
            case .standingBy:
                ring(tint(lane.index)).position(x: x, y: y)
            case .stoodDown:
                cap.position(x: x, y: y)
            }
        }
        .opacity(dim)
    }

    // MARK: - What plays once

    @ViewBuilder
    private func plays(at y: CGFloat) -> some View {
        switch row.content {
        case .post(let post):
            if let from = row.from {
                let x = layout.x(from)
                Bead(wire: Wire(from: CGPoint(x: x, y: y - SwarmMetrics.beadRun), to: CGPoint(x: x, y: y)),
                     share: landing.bead)
                    .fill(tint(from))
                ForEach(row.to, id: \.self) { lane in
                    Ripple(centre: CGPoint(x: layout.x(lane), y: y), share: landing.ripple)
                        .stroke(post.kind == .problem ? Theme.deletion : tint(from), lineWidth: SwarmMetrics.tailLine)
                        .opacity(1 - landing.ripple)
                }
            }
        case .event(let event):
            if event.kind == .merged, let lane = row.lanes.first(where: \.merges) {
                Bead(wire: bend(lane, at: y), share: landing.bead)
                    .fill(tint(lane.index))
                Ripple(centre: CGPoint(x: layout.x(0), y: y), share: landing.ripple)
                    .stroke(Theme.dotOn, lineWidth: SwarmMetrics.tailLine)
                    .opacity(1 - landing.ripple)
            }
        case .now, .receipt:
            EmptyView()
        }
    }
}

// The upright parts of one lane in one row that are drawn with one kind of line.
private struct LaneStretch: Shape {
    let lane: Loom.Lane
    let line: Loom.Line
    let x: CGFloat
    let anchor: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        // A lane that bends back into the trunk leaves its own place above the mark.
        let turn = lane.merges ? anchor - SwarmMetrics.laneBend : anchor
        if lane.above == line {
            path.move(to: CGPoint(x: x, y: rect.minY))
            path.addLine(to: CGPoint(x: x, y: turn))
        }
        if lane.below == line {
            path.move(to: CGPoint(x: x, y: turn))
            path.addLine(to: CGPoint(x: x, y: rect.maxY))
        }
        return path
    }
}

// A dot part of the way along a wire. Nothing is drawn before it sets off or once it
// has arrived.
private struct Bead: Shape {
    let wire: Wire
    var share: CGFloat

    var animatableData: CGFloat {
        get { share }
        set { share = newValue }
    }

    func path(in rect: CGRect) -> Path {
        guard share > 0, share < 1 else { return Path() }
        let centre = wire.point(at: share)
        let radius = SwarmMetrics.bead / 2
        return Path(ellipseIn: CGRect(x: centre.x - radius, y: centre.y - radius,
                                      width: radius * 2, height: radius * 2))
    }
}

// A ring spreading out from where something landed. Nothing is drawn before it starts
// or once it has spread.
private struct Ripple: Shape {
    let centre: CGPoint
    var share: CGFloat

    var animatableData: CGFloat {
        get { share }
        set { share = newValue }
    }

    func path(in rect: CGRect) -> Path {
        guard share > 0, share < 1 else { return Path() }
        let radius = SwarmMetrics.ring * (0.4 + 2.2 * share)
        return Path(ellipseIn: CGRect(x: centre.x - radius, y: centre.y - radius,
                                      width: radius * 2, height: radius * 2))
    }
}

struct SwarmTick: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.midY + rect.height * 0.05))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.36, y: rect.maxY - rect.height * 0.12))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.12))
        return path
    }
}

private struct ProblemGlyph: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.55))
        path.move(to: CGPoint(x: rect.midX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        return path
    }
}

// MARK: - Heads

// What a head in the row is asked to do when a post lands on its member.
struct HeadPlays: Equatable {
    var hops = 0
    var shakes = 0
}

// The row of heads the board hangs from. There is one seat for each member the person
// asked for, a dashed ghost until its member joins, so nothing moves as the team fills.
// A thread runs from each head down into its lane. Clicking a head picks that member.
struct SwarmHeads: View {
    struct Head: Equatable {
        var member: Swarm.Member
        var face: SwarmFace
        var standing: Swarm.Standing
        var lane: Int
        var isViewer = false
    }

    let seats: [Swarm.Seat]
    // The members that have joined, by name.
    let heads: [String: Head]
    let layout: LoomLayout
    var picked: String? = nil
    var focus: Loom.Focus? = nil
    var plays: [String: HeadPlays] = [:]
    let pick: (String) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // Where a seat's head is centred in a row of this width.
    static func centre(of index: Int, among count: Int, width: CGFloat) -> CGFloat {
        (CGFloat(index) + 0.5) * width / CGFloat(max(count, 1))
    }

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let seatWidth = min(SwarmMetrics.seatWidth, width / CGFloat(max(seats.count, 1)))
            ZStack(alignment: .topLeading) {
                ForEach(Array(seats.enumerated()), id: \.element.id) { index, seat in
                    let centre = Self.centre(of: index, among: seats.count, width: width)
                    if let head = seat.member.flatMap({ heads[$0] }) {
                        HeadThread(wire: Wire(from: CGPoint(x: centre, y: SwarmMetrics.seatThread),
                                              to: CGPoint(x: layout.x(head.lane), y: SwarmMetrics.headsRow)),
                                   colour: head.standing == .stoodDown ? Theme.dotOff : head.face.colour,
                                   ink: ink(head),
                                   draws: isFresh(head.member))
                    }
                    Group {
                        if let head = seat.member.flatMap({ heads[$0] }) {
                            SwarmSeat(head: head, isPicked: picked == head.member.name,
                                      plays: plays[head.member.name] ?? HeadPlays(),
                                      drops: head.lane > 0 && isFresh(head.member)) {
                                pick(head.member.name)
                            }
                            .opacity(focus == nil || focus?.lanes.contains(head.lane) == true ? 1 : LoomInk.gone)
                        } else {
                            SwarmGhostSeat(role: seat.role)
                                .opacity(focus == nil ? 1 : LoomInk.gone)
                        }
                    }
                    .frame(width: seatWidth)
                    .offset(x: centre - seatWidth / 2, y: Space.md + Space.xxs)
                }
            }
        }
        .frame(height: SwarmMetrics.headsRow)
        .background(Theme.statusBand)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.hairline).frame(height: 1) }
        .motion(Motion.hover, value: focus)
        .motion(Motion.control, value: picked)
    }

    private func ink(_ head: Head) -> Double {
        if let focus, !focus.lanes.contains(head.lane) { return LoomInk.dimmed }
        return head.standing == .stoodDown ? LoomInk.gone : LoomInk.lane
    }

    private func isFresh(_ member: Swarm.Member) -> Bool {
        Date().timeIntervalSince(member.joinedAt) < SwarmPane.fresh
    }
}

// The thread from a head down into its lane. It draws itself for a member that has just
// joined.
private struct HeadThread: View {
    let wire: Wire
    let colour: Color
    let ink: Double

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drawn: Bool

    init(wire: Wire, colour: Color, ink: Double, draws: Bool) {
        self.wire = wire
        self.colour = colour
        self.ink = ink
        _drawn = State(initialValue: !draws)
    }

    var body: some View {
        wire.trim(from: 0, to: drawn ? 1 : 0)
            .stroke(colour, style: StrokeStyle(lineWidth: SwarmMetrics.laneLine, lineCap: .round))
            .opacity(ink)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onAppear {
                guard !drawn else { return }
                guard !reduceMotion else { return drawn = true }
                withAnimation(Motion.draw.delay(Motion.figureDropDuration / 2)) { drawn = true }
            }
    }
}

// One member's seat: its head, its name and the word for what it is doing. The hat says
// the role and the word says the state, so neither rests on colour.
private struct SwarmSeat: View {
    let head: SwarmHeads.Head
    let isPicked: Bool
    let plays: HeadPlays
    let drops: Bool
    let pick: () -> Void

    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: Space.xxs + 1) {
            Button(action: pick) {
                BobbleHead(image: head.face.image, colour: head.face.colour, role: head.face.role,
                           standing: head.tileStanding, width: SwarmMetrics.seatHead)
                    .overlay(alignment: .topTrailing) { badge }
                    .headActs(hops: plays.hops, shakes: plays.shakes, drops: drops)
                    .padding(.horizontal, Space.sm)
                    .frame(height: ControlHeight.xl + Space.md)
                    .background {
                        RoundedRectangle(cornerRadius: Radius.card)
                            .fill(isPicked ? Theme.card : .clear)
                            .overlay(RoundedRectangle(cornerRadius: Radius.card)
                                .strokeBorder(isPicked ? Theme.accent : .clear, lineWidth: SwarmMetrics.tailLine))
                    }
                    .overlay(FocusRingStroke(focused: focused, cornerRadius: Radius.card))
                    .contentShape(RoundedRectangle(cornerRadius: Radius.card))
            }
            .buttonStyle(.plain)
            .focused($focused)
            .hoverLift(amount: Motion.smallLift)
            .accessibilityLabel("@\(head.member.name), \(head.member.role.rawValue) on \(head.member.agent.title), "
                + head.stateWord.lowercased())
            .accessibilityHint(isPicked ? "Shows the whole board" : "Shows only its posts and opens its card")
            .accessibilityAddTraits(isPicked ? .isSelected : [])
            .accessibilityIdentifier("swarm-head-\(head.member.name)")
            Text(head.member.name)
                .font(Typography.caption.weight(.semibold))
                .lineLimit(1)
                .truncationMode(.tail)
                .accessibilityHidden(true)
            Text(head.stateWord)
                .capsText()
                .foregroundStyle(head.stateInk)
                .lineLimit(1)
                .contentTransition(.opacity)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, Space.xxs)
        .motion(Motion.control, value: head.standing)
        .motion(Motion.pop, value: head.member.merged != nil)
    }

    @ViewBuilder private var badge: some View {
        if head.standing == .needsYou {
            Circle().fill(Theme.attention)
                .frame(width: SwarmMetrics.tileTick, height: SwarmMetrics.tileTick)
                .overlay { Text(verbatim: "?").font(Typography.micro).foregroundStyle(Theme.onFill) }
                .background(Circle().fill(Theme.statusBand).padding(-Space.xxs + 0.5))
                .transition(.opacity)
        } else if head.member.merged != nil {
            Circle().fill(Theme.dotOn)
                .frame(width: SwarmMetrics.tileTick, height: SwarmMetrics.tileTick)
                .overlay {
                    SwarmTick()
                        .stroke(Theme.onFill, style: StrokeStyle(lineWidth: SwarmMetrics.tailLine, lineCap: .round,
                                                                 lineJoin: .round))
                        .padding(Space.xs)
                }
                .background(Circle().fill(Theme.statusBand).padding(-Space.xxs + 0.5))
                .transition(.opacity)
        }
    }
}

// A place held for a member the person asked for that has not joined yet.
private struct SwarmGhostSeat: View {
    let role: Swarm.Role

    var body: some View {
        VStack(spacing: Space.xxs + 1) {
            Color.clear
                .frame(width: SwarmMetrics.seatGhost, height: SwarmMetrics.seatGhost)
                .dashedSlot(Color(nsColor: .tertiaryLabelColor), cornerRadius: SwarmMetrics.seatGhost / 2)
                .frame(height: ControlHeight.xl + Space.md)
            Text(role.rawValue)
                .font(Typography.caption)
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("A place held for a \(role.rawValue) that has not joined yet")
    }
}

extension SwarmHeads.Head {
    var tileStanding: MemberTile.Standing {
        switch standing {
        case .needsYou: .needsYou
        case .working: .working
        case .standingBy: member.merged == nil ? .waiting : .merged
        case .stoodDown: .gone(merged: member.merged != nil)
        }
    }

    var stateWord: String {
        switch standing {
        case .needsYou: "NEEDS YOU"
        case .working: "WORKING"
        case .standingBy: member.merged == nil ? "STANDING BY" : "MERGED"
        case .stoodDown: member.merged == nil ? "REMOVED" : "MERGED"
        }
    }

    var stateInk: Color {
        switch standing {
        case .needsYou: Theme.attentionText
        case .working: Theme.addition
        case .standingBy, .stoodDown: Color(nsColor: .tertiaryLabelColor)
        }
    }
}

// MARK: - A member's card

// One member, opened from its head: its role, agent and model, its bot and a line that
// bot says, where its work stands, and the way into its session.
struct SwarmMemberCard: View {
    let head: SwarmHeads.Head
    // Picks which of the bot's lines a working member says.
    var turn = 0
    var branch: String? = nil
    var progress: SwarmGit.Progress? = nil
    var width = SwarmMetrics.memberCard
    // Nil for a member with no session to open: one that is gone, or the one being read.
    var open: (() -> Void)? = nil
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Space.md + Space.xxs) {
                BobbleHead(image: head.face.image, colour: head.face.colour, role: head.face.role,
                           standing: head.tileStanding, width: SwarmMetrics.cardHead)
                VStack(alignment: .leading, spacing: Space.xxs) {
                    // In a narrow card the role's chip gives way before the name does.
                    // The hat still says the role.
                    ViewThatFits(in: .horizontal) {
                        nameLine(showsRole: true)
                        nameLine(showsRole: false)
                    }
                    Text([head.member.agent.title, head.member.model].compactMap { $0 }.joined(separator: " · "))
                        .font(Typography.data)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                GlyphButton(icon: "xmark", side: ControlHeight.sm, action: close)
                    .appTooltip("Show the whole board")
                    .accessibilityLabel("Show the whole board")
                    .frame(maxHeight: .infinity, alignment: .top)
            }
            .fixedSize(horizontal: false, vertical: true)
            persona
                .padding(.top, Space.md + Space.xxs)
            work
                .padding(.top, Space.sm)
            Rectangle().fill(Theme.hairline).frame(height: 1)
                .padding(.top, Space.lg)
            HStack(spacing: Space.md) {
                if let open {
                    ActionButton(title: "Open session", tone: .outlined, height: ControlHeight.sm,
                                 trailingIcon: "chevron.right", action: open)
                } else {
                    Text(head.isViewer ? "This is the session you are in" : "Its session is gone")
                        .font(Typography.data)
                        .foregroundStyle(.tertiary)
                }
                Spacer(minLength: Space.sm)
                InlineLink(title: "Show the whole board", action: close)
            }
            .padding(.top, Space.md + Space.xxs)
        }
        .padding(Space.card)
        .frame(width: width)
        .floatingCard(cornerRadius: Radius.floating)
        .motion(Motion.control, value: head.standing)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("@\(head.member.name)")
        .accessibilityIdentifier("swarm-member-\(head.member.name)")
    }

    private func nameLine(showsRole: Bool) -> some View {
        HStack(spacing: Space.sm) {
            Text("@\(head.member.name)").font(Typography.label)
                .lineLimit(1)
                .fixedSize(horizontal: showsRole, vertical: false)
            if showsRole {
                MonoChip(text: head.member.role.rawValue.uppercased(),
                         tint: head.member.role == .coordinator ? Theme.accent : nil)
                    .fixedSize()
            }
            if head.isViewer {
                MonoChip(text: "YOU", bordered: true).fixedSize()
            }
            Text(head.stateWord).capsText().foregroundStyle(head.stateInk)
                .fixedSize()
                .contentTransition(.opacity)
        }
    }

    // The member's bot and what it has to say: a line it says while it works, or the
    // sentence that describes it.
    private var persona: some View {
        let personality = head.face.personality
        let words = personality.workingWords
        let line = head.standing == .working && !words.isEmpty
            ? words[(head.member.name.count + turn) % words.count] + "\u{2026}" : personality.detail
        return HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
            Text(personality.title).font(Typography.caption.weight(.semibold)).fixedSize()
            Text(line)
                .font(.serif(Typography.Size.detail, .regular))
                .italic()
                .foregroundStyle(.secondary)
                .truncationMode(.tail)
                .contentTransition(.opacity)
        }
        .lineLimit(1)
    }

    // Where the member's work stands: a worker's branch and how far it has got, the
    // branch the coordinator merges into, and for a verifier that it only reads.
    @ViewBuilder private var work: some View {
        HStack(spacing: Space.md) {
            switch head.member.role {
            case .verifier:
                Text("reads every worker's branch, writes nothing")
                    .font(Typography.data)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            case .coordinator:
                if let branch {
                    Image(systemName: "arrow.triangle.branch").font(Typography.caption).foregroundStyle(.tertiary)
                    Text(branch).font(Typography.data).foregroundStyle(.secondary)
                        .truncationMode(.head)
                }
            case .worker:
                if let branch {
                    Image(systemName: "arrow.triangle.branch").font(Typography.caption).foregroundStyle(.tertiary)
                    Text(branch).font(Typography.data).foregroundStyle(.secondary)
                        .truncationMode(.head)
                }
                if let progress, progress.commits > 0 {
                    DiffPair(added: progress.added, removed: progress.removed)
                        .fixedSize()
                    Text(counted(progress.commits, "commit"))
                        .font(Typography.data)
                        .foregroundStyle(.secondary)
                        .fixedSize()
                } else if head.standing != .stoodDown {
                    Text("no commits yet")
                        .font(Typography.data)
                        .foregroundStyle(.tertiary)
                        .fixedSize()
                }
            }
        }
        .lineLimit(1)
    }
}

// The pointer on a member's card, aimed at the head it opened from.
struct SwarmCardNotch: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        return path
    }
}
