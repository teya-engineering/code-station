import SwiftUI
import StationCore

// A small mark carried from one place in a view to another, such as a project tile
// flying into the workspace it was dropped on. Both frames are in the coordinate space
// of the layer the flight is drawn in.
struct Flight: Identifiable, Equatable {
    let id = UUID()
    let from: CGRect
    let to: CGRect
    var duration: TimeInterval = Motion.flightDuration
    // How long it waits before it sets off, for marks that leave one after another.
    var delay: TimeInterval = 0
}

// Draws one flight and says when it has landed. The flying view must be plain SwiftUI:
// it is scaled on the way, and AppKit-backed parts cannot be laid out under a scale.
// Under Reduce Motion nothing travels: the flight lands at once and is never drawn.
struct FlightView<Content: View>: View {
    let flight: Flight
    let onLanded: () -> Void
    @ViewBuilder let content: Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var across = false
    @State private var down = false

    var body: some View {
        let scale = flight.from.width > 0 ? flight.to.width / flight.from.width : 1
        content
            .frame(width: flight.from.width, height: flight.from.height)
            .scaleEffect(down ? max(scale, 0.1) : 1)
            .position(x: flight.from.midX, y: flight.from.midY)
            // Two offsets, each on its own curve, so across and down keep separate timing.
            .offset(x: across ? flight.to.midX - flight.from.midX : 0)
            .offset(y: down ? flight.to.midY - flight.from.midY : 0)
            .opacity(reduceMotion ? 0 : 1)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onAppear {
                guard !reduceMotion else { return onLanded() }
                withAnimation(Motion.flightAcross(flight.duration).delay(flight.delay)) { across = true }
                withAnimation(Motion.flightDown(flight.duration).delay(flight.delay)) {
                    down = true
                } completion: {
                    onLanded()
                }
            }
    }
}

// Two rings spreading out from a mark that has just landed, in the mark's colour, the
// second a beat after the first. Each new value of `trigger` plays them once; nil plays
// nothing. They take no room and no clicks, and are left out under Reduce Motion.
struct LandingRings: ViewModifier {
    let trigger: Int?
    let colour: Color
    let cornerRadius: CGFloat
    // How many times its own size a ring grows before it is gone.
    var reach: CGFloat = 3.1
    // One ring alone, for a small mark that only ticks.
    var single = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.overlay {
            if let trigger, !reduceMotion {
                ZStack {
                    Ring(colour: colour, cornerRadius: cornerRadius, reach: reach, delay: 0)
                    if !single {
                        Ring(colour: colour, cornerRadius: cornerRadius, reach: reach, delay: Motion.ringGap)
                    }
                }
                .id(trigger)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
    }

    private struct Ring: View {
        let colour: Color
        let cornerRadius: CGFloat
        let reach: CGFloat
        let delay: TimeInterval

        @State private var spread = false

        var body: some View {
            RoundedRectangle(cornerRadius: cornerRadius)
                .stroke(colour, lineWidth: 1.5)
                .scaleEffect(spread ? reach : 1)
                .opacity(spread ? 0 : 0.9)
                .onAppear { withAnimation(Motion.ring.delay(delay)) { spread = true } }
        }
    }
}

extension View {
    func landingRings(_ trigger: Int?, colour: Color, cornerRadius: CGFloat,
                      reach: CGFloat = 3.1, single: Bool = false) -> some View {
        modifier(LandingRings(trigger: trigger, colour: colour, cornerRadius: cornerRadius, reach: reach,
                              single: single))
    }
}

// The path a head takes when it is carried between two places, such as its seat on the
// swarm band and its place on the slim line. A head that lifts leaves upward first and
// then runs along. One that does not runs along first and then drops, the way a thing is
// set down. Either way it rises a little off the straight line and leans into the move.
struct HeadCourse: Equatable {
    let from: CGRect
    let to: CGRect
    var lifts = false

    private var rise: CGFloat { lifts ? SwarmMetrics.headRise.out : SwarmMetrics.headRise.back }
    // Which way it travels along the line: one for trailing, minus one for leading.
    var heading: CGFloat { to.midX < from.midX ? -1 : 1 }

    func centre(at share: CGFloat) -> CGPoint {
        let share = min(max(share, 0), 1)
        let across = lifts ? Self.easeBoth(share) : Self.easeOut(share)
        let down = lifts ? Self.easeOut(share) : Self.easeIn(share)
        return CGPoint(x: from.midX + (to.midX - from.midX) * across,
                       y: from.midY + (to.midY - from.midY) * down - sin(.pi * share) * rise)
    }

    func width(at share: CGFloat) -> CGFloat {
        from.width + (to.width - from.width) * Self.easeBoth(min(max(share, 0), 1))
    }

    // It leans furthest half way and stands straight at both ends.
    func lean(at share: CGFloat) -> Angle {
        .degrees(Double(heading) * SwarmMetrics.headLean * sin(.pi * Double(min(max(share, 0), 1))))
    }

    // The stretch of the path just behind the head, for the streak it trails. Nothing is
    // drawn before it sets off or once it has landed.
    func streak(at share: CGFloat, over window: CGFloat) -> Path {
        var path = Path()
        guard share > 0, share < 1, window > 0 else { return path }
        let start = max(share - window, 0)
        let steps = 8
        for step in 0...steps {
            let point = centre(at: start + (share - start) * CGFloat(step) / CGFloat(steps))
            if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        return path
    }

    private static func easeOut(_ share: CGFloat) -> CGFloat { 1 - pow(1 - share, 3) }
    private static func easeIn(_ share: CGFloat) -> CGFloat { share * share }
    private static func easeBoth(_ share: CGFloat) -> CGFloat {
        share < 0.5 ? 2 * share * share : 1 - pow(-2 * share + 2, 2) / 2
    }
}

// A head flown along a `HeadCourse`. It leans into the move and, given a colour, trails
// a short streak of it. `content` is drawn once at the larger of the two frames and
// scaled from there, so it stays sharp at both ends. It must be a plain drawing, since
// it is scaled and turned on the way. Under Reduce Motion nothing travels: the flight
// lands at once and is never drawn.
struct HeadFlight<Content: View>: View {
    let flight: Flight
    var lifts = false
    var streak: Color? = nil
    let onLanded: () -> Void
    @ViewBuilder let content: Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var share: CGFloat = 0

    var body: some View {
        let course = HeadCourse(from: flight.from, to: flight.to, lifts: lifts)
        let drawn = flight.from.width >= flight.to.width ? flight.from.size : flight.to.size
        // How much of the flight the streak trails behind the head.
        let window = CGFloat(Motion.leaveDuration / max(flight.duration, Motion.leaveDuration))
        Tweened(progress: share) { share in
            let scale = course.width(at: share) / max(drawn.width, 1)
            ZStack {
                if let streak {
                    course.streak(at: share, over: window)
                        .stroke(streak, style: StrokeStyle(lineWidth: PostFlightMetrics.comet * scale,
                                                           lineCap: .round, lineJoin: .round))
                        .opacity(PostFlightMetrics.threadOpacity)
                }
                content
                    .frame(width: drawn.width, height: drawn.height)
                    .rotationEffect(course.lean(at: share), anchor: BobbleheadArt.neck)
                    .scaleEffect(max(scale, 0.1))
                    .position(course.centre(at: share))
            }
        }
        .opacity(reduceMotion ? 0 : 1)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear {
            guard !reduceMotion else { return onLanded() }
            withAnimation(.linear(duration: flight.duration).delay(flight.delay)) {
                share = 1
            } completion: {
                onLanded()
            }
        }
    }
}
