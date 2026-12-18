import SwiftUI
import StationCore

// How a chevron that opens and closes a row answers the pointer. The hover says whose
// chevron it is, which way a click will go and what is inside, before the click: a seat
// in the owner's colour, a lean toward the other state, and a slip per session under
// the owner's tile.

// MARK: - Arming

// Whether the pointer is on a chevron, and whether the chevron is leaning. The two part
// ways after a click: the chevron swings to its new angle and rests there, and only
// leans again once the pointer moves or comes back.
struct DisclosureArming: Equatable {
    private(set) var pointed = false
    private(set) var armed = false
    private var restsUntil: Date?

    mutating func point(_ inside: Bool) {
        pointed = inside
        armed = inside
        restsUntil = nil
    }

    // One report from the pointer: on the chevron, where a repeat is a move, or off it.
    mutating func track(_ inside: Bool, at now: Date = Date()) {
        if inside, pointed { moved(at: now) } else { point(inside) }
    }

    mutating func clicked(at now: Date = Date()) {
        armed = false
        restsUntil = now.addingTimeInterval(Motion.controlDuration)
    }

    // The click itself often nudges the pointer, so a move only counts once the swing
    // has had its time.
    mutating func moved(at now: Date = Date()) {
        guard pointed, !armed, let restsUntil, now >= restsUntil else { return }
        armed = true
        self.restsUntil = nil
    }
}

// MARK: - Chevron

// The glyph alone. It turns to point down when open, and leans part of the way toward
// the other state while `leaning`. Only the glyph is turned and scaled, never the
// button that holds it. Under Reduce Motion it never leans or sinks.
struct DisclosureChevron: View {
    let expanded: Bool
    var leaning = false
    var pressed = false
    var size = DisclosureMetrics.glyph

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var angle: Double {
        let rest: Double = expanded ? 90 : 0
        guard leaning, !reduceMotion else { return rest }
        return rest + (expanded ? -DisclosureMetrics.lean : DisclosureMetrics.lean)
    }

    var body: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: size, weight: .semibold))
            .rotationEffect(.degrees(angle))
            .scaleEffect(pressed && !reduceMotion ? DisclosureMetrics.pressScale : 1)
            // A click changes both at once, and the swing to the new state is the one
            // that should be seen, so it sits nearest the glyph.
            .motion(Motion.control, value: expanded)
            .motion(leaning ? Motion.control : Motion.leave, value: leaning)
            .motion(Motion.hover, value: pressed)
    }
}

// MARK: - Seat

// The round wash behind a chevron, in its owner's colour. It floods out from where the
// pointer came in, deepens under a press and fades when the pointer leaves. For
// keyboard focus, and under Reduce Motion, it fades in whole.
struct DisclosureSeat: View {
    let tint: Theme.ProjectTint
    let shown: Bool
    var floods = true
    var pressed = false
    // Where the pointer came in, in the seat's own space.
    var origin: CGPoint?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var visible: Bool
    @State private var flood: CGFloat
    @State private var centre: CGPoint = .zero

    // A seat that is already lit when it is first drawn is simply there.
    init(tint: Theme.ProjectTint, shown: Bool, floods: Bool = true, pressed: Bool = false,
         origin: CGPoint? = nil) {
        self.tint = tint
        self.shown = shown
        self.floods = floods
        self.pressed = pressed
        self.origin = origin
        _visible = State(initialValue: shown)
        _flood = State(initialValue: shown ? 1 : 0)
    }

    var body: some View {
        Circle()
            .fill(pressed ? tint.ring : tint.fill)
            .overlay(Circle().strokeBorder(tint.ring, lineWidth: 1))
            .mask { FloodMask(origin: centre, progress: flood) }
            .opacity(visible ? 1 : 0)
            .frame(width: DisclosureMetrics.seat, height: DisclosureMetrics.seat)
            .animation(Motion.hover, value: pressed)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onChange(of: shown) { _, shown in
                if shown { arrive() } else { leave() }
            }
    }

    private func arrive() {
        // Still on its way out from the last visit: it is brought back as it stands.
        guard flood == 0, floods, !reduceMotion else {
            flood = 1
            withAnimation(Motion.hover) { visible = true }
            return
        }
        let middle = DisclosureMetrics.seat / 2
        centre = origin ?? CGPoint(x: middle, y: middle)
        visible = true
        withAnimation(Motion.flood) { flood = 1 }
    }

    private func leave() {
        withAnimation(Motion.leave) {
            visible = false
        } completion: {
            if !shown { flood = 0 }
        }
    }
}

// The whole control: the seat behind, the chevron on top. The label only gives the
// button its size, so the seat can overflow it without taking room in the row.
struct DisclosureButtonStyle: ButtonStyle {
    let expanded: Bool
    let tint: Theme.ProjectTint
    // Pointed at or focused: the seat and the owner's ink show.
    let lit: Bool
    // The pointer brought the colour, so it floods in. Keyboard focus only fades.
    let floods: Bool
    let leaning: Bool
    var origin: CGPoint?

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background {
                DisclosureSeat(tint: tint, shown: lit, floods: floods,
                               pressed: configuration.isPressed, origin: origin)
            }
            .overlay {
                DisclosureChevron(expanded: expanded, leaning: leaning,
                                  pressed: configuration.isPressed)
                    .foregroundStyle(lit ? tint.ink : Color.secondary)
                    .animation(lit ? Motion.hover : Motion.leave, value: lit)
                    .allowsHitTesting(false)
            }
    }
}

// MARK: - Slips

// What one slip stands for. The colour says whether a session is asking for someone or
// at work. The exact count stays in the row's hint.
enum DisclosureSlip: Equatable {
    case needsYou, working, resting

    // The sessions that matter most come first, since only a few slips are drawn.
    static func slips(needsYou: Int, working: Int, total: Int) -> [DisclosureSlip] {
        let limit = min(max(total, 0), DisclosureMetrics.slipLimit)
        let asking = min(max(needsYou, 0), limit)
        let busy = min(max(working, 0), limit - asking)
        return Array(repeating: .needsYou, count: asking)
            + Array(repeating: .working, count: busy)
            + Array(repeating: .resting, count: limit - asking - busy)
    }
}

private struct DisclosureSlips: View {
    enum Place { case tucked, out, dropped }

    let slips: [DisclosureSlip]
    let tint: Theme.ProjectTint
    let place: Place

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .top) {
            // Drawn last to first, so the first slip lies on top of the pile.
            ForEach(Array(slips.enumerated().reversed()), id: \.offset) { index, slip in
                let height = DisclosureMetrics.slipHeights[index]
                UnevenRoundedRectangle(bottomLeadingRadius: DisclosureMetrics.slipCorner,
                                       bottomTrailingRadius: DisclosureMetrics.slipCorner)
                    .fill(colour(slip, at: index))
                    .frame(width: DisclosureMetrics.slipWidths[index], height: height)
                    .offset(y: offset(height))
                    .opacity(place == .out ? 1 : 0)
                    .animation(curve(at: index), value: place)
            }
        }
        .frame(height: DisclosureMetrics.slipStrip, alignment: .top)
        .frame(maxWidth: .infinity)
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func colour(_ slip: DisclosureSlip, at index: Int) -> Color {
        switch slip {
        case .needsYou: Theme.attention
        case .working: Theme.dotOn
        case .resting: tint.colour.opacity(DisclosureMetrics.slipStrengths[index])
        }
    }

    // Tucked up behind the tile, out under it, or dropped into the block that opened.
    // Under Reduce Motion a slip stays where it shows and only fades.
    private func offset(_ height: CGFloat) -> CGFloat {
        guard !reduceMotion else { return 0 }
        return switch place {
        case .tucked: -height - 1
        case .out: 0
        case .dropped: DisclosureMetrics.slipStrip
        }
    }

    private func curve(at index: Int) -> Animation {
        guard !reduceMotion else { return Motion.hover }
        return switch place {
        case .tucked: Motion.leave
        case .out: Motion.pop.delay(Double(index) * Motion.stagger)
        case .dropped: Motion.reveal
        }
    }
}

private struct DisclosureSlipsModifier: ViewModifier {
    let slips: [DisclosureSlip]
    let tint: Theme.ProjectTint
    let armed: Bool
    let expanded: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var lifted: Bool { armed && !expanded && !reduceMotion }

    func body(content: Content) -> some View {
        content
            .background(alignment: .bottom) {
                DisclosureSlips(slips: slips, tint: tint,
                                place: expanded ? .dropped : armed ? .out : .tucked)
                    .offset(y: DisclosureMetrics.slipStrip)
            }
            .offset(y: lifted ? -DisclosureMetrics.tileLift : 0)
            .motion(lifted ? Motion.control : Motion.leave, value: lifted)
    }
}

extension View {
    // Put on the tile beside a disclosure chevron. While the chevron of a closed row is
    // `armed`, the tile lifts a hair and the slips slide out under it. They are drawn in
    // the strip below the tile and take no room, so no row moves.
    func disclosureSlips(_ slips: [DisclosureSlip], tint: Theme.ProjectTint,
                         armed: Bool, expanded: Bool) -> some View {
        modifier(DisclosureSlipsModifier(slips: slips, tint: tint, armed: armed, expanded: expanded))
    }
}
