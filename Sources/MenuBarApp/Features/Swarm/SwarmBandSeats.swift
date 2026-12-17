import SwiftUI
import StationCore

// Where everything on the band stands at one width, for one size of team. The seats are
// placed by this, not measured, so a post can be thrown from one head to another and a
// card hung under a head without reading the layout back.
//
// As the pane narrows the latest post gives way first, then the lines under the names,
// the smaller readings and the words on the commands. As the team grows the lines give
// way, then the names, which also go when a seat is too narrow for a full head. The team
// and the record never give way.
struct SwarmBandLayout: Equatable {
    // The band above its record, whole and tucked.
    static let body = SwarmMetrics.band - SwarmMetrics.record
    static let tuckedBody = SwarmMetrics.bandTucked - SwarmMetrics.recordTucked
    // The column of glyph buttons at the band's trailing end, with its insets.
    static let actions = Space.xs + ControlHeight.md + Space.xs

    let width: CGFloat
    let seats: Int
    // Whether the band carries the commands only the coordinator has.
    var commands = true

    var showsLatest: Bool { width >= SwarmMetrics.bandLatestBreak }
    var isNarrow: Bool { width < SwarmMetrics.bandNarrowBreak }
    var showsLines: Bool { !isNarrow && seats <= SwarmMetrics.seatsBeforeDense }
    var showsNames: Bool { seats <= SwarmMetrics.seatsBeforeCrowd && seatWidth >= SwarmMetrics.stageHead }
    var head: CGFloat { showsNames ? SwarmMetrics.stageHead : SwarmMetrics.stageHeadCrowd }

    // The commands stand beside the glyph buttons: in words, or as glyphs in a narrow
    // pane, where the room goes to the team.
    var commandsWidth: CGFloat {
        commands ? (isNarrow ? ControlHeight.md : SwarmMetrics.bandCommands) + Space.sm : 0
    }

    var trailing: CGFloat {
        Self.actions + commandsWidth + (showsLatest ? SwarmMetrics.bandLatest + Space.md : 0)
    }

    // The lead block gives up room before a seat gets narrower than it can be.
    var lead: CGFloat {
        if isNarrow { return SwarmMetrics.bandLeadNarrow }
        guard showsLatest else { return SwarmMetrics.bandLeadMedium }
        let stageNeeds = CGFloat(seats) * SwarmMetrics.stageSeatMin + Space.md * 2
        return min(SwarmMetrics.bandLead, max(SwarmMetrics.bandLeadMin, width - trailing - stageNeeds))
    }

    var stage: CGFloat { max(width - lead - trailing, 0) }

    var seatWidth: CGFloat {
        min(SwarmMetrics.stageSeatMax, max(stage - Space.md * 2, 0) / CGFloat(max(seats, 1)))
    }

    var seatHeight: CGFloat {
        BobbleheadArt.headHeight(for: head) + Space.xs + SwarmMetrics.shelf
            + (showsNames ? Space.xs + SwarmMetrics.seatName : 0)
            + (showsLines ? SwarmMetrics.seatLine : 0)
    }

    // The top of a seat, from the top of the band. The seats stand on the band's foot.
    var seatTop: CGFloat { Self.body - SwarmMetrics.stageFoot - seatHeight }

    // A seat's leading edge, from the leading edge of the band. The row of seats is
    // centred on the stage.
    func seatX(_ index: Int) -> CGFloat {
        let row = seatWidth * CGFloat(seats)
        return lead + (stage - row) / 2 + CGFloat(index) * seatWidth
    }

    func headFrame(_ index: Int) -> CGRect {
        CGRect(x: seatX(index) + (seatWidth - head) / 2, y: seatTop,
               width: head, height: BobbleheadArt.headHeight(for: head))
    }

    // The middle of a seat's shelf, where merged work leaves it and arrives.
    func shelfPoint(_ index: Int) -> CGPoint {
        let head = headFrame(index)
        return CGPoint(x: head.midX, y: head.maxY + Space.xs + SwarmMetrics.shelf / 2)
    }

    // Where a post leaves or lands on a head: the top of its hat.
    static func anchor(of head: CGRect) -> CGPoint {
        CGPoint(x: head.midX, y: head.minY + max(Space.xxs, head.height * 0.1))
    }
}

// What a seat says about its member. It is what the board knows, read for the band: a
// member whose work was merged shows that even after it stood down, and once the whole
// swarm is finished nobody is drawn as gone.
enum SwarmSeatState: Equatable {
    case working, standingBy, needsYou, merged, removed

    init(_ head: SwarmHeads.Head, finished: Bool) {
        let merged = head.member.merged != nil
        switch head.standing {
        case .needsYou: self = .needsYou
        case .working: self = .working
        case .standingBy: self = merged ? .merged : .standingBy
        case .stoodDown: self = merged ? .merged : finished ? .standingBy : .removed
        }
    }

    var word: String {
        switch self {
        case .working: "working"
        case .standingBy: "standing by"
        case .needsYou: "needs you"
        case .merged: "merged"
        case .removed: "removed"
        }
    }

    // How the head is drawn. The hat light is the state light.
    var tile: MemberTile.Standing {
        switch self {
        case .working: .working
        case .standingBy: .waiting
        case .needsYou: .needsYou
        case .merged: .merged
        case .removed: .gone(merged: false)
        }
    }
}

// One member's seat on the band: its head on its own stretch of shelf, its name, and one
// line that says what it is doing. The hat says the role and the line says the state, so
// neither rests on colour. A click opens the member's card under the head.
struct SwarmBandSeat: View {
    let head: SwarmHeads.Head
    let layout: SwarmBandLayout
    var isPicked = false
    // Faded while another member is picked.
    var dimmed = false
    var finished = false
    var plays = HeadPlays()
    var drops = false
    // Hidden while the head is flown between the band's two sizes.
    var hidesHead = false
    // The band is tucked, so the seat is put away: its shelf pulled in and its words
    // dropped. The head is carried to the slim line by the band.
    var stowed = false
    // How long after the band is shown whole this seat's head lands, which is when its
    // shelf draws out, and how long this seat waits before it is put away.
    var landsAfter: TimeInterval = 0
    var leavesAfter: TimeInterval = 0
    let pick: () -> Void
    let hover: (Bool) -> Void

    @Environment(SessionRunner.self) private var runner
    @Environment(ProjectStore.self) private var store
    @State private var hovering = false
    @State private var pressed = false
    @FocusState private var focused: Bool

    private var state: SwarmSeatState { SwarmSeatState(head, finished: finished) }

    var body: some View {
        let state = state
        Button(action: pick) {
            VStack(spacing: 0) {
                figure(state)
                    .offset(y: pressed ? 1 : hovering ? -Space.xxs : 0)
                SwarmShelf(state: state, colour: head.face.colour, finished: finished, flows: !stowed)
                    .writesOut(!stowed, from: .center, after: landsAfter, leavesAfter: leavesAfter)
                    .padding(.top, Space.xs)
                if layout.showsNames {
                    Text(verbatim: "@\(head.member.name)")
                        .font(layout.showsLines ? Typography.label : Typography.caption)
                        .foregroundStyle(state == .removed ? .secondary : .primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(height: SwarmMetrics.seatName)
                        .padding(.top, Space.xs)
                        .stepsIn(!stowed, after: landsAfter + Motion.wireStep, leavesAfter: leavesAfter,
                                 drop: Space.xxs)
                }
                if layout.showsLines {
                    line(state)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(height: SwarmMetrics.seatLine)
                        .stepsIn(!stowed, after: landsAfter + Motion.wireStep * 2, leavesAfter: leavesAfter,
                                 drop: Space.xxs)
                }
            }
            .padding(.horizontal, Space.xxs)
            .frame(width: layout.seatWidth)
            .contentShape(RoundedRectangle(cornerRadius: Radius.control))
        }
        .buttonStyle(PressTracking(pressed: $pressed))
        .focused($focused)
        .overlay(FocusRingStroke(focused: focused, cornerRadius: Radius.control))
        .opacity(dimmed ? LoomInk.gone : 1)
        .onPointerHover { inside in
            hovering = inside
            hover(inside)
        }
        .motion(Motion.hover, value: hovering)
        .motion(Motion.hover, value: pressed)
        .motion(Motion.hover, value: dimmed)
        .motion(Motion.control, value: state)
        .motion(Motion.control, value: isPicked)
        .accessibilityLabel("@\(head.member.name), \(head.member.role.rawValue), \(state.word)")
        .accessibilityHint(isPicked ? "Closes its card" : "Opens its card")
        .accessibilityAddTraits(isPicked ? .isSelected : [])
        .accessibilityIdentifier("swarm-head-\(head.member.name)")
    }

    // The head with what stands round it: an amber ring while the member waits for the
    // person, an accent ring while it is picked, and a tick once its work is merged.
    private func figure(_ state: SwarmSeatState) -> some View {
        let height = BobbleheadArt.headHeight(for: layout.head)
        let scale = layout.head / BobbleheadArt.headBox.width
        let face = BobbleheadArt.faceRadius * 2 * scale
        let centre = (BobbleheadArt.headCentre.y - BobbleheadArt.headBox.minY) * scale
        return BobbleHead(image: head.face.image, colour: head.face.colour, role: head.face.role,
                          standing: state.tile, width: layout.head)
            .headActs(hops: plays.hops, shakes: plays.shakes, bobbles: plays.bobbles, leans: plays.leans,
                      ring: head.face.colour, drops: drops)
            .swapsAtOnce(hidden: hidesHead)
            .stepsIn(!stowed, drop: 0)
            .background {
                ZStack {
                    Circle()
                        .strokeBorder(Theme.attention, lineWidth: SwarmMetrics.laneLine)
                        .frame(width: face + SwarmMetrics.seatHalo * 2, height: face + SwarmMetrics.seatHalo * 2)
                        .opacity(state == .needsYou && !stowed ? 0.7 : 0)
                    Circle()
                        .strokeBorder(Theme.accent, lineWidth: SwarmMetrics.laneLine)
                        .frame(width: face + SwarmMetrics.seatPick * 2, height: face + SwarmMetrics.seatPick * 2)
                        .opacity(isPicked && !stowed ? 1 : 0)
                }
                .position(x: layout.head / 2, y: centre)
            }
            .overlay(alignment: .top) {
                // The light on the hat pings while the member works or waits.
                if state == .working || state == .needsYou, !hidesHead, !stowed {
                    let light = BobbleheadArt.lightCentre(head.face.role)
                    let side = BobbleheadArt.lightRadius * 2 * scale * 3
                    BreathingCircle(colour: state == .needsYou ? Theme.attention : Theme.dotOn,
                                    restingScale: 0.35, fullScale: 1, restingOpacity: 0.8, fullOpacity: 0)
                        .frame(width: side, height: side)
                        .position(x: (light.x - BobbleheadArt.headBox.minX) * scale,
                                  y: (light.y - BobbleheadArt.headBox.minY) * scale)
                        .transition(.opacity)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if state == .merged, !stowed {
                    Circle().fill(Theme.accentFill)
                        .frame(width: SwarmMetrics.tileTick, height: SwarmMetrics.tileTick)
                        .overlay {
                            SwarmTick()
                                .stroke(Theme.onFill, style: StrokeStyle(lineWidth: SwarmMetrics.tailLine,
                                                                         lineCap: .round, lineJoin: .round))
                                .padding(Space.xs)
                        }
                        .background(Circle().fill(Theme.swarmFloor).padding(-Space.xxs))
                        .offset(x: Space.xs, y: Space.xxs)
                        .transition(.opacity)
                }
            }
            .frame(width: layout.head, height: height)
            .motion(Motion.pop, value: state == .merged)
            // What stands round the head leaves with it and comes back once it has landed.
            .motion(stowed ? Motion.leave : Motion.reveal.delay(landsAfter + Motion.wireStep), value: stowed)
    }

    @ViewBuilder
    private func line(_ state: SwarmSeatState) -> some View {
        switch state {
        case .needsYou:
            Text("Needs you").font(Typography.caption.weight(.semibold)).foregroundStyle(Theme.attentionText)
        case .removed:
            Text("Removed").font(Typography.caption).foregroundStyle(.tertiary)
        case .merged:
            if let merge = head.member.merged {
                DiffPair(added: merge.added, removed: merge.removed, onWash: true).fixedSize()
            }
        case .working:
            // A seat that is put away does not follow each call its member makes.
            Text(stowed ? "Working" : activity).font(Typography.caption).foregroundStyle(Theme.secondaryTextOnWash)
        case .standingBy:
            Text(finished ? (head.member.role == .coordinator ? "Finished" : "Stood down") : "Standing by")
                .font(Typography.caption)
                .foregroundStyle(.tertiary)
        }
    }

    // The call the member has in flight, as the sidebar words it. Read here, so a new
    // call redraws this seat and not the band.
    private var activity: String {
        guard let tool = runner.runningTool(head.member.sessionID) else { return "Working" }
        let root = store.session(head.member.sessionID).flatMap { store.workingDirectory(for: $0) } ?? ""
        return ToolPresentationCache.presentation(for: tool, projectPath: root).label
    }
}

// Tells its owner while the button is held down, so the owner can draw the press itself.
private struct PressTracking: ButtonStyle {
    @Binding var pressed: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .onChange(of: configuration.isPressed) { _, down in pressed = down }
    }
}

// The stretch of shelf a member's head stands on. Work goes along the shelf: dashes run
// toward the coordinator while the member works, it fills green once its work is merged,
// and the whole shelf turns solid when the swarm is finished.
struct SwarmShelf: View {
    let state: SwarmSeatState
    let colour: Color
    var finished = false
    // Off for a shelf that is not on show, so its dashes do not run unseen.
    var flows = true

    var body: some View {
        let solid: Color? = finished ? Theme.accent : state == .merged ? Theme.dotOn : nil
        ZStack(alignment: .leading) {
            Capsule().fill(base)
            if flows, !finished, state == .working || state == .needsYou {
                FlowingDashes(colour: state == .needsYou ? Theme.attention : colour,
                              lineWidth: SwarmMetrics.shelf, axis: .horizontal)
                    .transition(.opacity)
            }
            GeometryReader { geometry in
                Rectangle()
                    .fill(solid ?? .clear)
                    .frame(width: solid == nil ? 0 : geometry.size.width)
            }
        }
        .frame(height: SwarmMetrics.shelf)
        .clipShape(Capsule())
        .motion(Motion.draw, value: solid != nil)
        .accessibilityHidden(true)
    }

    private var base: Color {
        switch state {
        case .needsYou: Theme.attention.opacity(0.3)
        case .removed: Theme.dotOff.opacity(0.4)
        case .working, .standingBy, .merged: colour.opacity(0.3)
        }
    }
}

// A place held for a member the person asked for that has not joined yet: a dashed ring
// where the head will drop, on a dotted stretch of shelf.
struct SwarmBandGhostSeat: View {
    let role: Swarm.Role
    let layout: SwarmBandLayout

    var body: some View {
        let ghost = min(SwarmMetrics.seatGhost, layout.head)
        VStack(spacing: 0) {
            Color.clear
                .frame(width: ghost, height: ghost)
                .dashedSlot(Theme.dotOff, cornerRadius: ghost / 2)
                .frame(width: layout.head, height: BobbleheadArt.headHeight(for: layout.head), alignment: .bottom)
            Line()
                .stroke(Theme.dotOff, style: StrokeStyle(lineWidth: SwarmMetrics.tailLine, lineCap: .round,
                                                         dash: [0.5, 5]))
                .frame(height: SwarmMetrics.shelf)
                .opacity(0.6)
                .padding(.top, Space.xs)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Space.xxs)
        .frame(width: layout.seatWidth, height: layout.seatHeight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("A place held for a \(role.rawValue) that has not joined yet")
    }

    private struct Line: Shape {
        func path(in rect: CGRect) -> Path {
            var path = Path()
            path.move(to: CGPoint(x: rect.minX, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            return path
        }
    }
}

// A member's small head on the tucked band. It opens the same card the seat does.
struct SwarmBandMini: View {
    let head: SwarmHeads.Head
    var isPicked = false
    var finished = false
    var plays = HeadPlays()
    var hidesHead = false
    // The band is whole, so the small head is put away.
    var stowed = false
    let pick: () -> Void

    @State private var hovering = false
    @FocusState private var focused: Bool

    var body: some View {
        let state = SwarmSeatState(head, finished: finished)
        Button(action: pick) {
            BobbleHead(image: head.face.image, colour: head.face.colour, role: head.face.role,
                       standing: state.tile, width: SwarmMetrics.tuckedHead)
                .headActs(hops: plays.hops, shakes: plays.shakes, bobbles: plays.bobbles, leans: plays.leans,
                          ring: head.face.colour)
                .swapsAtOnce(hidden: hidesHead)
                .stepsIn(!stowed, drop: 0)
                .offset(y: hovering ? -Space.xxs : 0)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focused($focused)
        .overlay(FocusRingStroke(focused: focused, cornerRadius: Radius.inset))
        .onPointerHover { hovering = $0 }
        .motion(Motion.hover, value: hovering)
        .accessibilityLabel("@\(head.member.name), \(head.member.role.rawValue), \(state.word)")
        .accessibilityHint(isPicked ? "Closes its card" : "Opens its card")
        .accessibilityAddTraits(isPicked ? .isSelected : [])
        .accessibilityIdentifier("swarm-mini-\(head.member.name)")
    }
}

// The dashed ring that stands in, on the tucked band, for a member still to join.
struct SwarmBandGhostMini: View {
    let role: Swarm.Role

    var body: some View {
        let ghost = SwarmMetrics.tuckedHead - Space.sm
        Color.clear
            .frame(width: ghost, height: ghost)
            .dashedSlot(Theme.dotOff, cornerRadius: ghost / 2)
            .frame(width: SwarmMetrics.tuckedHead, height: BobbleheadArt.headHeight(for: SwarmMetrics.tuckedHead),
                   alignment: .bottom)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("A place held for a \(role.rawValue) that has not joined yet")
    }
}
