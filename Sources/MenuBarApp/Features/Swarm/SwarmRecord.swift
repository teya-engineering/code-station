import SwiftUI
import StationCore

// The swarm's history as marks along one line, from when it started to now: one for
// every post, and one for every merge. It is a second view of the board, so every post
// on the board has a mark here and every mark leads back to its line on the board.
struct SwarmRecord: Equatable {
    struct Tick: Identifiable, Equatable {
        enum Kind: Equatable { case post, problem, signOff, merge }

        // The id of the line on the board the tick stands for.
        var id: String
        var kind: Kind
        var date: Date
        // The post's author, or the member whose work was merged.
        var member: String
        var label: String
    }

    let start: Date
    let end: Date
    let ticks: [Tick]

    // A finished swarm's record stops where the team did. A running one runs to now.
    init(_ swarm: Swarm, now: Date = Date()) {
        start = swarm.createdAt
        end = max(swarm.finishedAt ?? now, swarm.createdAt)
        ticks = swarm.feed.compactMap { item in
            switch item {
            case .post(let post):
                let kind: Tick.Kind = switch post.kind {
                case .problem: .problem
                case .signOff: .signOff
                case .brief, nil: .post
                }
                let said = post.kind.map { $0.title + ", " } ?? ""
                return Tick(id: item.id, kind: kind, date: post.date, member: post.from,
                            label: "\(said)post \(post.number) from @\(post.from)")
            case .event(let event):
                guard event.kind == .merged else { return nil }
                return Tick(id: item.id, kind: .merge, date: event.date, member: event.member,
                            label: "Merged @\(event.member)")
            }
        }
    }

    // How far along the line a moment is, from 0 at the start to 1 at the end. A young
    // swarm is drawn over a stretch longer than its age, so its first posts sit near
    // the start instead of spread over the whole line.
    func share(of date: Date) -> CGFloat {
        let span = max(end.timeIntervalSince(start), SwarmMetrics.recordMinSpan)
        return CGFloat(min(max(date.timeIntervalSince(start) / span, 0), 1))
    }
}

// The strip that closes the band: the record drawn as ticks. A post is a tick in its
// author's colour, taller and red for a problem, taller and green for a sign-off. A
// merge is a green diamond. The shape and height say the kind, so it never rests on
// colour. Pointing at a tick or giving it focus shows what it stands for, and a click
// opens the board there.
struct SwarmRecordStrip: View {
    let record: SwarmRecord
    // Each member's colour, by name.
    let tints: [String: Color]
    var tucked = false
    var finished = false
    // The member whose ticks stay lit while the rest dim.
    var lit: String? = nil
    // Plays the rule drawing itself, for a band that has just arrived.
    var draws = false
    // The tick under the pointer or with focus, and where its middle is along the strip.
    let point: (SwarmRecord.Tick?, CGFloat) -> Void
    let open: (SwarmRecord.Tick) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drawn = false

    var body: some View {
        GeometryReader { geometry in
            let track = max(geometry.size.width - SwarmMetrics.recordLeading - SwarmMetrics.recordTrailing, 1)
            ZStack(alignment: .bottomLeading) {
                Rectangle()
                    .fill(Theme.border)
                    .frame(width: drawn || !draws ? track : 0, height: SwarmMetrics.tieLine)
                    .offset(x: SwarmMetrics.recordLeading)
                ForEach(record.ticks) { tick in
                    let x = SwarmMetrics.recordLeading + track * record.share(of: tick.date)
                    SwarmRecordTick(tick: tick, colour: tints[tick.member] ?? Theme.dotOff, tucked: tucked,
                                    dimmed: lit != nil && lit != tick.member,
                                    fresh: Date().timeIntervalSince(tick.date) < SwarmBoard.fresh,
                                    point: { point($0 ? tick : nil, x) }, open: { open(tick) })
                        .offset(x: x - SwarmMetrics.tickHit.width / 2)
                }
                now.offset(x: SwarmMetrics.recordLeading + track)
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .bottomLeading)
        }
        .frame(height: tucked ? SwarmMetrics.recordTucked : SwarmMetrics.record)
        .background {
            ZStack {
                if !tucked {
                    Theme.swarmStrip
                    HStack {
                        Text(record.start, format: .dateTime.hour().minute())
                            .capsText()
                            .foregroundStyle(Theme.secondaryTextOnWash)
                        Spacer(minLength: 0)
                        Text(finished ? "END" : "NOW").capsText().foregroundStyle(Theme.accent)
                    }
                    .padding(.leading, Space.pane)
                    .padding(.trailing, Space.lg)
                    .transition(.opacity)
                    .accessibilityHidden(true)
                }
            }
        }
        .overlay(alignment: .top) { if !tucked { Hairline(Theme.swarmEdge) } }
        .overlay(alignment: .bottom) { Hairline(Theme.swarmEdge) }
        .motion(Motion.hover, value: lit)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Posts over time")
        .onAppear {
            guard draws, !drawn else { return }
            guard !reduceMotion else { return drawn = true }
            withAnimation(Motion.draw.delay(Motion.revealDuration)) { drawn = true }
        }
    }

    // The present moment, where the line ends: a short bar under a dot that breathes
    // while the team is still at work.
    private var now: some View {
        Capsule()
            .fill(Theme.accent)
            .frame(width: SwarmMetrics.tailLine, height: tucked ? SwarmMetrics.recordTucked : SwarmMetrics.tickTall.height)
            .overlay(alignment: .top) {
                if !tucked {
                    PulsingDot(colour: Theme.accent, size: SwarmMetrics.stateDot)
                        .opacity(finished ? 0 : 1)
                        .offset(y: -SwarmMetrics.stateDot / 3)
                }
            }
            .accessibilityHidden(true)
    }
}

private struct SwarmRecordTick: View {
    let tick: SwarmRecord.Tick
    let colour: Color
    let tucked: Bool
    let dimmed: Bool
    let point: (Bool) -> Void
    let open: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false
    @State private var landed: Bool
    @FocusState private var focused: Bool

    init(tick: SwarmRecord.Tick, colour: Color, tucked: Bool, dimmed: Bool, fresh: Bool,
         point: @escaping (Bool) -> Void, open: @escaping () -> Void) {
        self.tick = tick
        self.colour = colour
        self.tucked = tucked
        self.dimmed = dimmed
        self.point = point
        self.open = open
        _landed = State(initialValue: !fresh)
    }

    var body: some View {
        Button(action: open) {
            mark
                .offset(y: landed ? 0 : -SwarmMetrics.record)
                .opacity(landed ? (dimmed ? LoomInk.row : 1) : 0)
                .frame(width: SwarmMetrics.tickHit.width,
                       height: tucked ? SwarmMetrics.recordTucked : SwarmMetrics.tickHit.height,
                       alignment: .bottom)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focused($focused)
        .overlay(FocusRingStroke(focused: focused, cornerRadius: Radius.tag))
        .onPointerHover { inside in
            hovering = inside
            point(inside)
        }
        .onChange(of: focused) { _, inside in point(inside) }
        .motion(Motion.hover, value: hovering)
        .motion(Motion.hover, value: dimmed)
        .accessibilityLabel(tick.label)
        .accessibilityHint("Opens the board there")
        .accessibilityIdentifier("swarm-tick-\(tick.id)")
        .onAppear {
            guard !landed else { return }
            guard !reduceMotion else { return landed = true }
            // The tick drops once the post's bead has had time to land.
            withAnimation(Motion.pop.delay(Motion.wireRunDuration)) { landed = true }
        }
    }

    @ViewBuilder private var mark: some View {
        // A tick under the pointer stands a little taller, as a plain change of size
        // rather than a scale, since the mark is only a few points high.
        let lifted = hovering || focused
        switch tick.kind {
        case .merge:
            let side = (tucked ? SwarmMetrics.tickTucked : SwarmMetrics.tickMerge) + (lifted ? Space.xxs : 0)
            SwarmDiamond()
                .fill(Theme.dotOn)
                .frame(width: side, height: side)
                .padding(.bottom, tucked ? Space.xxs / 2 : Space.xxs)
        case .post, .problem, .signOff:
            let size = tick.kind == .post ? SwarmMetrics.tick : SwarmMetrics.tickTall
            let height = tucked ? SwarmMetrics.tickTucked : size.height + (lifted ? Space.xxs : 0)
            UnevenRoundedRectangle(topLeadingRadius: Space.xxs / 2, topTrailingRadius: Space.xxs / 2)
                .fill(tick.kind == .problem ? Theme.deletion : tick.kind == .signOff ? Theme.dotOn : colour)
                .frame(width: size.width, height: height)
        }
    }
}

// A square stood on its corner, the mark of a merge and of a brief.
struct SwarmDiamond: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.midY))
        path.closeSubpath()
        return path
    }
}
