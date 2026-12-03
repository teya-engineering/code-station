import SwiftUI

// One member as the floor draws it.
struct FloorMember: Identifiable, Equatable {
    let id: String
    // The picture of the bot the member wears.
    var image: NSImage
    var colour: Color
    var role: MemberTile.Role
    var standing: MemberTile.Standing
    // What the member is, in words, such as "worker on Codex".
    var detail: String
    // The name of its bot, and the lines that bot says while it works.
    var bot: String
    var lines: [String] = []
}

// Something on its way from one member to others, for the floor to carry between them.
struct FloorPulse: Equatable {
    enum Kind: Equatable {
        case post, problem, signOff, merge
    }

    let id: Int
    let from: String
    let to: [String]
    var kind: Kind = .post
}

// A team at work: the lead stands at the top, the team in a row under it, and a wire
// runs from the lead to each member. Every member is a `Bobblehead`. A member that
// joins drops in. A post leaves its author's head as an envelope and lands on everyone
// it reached. Pointing at a member makes it say a line, and picking one calls `select`,
// which is how the list beside the floor is narrowed to that member. Folded, the floor
// is a strip of small figures. Under Reduce Motion nothing drops, flies or loops.
struct TeamFloor: View {
    let lead: FloorMember
    // The line under the lead's name, such as its agent and model.
    let leadDetail: String
    let members: [FloorMember]
    var selection: String? = nil
    var pulse: FloorPulse? = nil
    // The team's work is done, which sets off one burst of confetti from the lead.
    var finished = false
    // What the floor says while the lead has no team yet.
    var waitingNote = ""
    @Binding var folded: Bool
    let select: (String?) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var parcels: [Parcel] = []
    @State private var hops: [String: Int] = [:]
    @State private var shakes: [String: Int] = [:]
    @State private var wobbles: [String: Int] = [:]
    @State private var rings: [String: Int] = [:]
    @State private var wired: Set<String> = []
    // The members already there when the floor came on screen. Anyone else joined while
    // it was watched, and drops in. Nil until the floor has shown once.
    @State private var seated: Set<String>?
    @State private var pointer: CGFloat?
    @State private var pointed: String?
    @State private var spoken: Spoken?
    @State private var said = 0
    @State private var bursts = 0

    // Where a figure stands, from the floor's top leading corner.
    struct Place: Equatable {
        var centre: CGFloat
        var top: CGFloat
        var width: CGFloat
        // The room its name has under it.
        var slot: CGFloat

        var height: CGFloat { BobbleheadArt.height(for: width) }
        var head: CGPoint { CGPoint(x: centre, y: top + width * 0.5) }
        var frame: CGRect { CGRect(x: centre - width / 2, y: top, width: width, height: height) }
    }

    private struct Parcel: Identifiable {
        let id = UUID()
        let flight: Flight
        let colour: Color
        let kind: FloorPulse.Kind
        let to: String
    }

    private struct Spoken: Equatable {
        let name: String
        let line: String
        // Held for as long as the pointer or the keyboard stays on the member.
        let held: Bool
    }

    // Where things stand on the open floor.
    private enum Stand {
        static let leadTop = Space.lg
        // The line the team's feet stand on.
        static let teamFoot: CGFloat = 245
        static let edge = Space.lg
        static let foldedTop: CGFloat = 7
        static let foldedLead: CGFloat = 22
    }

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let places = Self.places(members: members.count, width: width, folded: folded)
            ZStack(alignment: .topLeading) {
                FloorGround(folded: folded).equatable()
                wires(places)
                if members.isEmpty, !folded {
                    ghosts(width: width)
                        .transition(.opacity)
                }
                figure(lead, at: places.lead, isLead: true)
                ForEach(Array(members.enumerated()), id: \.element.id) { index, member in
                    figure(member, at: places.members[index], isLead: false)
                }
                ForEach(parcels) { parcel in
                    FlightView(flight: parcel.flight, onLanded: { land(parcel) }) {
                        Envelope(colour: parcel.colour, kind: parcel.kind)
                    }
                }
                if bursts > 0, !reduceMotion {
                    Confetti(origin: places.lead.head)
                        .id(bursts)
                }
                if let spoken, !folded, let place = place(of: spoken.name, in: places),
                   let member = member(named: spoken.name) {
                    bubble(spoken, member: member, place: place, width: width)
                        .transition(.popover(reduceMotion: reduceMotion))
                        .id(spoken.name)
                }
                GlyphButton(icon: folded ? "chevron.down" : "chevron.up", side: ControlHeight.sm) {
                    spoken = nil
                    folded.toggle()
                }
                .appTooltip(folded ? "Open the floor" : "Fold the floor")
                .accessibilityLabel(folded ? "Open the floor" : "Fold the floor")
                .accessibilityIdentifier("swarm-floor-fold")
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.trailing, Space.md + Space.xxs)
                .padding(.top, Space.md + Space.xxs)
            }
            .frame(width: width, height: geometry.size.height, alignment: .topLeading)
            .onContinuousHover(coordinateSpace: .local) { phase in
                guard !reduceMotion else { return }
                switch phase {
                // Rounded, so the figures are not laid out again for every point moved.
                case .active(let point): pointer = (point.x / Space.xs).rounded() * Space.xs
                case .ended: pointer = nil
                }
            }
            .onAppear {
                wired = Set(members.map(\.id))
                seated = wired
            }
            .onChange(of: members.map(\.id)) { old, new in
                let arrived = new.filter { !old.contains($0) }
                arrived.forEach { wobbles[$0, default: 0] += 1 }
                withAnimation(reduceMotion ? nil : Motion.draw.delay(Motion.figureDropDuration / 2)) {
                    wired = Set(new)
                }
            }
            .task(id: pulse?.id) { await carry(pulse, places: places) }
            .task(id: reduceMotion || folded) { await chatter() }
        }
        .frame(height: folded ? SwarmMetrics.floorFolded : SwarmMetrics.floorHeight)
        .clipped()
        .motion(Motion.arrive, value: members.count)
        .motion(Motion.control, value: folded)
        .motion(Motion.control, value: selection)
        .motion(Motion.reveal, value: spoken)
        .onChange(of: finished) { _, done in
            guard done else { return }
            bursts += 1
            hops[lead.id, default: 0] += 1
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("The team")
    }

    // MARK: Places

    // The lead stands alone at the top and the team in a row under it. The row keeps its
    // full step while the floor has the room, then closes up and the figures narrow, so
    // the last one still stands inside it. Folded, everyone stands in one row.
    static func places(members count: Int, width: CGFloat, folded: Bool) -> (lead: Place, members: [Place]) {
        if folded {
            let step = max(0, min(SwarmMetrics.foldedStep, (width - Stand.foldedLead * 4) / CGFloat(count + 1)))
            let all = (0...count).map { index in
                Place(centre: Stand.foldedLead + (CGFloat(index) + 0.5) * step, top: Stand.foldedTop,
                      width: SwarmMetrics.foldedFigure, slot: max(step, SwarmMetrics.foldedFigure))
            }
            return (all[0], Array(all.dropFirst()))
        }
        let lead = Place(centre: width / 2, top: Stand.leadTop, width: SwarmMetrics.leadFigure,
                         slot: SwarmMetrics.leadFigure)
        let step = max(0, min(SwarmMetrics.figureStep, (width - Stand.edge * 2) / CGFloat(max(count, 1))))
        let side = min(SwarmMetrics.figure, max(SwarmMetrics.foldedFigure, step - Space.xs))
        let first = width / 2 - step * CGFloat(count) / 2
        let team = (0..<count).map { index in
            Place(centre: first + (CGFloat(index) + 0.5) * step,
                  top: Stand.teamFoot - BobbleheadArt.height(for: side), width: side, slot: max(step, side))
        }
        return (lead, team)
    }

    private func place(of name: String, in places: (lead: Place, members: [Place])) -> Place? {
        if name == lead.id { return places.lead }
        return members.firstIndex { $0.id == name }.map { places.members[$0] }
    }

    private func member(named name: String) -> FloorMember? {
        name == lead.id ? lead : members.first { $0.id == name }
    }

    // MARK: Wires

    private func wires(_ places: (lead: Place, members: [Place])) -> some View {
        let from = CGPoint(x: places.lead.centre, y: places.lead.top + places.lead.width * 1.27)
        return ZStack {
            ForEach(Array(members.enumerated()), id: \.element.id) { index, member in
                let place = places.members[index]
                let live = member.standing == .working || member.standing == .needsYou
                WireLine(wire: Wire(from: from, to: CGPoint(x: place.centre, y: place.top + Space.xs)),
                         look: folded || !wired.contains(member.id) ? .hidden
                             : member.standing.isGone ? .dotted : .solid,
                         colour: live ? member.colour.opacity(0.6) : Theme.settingsBorder)
            }
        }
    }

    // MARK: Figures

    private func figure(_ member: FloorMember, at place: Place, isLead: Bool) -> some View {
        let selected = selection == member.id
        let lean = pointer.map { min(7, max(-7, ($0 - place.centre) / 26)) } ?? 0
        return FloorFigure(member: member, place: place, detail: isLead && !folded ? leadDetail : nil,
                           beside: isLead && !folded, folded: folded, selected: selected,
                           dimmed: selection != nil && !selected,
                           lean: (lean * 2).rounded() / 2,
                           hops: hops[member.id, default: 0], shakes: shakes[member.id, default: 0],
                           wobbles: wobbles[member.id, default: 0], rings: rings[member.id],
                           entrance: seated.map { !$0.contains(member.id) && member.id != lead.id } ?? false) {
            select(selected ? nil : member.id)
        } point: { inside in
            if inside {
                pointed = member.id
                wobbles[member.id, default: 0] += 1
                say(member, held: true)
            } else if pointed == member.id {
                pointed = nil
                if spoken?.name == member.id { spoken = nil }
            }
        }
        .offset(x: place.frame.minX, y: place.top)
    }

    private func ghosts(width: CGFloat) -> some View {
        let side = SwarmMetrics.figure - Space.sm
        let height = BobbleheadArt.height(for: side)
        return VStack(spacing: Space.lg) {
            HStack(spacing: Space.lg + Space.xxs) {
                ForEach(0..<3, id: \.self) { index in
                    Breathing(delay: Double(index) * 0.25) {
                        Color.clear
                            .frame(width: side, height: height)
                            .dashedSlot(Theme.settingsBorder, cornerRadius: side / 2)
                    }
                }
            }
            Text(waitingNote)
                .font(Typography.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(width: width)
        .offset(y: Stand.teamFoot - height)
        .accessibilityElement(children: .combine)
    }

    // MARK: Lines

    // What a member says: a line its bot really says while it works, or where it stands.
    private func say(_ member: FloorMember, held: Bool) {
        let line: String
        switch member.standing {
        case .working where !member.lines.isEmpty:
            said += 1
            line = member.lines[(said + member.id.count) % member.lines.count] + "\u{2026}"
        case .working: line = "Working\u{2026}"
        case .waiting: line = "Standing by."
        case .needsYou: line = "I need your OK before I go on."
        case .merged: line = "Merged. Standing by."
        case .gone: line = "Stood down."
        }
        spoken = Spoken(name: member.id, line: line, held: held)
    }

    // One working member at a time says a line, with a pause between them. A member
    // that is pointed at keeps the floor.
    private func chatter() async {
        guard !reduceMotion, !folded else { return }
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(Motion.figureLineGap))
            guard !Task.isCancelled else { return }
            guard pointed == nil,
                  let member = ([lead] + members).filter({ $0.standing == .working }).randomElement() else { continue }
            say(member, held: false)
            try? await Task.sleep(for: .seconds(Motion.figureLineHold))
            guard !Task.isCancelled else { return }
            if spoken?.held == false { spoken = nil }
        }
    }

    private func bubble(_ spoken: Spoken, member: FloorMember, place: Place, width: CGFloat) -> some View {
        let beside = member.id == lead.id
        let margin = Space.md
        // Beside the coordinator, the bubble narrows to the room left of it, so on a
        // narrow floor it truncates instead of covering the head.
        let widest = beside
            ? min(SwarmMetrics.bubbleWidth, max(SwarmMetrics.bubbleNarrowest, place.frame.minX - margin * 2))
            : SwarmMetrics.bubbleWidth
        let leading: @Sendable (CGFloat) -> CGFloat = { own in
            beside ? max(margin, place.frame.minX - margin - own)
                : min(max(margin, place.centre - own / 2), max(margin, width - margin - own))
        }
        return VStack(alignment: .leading, spacing: Space.xxs) {
            Text(spoken.line)
                .font(.serif(Typography.Size.detail, .medium))
                .italic()
                .lineLimit(1)
                .truncationMode(.tail)
                .contentTransition(.opacity)
            Text("\(member.bot) bot, \(member.detail)")
                .font(Typography.micro.weight(.regular))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, Space.md + Space.xxs)
        .padding(.vertical, Space.sm + 1)
        .frame(maxWidth: widest, alignment: .leading)
        .fixedSize()
        .floatingCard()
        .overlay {
            GeometryReader { card in
                BubbleTail(beside: beside)
                    .position(x: beside ? card.size.width : place.centre - leading(card.size.width),
                              y: beside ? card.size.height / 2 : card.size.height)
            }
        }
        .alignmentGuide(.leading) { -leading($0.width) }
        .alignmentGuide(.top) { beside ? -(place.top + Space.xxl) : -max(Space.xs, place.top - $0.height - Space.sm) }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    // MARK: Posts

    // A post leaves its author's head and lands on each member it reached, one after
    // another. The author hops as it sends.
    private func carry(_ pulse: FloorPulse?, places: (lead: Place, members: [Place])) async {
        guard let pulse, !reduceMotion, let from = place(of: pulse.from, in: places) else { return }
        hops[pulse.from, default: 0] += 1
        let colour: Color = switch pulse.kind {
        case .problem: Theme.deletion
        case .signOff, .merge: Theme.dotOn
        case .post: member(named: pulse.from)?.colour ?? Theme.accent
        }
        let size = SwarmMetrics.envelope
        func rect(_ point: CGPoint) -> CGRect {
            CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height)
        }
        for name in pulse.to {
            guard let to = place(of: name, in: places) else { continue }
            parcels.append(Parcel(flight: Flight(from: rect(from.head), to: rect(to.head)),
                                  colour: colour, kind: pulse.kind, to: name))
            try? await Task.sleep(for: .seconds(Motion.wireStep))
            guard !Task.isCancelled else { return }
        }
    }

    // The member an envelope lands on hops, or shakes once when it brings a problem.
    private func land(_ parcel: Parcel) {
        parcels.removeAll { $0.id == parcel.id }
        rings[parcel.to, default: 0] += 1
        if parcel.kind == .problem {
            shakes[parcel.to, default: 0] += 1
        } else {
            hops[parcel.to, default: 0] += 1
        }
    }
}

// MARK: - A figure on the floor

// A member on the floor as a button. The figure rises under the pointer by an offset,
// never a scale, since it is a view AppKit draws. The button round it is never moved by
// a transform either, so its focus ring and hit area stay where they are drawn.
private struct FloorFigure: View {
    let member: FloorMember
    let place: TeamFloor.Place
    // A second line under the name, for the lead.
    let detail: String?
    // The words stand beside the figure rather than under it.
    let beside: Bool
    let folded: Bool
    let selected: Bool
    let dimmed: Bool
    let lean: CGFloat
    let hops: Int
    let shakes: Int
    let wobbles: Int
    let rings: Int?
    let entrance: Bool
    let action: () -> Void
    let point: (Bool) -> Void

    @State private var hovering = false
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            Group {
                if beside {
                    HStack(alignment: .top, spacing: Space.lg) {
                        stand
                        words.padding(.top, Space.xxxl + Space.lg)
                    }
                } else {
                    VStack(spacing: Space.xxs) {
                        stand
                        words.frame(width: place.slot)
                    }
                    .frame(width: place.width)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focused($focused)
        .overlay { FocusRingStroke(focused: focused, cornerRadius: Radius.card) }
        .onPointerHover { inside in
            hovering = inside
            point(inside)
        }
        .onChange(of: focused) { _, inside in point(inside) }
        .motion(Motion.hover, value: hovering)
        .accessibilityLabel("@\(member.id), \(member.detail), \(member.bot) bot, \(member.standing.word.lowercased())")
        .accessibilityHint(selected ? "Shows every post again" : "Shows only its posts")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("swarm-figure-\(member.id)")
    }

    private var stand: some View {
        Bobblehead(image: member.image, colour: member.colour, role: member.role, standing: member.standing,
                   width: place.width, lean: lean, hops: hops, shakes: shakes, wobbles: wobbles,
                   entrance: entrance)
            .overlay(alignment: .top) {
                Color.clear
                    .frame(width: place.width * 0.6, height: place.width * 0.6)
                    .landingRings(rings, colour: member.colour, cornerRadius: place.width * 0.3, reach: 1.8)
                    .padding(.top, place.width * 0.2)
            }
            // The mark under a picked figure, in its agent's colour.
            .background(alignment: .bottom) {
                Ellipse()
                    .fill(member.colour.opacity(selected ? 0.32 : 0))
                    .frame(width: place.width * 0.84, height: place.width * 0.16)
                    .offset(y: Space.xxs)
            }
            .offset(y: hovering && !reduceMotion ? -Space.xxs - 1 : 0)
            .opacity(dimmed && !hovering ? 0.4 : 1)
    }

    private var words: some View {
        VStack(alignment: beside ? .leading : .center, spacing: Space.xs) {
            Text("@\(member.id)")
                .font(folded ? Typography.micro.weight(.medium)
                      : Typography.label.weight(selected || beside ? .semibold : .medium))
                .foregroundStyle(folded || member.standing.isGone ? Color.secondary : Color.primary)
                .lineLimit(1)
                .truncationMode(.tail)
            if let detail {
                Text(detail).font(Typography.data).foregroundStyle(.secondary).lineLimit(1)
            }
            if !folded {
                // The state is written out, so it never rests on the pose or the light.
                Text(member.standing.word.uppercased())
                    .capsText()
                    .foregroundStyle(stateInk)
                    .lineLimit(1)
                    .contentTransition(.opacity)
            }
        }
        .opacity(dimmed && !hovering ? 0.5 : 1)
    }

    private var stateInk: Color {
        switch member.standing {
        case .working: Theme.dotOnText
        case .needsYou: Theme.attentionText
        case .waiting, .merged, .gone: Color(nsColor: .tertiaryLabelColor)
        }
    }
}

// MARK: - The ground

// What the team stands on: a wash of the swarm's colour from above, a faint grid, and a
// soft shadow where the row of feet is. It is its own view so that it is not drawn again
// each time a figure moves.
private struct FloorGround: View, Equatable {
    let folded: Bool

    private static let grid: CGFloat = 16

    var body: some View {
        ZStack(alignment: .top) {
            Theme.statusBand
            RadialGradient(colors: [RailTool.swarm.tint.wash, .clear],
                           center: UnitPoint(x: 0.5, y: -0.1), startRadius: 0,
                           endRadius: SwarmMetrics.floorHeight)
            Canvas { context, size in
                var dots = Path()
                var y = Space.sm
                while y < size.height {
                    var x = Space.xs
                    while x < size.width {
                        dots.addEllipse(in: CGRect(x: x, y: y, width: 2, height: 2))
                        x += Self.grid
                    }
                    y += Self.grid
                }
                context.fill(dots, with: .color(Theme.settingsBorder))
            }
            .mask(LinearGradient(stops: [.init(color: .clear, location: 0.08), .init(color: .black, location: 0.55),
                                         .init(color: .clear, location: 0.98)],
                                 startPoint: .top, endPoint: .bottom))
            Ellipse()
                .fill(RadialGradient(colors: [Color.primary.opacity(0.09), .clear], center: .center,
                                     startRadius: 0, endRadius: SwarmMetrics.figureStep))
                .frame(height: Space.xxxl + Space.xs)
                .padding(.horizontal, Space.xxxl + Space.xs)
                .offset(y: SwarmMetrics.floorHeight - Space.xxxl * 2 - Space.md)
                .opacity(folded ? 0 : 1)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - What is carried and said

// A post on its way: a small envelope edged in the sender's colour. One that carries a
// problem, a sign-off or a merge shows its mark in place of the flap. Plain SwiftUI,
// since it is scaled as it flies.
private struct Envelope: View {
    let colour: Color
    let kind: FloorPulse.Kind

    private var mark: String? {
        switch kind {
        case .post: nil
        case .problem: "exclamationmark"
        case .signOff: "checkmark"
        case .merge: "arrow.triangle.merge"
        }
    }

    var body: some View {
        RoundedRectangle(cornerRadius: Radius.tag - 1)
            .fill(Theme.card)
            .overlay(RoundedRectangle(cornerRadius: Radius.tag - 1).stroke(colour, lineWidth: 1.5))
            .overlay {
                if let mark {
                    Image(systemName: mark)
                        .font(.system(size: SwarmMetrics.envelope.height * 0.6, weight: .heavy))
                        .foregroundStyle(colour)
                } else {
                    Flap().stroke(colour, style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
                }
            }
            .elevation(.raised)
    }

    private struct Flap: Shape {
        func path(in rect: CGRect) -> Path {
            var path = Path()
            path.move(to: CGPoint(x: rect.minX + 2, y: rect.minY + 2))
            path.addLine(to: CGPoint(x: rect.midX, y: rect.midY + 1))
            path.addLine(to: CGPoint(x: rect.maxX - 2, y: rect.minY + 2))
            return path
        }
    }
}

// The point of a speech bubble, toward whoever is speaking: down for a member under
// it, and to the side for the lead beside it.
private struct BubbleTail: View {
    let beside: Bool

    private static let side: CGFloat = 9

    var body: some View {
        Edges()
            .fill(Theme.card)
            .overlay(Edges(open: true).stroke(Theme.border, lineWidth: 1))
            .frame(width: Self.side * 1.4, height: Self.side * 0.7)
            .rotationEffect(.degrees(beside ? -90 : 0))
            .offset(x: beside ? Self.side * 0.35 - 0.5 : 0, y: beside ? 0 : Self.side * 0.35 - 0.5)
    }

    private struct Edges: Shape {
        var open = false

        func path(in rect: CGRect) -> Path {
            var path = Path()
            path.move(to: CGPoint(x: rect.minX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            if !open { path.closeSubpath() }
            return path
        }
    }
}

// One burst of confetti, thrown up from a point and falling as it fades. It plays once
// when it appears and is never shown under Reduce Motion.
private struct Confetti: View {
    let origin: CGPoint

    private struct Piece: Identifiable {
        let id: Int
        let colour: Color
        let end: CGSize
        let turn: Double
    }

    private static let colours = [Theme.agentClaudeCode, Theme.agentCodex, Theme.agentCopilot, Theme.brand,
                                  Theme.agentKiro, Theme.agentOpenCode]

    @State private var pieces: [Piece] = (0..<40).map { index in
        let angle = -Double.pi / 2 + Double.random(in: -1.25...1.25)
        let reach = Double.random(in: 90...250)
        return Piece(id: index, colour: Confetti.colours[index % Confetti.colours.count],
                     end: CGSize(width: cos(angle) * reach, height: sin(angle) * reach + 170),
                     turn: Double.random(in: -360...360))
    }
    @State private var thrown = false

    var body: some View {
        ZStack {
            ForEach(pieces) { piece in
                RoundedRectangle(cornerRadius: 1)
                    .fill(piece.colour)
                    .frame(width: Space.sm + 1, height: Space.xs)
                    .rotationEffect(.degrees(thrown ? piece.turn : 0))
                    .position(origin)
                    .offset(thrown ? piece.end : .zero)
                    .opacity(thrown ? 0 : 1)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear { withAnimation(Motion.confetti) { thrown = true } }
    }
}
