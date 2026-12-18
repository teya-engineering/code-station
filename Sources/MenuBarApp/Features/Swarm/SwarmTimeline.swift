import SwiftUI
import StationCore

struct SwarmTimeline: View {
    private typealias Metrics = SwarmCanvasMetrics

    let log: SwarmActivity
    let seats: [SwarmCanvasSeat]
    let playback: SwarmPlayback
    let namespace: Namespace.ID
    let status: String
    let pick: (String) -> Void
    let inspect: (SwarmActivity.Event) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focused: String?
    @State private var hovered: String?

    var body: some View {
        GeometryReader { geometry in
            let width = max(geometry.size.width, Metrics.column + Metrics.trackMin)
            let track = max(0, width - Metrics.column - Space.pane - Theme.subHeaderHeight)
            let height = max(Metrics.lane, (geometry.size.height - Theme.subHeaderHeight) / CGFloat(max(1, seats.count)))
            let marks = timeMarks(track)
            ScrollView(.horizontal) {
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        SwarmTransport(log: log, playback: playback)
                            .frame(width: Metrics.column)
                            .overlay(alignment: .trailing) { Hairline(axis: .vertical) }
                        ZStack(alignment: .trailing) {
                            ZStack {
                                ForEach(marks, id: \.self) { date in
                                    Text(log.elapsed(date))
                                        .font(Typography.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                        .fixedSize()
                                        .position(x: track * log.record.share(of: date), y: Theme.subHeaderHeight / 2)
                                }
                            }
                            .frame(width: track, height: Theme.subHeaderHeight)
                            .modifier(SwarmScrub(log: log, playback: playback, width: track))
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("Replay position")
                            .accessibilityValue(log.elapsed(playback.live ? log.record.end : log.events[log.index(of: playback.cursor)].date))
                            .padding(.leading, Space.pane)
                            .padding(.trailing, Theme.subHeaderHeight)
                            SwarmLiveButton(playback: playback, status: status)
                                .padding(.trailing, Space.lg)
                        }
                    }
                    .headerBand(Theme.statusBand, height: Theme.subHeaderHeight)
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
        let selection = playback.chosen(in: log)?.id
        let cursor = log.index(of: playback.cursor)
        let date = playback.live ? log.record.end : log.events[cursor].date
        let indices = Dictionary(uniqueKeysWithValues: seats.enumerated().map { ($1.id, $0) })
        return ZStack(alignment: .topLeading) {
            if let member = playback.member, let index = indices[member] {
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
                    let x = offset + track * log.record.share(of: time)
                    path.move(to: CGPoint(x: x, y: 0))
                    path.addLine(to: CGPoint(x: x, y: total))
                }
                .stroke(Theme.border, style: StrokeStyle(lineWidth: SwarmMetrics.tieLine, dash: [Space.xs, Space.xxs]))
                .allowsHitTesting(false)
            }
            VStack(spacing: 0) {
                ForEach(seats) { seat in
                    HStack(spacing: 0) {
                        memberButton(seat, height: height)
                        Hairline().padding(.leading, Space.pane).padding(.trailing, Theme.subHeaderHeight)
                    }
                    .frame(height: height)
                    .overlay(alignment: .bottom) { Hairline() }
                }
            }
            .frame(width: width)
            ZStack(alignment: .topLeading) {
                Color.clear.modifier(SwarmScrub(log: log, playback: playback, width: track))
                    .accessibilityHidden(true)
                ForEach(log.routes) { event in
                    if let lane = indices[event.from] {
                        ForEach(event.to, id: \.self) { name in
                            if let other = indices[name], other != lane {
                                let hot = event.id == selection
                                let tint = seats[event.post?.kind == .brief ? other : lane].colour
                                let wire = route(event, lane: lane, other: other, track: track, height: height, bar: bar)
                                wire.stroke(tint, lineWidth: hot ? SwarmMetrics.threadLit : SwarmMetrics.threadLine)
                                    .opacity(emphasis(event, cursor: cursor))
                                    .allowsHitTesting(false)
                            }
                        }
                    }
                }
                ForEach(log.work) { event in
                    if let lane = indices[event.from] {
                        interval(event, seat: seats[lane], track: track, bar: bar, selected: event.id == selection)
                            .offset(y: (CGFloat(lane) + 0.5) * height - bar / 2)
                            .opacity(emphasis(event, cursor: cursor))
                            .zIndex(event.id == selection ? 1 : 0)
                    }
                }
            }
            .frame(width: track, height: total, alignment: .topLeading)
            .offset(x: offset)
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
            ForEach(log.routes) { event in
                if let lane = indices[event.from] {
                    let hot = event.id == selection
                    let tint = event.post?.kind == .brief ? event.to.first.flatMap { indices[$0] } ?? lane : lane
                    let x = offset + track * log.record.share(of: event.date)
                    let first = event.to.first.flatMap { indices[$0] } ?? lane
                    let direction = CGFloat((first - lane).signum())
                    let y = (CGFloat(lane) + 0.5) * height + direction * bar / 2
                    let colour = seats[tint].colour
                    ForEach(event.to, id: \.self) { name in
                        if let other = indices[name] {
                            let end = (CGFloat(other) + 0.5) * height - CGFloat((other - lane).signum()) * bar / 2
                            Circle().fill(colour)
                                .overlay(Circle().stroke(Theme.background, lineWidth: Space.xxs))
                                .frame(width: SwarmMetrics.node, height: SwarmMetrics.node)
                                .position(x: x, y: end)
                                .opacity(emphasis(event, cursor: cursor))
                                .allowsHitTesting(false)
                            if hot && playback.flight != nil && !playback.dragging {
                                SwarmHandoff(path: route(event, lane: lane, other: other,
                                                        track: track, height: height, bar: bar), colour: colour)
                                    .offset(x: offset)
                                    .id(playback.flight)
                                    .zIndex(2)
                            }
                        }
                    }
                    SwarmRouteMark(event: event, colour: colour, selected: hot) { inspect(event) }
                        .position(x: x, y: y)
                        .opacity(emphasis(event, cursor: cursor))
                        .zIndex(hot ? 1 : 0)
                }
            }
        }
        .frame(width: width, height: total, alignment: .topLeading)
        .motion(Motion.draw, value: playback.member)
    }

    private func emphasis(_ event: SwarmActivity.Event, cursor: Int) -> Double {
        if let member = playback.member, !event.involves(member) { return Metrics.muted }
        return log.index(of: event.id) > cursor ? Metrics.muted : 1
    }

    private func route(_ event: SwarmActivity.Event, lane: Int, other: Int,
                       track: CGFloat, height: CGFloat, bar: CGFloat) -> Path {
        let x = track * log.record.share(of: event.date)
        let edge = CGFloat((other - lane).signum()) * bar / 2
        let start = (CGFloat(lane) + 0.5) * height + edge
        let end = (CGFloat(other) + 0.5) * height - edge
        let bend = x + Space.xl
        var path = Path()
        path.move(to: CGPoint(x: x, y: start))
        path.addCurve(to: CGPoint(x: x, y: end), control1: CGPoint(x: bend, y: start),
                      control2: CGPoint(x: bend, y: end))
        return path
    }

    private func interval(_ event: SwarmActivity.Event, seat: SwarmCanvasSeat, track: CGFloat,
                          bar: CGFloat, selected: Bool) -> some View {
        let x = log.record.share(of: event.date) * track
        var end = event.date
        var running = false
        if case .tool(let tool, _) = event.content, tool.startedAt != nil {
            running = tool.isRunning && seat.standing == .working && playback.live
            end = tool.finishedAt ?? (running ? log.record.end : event.date)
        }
        let width = max(Space.sm, track * log.record.share(of: end) - x)
        return Button { inspect(event) } label: {
            WorkRibbon(title: event.label, icon: event.icon, tint: seat.tint, selected: selected, running: running)
                .frame(width: width, height: bar)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverLift()
        .accessibilityLabel(event.description)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .appTooltip(String(event.label.prefix(180)))
        .offset(x: x)
    }

    private func memberButton(_ seat: SwarmCanvasSeat, height: CGFloat) -> some View {
        let selected = playback.member == seat.id
        return Button { pick(seat.id) } label: {
            HStack(spacing: Space.lg) {
                SwarmSeatPortrait(seat: seat, size: SwarmMetrics.seatHead, namespace: namespace,
                                  picked: selected, hovering: hovered == seat.id)
                VStack(alignment: .leading, spacing: Space.xxs) {
                    Text(seat.name).font(Typography.body.weight(.semibold)).lineLimit(1)
                        .foregroundStyle(selected ? seat.tint.ink : Color.primary)
                    seat.detail
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Space.pane)
            .frame(width: Metrics.column, height: height)
            .overlay(alignment: .trailing) { Hairline(axis: .vertical) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focused($focused, equals: seat.id)
        .overlay(FocusRingStroke(focused: focused == seat.id).padding(Space.xs))
        .hoverFill()
        .onPointerHover { inside in
            if inside { hovered = seat.id } else if hovered == seat.id { hovered = nil }
        }
        .accessibilityLabel("\(seat.name), \(seat.role.rawValue), \(seat.status)")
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
