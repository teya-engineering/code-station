import SwiftUI

// One connector of a branch graph laid on a time axis, where each member has a lane and
// the lead's lane is the trunk. Its points are in the space of the view it is drawn in.
struct WeaveLine: Shape, Equatable {
    enum Kind: Equatable {
        // A lane itself: a level run.
        case lane
        // Leaves a mark straight up or down and bends level into another lane.
        case fork
        // Leaves a lane level and bends straight up or down into a mark.
        case merge
        // Leaves and lands at the same moment, so it bulges ahead of it. A route that
        // crosses more lanes bulges further, which keeps two from lying on each other.
        case route(lanes: Int)
        // Runs level to `turn`, up or down there, and level again, for a plan whose
        // stages stand side by side.
        case step(turn: CGFloat)
    }

    let kind: Kind
    let from: CGPoint
    let to: CGPoint

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: from)
        let rise: CGFloat = to.y < from.y ? -1 : 1
        let bend = min(WeaveMetrics.bend, abs(to.y - from.y))
        switch kind {
        case .lane:
            path.addLine(to: to)
        case .fork:
            path.addLine(to: CGPoint(x: from.x, y: to.y - rise * bend))
            path.addQuadCurve(to: to, control: CGPoint(x: from.x, y: to.y))
        case .merge:
            path.addQuadCurve(to: CGPoint(x: to.x, y: from.y + rise * bend),
                              control: CGPoint(x: to.x, y: from.y))
            path.addLine(to: to)
        case .route(let lanes):
            let reach = from.x + WeaveMetrics.bulge + CGFloat(lanes) * WeaveMetrics.bulgeStep
            path.addCurve(to: to, control1: CGPoint(x: reach, y: from.y), control2: CGPoint(x: reach, y: to.y))
        case .step(let turn):
            let corner = min(bend, abs(to.y - from.y) / 2, abs(to.x - from.x) / 2)
            path.addLine(to: CGPoint(x: turn - corner, y: from.y))
            path.addQuadCurve(to: CGPoint(x: turn, y: from.y + rise * corner),
                              control: CGPoint(x: turn, y: from.y))
            path.addLine(to: CGPoint(x: turn, y: to.y - rise * corner))
            path.addQuadCurve(to: CGPoint(x: turn + corner, y: to.y), control: CGPoint(x: turn, y: to.y))
            path.addLine(to: to)
        }
        return path
    }
}

// A connector as it is drawn: in its owner's colour, thicker while it is lit, and faint
// while something else is being read. It draws itself once when it arrives. Under Reduce
// Motion it is simply there.
struct WeaveStroke: View {
    let line: WeaveLine
    let colour: Color
    var width = WeaveMetrics.route
    var lit = false
    var opacity: Double = 1
    // How long it waits before it draws, so lines that arrive together take turns.
    var delay: TimeInterval = 0

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drawn = false

    var body: some View {
        line.trim(from: 0, to: drawn || reduceMotion ? 1 : 0)
            .stroke(colour, style: StrokeStyle(lineWidth: lit ? WeaveMetrics.lit : width, lineCap: .round))
            .opacity(opacity)
            .motion(Motion.hover, value: lit)
            .motion(Motion.control, value: opacity)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onAppear {
                guard !drawn else { return }
                withAnimation(reduceMotion ? nil : Motion.draw.delay(delay)) { drawn = true }
            }
    }
}

// A commit on a lane: a ring in its author's colour with the canvas showing through.
// It stands a little larger while it is picked or pointed at.
struct WeaveBead: View {
    let colour: Color
    var lifted = false

    var body: some View {
        let side = WeaveMetrics.bead + (lifted ? Space.xs : 0)
        Circle()
            .fill(Theme.background)
            .overlay(Circle().strokeBorder(colour, lineWidth: WeaveMetrics.beadRim))
            .frame(width: side, height: side)
            .motion(Motion.control, value: lifted)
    }
}
