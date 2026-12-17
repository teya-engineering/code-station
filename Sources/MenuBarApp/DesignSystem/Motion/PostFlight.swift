import SwiftUI
import StationCore

// The path a post takes from its author's head to someone it reached: an arc over the
// heads between them. A flat one is a straight run, for work handed along a shelf
// rather than something said. Both points are in the space the flight is drawn in.
struct PostArc: Shape, Equatable {
    let from: CGPoint
    let to: CGPoint
    var flat = false

    var distance: CGFloat { hypot(to.x - from.x, to.y - from.y) }

    // The arc rises with the distance, within limits, and never leaves the room above
    // the higher of its two ends.
    var control: CGPoint {
        let top = min(from.y, to.y)
        guard !flat else { return CGPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2) }
        let wanted = min(max(abs(to.x - from.x) * PostFlightMetrics.riseShare, PostFlightMetrics.rise.lowerBound),
                         PostFlightMetrics.rise.upperBound)
        let rise = max(2, min(wanted, top - PostFlightMetrics.headroom))
        return CGPoint(x: (from.x + to.x) / 2, y: top - rise * 2)
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: from)
        if flat {
            path.addLine(to: to)
        } else {
            path.addQuadCurve(to: to, control: control)
        }
        return path
    }
}

// One post in flight: a bead with a short comet tail thrown along a `PostArc`, a thread
// drawn behind it, and two rings where it lands. The thread stays for a moment and
// fades. The bead is a diamond for a brief. It plays once when it appears and says when
// it is over, so its owner can put it away. Leave it out under Reduce Motion.
//
// A brief that is carried and not said, such as one put away onto the seat it was opened
// from, takes a `duration` of its own and leaves no thread, since nobody was spoken to.
struct PostFlight: View {
    let arc: PostArc
    let colour: Color
    var diamond = false
    // The rings take the bead's colour unless the landing says something else, such as
    // red for a problem.
    var ring: Color? = nil
    var delay: TimeInterval = 0
    // Nil lets the distance set the time.
    var duration: TimeInterval? = nil
    var threaded = true
    var onDone: () -> Void = {}

    @State private var share: CGFloat = 0
    @State private var landed = false
    @State private var faded = false

    var body: some View {
        let tail = min(PostFlightMetrics.tail, arc.distance * PostFlightMetrics.tailShare)
            / max(arc.distance, 1)
        ZStack {
            arc.trim(from: 0, to: landed ? 1 : share)
                .stroke(colour, lineWidth: PostFlightMetrics.thread)
                .opacity(faded || !threaded ? 0 : PostFlightMetrics.threadOpacity)
            if !landed {
                arc.trim(from: max(0, share - tail), to: share)
                    .stroke(colour, style: StrokeStyle(lineWidth: PostFlightMetrics.comet, lineCap: .round))
                    .opacity(share > 0 ? 1 : 0)
                PostBead(arc: arc, share: share, diamond: diamond)
                    .fill(colour)
            }
            Color.clear
                .frame(width: PostFlightMetrics.ring, height: PostFlightMetrics.ring)
                .landingRings(landed ? 1 : nil, colour: ring ?? colour,
                              cornerRadius: PostFlightMetrics.ring / 2, reach: PostFlightMetrics.ringReach)
                .position(arc.to)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear {
            let flight = duration.map { Animation.easeInOut(duration: $0) } ?? Motion.postFlight(over: arc.distance)
            withAnimation(flight.delay(delay)) {
                share = 1
            } completion: {
                landed = true
                withAnimation(Motion.wash) {
                    faded = true
                } completion: {
                    onDone()
                }
            }
        }
    }
}

// The bead part of the way along its arc. Nothing is drawn before it sets off or once
// it has arrived.
private struct PostBead: Shape {
    let arc: PostArc
    var share: CGFloat
    let diamond: Bool

    var animatableData: CGFloat {
        get { share }
        set { share = newValue }
    }

    func path(in rect: CGRect) -> Path {
        guard share > 0, share < 1,
              let centre = arc.path(in: rect).trimmedPath(from: 0, to: share).currentPoint else { return Path() }
        guard diamond else {
            let radius = PostFlightMetrics.bead / 2
            return Path(ellipseIn: CGRect(x: centre.x - radius, y: centre.y - radius,
                                          width: radius * 2, height: radius * 2))
        }
        let reach = PostFlightMetrics.diamond / 2 * 2.squareRoot()
        var path = Path()
        path.move(to: CGPoint(x: centre.x, y: centre.y - reach))
        path.addLine(to: CGPoint(x: centre.x + reach, y: centre.y))
        path.addLine(to: CGPoint(x: centre.x, y: centre.y + reach))
        path.addLine(to: CGPoint(x: centre.x - reach, y: centre.y))
        path.closeSubpath()
        return path
    }
}
