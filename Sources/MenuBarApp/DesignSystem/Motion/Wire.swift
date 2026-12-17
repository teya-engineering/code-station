import SwiftUI
import StationCore

// A wire between two marks that stand one above the other, such as a lead and a member
// of its team. It leaves the first straight down and meets the second straight down,
// bending in between. Its points are in the space of the view it is drawn in. Two marks
// that stand side by side, such as the picks in two columns, take `axis: .horizontal`:
// the wire then leaves and arrives level.
struct Wire: Shape, Equatable {
    static let lineWidth: CGFloat = 1.25
    // How far along the drop each end holds its direction before it bends.
    private static let hold: CGFloat = 0.57

    let from: CGPoint
    let to: CGPoint
    var axis: Axis = .vertical

    private var bends: (CGPoint, CGPoint) {
        if axis == .horizontal {
            let run = (to.x - from.x) * Self.hold
            return (CGPoint(x: from.x + run, y: from.y), CGPoint(x: to.x - run, y: to.y))
        }
        let drop = (to.y - from.y) * Self.hold
        return (CGPoint(x: from.x, y: from.y + drop), CGPoint(x: to.x, y: to.y - drop))
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: from)
        path.addCurve(to: to, control1: bends.0, control2: bends.1)
        return path
    }

    // Where the wire is after a share of its run, from 0 at its start to 1 at its end.
    func point(at share: CGFloat) -> CGPoint {
        let rest = 1 - share
        let (first, second) = bends
        func along(_ a: CGFloat, _ b: CGFloat, _ c: CGFloat, _ d: CGFloat) -> CGFloat {
            rest * rest * rest * a + 3 * rest * rest * share * b + 3 * rest * share * share * c
                + share * share * share * d
        }
        return CGPoint(x: along(from.x, first.x, second.x, to.x), y: along(from.y, first.y, second.y, to.y))
    }
}

// A wire as it is drawn. A solid wire draws itself from its start and is pulled back the
// same way. A dotted one stands for a tie that is not settled yet, and only fades.
struct WireLine: View {
    enum Look: Equatable {
        case hidden, dotted, solid
    }

    let wire: Wire
    let look: Look
    // How long a solid wire waits before it draws, so wires that arrive together take turns.
    var delay: TimeInterval = 0
    var colour: Color = Theme.settingsBorder

    var body: some View {
        ZStack {
            wire.stroke(colour, style: StrokeStyle(lineWidth: Wire.lineWidth, lineCap: .round, dash: [1, 4]))
                .opacity(look == .dotted ? 1 : 0)
                .motion(look == .dotted ? Motion.reveal : Motion.leave, value: look == .dotted)
            wire.trim(from: 0, to: look == .solid ? 1 : 0)
                .stroke(colour, style: StrokeStyle(lineWidth: Wire.lineWidth, lineCap: .round))
                .motion(look == .solid ? Motion.draw.delay(delay) : Motion.leave, value: look == .solid)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// Dots sent down wires, once each time `trigger` changes, for something handed from one
// end to the other. Each dot grows out of the start of its wire, runs it on
// `Motion.wireRun` and is gone at the far end. It never loops. Nothing is drawn before
// the first change, or under Reduce Motion.
struct WirePulse: View {
    struct Run: Identifiable {
        let id: Int
        let wire: Wire
        let colour: Color
        var delay: TimeInterval = 0
    }

    let trigger: Int
    let runs: [Run]
    var dot: CGFloat = 5

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if trigger > 0, !reduceMotion {
                ZStack {
                    ForEach(runs) { Dot(run: $0, radius: dot / 2) }
                }
                .id(trigger)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private struct Dot: View {
        let run: Run
        let radius: CGFloat

        @State private var share: CGFloat = 0

        var body: some View {
            Running(wire: run.wire, radius: radius, share: share)
                .fill(run.colour)
                .onAppear { withAnimation(Motion.wireRun.delay(run.delay)) { share = 1 } }
        }
    }

    private struct Running: Shape {
        let wire: Wire
        let radius: CGFloat
        var share: CGFloat

        var animatableData: CGFloat {
            get { share }
            set { share = newValue }
        }

        func path(in rect: CGRect) -> Path {
            let centre = wire.point(at: share)
            // Full size for most of the run, and down to nothing at each end.
            let size = radius * min(1, share * 6, (1 - share) * 6)
            return Path(ellipseIn: CGRect(x: centre.x - size, y: centre.y - size, width: size * 2, height: size * 2))
        }
    }
}
