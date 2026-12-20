import SwiftUI
import StationCore

// A run drawn as a weave. Every member has a lane and the coordinator's lane is the
// trunk. A brief forks a line in the worker's colour down to its lane, a merge bends
// back into the trunk and lands as a diamond, a post is a route from its author to
// everyone it reached, and a commit is a bead on its lane. In a swarm's room the weave is
// the whole life of the swarm: it starts at the swarm's mark, and once the team is done it
// ends the way the plan said it would, at the merge node, the stub and the chat's hub.
struct SwarmTimeline: View {
    private typealias Metrics = SwarmCanvasMetrics

    // How the weave of a room ends, and what its end marks open.
    struct Ends {
        // The team is done, so the end is drawn.
        var ready: Bool
        var delivered: Bool
        var merge: () -> Void
        var chat: () -> Void
    }

    let log: SwarmActivity
    let seats: [SwarmCanvasSeat]
    let playback: SwarmPlayback
    let namespace: Namespace.ID
    let status: String
    // When the team stood down. Nil while the run is still open.
    var finished: Date? = nil
    let pick: (String) -> Void
    let inspect: (SwarmActivity.Event) -> Void
    var result: () -> Void = {}
    // Nil for a board opened from a member's chat, which has no end to draw.
    var ends: Ends? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focused: String?
    @State private var hovered: String?
    // Each replay draws the weave again, and each arrival sends the dot to the chat's hub.
    @State private var replay = 0
    @State private var arrival: Int?

    private var ended: Bool { ends?.ready == true }
    // How far the track starts from the lane column. A room leaves room for the swarm's
    // mark, which the trunk starts from.
    private var lead: CGFloat { ends == nil ? Space.pane : Space.pane + ControlHeight.sm }

    // Where a moment and a lane fall inside the track.
    private struct Plot {
        let log: SwarmActivity
        let track: CGFloat
        let height: CGFloat
        let bar: CGFloat
        let lanes: [String: Int]

        func x(_ date: Date) -> CGFloat { track * log.record.share(of: date) }
        func y(_ lane: Int) -> CGFloat { (CGFloat(lane) + 0.5) * height }
        // The edge of a lane's ribbons that faces another lane.
        func edge(_ lane: Int, toward other: Int) -> CGFloat {
            y(lane) + CGFloat((other - lane).signum()) * bar / 2
        }

        func connector(_ event: SwarmActivity.Event, to name: String) -> WeaveLine? {
            guard let from = lanes[event.from], let to = lanes[name], from != to else { return nil }
            let x = x(event.date)
            if event.post?.kind == .brief {
                return WeaveLine(kind: .fork, from: CGPoint(x: x, y: edge(from, toward: to)),
                                 to: CGPoint(x: x + WeaveMetrics.bend, y: y(to)))
            }
            if event.post == nil {
                return WeaveLine(kind: .merge, from: CGPoint(x: x - WeaveMetrics.bend, y: y(from)),
                                 to: CGPoint(x: x, y: edge(to, toward: from)))
            }
            // A post runs lane line to lane line. Ending at a ribbon's edge leaves the landing
            // dot floating when the lane has no ribbon there, and a post to members on both
            // sides of its author cannot leave from one edge.
            return WeaveLine(kind: .route(lanes: abs(to - from)), from: CGPoint(x: x, y: y(from)),
                             to: CGPoint(x: x, y: y(to)))
        }

        // Where an event's mark stands: a brief where it leaves its author, a merge where
        // it lands, and anything else on its member's own lane.
        func mark(_ event: SwarmActivity.Event) -> CGPoint? {
            guard let lane = lanes[event.from] else { return nil }
            let x = x(event.date)
            guard event.isRoute, event.post == nil || event.post?.kind == .brief,
                  let first = event.to.first.flatMap({ lanes[$0] }), first != lane else {
                return CGPoint(x: x, y: y(lane))
            }
            return event.post == nil ? CGPoint(x: x, y: edge(first, toward: lane))
                : CGPoint(x: x, y: edge(lane, toward: first))
        }
    }

    var body: some View {
        GeometryReader { geometry in
            let width = max(geometry.size.width, Metrics.column + Metrics.trackMin)
            // Past the last moment there is room for what comes next: a hatched stretch
            // while the run is open, and the end marks once the team is done.
            let tail = ended ? Metrics.ending + ControlHeight.lg : Theme.subHeaderHeight
            let track = max(0, width - Metrics.column - lead - tail)
            let height = max(Metrics.lane, (geometry.size.height - Theme.subHeaderHeight) / CGFloat(max(1, seats.count)))
            let marks = timeMarks(track)
            let date = playback.live ? log.record.end : log.events[log.index(of: playback.cursor)].date
            let flag = track * (playback.dragPosition ?? log.record.share(of: date))
            ScrollView(.horizontal) {
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        reading
                            .frame(width: Metrics.column)
                            .overlay(alignment: .trailing) { Hairline(axis: .vertical) }
                        ZStack(alignment: .trailing) {
                            ZStack {
                                ForEach(marks, id: \.self) { time in
                                    let x = track * log.record.share(of: time)
                                    Text(log.elapsed(time))
                                        .font(Typography.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                        .fixedSize()
                                        .opacity(!playback.live && abs(x - flag) < Metrics.ruler ? 0 : 1)
                                        .position(x: x, y: Theme.subHeaderHeight / 2)
                                }
                                if !playback.live {
                                    Text(log.elapsed(date))
                                        .font(Typography.label.monospacedDigit())
                                        .foregroundStyle(Theme.onFill)
                                        .padding(.horizontal, Space.md)
                                        .frame(height: ControlHeight.lg)
                                        .background(Theme.accentFill, in: RoundedRectangle(cornerRadius: Radius.control))
                                        .fixedSize()
                                        .position(x: flag, y: Theme.subHeaderHeight / 2)
                                        .transition(.opacity)
                                        .transaction { if playback.dragging { $0.disablesAnimations = true } }
                                }
                            }
                            .frame(width: track, height: Theme.subHeaderHeight)
                            .modifier(SwarmScrub(log: log, playback: playback, width: track))
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("Replay position")
                            .accessibilityValue(log.elapsed(date))
                            .padding(.leading, lead)
                            .padding(.trailing, tail)
                            if ends == nil || !playback.live {
                                // A board always says how the run stands here. A room says
                                // it beside the clock, so this is only its way back from a replay.
                                SwarmLiveButton(playback: playback, status: status)
                                    .padding(.trailing, Space.lg)
                                    .transition(.opacity)
                            } else if let ends, ends.ready {
                                Text(ends.delivered ? "Handed back to chat" : "Session chat")
                                    .font(Typography.caption.weight(.semibold))
                                    .foregroundStyle(ends.delivered ? Theme.addition : Theme.secondaryText)
                                    .lineLimit(1)
                                    .contentTransition(.opacity)
                                    .padding(.trailing, Space.lg)
                                    .transition(.opacity)
                            }
                        }
                    }
                    .headerBand(Theme.statusBand, height: Theme.subHeaderHeight)
                    .motion(Motion.reveal, value: playback.live)
                    ScrollView(.vertical) {
                        lanes(width: width, height: height, track: track, marks: marks)
                    }
                }
                .frame(width: width, height: geometry.size.height)
            }
        }
        .background(Theme.background)
        .overlay(alignment: .top) { Hairline(Theme.border) }
        .overlay(alignment: .bottom) { Hairline(Theme.border) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Swarm timeline")
        .accessibilityIdentifier("swarm-timeline")
        .onChange(of: ends?.delivered) { _, delivered in
            if delivered == true, !reduceMotion { arrival = (arrival ?? 0) + 1 }
        }
        .task(id: replay) {
            guard replay > 0, ends?.delivered == true, !reduceMotion else { return }
            try? await Task.sleep(for: .seconds(Motion.drawDuration * 3))
            if !Task.isCancelled { arrival = (arrival ?? 0) + 1 }
        }
    }

    // The head of the lane column: how far into the run the moment on show is. A room
    // adds how the run stands and the way to watch a finished one draw itself again.
    @ViewBuilder private var reading: some View {
        if ends == nil {
            SwarmElapsed(log: log, playback: playback)
        } else {
            standing
        }
    }

    private var standing: some View {
        let word = playback.live ? status : "Replay"
        let colour = !playback.live || status == "Live" ? Theme.accent : ended ? Theme.dotOn : Theme.dotOff
        return HStack(spacing: Space.md) {
            SwarmElapsed(log: log, playback: playback)
            HStack(spacing: Space.xs) {
                Circle().fill(colour).frame(width: SwarmMetrics.stateDot, height: SwarmMetrics.stateDot)
                Text(word).font(Typography.caption).foregroundStyle(.secondary).lineLimit(1)
                    .contentTransition(.opacity)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(word)
            Spacer(minLength: 0)
            if ended {
                GlyphButton(icon: "arrow.counterclockwise", side: ControlHeight.sm, action: playAgain)
                    .controlFocusRing()
                    .appTooltip("Play it again")
                    .accessibilityLabel("Play the run again")
                    .accessibilityIdentifier("swarm-replay")
            }
        }
        .padding(.leading, Space.xl)
        .padding(.trailing, Space.md)
        .motion(Motion.control, value: word)
    }

    // The finished weave draws itself again from the start. With less motion asked for,
    // how the swarm ended is said instead.
    private func playAgain() {
        if reduceMotion {
            VoiceOver.announce(ends?.delivered == true ? "Handed back to chat" : "Ready to hand back")
        } else {
            replay += 1
        }
    }

    private func timeMarks(_ width: CGFloat) -> [Date] {
        let step = log.record.span / max(1, floor(width / Metrics.ruler))
        let interval = [5.0, 10, 20, 30, 60, 120, 300, 600, 900, 1800, 3600].first { $0 >= step } ?? ceil(step)
        return stride(from: 0.0, to: log.record.span * (1 - Metrics.ruler / width), by: interval)
            .map { log.record.start.addingTimeInterval($0) }
    }

    private func lanes(width: CGFloat, height: CGFloat, track: CGFloat, marks: [Date]) -> some View {
        let total = height * CGFloat(seats.count)
        let bar = min(SwarmMetrics.stageHead, max(ControlHeight.md, height * Metrics.ribbonShare))
        let offset = Metrics.column + lead
        // The open row is ringed. In replay with nothing open, the moment on show is.
        let chosen = playback.opened(in: log) ?? (playback.live ? nil : playback.chosen(in: log))
        let cursor = log.index(of: playback.cursor)
        let date = playback.live ? log.record.end : log.events[cursor].date
        let plot = Plot(log: log, track: track, height: height, bar: bar,
                        lanes: Dictionary(uniqueKeysWithValues: seats.enumerated().map { ($1.id, $0) }))
        return ZStack(alignment: .topLeading) {
            if let member = playback.member, let index = plot.lanes[member] {
                let seat = seats[index]
                Rectangle().fill(seat.tint.wash)
                    .overlay(alignment: .leading) { seat.colour.frame(width: SwarmMetrics.postRail) }
                    .frame(width: width, height: height)
                    .offset(y: CGFloat(index) * height)
                    .transition(.opacity)
                    .allowsHitTesting(false)
            }
            ForEach(marks, id: \.self) { time in
                Path { path in
                    let x = offset + plot.x(time)
                    path.move(to: CGPoint(x: x, y: 0))
                    path.addLine(to: CGPoint(x: x, y: total))
                }
                .stroke(Theme.border, style: StrokeStyle(lineWidth: SwarmMetrics.tieLine, dash: [Space.xs, Space.xxs]))
                .allowsHitTesting(false)
            }
            if !ended {
                ahead(height: total)
                    .frame(width: max(0, width - offset - track), height: total)
                    .offset(x: offset + track)
            }
            VStack(spacing: 0) {
                ForEach(seats) { seat in
                    HStack(spacing: 0) {
                        memberButton(seat, height: height, chosen: chosen)
                        Spacer(minLength: 0)
                    }
                    .frame(height: height)
                    .overlay(alignment: .bottom) { Hairline() }
                }
            }
            .frame(width: width)
            ZStack(alignment: .topLeading) {
                Color.clear.modifier(SwarmScrub(log: log, playback: playback, width: track))
                    .accessibilityHidden(true)
                Group { wires(plot, chosen: chosen?.id, cursor: cursor) }
                    .id(replay)
                work(plot, chosen: chosen?.id, cursor: cursor)
                moments(plot, chosen: chosen?.id, cursor: cursor)
            }
            .frame(width: track, height: total, alignment: .topLeading)
            .offset(x: offset)
            if ends != nil {
                // The trunk leaves the swarm's mark, the way it does on the plan.
                let hub = CGPoint(x: Metrics.column + Space.xs + ControlHeight.sm / 2, y: plot.y(0))
                WeaveStroke(line: WeaveLine(kind: .lane, from: CGPoint(x: hub.x + ControlHeight.sm / 2, y: hub.y),
                                            to: CGPoint(x: offset, y: hub.y)),
                            colour: seats.first?.colour ?? Theme.accent, width: WeaveMetrics.trunk,
                            opacity: WeaveMetrics.trunkOpacity)
                    .id(replay)
                SwarmStartHub()
                    .position(hub)
                    .allowsHitTesting(false)
            }
            if let ends, ends.ready {
                // The trunk runs on past the last moment to the merge node, and the same
                // end marks the plan drew close the weave.
                let node = CGPoint(x: width - Metrics.ending, y: plot.y(0))
                WeaveStroke(line: WeaveLine(kind: .lane, from: CGPoint(x: offset + track, y: node.y),
                                            to: CGPoint(x: node.x - Metrics.mergeNode / 2, y: node.y)),
                            colour: seats.first?.colour ?? Theme.accent, width: WeaveMetrics.trunk,
                            opacity: WeaveMetrics.trunkOpacity, delay: Motion.drawDuration * 2)
                    .id(replay)
                SwarmEnding(node: node, chat: CGPoint(x: width - Metrics.endingHub, y: node.y),
                            delivered: ends.delivered, arrival: arrival, merge: ends.merge, openChat: ends.chat)
            }
            if !playback.live {
                Path { path in
                    path.move(to: CGPoint(x: offset + track, y: 0))
                    path.addLine(to: CGPoint(x: offset + track, y: total))
                }
                .stroke(Theme.accent, style: StrokeStyle(lineWidth: SwarmMetrics.tieLine, dash: [Space.xs, Space.xs]))
                .transition(.opacity)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            Rectangle().fill(Theme.accent)
                .frame(width: Space.xxs, height: total)
                .overlay(alignment: .top) {
                    SwarmDiamond().fill(Theme.accent).frame(width: Space.lg, height: Space.lg)
                }
                .offset(x: offset + track * (playback.dragPosition ?? log.record.share(of: date)) - Space.xxs / 2)
                .motion(Motion.draw, value: playback.cursor)
                .transaction { if playback.dragging { $0.disablesAnimations = true } }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .frame(width: width, height: total, alignment: .topLeading)
        .motion(Motion.draw, value: playback.member)
        .motion(Motion.reveal, value: playback.live)
    }

    // The stretch past the present moment, hatched and fading out, so the end of the
    // track reads as "not yet" and not as the edge of the pane.
    private func ahead(height: CGFloat) -> some View {
        Canvas { context, size in
            let step = Space.md
            for x in stride(from: -size.height, through: size.width, by: step) {
                var path = Path()
                path.move(to: CGPoint(x: x, y: size.height))
                path.addLine(to: CGPoint(x: x + size.height, y: 0))
                context.stroke(path, with: .color(Theme.border), lineWidth: SwarmMetrics.tieLine)
            }
        }
        .mask(LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func strength(_ event: SwarmActivity.Event, cursor: Int) -> Double {
        if let member = playback.member, !event.involves(member) { return WeaveMetrics.ghost }
        return isAhead(event, cursor: cursor) ? WeaveMetrics.ghost : 1
    }

    // What has not happened yet at the moment on show is ghosted, not hidden.
    private func isAhead(_ event: SwarmActivity.Event, cursor: Int) -> Bool {
        log.index(of: event.id) > cursor
    }

    private func colour(of event: SwarmActivity.Event, to name: String? = nil, in plot: Plot) -> Color {
        let owner = event.post?.kind == .brief ? name ?? event.to.first ?? event.from : event.from
        return plot.lanes[owner].map { seats[$0].colour } ?? Theme.accent
    }

    // A line that was already there when the timeline opened draws in turn from the
    // start of the run, so the weave reads from left to right.
    private func wait(_ date: Date) -> TimeInterval {
        Double(log.record.share(of: date)) * Motion.drawDuration * 2
    }

    @ViewBuilder
    private func wires(_ plot: Plot, chosen: String?, cursor: Int) -> some View {
        ForEach(seats) { seat in
            if let lane = plot.lanes[seat.id], let joined = seat.joined {
                let lead = seat.role == .coordinator
                let brief = log.routes.first { $0.post?.kind == .brief && $0.to.contains(seat.id) }
                let start = lead ? 0 : plot.x(brief?.date ?? joined) + WeaveMetrics.bend
                let end = seat.merged.map { plot.x($0) - WeaveMetrics.bend } ?? seat.left.map(plot.x) ?? plot.track
                let muted = playback.member != nil && playback.member != seat.id
                WeaveStroke(line: WeaveLine(kind: .lane, from: CGPoint(x: start, y: plot.y(lane)),
                                            to: CGPoint(x: max(start, end), y: plot.y(lane))),
                            colour: seat.colour, width: lead ? WeaveMetrics.trunk : WeaveMetrics.lane,
                            opacity: muted ? WeaveMetrics.ghost : lead ? WeaveMetrics.trunkOpacity : WeaveMetrics.laneOpacity,
                            delay: wait(joined))
            }
        }
        ForEach(log.routes) { event in
            ForEach(event.to, id: \.self) { name in
                if let line = plot.connector(event, to: name) {
                    let route = event.post != nil && event.post?.kind != .brief
                    WeaveStroke(line: line, colour: colour(of: event, to: name, in: plot),
                                width: route ? WeaveMetrics.route : WeaveMetrics.lane,
                                lit: event.id == chosen || event.id == playback.hovered,
                                opacity: strength(event, cursor: cursor), delay: wait(event.date))
                }
            }
        }
    }

    @ViewBuilder
    private func work(_ plot: Plot, chosen: String?, cursor: Int) -> some View {
        ForEach(log.work) { event in
            if let lane = plot.lanes[event.from] {
                let seat = seats[lane]
                let selected = event.id == chosen
                Group {
                    if event.isCommit {
                        Button { inspect(event) } label: {
                            WeaveBead(colour: seat.colour, lifted: selected || event.id == playback.hovered)
                                .frame(width: ControlHeight.sm, height: ControlHeight.sm)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .onPointerHover { playback.hovered = $0 ? event.id : playback.hovered == event.id ? nil : playback.hovered }
                        .accessibilityLabel(event.description)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .appTooltip(String(event.description.prefix(180)))
                        .position(x: plot.x(event.date), y: plot.y(lane))
                    } else {
                        interval(event, seat: seat, plot: plot, selected: selected)
                            .offset(y: plot.y(lane) - plot.bar / 2)
                    }
                }
                .opacity(strength(event, cursor: cursor))
                .saturation(isAhead(event, cursor: cursor) ? WeaveMetrics.ghostSaturation : 1)
                .zIndex(selected ? 1 : 0)
            }
        }
    }

    @ViewBuilder
    private func moments(_ plot: Plot, chosen: String?, cursor: Int) -> some View {
        ForEach(log.routes + log.answers) { event in
            if let place = plot.mark(event) {
                let hot = event.id == chosen
                let tint = colour(of: event, in: plot)
                let ahead = isAhead(event, cursor: cursor)
                Group {
                    if event.post != nil && event.post?.kind != .brief {
                        ForEach(event.to, id: \.self) { name in
                            if let line = plot.connector(event, to: name) {
                                Circle().fill(tint)
                                    .overlay(Circle().stroke(Theme.background, lineWidth: Space.xxs))
                                    .frame(width: SwarmMetrics.node, height: SwarmMetrics.node)
                                    .position(line.to)
                                    .allowsHitTesting(false)
                            }
                        }
                    }
                    SwarmRouteMark(event: event, colour: tint, selected: hot, lit: event.id == playback.hovered,
                                   point: { inside in
                        if inside { playback.hovered = event.id } else if playback.hovered == event.id { playback.hovered = nil }
                    }) { inspect(event) }
                        .position(place)
                }
                .opacity(strength(event, cursor: cursor))
                .saturation(ahead ? WeaveMetrics.ghostSaturation : 1)
                .zIndex(hot ? 1 : 0)
                if hot && playback.flight != nil && !playback.dragging && event.post != nil {
                    ForEach(event.to, id: \.self) { name in
                        if let line = plot.connector(event, to: name) {
                            SwarmHandoff(line: line, colour: tint,
                                         ring: event.post?.kind == .problem ? Theme.deletion : nil)
                                .id(playback.flight)
                                .zIndex(2)
                        }
                    }
                }
            }
        }
        // A room closes its weave with the end marks, so only a board from a member's chat
        // flags where the team stood down.
        if let finished, !ended {
            Button(action: result) {
                Image(systemName: "flag.fill")
                    .font(Typography.caption)
                    .foregroundStyle(Theme.onFill)
                    .frame(width: ControlHeight.sm, height: ControlHeight.sm)
                    .background(Theme.dotOn, in: Circle())
                    .overlay(Circle().stroke(Theme.background, lineWidth: Space.xxs))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .hoverLift()
            .appTooltip("Swarm finished")
            .accessibilityLabel("Swarm finished, view result")
            .accessibilityIdentifier("swarm-finish")
            .position(x: plot.x(finished), y: plot.y(0))
            .zIndex(1)
        }
    }

    private func interval(_ event: SwarmActivity.Event, seat: SwarmCanvasSeat, plot: Plot,
                          selected: Bool) -> some View {
        let x = plot.x(event.date)
        var end = event.date
        var running = false
        if case .tool(let tool, _) = event.content, tool.startedAt != nil {
            running = tool.isRunning && seat.standing == .working && playback.live
            end = tool.finishedAt ?? (running ? log.record.end : event.date)
        }
        let width = max(Space.sm, plot.x(end) - x)
        return Button { inspect(event) } label: {
            WorkRibbon(title: event.label, icon: event.icon, tint: seat.tint, selected: selected,
                       running: running, failed: event.failed)
                .frame(width: width, height: plot.bar)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverLift()
        .accessibilityLabel(event.description)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .appTooltip(String(event.label.prefix(180)))
        .offset(x: x)
    }

    private func memberButton(_ seat: SwarmCanvasSeat, height: CGFloat, chosen: SwarmActivity.Event?) -> some View {
        let selected = playback.member == seat.id
        let acting = chosen?.post != nil && chosen?.involves(seat.id) == true
        return Button { pick(seat.id) } label: {
            HStack(spacing: Space.lg) {
                SwarmSeatPortrait(seat: seat, size: SwarmMetrics.seatHead, namespace: namespace,
                                  picked: selected, hovering: hovered == seat.id,
                                  act: acting ? playback.flight : nil,
                                  shaken: chosen?.post?.kind == .problem && chosen?.to.contains(seat.id) == true,
                                  // In a room a head lands on its lane as its member joins,
                                  // which is also how the team arrives when the swarm starts.
                                  drops: ends != nil && seat.joined.map {
                                      Date().timeIntervalSince($0) < SwarmBoard.fresh
                                  } == true)
                VStack(alignment: .leading, spacing: Space.xxs) {
                    Text(seat.name).font(Typography.body.weight(.semibold)).lineLimit(1)
                        .foregroundStyle(selected ? seat.tint.ink : Color.primary)
                    seat.lane
                }
                Spacer(minLength: 0)
            }
            .padding(.leading, Space.xl)
            .padding(.trailing, Space.md)
            .frame(width: Metrics.column, height: height)
            // A lane fades while another member is picked, or while its member has not
            // joined yet at the moment on show.
            .opacity(seat.stage == .notJoined || (playback.member != nil && !selected) ? Metrics.muted : 1)
            .overlay(alignment: .trailing) { Hairline(axis: .vertical) }
            .contentShape(Rectangle())
            .motion(Motion.control, value: playback.member)
        }
        .buttonStyle(.plain)
        .focused($focused, equals: seat.id)
        .overlay(FocusRingStroke(focused: focused == seat.id).padding(Space.xs))
        .hoverFill()
        .onPointerHover { inside in
            if inside { hovered = seat.id } else if hovered == seat.id { hovered = nil }
        }
        .accessibilityLabel("\(seat.name), \(seat.role.rawValue), \(seat.hold ?? seat.doing)")
        .accessibilityHint(selected ? "Shows everyone" : "Shows only what involves \(seat.name)")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("swarm-lane-\(seat.id)")
    }
}

struct SwarmScrub: ViewModifier {
    let log: SwarmActivity
    let playback: SwarmPlayback
    let width: CGFloat

    func body(content: Content) -> some View {
        content.contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { value in
                    let x = min(max(value.location.x / max(width, 1), 0), 1)
                    playback.dragPosition = x
                    playback.seek(log.nearest(to: x), in: log)
                }
                .onEnded { _ in playback.dragPosition = nil })
            .onDisappear { playback.dragPosition = nil }
            .accessibilityAdjustableAction { direction in
                playback.seek(log.index(of: playback.cursor) + (direction == .increment ? 1 : -1), in: log)
            }
    }
}

// How far into the run the moment on show is.
struct SwarmElapsed: View {
    let log: SwarmActivity
    let playback: SwarmPlayback

    var body: some View {
        let time = playback.live ? log.record.end : log.events[log.index(of: playback.cursor)].date
        Text(log.elapsed(time)).monospacedDigit().font(Typography.label)
            .lineLimit(1).fixedSize()
            .contentTransition(.numericText())
            .accessibilityLabel("Elapsed \(log.elapsed(time))")
    }
}

struct SwarmLiveButton: View {
    let playback: SwarmPlayback
    let status: String
    var body: some View {
        Button { playback.clear(); playback.cursor = nil } label: {
            HStack(spacing: Space.sm) {
                Circle().fill(Theme.accent).frame(width: Space.sm, height: Space.sm)
                Text(playback.live ? status : "Go live").font(Typography.label)
                    .contentTransition(.opacity)
            }
            .foregroundStyle(Theme.accent)
            .padding(.horizontal, Space.sm)
            .frame(height: ControlHeight.md)
            .background(Theme.statusBand)
            .contentShape(Rectangle())
            .motion(Motion.control, value: playback.live)
        }
        .buttonStyle(.plain)
        .hoverLift()
        .disabled(playback.live)
        .accessibilityIdentifier("swarm-live")
    }
}
