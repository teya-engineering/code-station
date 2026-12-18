import SwiftUI
import StationCore

struct SwarmMapLayout {
    private typealias Metrics = SwarmCanvasMetrics
    let size: CGSize
    let count: Int
    var zoom: CGFloat = 1

    var diameter: CGFloat {
        let rows = CGFloat(max(1, count / 2))
        let byHeight = count > 5 ? size.height / rows - Metrics.lane : size.height / 5
        return min(Metrics.mapHead, max(ControlHeight.md, min(byHeight, size.width / 7))) * zoom
    }

    func side(_ index: Int) -> CGFloat { index == 0 ? diameter * Metrics.mapScale : diameter }

    func centre(_ index: Int) -> CGPoint {
        let mid = CGPoint(x: size.width / 2, y: size.height / 2 - ControlHeight.xs)
        let others = count - 1
        let dx = size.width * Metrics.mapSpread * zoom
        if others == 1 { return CGPoint(x: mid.x + (index == 0 ? -dx : dx) * Metrics.mapPair, y: mid.y) }
        if index == 0 { return mid }
        let left = (others + 1) / 2
        let column = index <= left ? left : others - left
        let row = index <= left ? index - 1 : index - 1 - left
        let spread = others <= 4 ? size.height * Metrics.mapRise * 2 : size.height - diameter / zoom - Theme.subHeaderHeight
        let y = column <= 1 ? mid.y : mid.y + (CGFloat(row) / CGFloat(column - 1) - 0.5) * spread * zoom
        return CGPoint(x: mid.x + (index <= left ? -dx : dx), y: y)
    }
}

struct SwarmTeamMap: View {
    let seats: [SwarmCanvasSeat]
    let namespace: Namespace.ID
    var playback: SwarmPlayback?
    var routes: [SwarmActivity.Event] = []
    var chosen: String?
    var pick: ((String) -> Void)?
    var inspect: ((SwarmActivity.Event) -> Void)?

    @State private var zoom: CGFloat = 1
    @State private var pan: CGSize = .zero
    @GestureState private var shift: CGSize = .zero
    @FocusState private var focus: String?
    @State private var hover: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private typealias Metrics = SwarmCanvasMetrics

    private struct Link: Identifiable {
        let a: Int
        let b: Int
        var post: SwarmActivity.Event?
        var id: String { "\(a)-\(b)" }
    }

    private var links: [Link] {
        let indices = Dictionary(uniqueKeysWithValues: seats.enumerated().map { ($1.id, $0) })
        var links = seats.indices.dropFirst().map { Link(a: 0, b: $0) }
        var extra: [String: Link] = [:]
        for post in routes where post.isRoute {
            guard let from = indices[post.from] else { continue }
            for name in post.to {
                guard let to = indices[name], to != from else { continue }
                let link = Link(a: min(from, to), b: max(from, to), post: post)
                if link.a == 0 {
                    if links[link.b - 1].post?.id != chosen || chosen == nil { links[link.b - 1] = link }
                } else if chosen == nil || extra[link.id]?.post?.id != chosen {
                    extra[link.id] = link
                }
            }
        }
        return links + extra.values.sorted { $0.id < $1.id }
    }

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { geometry in
                let height = max(geometry.size.height, CGFloat(seats.count / 2) * Metrics.mapRow)
                let size = CGSize(width: geometry.size.width, height: height)
                let layout = SwarmMapLayout(size: size, count: seats.count, zoom: zoom)
                ScrollView(.vertical) {
                    ZStack {
                        background(layout)
                        ForEach(links) { link in connection(link, layout) }
                        ForEach(Array(seats.enumerated()), id: \.element.id) { index, seat in
                            node(seat, side: layout.side(index))
                                .position(layout.centre(index))
                                .transition(.opacity)
                        }
                    }
                    .frame(width: size.width, height: size.height)
                    .offset(x: pan.width + shift.width, y: pan.height + shift.height)
                    .motion(Motion.control, value: seats.map(\.id))
                    .motion(Motion.control, value: zoom)
                    .motion(Motion.control, value: pan)
                }
                .scrollDisabled(height <= geometry.size.height)
            }
            .clipped()
            if let playback {
                HStack(spacing: Space.xs) {
                    GlyphButton(icon: "minus", side: ControlHeight.sm) { zoom = max(Metrics.mapZoom.lowerBound, zoom - Metrics.mapStep) }
                        .disabled(zoom <= Metrics.mapZoom.lowerBound)
                        .appTooltip("Zoom out").accessibilityLabel("Zoom out")
                    InlineLink(title: "\(Int((zoom * 100).rounded()))%") { reset() }
                        .accessibilityLabel("Reset zoom")
                    GlyphButton(icon: "plus", side: ControlHeight.sm) { zoom = min(Metrics.mapZoom.upperBound, zoom + Metrics.mapStep) }
                        .disabled(zoom >= Metrics.mapZoom.upperBound)
                        .appTooltip("Zoom in").accessibilityLabel("Zoom in")
                    GlyphButton(icon: "arrow.up.left.and.down.right.and.arrow.up.right.and.down.left",
                                side: ControlHeight.sm, action: reset)
                        .appTooltip("Fit team to view").accessibilityLabel("Fit team to view")
                    Spacer(minLength: Space.sm)
                    ActionButton(title: "Team \(seats.count)", tone: .outlined, height: ControlHeight.md,
                                 icon: "person.2", disclosure: true)
                        .appMenu {
                            seats.map { seat in
                                .item(seat.name, image: seat.image, checked: playback.member == seat.id,
                                      detail: seat.status) { pick?(seat.id) }
                            }
                        }
                }
                .padding(.horizontal, Space.pane)
                .padding(.vertical, Space.md)
            }
        }
        .background(Theme.background)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Team map")
        .accessibilityIdentifier("swarm-team-map")
    }

    private func reset() {
        zoom = 1
        pan = .zero
    }

    private func background(_ layout: SwarmMapLayout) -> some View {
        Canvas { context, size in
            let dot = SwarmMetrics.tailLine
            let strideLength = Space.xxl * zoom
            for x in stride(from: 0, to: size.width, by: strideLength) {
                for y in stride(from: 0, to: size.height, by: strideLength) {
                    context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: dot, height: dot)), with: .color(Theme.border))
                }
            }
            let origin = layout.centre(0)
            for radius in [layout.side(0), layout.side(0) + Space.xxxl] {
                context.stroke(Path(ellipseIn: CGRect(x: origin.x - radius, y: origin.y - radius,
                                                       width: radius * 2, height: radius * 2)),
                               with: .color(Theme.hairline), lineWidth: SwarmMetrics.tieLine)
            }
        }
        .contentShape(Rectangle())
        .gesture(DragGesture().updating($shift) { value, state, _ in
            if playback != nil { state = value.translation }
        }.onEnded { value in
            guard playback != nil else { return }
            let dx = layout.size.width / 2, dy = layout.size.height / 2
            pan.width = max(-dx, min(dx, pan.width + value.translation.width))
            pan.height = max(-dy, min(dy, pan.height + value.translation.height))
        })
        .accessibilityHidden(true)
    }

    @ViewBuilder private func node(_ seat: SwarmCanvasSeat, side: CGFloat) -> some View {
        let picked = playback?.member == seat.id
        let hot = picked || focus == seat.id || hover == seat.id
        let tint = seat.tint
        let label = ZStack {
            Circle().fill(Theme.card)
            Circle().fill(tint.wash).padding(Space.xs)
            Circle().strokeBorder(hot ? seat.colour : tint.edge,
                                  style: StrokeStyle(lineWidth: hot ? Space.xxs : SwarmMetrics.tieLine,
                                                     dash: playback == nil && seat.role != .coordinator ? [Space.xs] : []))
            SwarmSeatPortrait(seat: seat, size: side * Metrics.mapPortrait, namespace: namespace, picked: picked, hovering: hot)
        }
        .frame(width: side, height: side)
        .overlay(alignment: .top) {
            VStack(spacing: Space.xxs) {
                Text(seat.name).font(Typography.label).lineLimit(1).truncationMode(.middle)
                seat.detail
            }
            .frame(width: Metrics.mapSlot)
            .fixedSize(horizontal: false, vertical: true)
            .background(Theme.background.opacity(0.9))
            .offset(y: side + Space.xs)
        }
        .contentShape(Circle())
        .motion(Motion.hover, value: hot)
        if let pick {
            Button { pick(seat.id) } label: { label }
                .buttonStyle(.plain)
                .focused($focus, equals: seat.id)
                .overlay(FocusRingStroke(focused: focus == seat.id, cornerRadius: side))
                .hoverLift(hot)
                .onPointerHover { inside in
                    if inside { hover = seat.id } else if hover == seat.id { hover = nil }
                }
                .accessibilityLabel("\(seat.name), \(seat.role.rawValue), \(seat.status)")
                .accessibilityAddTraits(picked ? .isSelected : [])
                .accessibilityIdentifier("swarm-map-\(seat.id)")
        } else {
            label.accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder private func connection(_ link: Link, _ layout: SwarmMapLayout) -> some View {
        let reverse = link.post?.from == seats[link.b].id
        let from = reverse ? link.b : link.a
        let to = reverse ? link.a : link.b
        let p = layout.centre(from), q = layout.centre(to)
        let wire = mapPath(from: p, to: q, cross: link.a != 0, layout: layout)
        let hot = link.post != nil && link.post?.id == chosen
        let colour = seats[link.a == 0 ? link.b : from].colour
        let related = playback?.member.map { $0 == seats[from].id || $0 == seats[to].id } ?? true
        wire.stroke(link.post == nil ? Theme.settingsBorder : colour,
                    style: StrokeStyle(lineWidth: hot ? SwarmMetrics.threadLit : SwarmMetrics.threadLine,
                                       dash: link.post == nil ? [Space.xs, Space.xs] : []))
            .opacity(related || hot ? 1 : Metrics.muted)
            .motion(Motion.hover, value: related)
            .allowsHitTesting(false)
        if let event = link.post, let playback {
            if let tip = wire.trimmedPath(from: 0, to: Metrics.mapArrow).currentPoint,
               let centre = wire.trimmedPath(from: 0, to: 0.5).currentPoint {
                Image(systemName: "chevron.right")
                    .font(Typography.label)
                    .foregroundStyle(colour)
                    .rotationEffect(.radians(atan2(tip.y - centre.y, tip.x - centre.x)))
                    .position(tip)
                    .opacity(related || hot ? 1 : Metrics.muted)
                    .accessibilityHidden(true)
                    .allowsHitTesting(false)
            }
            if hot && playback.flight != nil && !playback.dragging {
                SwarmHandoff(path: wire, colour: colour).id(playback.flight)
            }
            if let centre = wire.trimmedPath(from: 0, to: 0.5).currentPoint {
                SwarmRouteMark(event: event, colour: colour, selected: hot) { inspect?(event) }
                    .position(centre)
                    .opacity(related || hot ? 1 : Metrics.muted)
                    .zIndex(hot ? 2 : 1)
            }
        }
    }

    private func mapPath(from p: CGPoint, to q: CGPoint, cross: Bool, layout: SwarmMapLayout) -> Path {
        if !cross { return Wire(from: p, to: q, axis: .horizontal).path(in: .zero) }
        var path = Path()
        path.move(to: p)
        let mid = layout.centre(0)
        let bend = max(layout.diameter, min(Metrics.mapSlot, layout.size.width * Metrics.mapBend))
        let dx = p.x == q.x ? (p.x < mid.x ? -bend : bend) : 0
        let dy = dx == 0 ? ((p.y + q.y) / 2 <= mid.y ? -bend : bend) : 0
        path.addCurve(to: q, control1: CGPoint(x: p.x + dx, y: p.y + dy),
                      control2: CGPoint(x: q.x + dx, y: q.y + dy))
        return path
    }
}

struct SwarmMapTransport: View {
    let log: SwarmActivity
    let playback: SwarmPlayback
    let seats: [SwarmCanvasSeat]
    let status: String

    var body: some View {
        let date = playback.live ? log.record.end : log.events[log.index(of: playback.cursor)].date
        HStack(spacing: Space.lg) {
            SwarmTransport(log: log, playback: playback)
            GeometryReader { geometry in
                let width = geometry.size.width
                ZStack(alignment: .leading) {
                    Hairline(Theme.border)
                    ForEach(log.events) { event in
                        let colour = seats.first { $0.id == event.from }?.colour ?? Theme.dotOff
                        Capsule().fill(event.request == nil ? colour : Theme.attention)
                            .frame(width: Space.xxs, height: event.isRoute ? ControlHeight.xs : Space.md)
                            .offset(x: width * log.record.share(of: event.date))
                    }
                    Capsule().fill(Theme.accent)
                        .frame(width: SwarmMetrics.postRail, height: ControlHeight.lg)
                        .offset(x: width * (playback.dragPosition ?? log.record.share(of: date)))
                        .motion(Motion.draw, value: playback.cursor)
                        .transaction { if playback.dragging { $0.disablesAnimations = true } }
                }
                .frame(width: width, height: ControlHeight.lg)
                .modifier(SwarmScrub(log: log, playback: playback, width: width))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Replay position")
                .accessibilityValue(log.elapsed(date))
            }
            .frame(height: ControlHeight.lg)
            SwarmLiveButton(playback: playback, status: status)
        }
        .padding(.horizontal, Space.lg)
        .headerBand(Theme.statusBand, height: Theme.subHeaderHeight)
    }
}
