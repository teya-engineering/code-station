import SwiftUI
import StationCore

// A run drawn as a weave. Every member has a lane and the coordinator's lane is the
// trunk. A brief forks a line in the worker's colour down to its lane, a merge bends
// back into the trunk and lands as a diamond, a post is a route from its author to
// everyone it reached, and a commit is a bead on its lane.
struct SwarmTimeline: View {
    private typealias Metrics = SwarmCanvasMetrics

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

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focused: String?
    @State private var hovered: String?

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
            return WeaveLine(kind: .route(lanes: abs(to - from)), from: CGPoint(x: x, y: edge(from, toward: to)),
                             to: CGPoint(x: x, y: edge(to, toward: from)))
        }

        // Where an event's mark stands: a post where it leaves its author, a merge where
        // it lands, and anything else on its member's own lane.
        func mark(_ event: SwarmActivity.Event) -> CGPoint? {
            guard let lane = lanes[event.from] else { return nil }
            let x = x(event.date)
            guard event.isRoute, let first = event.to.first.flatMap({ lanes[$0] }), first != lane else {
                return CGPoint(x: x, y: y(lane))
            }
            return event.post == nil ? CGPoint(x: x, y: edge(first, toward: lane))
                : CGPoint(x: x, y: edge(lane, toward: first))
        }
    }

    var body: some View {
        GeometryReader { geometry in
            let width = max(geometry.size.width, Metrics.column + Metrics.trackMin)
            let track = max(0, width - Metrics.column - Space.pane - Theme.subHeaderHeight)
            let height = max(Metrics.lane, (geometry.size.height - Theme.subHeaderHeight) / CGFloat(max(1, seats.count)))
            let marks = timeMarks(track)
            let date = playback.live ? log.record.end : log.events[log.index(of: playback.cursor)].date
            let flag = track * (playback.dragPosition ?? log.record.share(of: date))
            ScrollView(.horizontal) {
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        SwarmTransport(log: log, playback: playback)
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
                            .padding(.leading, Space.pane)
                            .padding(.trailing, Theme.subHeaderHeight)
                            SwarmLiveButton(playback: playback, status: status)
                                .padding(.trailing, Space.lg)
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
        let offset = Metrics.column + Space.pane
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
            ahead(height: total)
                .frame(width: max(0, width - offset - track), height: total)
                .offset(x: offset + track)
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
                wires(plot, chosen: chosen?.id, cursor: cursor)
                work(plot, chosen: chosen?.id, cursor: cursor)
                moments(plot, chosen: chosen?.id, cursor: cursor)
            }
            .frame(width: track, height: total, alignment: .topLeading)
            .offset(x: offset)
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
        if let finished {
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
                                  shaken: chosen?.post?.kind == .problem && chosen?.to.contains(seat.id) == true)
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

struct SwarmTransport: View {
    let log: SwarmActivity
    let playback: SwarmPlayback

    var body: some View {
        let index = log.index(of: playback.cursor)
        let time = playback.live ? log.record.end : log.events[index].date
        HStack(spacing: Space.xxs) {
            GlyphButton(icon: "backward.end", side: ControlHeight.sm) { playback.seek(index - 1, in: log) }
                .disabled(index == 0)
                .appTooltip("Previous event")
                .accessibilityLabel("Previous event")
            GlyphButton(icon: playback.playing ? "pause.fill" : "play.fill", side: ControlHeight.lg,
                        circular: true, active: true) {
                if playback.playing { playback.playing = false }
                else { playback.seek(playback.live ? 0 : index + 1, in: log, automatic: true) }
            }
            .disabled(log.events.count < 2)
            .appTooltip(playback.playing ? "Pause replay" : playback.live ? "Replay from start" : "Play from here")
            .accessibilityLabel(playback.playing ? "Pause replay" : "Play replay")
            .accessibilityIdentifier("swarm-play")
            GlyphButton(icon: "forward.end", side: ControlHeight.sm) { playback.seek(index + 1, in: log) }
                .disabled(playback.live)
                .appTooltip("Next event")
                .accessibilityLabel("Next event")
            Text(log.elapsed(time)).monospacedDigit().font(Typography.label)
                .lineLimit(1).fixedSize()
                .padding(.leading, Space.md)
                .contentTransition(.numericText())
                .accessibilityLabel("Elapsed \(log.elapsed(time))")
        }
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
